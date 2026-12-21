-- Read-only preflight audit. Run as database owner before applying migrations.
-- Compatible with both legacy/production schemas (where leases."advanceMonths" is double precision)
-- and fresh-install schemas (where leases."advanceMonths" is integer).
-- Exception-safe against malformed/nonnumeric dates, year-0000 dates, impossible calendar dates,
-- invalid payment months/years, fractional advanceMonths, and non-finite numeric values.
-- Flags ambiguous or inconsistent historical records for manual review without modifying data.

-- 1. Missing or invalid lease dates (format, non-zero year, calendar validity, and date ordering).
with parsed as materialized (
  select l.id as lease_id, l.user_id, l."leaseStart", l."leaseEnd", l."moveOutDate",
    case
      when l."leaseStart" ~ '^(000[1-9]|00[1-9]\d|0[1-9]\d{2}|[1-9]\d{3})-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])$' then
        case
          when substring(l."leaseStart",6,2) in ('01','03','05','07','08','10','12') then l."leaseStart"::date
          when substring(l."leaseStart",6,2) in ('04','06','09','11') and substring(l."leaseStart",9,2) <= '30' then l."leaseStart"::date
          when substring(l."leaseStart",6,2) = '02' and substring(l."leaseStart",9,2) <= (
            case when (substring(l."leaseStart",1,4)::int % 4 = 0
                  and (substring(l."leaseStart",1,4)::int % 100 <> 0 or substring(l."leaseStart",1,4)::int % 400 = 0))
                 then '29' else '28' end
          ) then l."leaseStart"::date
          else null::date
        end
      else null::date
    end as start_dt,
    case
      when l."leaseEnd" ~ '^(000[1-9]|00[1-9]\d|0[1-9]\d{2}|[1-9]\d{3})-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])$' then
        case
          when substring(l."leaseEnd",6,2) in ('01','03','05','07','08','10','12') then l."leaseEnd"::date
          when substring(l."leaseEnd",6,2) in ('04','06','09','11') and substring(l."leaseEnd",9,2) <= '30' then l."leaseEnd"::date
          when substring(l."leaseEnd",6,2) = '02' and substring(l."leaseEnd",9,2) <= (
            case when (substring(l."leaseEnd",1,4)::int % 4 = 0
                  and (substring(l."leaseEnd",1,4)::int % 100 <> 0 or substring(l."leaseEnd",1,4)::int % 400 = 0))
                 then '29' else '28' end
          ) then l."leaseEnd"::date
          else null::date
        end
      else null::date
    end as end_dt,
    case
      when l."moveOutDate" is null then null::date
      when l."moveOutDate" ~ '^(000[1-9]|00[1-9]\d|0[1-9]\d{2}|[1-9]\d{3})-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])$' then
        case
          when substring(l."moveOutDate",6,2) in ('01','03','05','07','08','10','12') then l."moveOutDate"::date
          when substring(l."moveOutDate",6,2) in ('04','06','09','11') and substring(l."moveOutDate",9,2) <= '30' then l."moveOutDate"::date
          when substring(l."moveOutDate",6,2) = '02' and substring(l."moveOutDate",9,2) <= (
            case when (substring(l."moveOutDate",1,4)::int % 4 = 0
                  and (substring(l."moveOutDate",1,4)::int % 100 <> 0 or substring(l."moveOutDate",1,4)::int % 400 = 0))
                 then '29' else '28' end
          ) then l."moveOutDate"::date
          else null::date
        end
      else null::date
    end as moveout_dt
  from public.leases l
)
select lease_id, user_id, "leaseStart", "leaseEnd", "moveOutDate",
  case
    when start_dt is null then 'Missing or invalid leaseStart'
    when end_dt is null then 'Missing or invalid leaseEnd'
    when "moveOutDate" is not null and moveout_dt is null then 'Invalid moveOutDate'
    when end_dt < start_dt then 'leaseEnd before leaseStart'
    when moveout_dt < start_dt then 'moveOutDate before leaseStart'
  end as review_flag
from parsed
where start_dt is null
   or end_dt is null
   or ("moveOutDate" is not null and moveout_dt is null)
   or end_dt < start_dt
   or moveout_dt < start_dt
order by lease_id;

