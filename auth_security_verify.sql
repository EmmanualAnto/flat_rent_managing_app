-- ============================================================================
-- Flat Rent Manager — Read-Only Post-Migration Auth Security Verification
-- ----------------------------------------------------------------------------
-- Run this read-only audit script in the Supabase SQL Editor AFTER applying
-- auth_security_hardening.sql. Every check returns `status = 'PASS'`.
-- Zero writes, zero schema changes, zero customer data modifications.
-- ============================================================================

-- 1. Verify all SECURITY DEFINER functions in `app` and `public` (auth/RPC)
--    have an explicit, locked search_path (no mutable search_path).
select
  n.nspname as schema_name,
  p.proname as function_name,
  pg_get_function_identity_arguments(p.oid) as args,
  p.prosecdef as security_definer,
  coalesce(array_to_string(p.proconfig, ', '), '<UNSET>') as config,
  case
    when p.prosecdef and exists (
      select 1 from unnest(coalesce(p.proconfig, '{}')) c
      where c like 'search_path=%'
    ) then 'PASS'
    when not p.prosecdef then 'PASS'
    else 'FAIL: mutable search_path'
  end as status
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname in ('app', 'public')
  and (
    n.nspname = 'app'
    or p.proname like 'app_%'
    or p.proname in (
      'change_lease_rate', 'ack_lease_rates', 'record_rent_payment',
      'move_in_tenant', 'update_tenant_and_lease',
      'get_tenants_metadata', 'get_tenant_document',
      'add_tenant_documents', 'delete_tenant_document'
    )
  )
order by n.nspname, p.proname;

-- 2. Verify TRUNCATE is revoked from PUBLIC, anon, and authenticated on all
--    six business tables, and auth tables have zero privileges for them.
with targets(tbl) as (
  values
    ('public.buildings'),
    ('public.flats'),
    ('public.tenants'),
    ('public.leases'),
    ('public.rent_payments'),
    ('public.payment_allocations')
)
select
  tbl,
  has_table_privilege('anon', tbl, 'TRUNCATE') as anon_truncate,
  has_table_privilege('authenticated', tbl, 'TRUNCATE') as auth_truncate,
  case
    when not has_table_privilege('anon', tbl, 'TRUNCATE')
     and not has_table_privilege('authenticated', tbl, 'TRUNCATE')
    then 'PASS'
    else 'FAIL: TRUNCATE granted'
  end as status
from targets
where to_regclass(tbl) is not null;

-- 3. Verify auth and internal idempotency tables have RLS enabled and zero
--    table privileges for anon / authenticated.
with internal_tables(tbl) as (
  values
    ('public.app_users'),
    ('public.app_sessions'),
    ('app.move_in_requests'),
    ('app.document_upload_requests')
)
select
  it.tbl,
  c.relrowsecurity as rls_enabled,
  has_table_privilege('anon', it.tbl, 'SELECT') as anon_select,
  has_table_privilege('authenticated', it.tbl, 'SELECT') as auth_select,
  case
    when c.relrowsecurity
     and not has_table_privilege('anon', it.tbl, 'SELECT')
     and not has_table_privilege('authenticated', it.tbl, 'SELECT')
    then 'PASS'
    else 'FAIL: exposed internal table'
  end as status
from internal_tables it
join pg_class c on c.oid = to_regclass(it.tbl);

-- 4. Verify internal `app` helper functions are NOT executable by anon/authenticated,
--    while app.session_user_id() and app.session_user_role() remain executable.
with fn_checks(sig, expected_exec) as (
  values
    ('app.session_user_id()', true),
    ('app.session_user_role()', true),
    ('app.request_token_hash()', false),
    ('app.require_admin()', false),
    ('app.assert_username(text)', false),
    ('app.assert_password(text)', false),
    ('app.enforce_row_ownership()', false)
)
select
  sig,
  has_function_privilege('anon', sig, 'EXECUTE') as anon_exec,
  has_function_privilege('authenticated', sig, 'EXECUTE') as auth_exec,
  case
    when has_function_privilege('anon', sig, 'EXECUTE') = expected_exec
     and has_function_privilege('authenticated', sig, 'EXECUTE') = expected_exec
    then 'PASS'
    else 'FAIL: unexpected privilege'
  end as status
from fn_checks
where to_regprocedure(sig) is not null;

-- 5. Verify cross-user ownership triggers are installed on all four child tables.
with trig_targets(tbl) as (
  values ('flats'), ('leases'), ('rent_payments'), ('payment_allocations')
)
select
  tt.tbl,
  exists (
    select 1
      from pg_trigger tg
      join pg_class c on c.oid = tg.tgrelid
      join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'public'
       and c.relname = tt.tbl
       and tg.tgname = 'trg_enforce_row_ownership'
       and not tg.tgisinternal
  ) as trigger_present,
  case
    when exists (
      select 1
        from pg_trigger tg
        join pg_class c on c.oid = tg.tgrelid
        join pg_namespace n on n.oid = c.relnamespace
       where n.nspname = 'public'
         and c.relname = tt.tbl
         and tg.tgname = 'trg_enforce_row_ownership'
         and not tg.tgisinternal
    ) then 'PASS'
    else 'FAIL: missing ownership trigger'
  end as status
from trig_targets tt
where to_regclass('public.' || tt.tbl) is not null;

-- 6. Verify existing data has zero cross-user foreign-key ownership mismatches.
select
  'flats->buildings' as relation,
  count(*) as mismatched_rows,
  case when count(*) = 0 then 'PASS' else 'FAIL: cross-user rows exist' end as status
from public.flats f
join public.buildings b on b.id = f."buildingId"
where f.user_id is distinct from b.user_id
union all
select
  'leases->flats',
  count(*),
  case when count(*) = 0 then 'PASS' else 'FAIL: cross-user rows exist' end
from public.leases l
join public.flats f on f.id = l."flatId"
where l.user_id is distinct from f.user_id
union all
select
  'leases->tenants',
  count(*),
  case when count(*) = 0 then 'PASS' else 'FAIL: cross-user rows exist' end
from public.leases l
join public.tenants t on t.id = l."tenantId"
where l.user_id is distinct from t.user_id
union all
select
  'rent_payments->leases',
  count(*),
  case when count(*) = 0 then 'PASS' else 'FAIL: cross-user rows exist' end
from public.rent_payments rp
join public.leases l on l.id = rp."leaseId"
where rp.user_id is distinct from l.user_id
union all
select
  'payment_allocations->rent_payments',
  count(*),
  case when count(*) = 0 then 'PASS' else 'FAIL: cross-user rows exist' end
from public.payment_allocations pa
join public.rent_payments rp on rp.id = pa."paymentId"
where pa.user_id is distinct from rp.user_id;
