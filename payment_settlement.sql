-- Apply once AFTER lease_rates.sql. Existing payments remain unchanged.
begin;
alter table public.rent_payments
 add column payment_key text,
 add column advance_credit numeric(12,2),
 add constraint payment_split_valid check (
   (payment_key is null and advance_credit is null) or
   (payment_key is not null and advance_credit is not null and advance_credit>=0
    and advance_credit<="amountPaid"::numeric and balance>=0
    and abs(amount::numeric-"amountPaid"::numeric+advance_credit-balance::numeric)<0.005));
create unique index payment_request_once on public.rent_payments(user_id,payment_key)
 where payment_key is not null;
create index payment_lease_month on public.rent_payments("leaseId",year,month);
revoke insert,update,delete on public.rent_payments,public.payment_allocations from public,anon,authenticated;

-- Ensure all lease_rates.sql protections are installed even if upgrading from the original lease_rates.sql.
create or replace function app.protect_agreement() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if tg_op='INSERT' then
  if new."monthlyRent" is null or not (new."monthlyRent">0 and new."monthlyRent"<10000000000) or
    round(new."monthlyRent"::numeric,2)<>new."monthlyRent"::numeric then raise exception 'Invalid agreed rent'; end if;
  if new."advanceMonths" is not null and (not (new."advanceMonths">=0 and new."advanceMonths"<=1200)
    or new."advanceMonths"<>trunc(new."advanceMonths")) then raise exception 'Invalid advance months'; end if;
 elsif (old."monthlyRent",old."tenantId",old."flatId",old.user_id) is distinct from
       (new."monthlyRent",new."tenantId",new."flatId",new.user_id)
    or old."moveOutDate" is not null
    or ((new."leaseStart"<>old."leaseStart" or new."advanceMonths" is distinct from old."advanceMonths")
      and (exists(select from public.lease_rates where lease_id=old.id)
      or exists(select from public.rent_payments where "leaseId"=old.id)))
 then raise exception 'Cannot rewrite lease agreement'; end if;
 return new;
end $$;

create or replace function app.lock_agreement(lid bigint,expected_start text,rates bigint[],paid bigint[])
returns public.leases language plpgsql set search_path='' as $$
declare uid bigint:=app.session_user_id(); l public.leases;
begin
 if uid is null then raise exception 'Not authenticated' using errcode='28000'; end if;
 select * into strict l from public.leases where id=lid and user_id=uid for update;
 if l."leaseStart" is distinct from expected_start or
 rates is distinct from array(select id from public.lease_rates where lease_id=lid and cancelled_at is null order by id)
 or paid is distinct from array(select id from public.rent_payments where "leaseId"=lid order by id)
 then raise exception 'Financial records changed. Refresh and review.'; end if;
 return l;
end $$;

create or replace function app.period_rate(l public.leases,d date) returns numeric language sql stable set search_path='' as $$
 select coalesce((select amount from public.lease_rates where lease_id=l.id and cancelled_at is null and effective<=d
  and (l."moveOutDate" is null or effective<=date_trunc('month',l."moveOutDate"::date)::date)
  order by effective desc limit 1),l."monthlyRent"::numeric)
$$;

-- The carry function includes move-in advance rent and each payment's actual cash once.
-- Security deposits remain separate. Allocation rows describe rent portions and are never added again.
create or replace function app.carry(l public.leases,target date) returns numeric language plpgsql set search_path='' as $$
declare d date:=date_trunc('month',l."leaseStart"::date)::date; credit numeric; cash numeric; disc numeric; rent numeric;
begin
 select round(
        (case when l."advanceMonths" is not null and l."advanceMonths">0 and l."advanceMonths"<=1200
              then l."advanceMonths"::numeric else 0::numeric end) * l."monthlyRent"::numeric
        + coalesce(sum("amountPaid"::numeric),0), 2) into credit from public.rent_payments
 where "leaseId"=l.id and make_date(year,month,1)<d;
 while d<target loop
  rent:=app.period_rate(l,d);
  select coalesce(sum("amountPaid"::numeric),0),coalesce(sum(discount::numeric),0) into cash,disc
   from public.rent_payments where "leaseId"=l.id and year=extract(year from d) and month=extract(month from d);
  credit:=round(greatest(0,credit+cash+least(disc,rent)-rent),2);
  d:=(d+interval '1 month')::date;
 end loop;
 return round(credit,2);