-- 2. Null or invalid rents, precision issues, negative/fractional advanceMonths,
--    invalid security deposits, and flat rent differences.
with checked as materialized (
  select l.id as lease_id, l.user_id, l."leaseStart", l."leaseEnd", l."moveOutDate",
    l."monthlyRent" as agreed, f."monthlyRent" as legacy_flat,
    l."advanceMonths", l."securityDeposit",
    (l."monthlyRent" is not null and l."monthlyRent" > 0 and l."monthlyRent" < 10000000000) as valid_agreed,
    case
      when l."monthlyRent" is not null and l."monthlyRent" > 0 and l."monthlyRent" < 10000000000
      then round(l."monthlyRent"::numeric, 2) <> l."monthlyRent"::numeric
      else false
    end as bad_agreed_precision,
    (l."advanceMonths" is not null and l."advanceMonths" >= 0 and l."advanceMonths" <= 1200) as valid_adv,
    case
      when l."advanceMonths" is not null and l."advanceMonths" >= 0 and l."advanceMonths" <= 1200
      then l."advanceMonths" <> trunc(l."advanceMonths")
      else false
    end as fractional_adv,
    (l."securityDeposit" is not null and l."securityDeposit" >= 0 and l."securityDeposit" < 10000000000) as valid_dep,
    (f.id is not null and f."monthlyRent" is not null and f."monthlyRent" >= 0 and f."monthlyRent" < 10000000000) as valid_flat
  from public.leases l
  left join public.flats f on f.id = l."flatId"
)
select lease_id, user_id, "leaseStart", "leaseEnd", "moveOutDate",
  agreed, legacy_flat, "advanceMonths", "securityDeposit",
  case
    when not valid_agreed then 'Null or invalid agreed rent'
    when bad_agreed_precision then 'Check agreed rent precision'
    when not valid_adv then 'Invalid advanceMonths'
    when fractional_adv then 'Fractional advanceMonths — reconcile manually'
    when not valid_dep then 'Invalid securityDeposit'
    when not valid_flat then 'Missing flat or invalid legacy flat rent'
    when agreed <> legacy_flat then 'Flat differs from agreement'
  end as review_flag
from checked
where not valid_agreed
   or bad_agreed_precision
   or not valid_adv
   or fractional_adv
   or not valid_dep
   or not valid_flat
   or agreed <> legacy_flat
order by lease_id;

-- 3. Ownership inconsistencies across buildings, flats, tenants, leases, payments, and allocations,
--    plus overlapping active leases on the same flat.
select 'flat_building_owner' as check_type, f.id as record_id, f.user_id, b.user_id as related_user_id,
  'Flat owner differs from building owner' as review_flag
from public.flats f join public.buildings b on b.id = f."buildingId"
where f.user_id is distinct from b.user_id
union all
select 'lease_tenant_owner', l.id, l.user_id, t.user_id, 'Lease owner differs from tenant owner'
from public.leases l join public.tenants t on t.id = l."tenantId"
where l.user_id is distinct from t.user_id
union all
select 'lease_flat_owner', l.id, l.user_id, f.user_id, 'Lease owner differs from flat owner'
from public.leases l join public.flats f on f.id = l."flatId"
where l.user_id is distinct from f.user_id
union all
select 'payment_lease_owner', p.id, p.user_id, l.user_id, 'Payment owner differs from lease owner'
from public.rent_payments p join public.leases l on l.id = p."leaseId"
where p.user_id is distinct from l.user_id
union all
select 'allocation_payment_owner', a.id, a.user_id, p.user_id, 'Allocation owner differs from payment owner'
from public.payment_allocations a join public.rent_payments p on p.id = a."paymentId"
where a.user_id is distinct from p.user_id
union all
select 'allocation_lease_owner', a.id, a.user_id, l.user_id, 'Allocation owner differs from lease owner'
from public.payment_allocations a join public.leases l on l.id = a."leaseId"
where a.user_id is distinct from l.user_id
union all
select 'duplicate_active_lease', min(l.id), min(l.user_id), max(l.user_id),
  'Multiple active leases (moveOutDate IS NULL) on flat ' || l."flatId"::text
from public.leases l
where l."moveOutDate" is null
group by l."flatId"
having count(*) > 1;

