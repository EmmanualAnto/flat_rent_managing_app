-- ============================================================================
-- Flat Rent Manager — Reset Dummy Operational Test Data
-- ----------------------------------------------------------------------------
-- Run ONCE as database owner in the Supabase SQL Editor BEFORE:
--   1. reset_test_data.sql        (this file)
--   2. lease_rates_preflight.sql
--   3. lease_rates.sql
--   4. payment_settlement.sql
--
-- WARNING: Permanently deletes ALL operational rows (buildings, flats,
-- tenants including inline base64 documents/amenities, leases, lease_rates
-- if present, rent_payments, and payment_allocations).
--
-- PRESERVED: public.app_users, public.app_sessions, all auth/admin RPCs,
-- triggers, RLS policies, grants, indexes, and table definitions.
--
-- Compatible with both legacy/production schemas (supabase_schema.legacy.sql +
-- supabase_2_migrate.sql) and fresh-install schemas (supabase_fresh_install.sql),
-- both before and after lease_rates.sql. Uses explicit dependency-ordered
-- DELETEs inside a single transaction (no DROP, no TRUNCATE CASCADE).
-- ============================================================================

begin;

-- 1. Delete operational records in strict child-to-parent FK dependency order.
delete from public.payment_allocations;
delete from public.rent_payments;

-- public.lease_rates only exists if lease_rates.sql was applied previously
-- and references public.leases(id) ON DELETE RESTRICT.
do $$
begin
  if to_regclass('public.lease_rates') is not null then
    execute 'delete from public.lease_rates';
  end if;
end $$;

delete from public.leases;
delete from public.tenants;
delete from public.flats;
delete from public.buildings;

-- 2. Reset operational ID sequences (never touching public.app_users).
do $$
declare
  tbl text;
  seq text;
begin
  foreach tbl in array array[
    'public.payment_allocations',
    'public.rent_payments',
    'public.lease_rates',
    'public.leases',
    'public.tenants',
    'public.flats',
    'public.buildings'
  ]
  loop
    if to_regclass(tbl) is not null then
      seq := pg_get_serial_sequence(tbl, 'id');
      if seq is not null then
        perform setval(seq, 1, false);
      end if;
    end if;
  end loop;
end $$;

commit;

-- ============================================================================
-- 3. Verification queries (read-only)
-- ============================================================================

-- Confirm all operational tables are empty.
select 'buildings'           as table_name, count(*)::bigint as row_count from public.buildings
union all
select 'flats',                             count(*)::bigint from public.flats
union all
select 'tenants',                           count(*)::bigint from public.tenants
union all
select 'leases',                            count(*)::bigint from public.leases
union all
select 'rent_payments',                     count(*)::bigint from public.rent_payments
union all
select 'payment_allocations',               count(*)::bigint from public.payment_allocations;

-- Confirm user accounts remain intact (must be > 0).
select 'app_users' as table_name, count(*)::bigint as row_count from public.app_users;