end $$;

create or replace function public.record_lease_payments(
 lid bigint,expected_start text,rates bigint[],paid bigint[],items jsonb)
returns setof public.rent_payments language plpgsql security definer set search_path='' as $$
declare
 uid bigint:=app.session_user_id();
 l public.leases;
 p public.rent_payments;
 existing public.rent_payments;
 saved public.rent_payments;
 d date;
 last_period date;
 move_out_month date;
 rent numeric;
 due numeric;
 cash numeric;
 waived numeric;
 excess numeric;
 remaining numeric;
 previous_discount numeric;
 item_count integer:=coalesce(jsonb_array_length(items),0);
 req_keys text[];
 matched_count integer:=0;
 existing_count integer:=0;
 idx integer:=0;
begin
 if uid is null then raise exception 'Not authenticated' using errcode='28000'; end if;
 if item_count=0 then raise exception 'Empty payment'; end if;
 -- Lock the lease row first (same lock as rent changes) before checking idempotent recovery.
 select * into strict l from public.leases where id=lid and user_id=uid for update;
 select array_agg(elem.payment_key) into req_keys
   from jsonb_populate_recordset(null::public.rent_payments,items) elem;
 if exists (
   select 1 from unnest(req_keys) k
   where k is null or k !~ '^[a-zA-Z0-9_-]{16,100}$'
 ) or (select count(distinct k) from unnest(req_keys) k)<>item_count
 then raise exception 'Invalid or duplicate payment request key'; end if;

 -- Retry recovery: if any request key was already committed for this user,
 -- recover the existing rows ONLY on an exact payload match; otherwise reject.
 select count(*) into existing_count
   from public.rent_payments
   where user_id=uid and payment_key=any(req_keys);
 if existing_count>0 then
  if existing_count<>item_count then
   raise exception 'Duplicate payment request key with different payload' using errcode='23505';
  end if;
  for p in select * from jsonb_populate_recordset(null::public.rent_payments,items) loop
   select * into existing from public.rent_payments
     where user_id=uid and payment_key=p.payment_key;
   if not found
     or existing."leaseId" is distinct from lid
     or p."leaseId" is distinct from lid
     or existing.month is distinct from p.month
     or existing.year is distinct from p.year
     or existing."paymentDate" is distinct from p."paymentDate"
     or existing."paymentMethod" is distinct from p."paymentMethod"
     or p.amount is null or not (p.amount>=0 and p.amount<10000000000)
     or p."amountPaid" is null or not (p."amountPaid">=0 and p."amountPaid"<10000000000)
     or p.discount is null or not (p.discount>=0 and p.discount<10000000000)
     or p.advance_credit is null or not (p.advance_credit>=0 and p.advance_credit<10000000000)
     or p.balance is null or not (p.balance>=0 and p.balance<10000000000)
     or p."monthlyRent" is null or not (p."monthlyRent">0 and p."monthlyRent"<10000000000)
     or abs(existing.amount::numeric-p.amount::numeric)>=0.005
     or abs(existing."amountPaid"::numeric-p."amountPaid"::numeric)>=0.005
     or abs(existing.discount::numeric-p.discount::numeric)>=0.005
     or abs(existing.advance_credit-p.advance_credit)>=0.005
     or abs(existing.balance::numeric-p.balance::numeric)>=0.005
     or abs(existing."monthlyRent"-p."monthlyRent")>=0.005
   then
    raise exception 'Duplicate payment request key with different payload' using errcode='23505';
   end if;
   matched_count:=matched_count+1;
  end loop;
  if matched_count=item_count then
   return query
    select r.* from unnest(req_keys) with ordinality as k(key,ord)
    join public.rent_payments r on r.user_id=uid and r.payment_key=k.key
    order by k.ord;
   return;
  end if;
 end if;

 -- Verify expected snapshot under the same lease lock.
 l:=app.lock_agreement(lid,expected_start,rates,paid);
 if l."moveOutDate" is not null then
  move_out_month:=date_trunc('month',l."moveOutDate"::date)::date;
 end if;
 if exists (
   select from public.payment_allocations a join public.rent_payments r on r.id=a."paymentId"
   where (r."leaseId"=lid or a."leaseId"=lid)
   and (a."leaseId"<>r."leaseId" or a.month<>r.month or a.year<>r.year or a.user_id<>l.user_id)
 ) then raise exception 'Review external allocations before collecting'; end if;
 for p in select * from jsonb_populate_recordset(null::public.rent_payments,items) loop
  idx:=idx+1;
  if p.year is null or p.month is null or p.year not between 1900 and 9999 or p.month not between 1 and 12
    then raise exception 'Invalid or repeated rent period'; end if;
  d:=make_date(p.year,p.month,1);
  if d<date_trunc('month',l."leaseStart"::date)::date or d<=last_period
    then raise exception 'Invalid or repeated rent period'; end if;
  if move_out_month is not null and d>move_out_month
    then raise exception 'Cannot record rent after move-out'; end if;
  if p."paymentDate" is null
   or (case
       when p."paymentDate" ~ '^(000[1-9]|00[1-9]\d|0[1-9]\d{2}|[1-9]\d{3})-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])$' then
         case
           when substring(p."paymentDate",6,2) in ('01','03','05','07','08','10','12') then true
           when substring(p."paymentDate",6,2) in ('04','06','09','11') and substring(p."paymentDate",9,2) <= '30' then true
           when substring(p."paymentDate",6,2) = '02' and substring(p."paymentDate",9,2) <= (
             case when (substring(p."paymentDate",1,4)::int % 4 = 0
                   and (substring(p."paymentDate",1,4)::int % 100 <> 0 or substring(p."paymentDate",1,4)::int % 400 = 0))
                  then '29' else '28' end
           ) then true
           else false
         end
       else false
     end) is not true
   or p."paymentMethod" is null or length(trim(p."paymentMethod"))=0 or length(p."paymentMethod")>100
    then raise exception 'Invalid payment date or method'; end if;
  last_period:=d;
  rent:=app.period_rate(l,d);
  if p."amountPaid" is null or p.discount is null
   or not (p."amountPaid">=0 and p."amountPaid"<10000000000)
   or not (p.discount>=0 and p.discount<10000000000)
    then raise exception 'Invalid payment or rent changed'; end if;
  cash:=p."amountPaid"::numeric;
  waived:=p.discount::numeric;
  if p."leaseId" is distinct from lid or p."monthlyRent" is distinct from rent or rent<=0
   or p.payment_key is null or p.payment_key !~ '^[a-zA-Z0-9_-]{16,100}$'
   or p.advance_credit is null
   or cash<>round(cash,2) or waived<>round(waived,2) or cash+waived<=0
   then raise exception 'Invalid payment or rent changed'; end if;
  select coalesce(sum(discount::numeric),0),
         greatest(0,rent-coalesce(sum(discount::numeric+"amountPaid"::numeric),0)-app.carry(l,d))
    into previous_discount,due
    from public.rent_payments where "leaseId"=lid and year=p.year and month=p.month;
  due:=round(due,2);
  if waived>due or (cash=0 and waived<>due)
    then raise exception 'Invalid discount or cash'; end if;
  excess:=greatest(0,cash+waived-due);
  remaining:=greatest(0,due-waived-cash);
  if move_out_month is not null and (due=0 or excess>0)
    then raise exception 'Cannot collect advance payment after move-out'; end if;
  if p.advance_credit<>excess or (excess>0 and idx<>item_count)
   or (due=0 and (item_count<>1 or excess<>cash or excess<=0))
   or p.amount is null or p.balance is null
   or abs(p.amount::numeric-(due-waived))>=0.005 or abs(p.balance::numeric-remaining)>=0.005
   then raise exception 'Balance changed or advance not confirmed. Refresh and review.'; end if;
  insert into public.rent_payments(user_id,"leaseId",month,year,amount,"amountPaid",balance,
   "paymentDate","paymentMethod",status,settled,discount,"monthlyRent",payment_key,advance_credit)
   values(l.user_id,lid,p.month,p.year,due-waived,cash,remaining,p."paymentDate",p."paymentMethod",
     case when remaining=0 then 'paid' else 'partial' end,
     remaining=0 and previous_discount+waived>0 and due>0,waived,rent,p.payment_key,excess)
   returning * into saved;
  if cash>excess then
   insert into public.payment_allocations(user_id,"paymentId","leaseId",month,year,"allocatedAmount")
    values(l.user_id,saved.id,lid,p.month,p.year,cash-excess);
  end if;
  return next saved;
 end loop;