-- 4. Historical overpayments, invalid/ambiguous payment entries, malformed payment dates/periods,
--    and out-of-range payment periods. Never infer a price or auto-rewrite.
with safe_leases as materialized (
  select l.id, l."monthlyRent",
    case
      when l."leaseStart" ~ '^(000[1-9]|00[1-9]\d|0[1-9]\d{2}|[1-9]\d{3})-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])$' then
        case
          when substring(l."leaseStart",6,2) in ('01','03','05','07','08','10','12') then l."leaseStart"::date
          when substring(l."leaseStart",6,2) in ('04','06','09','11') and substring(l."leaseStart",9,2) <= '30' then l."leaseStart"::date
          when substring(l."leaseStart",6,2) = '02' and substring(l."leaseStart",9,2) <= (
            case when (substring(l."leaseStart",1,4)::int % 4 = 0
                  and (substring(l."leaseStart",1,4)::int % 100 <> 0 or substring(l."leaseStart",1,4)::int % 400 = 0))
                 then '29' else '28' end
          ) then l."leaseStart"::date
          else null::date
        end
      else null::date
    end as start_dt,
    case
      when l."moveOutDate" is null then null::date
      when l."moveOutDate" ~ '^(000[1-9]|00[1-9]\d|0[1-9]\d{2}|[1-9]\d{3})-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])$' then
        case
          when substring(l."moveOutDate",6,2) in ('01','03','05','07','08','10','12') then l."moveOutDate"::date
          when substring(l."moveOutDate",6,2) in ('04','06','09','11') and substring(l."moveOutDate",9,2) <= '30' then l."moveOutDate"::date
          when substring(l."moveOutDate",6,2) = '02' and substring(l."moveOutDate",9,2) <= (
            case when (substring(l."moveOutDate",1,4)::int % 4 = 0
                  and (substring(l."moveOutDate",1,4)::int % 100 <> 0 or substring(l."moveOutDate",1,4)::int % 400 = 0))
                 then '29' else '28' end
          ) then l."moveOutDate"::date
          else null::date
        end
      else null::date
    end as moveout_dt
  from public.leases l
),
safe_payments as materialized (
  select p.id as payment_id, p."leaseId" as lease_id, p.year, p.month,
    p.amount, p."amountPaid", p.discount, p.balance, p."paymentDate",
    l."monthlyRent" as agreement, l.start_dt, l.moveout_dt,
    case
      when p.year is not null and p.month is not null
       and p.year between 1900 and 9999
       and p.month between 1 and 12
      then make_date(p.year, p.month, 1)
      else null::date
    end as period_dt,
    case
      when p."paymentDate" ~ '^(000[1-9]|00[1-9]\d|0[1-9]\d{2}|[1-9]\d{3})-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])$' then
        case
          when substring(p."paymentDate",6,2) in ('01','03','05','07','08','10','12') then p."paymentDate"::date
          when substring(p."paymentDate",6,2) in ('04','06','09','11') and substring(p."paymentDate",9,2) <= '30' then p."paymentDate"::date
          when substring(p."paymentDate",6,2) = '02' and substring(p."paymentDate",9,2) <= (
            case when (substring(p."paymentDate",1,4)::int % 4 = 0
                  and (substring(p."paymentDate",1,4)::int % 100 <> 0 or substring(p."paymentDate",1,4)::int % 400 = 0))
                 then '29' else '28' end
          ) then p."paymentDate"::date
          else null::date
        end
      else null::date
    end as payment_dt,
    (p.amount is not null and p.amount >= 0 and p.amount < 10000000000
      and p."amountPaid" is not null and p."amountPaid" >= 0 and p."amountPaid" < 10000000000
      and p.discount is not null and p.discount >= 0 and p.discount < 10000000000
      and p.balance is not null and p.balance > -10000000000 and p.balance < 10000000000) as valid_amounts
  from public.rent_payments p
  join safe_leases l on l.id = p."leaseId"
)
select payment_id, lease_id, year, month,
  amount, "amountPaid", discount, balance, "paymentDate", agreement,
  case
    when period_dt is null then 'Invalid payment month or out-of-range year'
    when not valid_amounts then 'Null or invalid payment amount'
    when payment_dt is null then 'Malformed or impossible paymentDate'
    when balance < -0.005 or "amountPaid" > amount + 0.005 then 'Historical overpayment — review split manually'
    when abs(amount - "amountPaid" - balance) > 0.005 then 'Ambiguous balance equation — review manually'
    when start_dt is not null and period_dt < date_trunc('month', start_dt)::date then 'Pre-lease payment — confirm advance credit'
    when moveout_dt is not null and period_dt > date_trunc('month', moveout_dt)::date then 'Post-move-out payment — review manually'
  end as review_flag
from safe_payments
where period_dt is null
   or not valid_amounts
   or payment_dt is null
   or balance < -0.005
   or "amountPaid" > amount + 0.005
   or abs(amount - "amountPaid" - balance) > 0.005
   or (start_dt is not null and period_dt < date_trunc('month', start_dt)::date)
   or (moveout_dt is not null and period_dt > date_trunc('month', moveout_dt)::date)
order by lease_id, year, month, payment_id;

