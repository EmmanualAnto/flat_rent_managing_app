-- ============================================================================
-- Flat Rent Manager — Read-Only Post-Migration Verification
-- (auth_concurrency_ownership_hardening.sql)
-- ----------------------------------------------------------------------------
-- Run this read-only script in the Supabase SQL Editor AFTER applying
-- auth_concurrency_ownership_hardening.sql. Every returned row must report
-- `status = 'PASS'`. Zero writes, zero customer data modifications.
-- ============================================================================

-- 1. Verify app.require_admin_locked() exists, is SECURITY DEFINER with
--    search_path='', and is NOT executable by anon or authenticated.
select
  'app.require_admin_locked()' as check_name,
  p.prosecdef as security_definer,
  coalesce(array_to_string(p.proconfig, ', '), '<UNSET>') as config,
  has_function_privilege('anon', 'app.require_admin_locked()', 'EXECUTE') as anon_exec,
  has_function_privilege('authenticated', 'app.require_admin_locked()', 'EXECUTE') as auth_exec,
  case
    when p.prosecdef
     and exists (
       select 1 from unnest(coalesce(p.proconfig, '{}')) c
       where c = 'search_path=""' or c = 'search_path='
     )
     and not has_function_privilege('anon', 'app.require_admin_locked()', 'EXECUTE')
     and not has_function_privilege('authenticated', 'app.require_admin_locked()', 'EXECUTE')
    then 'PASS'
    else 'FAIL'
  end as status
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'app'
  and p.proname = 'require_admin_locked';

-- 2. Verify admin mutation RPCs use pg_advisory_xact_lock, ascending row-lock
--    ordering, and post-lock app.require_admin_locked() revalidation.
with admin_fns(fn_name, require_order_lock) as (
  values
    ('app_admin_create_user', false),
    ('app_admin_update_user', true),
    ('app_admin_delete_user', true)
)
select
  af.fn_name,
  p.prosecdef as security_definer,
  (pg_get_functiondef(p.oid) ilike '%pg_advisory_xact_lock%') as uses_advisory_lock,
  (pg_get_functiondef(p.oid) ilike '%require_admin_locked()%') as revalidates_after_lock,
  (pg_get_functiondef(p.oid) ilike '%order by u.id asc%') as ordered_row_locks,
  case
    when p.prosecdef
     and pg_get_functiondef(p.oid) ilike '%pg_advisory_xact_lock%'
     and pg_get_functiondef(p.oid) ilike '%require_admin_locked()%'
     and (not af.require_order_lock or pg_get_functiondef(p.oid) ilike '%order by u.id asc%')
    then 'PASS'
    else 'FAIL'
  end as status
from admin_fns af
join pg_proc p on p.proname = af.fn_name
join pg_namespace n on n.oid = p.pronamespace and n.nspname = 'public'
order by af.fn_name;

-- 3. Verify app.enforce_row_ownership() validates paymentId owner, leaseId owner,
--    and payment-to-lease consistency on payment_allocations.
select
  'app.enforce_row_ownership()' as check_name,
  (pg_get_functiondef(p.oid) ilike '%v_payment_owner%') as checks_payment_owner,
  (pg_get_functiondef(p.oid) ilike '%v_lease_owner%') as checks_lease_owner,
  (pg_get_functiondef(p.oid) ilike '%v_payment_lease is distinct from new."leaseId"%') as checks_payment_lease_match,
  case
    when p.prosecdef
     and pg_get_functiondef(p.oid) ilike '%v_payment_owner%'
     and pg_get_functiondef(p.oid) ilike '%v_lease_owner%'
     and pg_get_functiondef(p.oid) ilike '%v_payment_lease is distinct from new."leaseId"%'
    then 'PASS'
    else 'FAIL'
  end as status
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'app'
  and p.proname = 'enforce_row_ownership';

-- 4. Verify trg_enforce_row_ownership fires on BEFORE INSERT OR UPDATE on all 4 child tables.
with trig_targets(tbl) as (
  values ('flats'), ('leases'), ('rent_payments'), ('payment_allocations')
)
select
  tt.tbl,
  tg.tgname as trigger_name,
  pg_get_triggerdef(tg.oid) as trigger_def,
  case
    when pg_get_triggerdef(tg.oid) ilike '%BEFORE INSERT OR UPDATE%'
     and pg_get_triggerdef(tg.oid) ilike '%app.enforce_row_ownership()%'
    then 'PASS'
    else 'FAIL'
  end as status
from trig_targets tt
left join pg_class c on c.oid = to_regclass('public.' || tt.tbl)
left join pg_trigger tg
  on tg.tgrelid = c.oid
 and tg.tgname = 'trg_enforce_row_ownership'
 and not tg.tgisinternal
where to_regclass('public.' || tt.tbl) is not null
order by tt.tbl;

-- 5. Verify public.app_login() no longer deletes from app_sessions inline and
--    app.cleanup_expired_sessions() is installed with SKIP LOCKED and locked down.
select
  'public.app_login() no global cleanup' as check_name,
  (pg_get_functiondef(p.oid) not ilike '%delete from public.app_sessions%') as no_inline_delete,
  (pg_get_functiondef(p.oid) ilike '%for update%') as locks_user_row,
  case
    when p.prosecdef
     and pg_get_functiondef(p.oid) not ilike '%delete from public.app_sessions%'
     and pg_get_functiondef(p.oid) ilike '%for update%'
    then 'PASS'
    else 'FAIL'
  end as status
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname = 'app_login';

select
  'app.cleanup_expired_sessions(interval, integer)' as check_name,
  p.prosecdef as security_definer,
  (pg_get_functiondef(p.oid) ilike '%skip locked%') as uses_skip_locked,
  has_function_privilege('anon', 'app.cleanup_expired_sessions(interval, integer)', 'EXECUTE') as anon_exec,
  has_function_privilege('authenticated', 'app.cleanup_expired_sessions(interval, integer)', 'EXECUTE') as auth_exec,
  case
    when p.prosecdef
     and pg_get_functiondef(p.oid) ilike '%skip locked%'
     and not has_function_privilege('anon', 'app.cleanup_expired_sessions(interval, integer)', 'EXECUTE')
     and not has_function_privilege('authenticated', 'app.cleanup_expired_sessions(interval, integer)', 'EXECUTE')
    then 'PASS'
    else 'FAIL'
  end as status
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'app'
  and p.proname = 'cleanup_expired_sessions';

-- 6. Verify zero existing payment_allocations have cross-account leaseId or
--    mismatched payment->lease references.
select
  'payment_allocations->leases owner' as relation,
  count(*) as mismatched_rows,
  case when count(*) = 0 then 'PASS' else 'FAIL' end as status
from public.payment_allocations pa
join public.leases l on l.id = pa."leaseId"
where pa.user_id is distinct from l.user_id
union all
select
  'payment_allocations->payment lease consistency',
  count(*),
  case when count(*) = 0 then 'PASS' else 'FAIL' end
from public.payment_allocations pa
join public.rent_payments rp on rp.id = pa."paymentId"
where pa."leaseId" is distinct from rp."leaseId";
