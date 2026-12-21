-- Apply once after the custom-session Supabase schema. See docs/lease-rates.md.
begin;
alter table public.flats alter column "monthlyRent" set default 0;
alter table public.rent_payments add column "monthlyRent" numeric(12,2);
create table public.lease_rates(
 id bigint generated always as identity primary key,
 lease_id bigint not null references public.leases(id) on delete restrict,
 user_id bigint not null references public.app_users(id),
 effective date not null check(extract(day from effective)=1),
 amount numeric(12,2) not null check(amount>0 and amount<10000000000),
 created_at timestamptz not null default now(),
 cancelled_at timestamptz,
 acknowledged boolean not null default false
);
create unique index lease_rates_period on public.lease_rates(lease_id,effective) where cancelled_at is null;
create index lease_rates_owner on public.lease_rates(user_id,lease_id);
alter table public.lease_rates enable row level security;
revoke all on public.lease_rates from public,anon,authenticated;
grant select on public.lease_rates to anon,authenticated;
create policy read_rates on public.lease_rates for select to anon,authenticated
 using(user_id=app.session_user_id() and cancelled_at is null);
-- Disable direct legacy payment/allocation writers. RPCs lock the same lease.
revoke insert,update,delete on public.rent_payments,public.payment_allocations from public,anon,authenticated;

create function app.protect_agreement() returns trigger language plpgsql security definer set search_path='' as $$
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
create trigger protect_agreement before insert or update on public.leases for each row execute function app.protect_agreement();

-- Keep occupancy and lease writes in the same transaction.
create function app.lease_occupancy() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if not exists(select from public.tenants where id=new."tenantId" and user_id=new.user_id)
   then raise exception 'Unknown tenant'; end if;
 perform 1 from public.flats where id=new."flatId" and user_id=new.user_id for update;
 if not found then raise exception 'Unknown flat'; end if;
 if new."moveOutDate" is null and exists(select from public.leases where "flatId"=new."flatId" and id<>new.id and "moveOutDate" is null)
   then raise exception 'Flat is already occupied'; end if;
 update public.flats set status=case when exists(select from public.leases where "flatId"=new."flatId" and "moveOutDate" is null)
   then 'occupied' else 'vacant' end where id=new."flatId";
 return new;
end $$;
create trigger lease_occupancy after insert or update of "moveOutDate" on public.leases
 for each row execute function app.lease_occupancy();

create function app.lock_agreement(lid bigint,expected_start text,rates bigint[],paid bigint[])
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

create function app.period_rate(l public.leases,d date) returns numeric language sql stable set search_path='' as $$
 select coalesce((select amount from public.lease_rates where lease_id=l.id and cancelled_at is null and effective<=d
  and (l."moveOutDate" is null or effective<=date_trunc('month',l."moveOutDate"::date)::date)
  order by effective desc limit 1),l."monthlyRent"::numeric)
$$;

create function app.carry(l public.leases,target date) returns numeric language plpgsql set search_path='' as $$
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

create function public.change_lease_rate(lid bigint,expected_start text,rates bigint[],paid bigint[],old_id bigint,starts date,price numeric)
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
 -- A credit can first apply at a changed boundary or after a payment.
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

create function public.record_lease_payments(lid bigint,expected_start text,rates bigint[],paid bigint[],items jsonb)
returns setof public.rent_payments language plpgsql security definer set search_path='' as $$
declare l public.leases; p public.rent_payments; d date; rent numeric; due numeric; saved public.rent_payments;
begin
 l:=app.lock_agreement(lid,expected_start,rates,paid);
 if coalesce(jsonb_array_length(items),0)=0 then raise exception 'Empty batch'; end if;
 for p in select * from jsonb_populate_recordset(null::public.rent_payments,items) loop
  if p.year is null or p.month is null or p.year not between 1900 and 9999 or p.month not between 1 and 12
    then raise exception 'Invalid rent period'; end if;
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
  d:=make_date(p.year,p.month,1);
  if l."moveOutDate" is not null and d>date_trunc('month',l."moveOutDate"::date)::date
    then raise exception 'Cannot record rent after move-out'; end if;
  rent:=app.period_rate(l,d);
  if p."leaseId" is distinct from lid or p."monthlyRent" is distinct from rent then raise exception 'Rent changed. Refresh and review.'; end if;
  select greatest(0,rent-coalesce(sum(discount::numeric+"amountPaid"::numeric),0)-app.carry(l,d)) into due
  from public.rent_payments where "leaseId"=lid and year=p.year and month=p.month;
  if d<date_trunc('month',l."leaseStart"::date)::date then due:=0; end if;
  if l."moveOutDate" is not null and (due<=0 or p."amountPaid"::numeric+p.discount::numeric>due+0.005)
    then raise exception 'Cannot collect advance payment after move-out'; end if;
  if p.discount>due+0.001 or abs(p.amount+p.discount-due)>0.005 or abs(p.amount-p."amountPaid"-p.balance)>0.005
    then raise exception 'Outstanding changed. Refresh and review.'; end if;
  insert into public.rent_payments(user_id,"leaseId",month,year,amount,"amountPaid",balance,"paymentDate","paymentMethod",status,settled,discount,"monthlyRent")
   values(l.user_id,lid,p.month,p.year,p.amount,p."amountPaid",p.balance,p."paymentDate",p."paymentMethod",p.status,p.settled,p.discount,rent)
   returning * into saved;
  return next saved;
 end loop;
end $$;

create function public.ack_lease_rates(ids bigint[]) returns void language plpgsql security definer set search_path='' as $$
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