-- 5. Monthly payment aggregates exceeding agreement rent or having multiple entries.
with safe_rows as materialized (
  select l.id as lease_id, p.id as payment_id, p.year, p.month,
    l."monthlyRent" as agreement, p.amount, p."amountPaid", p.discount
  from public.leases l
  join public.rent_payments p on p."leaseId" = l.id
  where l."monthlyRent" is not null and l."monthlyRent" > 0 and l."monthlyRent" < 10000000000
    and p.amount is not null and p.amount >= 0 and p.amount < 10000000000
    and p."amountPaid" is not null and p."amountPaid" >= 0 and p."amountPaid" < 10000000000
    and p.discount is not null and p.discount >= 0 and p.discount < 10000000000
)
select lease_id, year, month, agreement,
  array_agg(payment_id order by payment_id) as payment_ids,
  sum("amountPaid") as cash, sum(discount) as discounts,
  max(amount + discount) as largest_entry_plus_discount,
  case
    when sum("amountPaid" + discount) > agreement + 0.005 then 'Period total exceeds agreement rent'
    when count(*) > 1 then 'Multiple payments in period — review'
    when abs(max(amount + discount) - agreement) > 0.005 then 'Net entry differs from agreement rent'
  end as review_flag
from safe_rows
group by lease_id, year, month, agreement
having count(*) > 1
   or abs(max(amount + discount) - agreement) > 0.005
   or sum("amountPaid" + discount) > agreement + 0.005
order by lease_id, year, month;

-- 6. Move-in advanceMonths reconciliation audit:
--    Handles both integer and double precision advanceMonths without silent rounding.
--    Flags fractional advanceMonths, possible duplicate early-month/pre-lease payments,
--    and all historical leases with advanceMonths > 0 for manual verification.
with adv_leases as materialized (
  select l.id as lease_id, l.user_id, l."leaseStart", l."moveOutDate",
    l."monthlyRent", l."advanceMonths", l."securityDeposit",
    case
      when l."leaseStart" ~ '^(000[1-9]|00[1-9]\d|0[1-9]\d{2}|[1-9]\d{3})-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])$' then
        case
          when substring(l."leaseStart",6,2) in ('01','03','05','07','08','10','12') then l."leaseStart"::date
          when substring(l."leaseStart",6,2) in ('04','06','09','11') and substring(l."leaseStart",9,2) <= '30' then l."leaseStart"::date
          when substring(l."leaseStart",6,2) = '02' and substring(l."leaseStart",9,2) <= (
            case when (substring(l."leaseStart",1,4)::int % 4 = 0
                  and (substring(l."leaseStart",1,4)::int % 100 <> 0 or substring(l."leaseStart",1,4)::int % 400 = 0))
                 then '29' else '28' end
          ) then l."leaseStart"::date
          else null::date
        end
      else null::date
    end as start_dt,
    case
      when l."advanceMonths" is not null and l."advanceMonths" > 0 and l."advanceMonths" <= 1200
      then l."advanceMonths" <> trunc(l."advanceMonths")
      else false
    end as is_fractional_adv,
    case
      when l."advanceMonths" is not null
       and l."advanceMonths" >= 1
       and l."advanceMonths" <= 1200
       and l."advanceMonths" = trunc(l."advanceMonths")
      then l."advanceMonths"::integer
      else null::integer
    end as adv_months_int
  from public.leases l
  where l."advanceMonths" is not null and l."advanceMonths" > 0
),
adv_windows as materialized (
  select a.*,
    case
      when a.start_dt is not null and a.adv_months_int is not null
      then (date_trunc('month', a.start_dt) + make_interval(months => a.adv_months_int))::date
      else null::date
    end as adv_end_dt
  from adv_leases a
),
adv_payments as materialized (
  select p."leaseId" as lease_id, p."amountPaid",
    case
      when p.year is not null and p.month is not null
       and p.year between 1900 and 9999
       and p.month between 1 and 12
      then make_date(p.year, p.month, 1)
      else null::date
    end as period_dt
  from public.rent_payments p
  where p."amountPaid" is not null and p."amountPaid" > 0 and p."amountPaid" < 10000000000
)
select w.lease_id, w.user_id, w."leaseStart", w."moveOutDate",
  w."monthlyRent", w."advanceMonths",
  case
    when w."monthlyRent" is not null and w."monthlyRent" > 0 and w."monthlyRent" < 10000000000
     and w."advanceMonths" is not null and w."advanceMonths" > 0 and w."advanceMonths" <= 1200
    then round((w."advanceMonths"::numeric * w."monthlyRent"::numeric), 2)
    else null::numeric
  end as implied_advance_credit,
  w."securityDeposit",
  coalesce(sum(case when w.start_dt is not null and p.period_dt < date_trunc('month', w.start_dt)::date then p."amountPaid" else 0 end), 0) as pre_lease_cash,
  coalesce(sum(case when w.start_dt is not null and w.adv_end_dt is not null
    and p.period_dt >= date_trunc('month', w.start_dt)::date and p.period_dt < w.adv_end_dt
    then p."amountPaid" else 0 end), 0) as early_period_cash,
  coalesce(sum(p."amountPaid"), 0) as total_cash_paid,
  case
    when w.is_fractional_adv
      then 'Fractional advanceMonths — reconcile manually before rollout'
    when w.start_dt is null or w.adv_end_dt is null
      then 'Ambiguous advanceMonths with invalid leaseStart or advanceMonths — reconcile manually'
    when coalesce(sum(case when p.period_dt < w.adv_end_dt then p."amountPaid" else 0 end), 0) > 0
      then 'Possible duplicate advance: cash payments exist before or during advanceMonths window — reconcile manually'
    else 'Verify advanceMonths represents actual prepaid rent (separate from security deposit) before rollout'
  end as review_flag