end $$;

create or replace function public.change_lease_rate(lid bigint,expected_start text,rates bigint[],paid bigint[],old_id bigint,starts date,price numeric)
returns setof public.lease_rates language plpgsql security definer set search_path='' as $$
declare l public.leases; today date:=(now() at time zone 'Asia/Kolkata')::date;
 old_date date; d date; prior numeric; proposed numeric; changed boolean:=false;
begin
 l:=app.lock_agreement(lid,expected_start,rates,paid);
 if l."moveOutDate" is not null then raise exception 'Lease has ended'; end if;
 if old_id is not null then
  select effective into strict old_date from public.lease_rates where lease_id=lid and id=old_id and cancelled_at is null and effective>today;
 end if;
 if starts is not null then
  if starts<date_trunc('month',l."leaseStart"::date)::date or extract(day from starts)<>1
    or price is null or price<=0 or price>=10000000000 or price<>round(price,2)
    then raise exception 'Invalid effective month or rent'; end if;
  if exists(select from public.lease_rates where lease_id=lid and effective=starts and cancelled_at is null and id is distinct from old_id)
    then raise exception 'Duplicate effective month'; end if;
 end if;
 for d in select distinct v from (
  select starts v union select old_date union select effective from public.lease_rates where lease_id=lid and cancelled_at is null
  union select make_date(year,month,1) from public.rent_payments where "leaseId"=lid
  union select make_date(year,month,1) from public.payment_allocations where "leaseId"=lid
 ) periods where v is not null order by v loop
  prior:=app.period_rate(l,d);
  select coalesce((select amount from (
    select amount,effective from public.lease_rates where lease_id=lid and cancelled_at is null and id is distinct from old_id
    union all select price,starts) r where effective<=d order by effective desc limit 1),l."monthlyRent"::numeric) into proposed;
  if prior<>proposed then
   changed:=true;
   if exists(select from public.rent_payments where "leaseId"=lid and make_date(year,month,1)=d and
      (coalesce("amountPaid",0)>0 or coalesce(discount,0)>0 or coalesce(settled,false) or coalesce(status,'not_paid')<>'not_paid'))
     then raise exception '% has a payment, discount or settlement',to_char(d,'MM-YYYY'); end if;
   if exists(select from public.payment_allocations where "leaseId"=lid and make_date(year,month,1)=d)
      or app.carry(l,d)>0 then raise exception '% has allocated credit',to_char(d,'MM-YYYY'); end if;
  end if;
 end loop;
 if not changed then raise exception 'No rent difference'; end if;
 update public.lease_rates set cancelled_at=now() where id=old_id and lease_id=lid;
 if starts is not null then
  insert into public.lease_rates(lease_id,user_id,effective,amount,acknowledged) values(lid,l.user_id,starts,price,starts<=today);
 end if;
 return query select * from public.lease_rates where lease_id=lid and cancelled_at is null order by effective;
end $$;

create or replace function public.ack_lease_rates(ids bigint[]) returns void language plpgsql security definer set search_path='' as $$
declare uid bigint:=app.session_user_id();
begin
 if uid is null then raise exception 'Not authenticated' using errcode='28000'; end if;
 update public.lease_rates set acknowledged=true where id=any(ids) and user_id=uid
  and effective<=(now() at time zone 'Asia/Kolkata')::date and cancelled_at is null;
 if not found then raise exception 'Refresh rent changes'; end if;
end $$;

revoke execute on function app.lock_agreement,app.period_rate,app.carry from public,anon,authenticated;
revoke execute on function public.change_lease_rate,public.record_lease_payments,public.ack_lease_rates from public;
grant execute on function public.change_lease_rate,public.record_lease_payments,public.ack_lease_rates to anon,authenticated;
notify pgrst,'reload schema';
commit;