from adv_windows w
left join adv_payments p on p.lease_id = w.lease_id
group by w.lease_id, w.user_id, w."leaseStart", w."moveOutDate",
  w."monthlyRent", w."advanceMonths", w."securityDeposit", w.start_dt, w.is_fractional_adv, w.adv_end_dt
order by w.lease_id;

-- 7. Invalid allocation amounts and mismatched payment allocation records.
with checked_alloc as materialized (
  select a.id as allocation_id, a."paymentId", a."leaseId" as alloc_lease_id, r."leaseId" as payment_lease_id,
    a.year as alloc_year, a.month as alloc_month, r.year as payment_year, r.month as payment_month,
    a.user_id as alloc_user_id, r.user_id as payment_user_id,
    a."allocatedAmount", r."amountPaid",
    (a."allocatedAmount" is not null and a."allocatedAmount" > 0 and a."allocatedAmount" < 10000000000) as valid_alloc,
    case
      when a."allocatedAmount" is not null and a."allocatedAmount" > 0 and a."allocatedAmount" < 10000000000
      then round(a."allocatedAmount"::numeric, 2) <> a."allocatedAmount"::numeric
      else false
    end as bad_alloc_precision
  from public.payment_allocations a
  join public.rent_payments r on r.id = a."paymentId"
)
select allocation_id, "paymentId", alloc_lease_id, payment_lease_id,
  alloc_year, alloc_month, payment_year, payment_month,
  "allocatedAmount", "amountPaid",
  case
    when not valid_alloc then 'Invalid allocation amount'
    when bad_alloc_precision then 'Check allocation precision'
    when alloc_lease_id <> payment_lease_id then 'Allocation leaseId differs from payment leaseId'
    when alloc_month <> payment_month or alloc_year <> payment_year then 'Allocation period differs from payment period'
    when alloc_user_id is distinct from payment_user_id then 'Allocation owner differs from payment owner'
  end as review_flag
from checked_alloc
where not valid_alloc
   or bad_alloc_precision
   or alloc_lease_id <> payment_lease_id
   or alloc_month <> payment_month
   or alloc_year <> payment_year
   or alloc_user_id is distinct from payment_user_id
order by allocation_id;

-- 8. Payments where total allocated amount exceeds actual cash paid.
with safe_alloc_totals as materialized (
  select r.id as payment_id, r."leaseId" as lease_id, r.year, r.month,
    r."amountPaid", sum(a."allocatedAmount") as total_allocated
  from public.rent_payments r
  join public.payment_allocations a on a."paymentId" = r.id
  where r."amountPaid" is not null and r."amountPaid" >= 0 and r."amountPaid" < 10000000000
    and a."allocatedAmount" is not null and a."allocatedAmount" >= 0 and a."allocatedAmount" < 10000000000
  group by r.id, r."leaseId", r.year, r.month, r."amountPaid"
)
select payment_id, lease_id, year, month, "amountPaid", total_allocated,
  'Allocated total exceeds payment amountPaid' as review_flag
from safe_alloc_totals
where total_allocated > "amountPaid" + 0.005
order by payment_id;

-- 9. Existing external allocations summary for manual review before rollout.
select "leaseId", year, month, count(*) as allocations, sum("allocatedAmount") as allocated
from public.payment_allocations
group by "leaseId", year, month
order by "leaseId", year, month;
