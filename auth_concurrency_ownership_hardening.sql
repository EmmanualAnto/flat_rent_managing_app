-- ============================================================================
-- Flat Rent Manager — Incremental Auth Concurrency & Ownership Hardening
-- ----------------------------------------------------------------------------
-- Run this additive, idempotent, transaction-safe migration AFTER
-- auth_security_hardening.sql in the Supabase SQL Editor.
--
-- Resolves two independent review findings:
--   1. Administrator concurrency & stale-authorization hardening:
--      - Serializes admin user-management RPCs via a transaction-scoped
--        advisory lock (pg_advisory_xact_lock) after a fast pre-check so
--        unauthenticated/non-admin callers cannot contend on the lock.
--      - Acquires all public.app_users row locks strictly in ascending id
--        order (ORDER BY id ASC FOR UPDATE) to prevent lock-order deadlocks.
--      - Revalidates the calling administrator's live session, active status,
--        and admin role AFTER acquiring locks (app.require_admin_locked()),
--        preventing stale authorization if privileges/sessions were revoked
--        while waiting.
--      - Prevents concurrent demotion, disabling, or deletion of the last
--        active administrator while remaining deadlock-free with concurrent
--        app_login() and app_change_password() calls.
--   2. Payment allocation ownership & payment-to-lease consistency:
--      - Updates app.enforce_row_ownership() on public.payment_allocations to
--        independently validate BOTH paymentId ownership AND leaseId ownership
--        on INSERT and UPDATE, and verify that the referenced payment belongs
--        to the same leaseId (preserving single-lease advance-credit rules).
--
--   3. Consistent lock ordering between app_login() and admin/auth RPCs:
--      - Removes global expired-session DELETE from public.app_login() so
--        login acquires its public.app_users lock before touching
--        public.app_sessions (matching app_change_password and admin RPCs).
--      - Adds a dedicated, non-blocking batch maintenance function
--        app.cleanup_expired_sessions(interval, integer) using
--        FOR UPDATE SKIP LOCKED (revoked from PUBLIC/anon/authenticated) and
--        an expires_at index for scheduled maintenance (e.g. pg_cron).
--
-- Does NOT modify existing customer records, RLS policies, or x-app-token auth.
-- ============================================================================

begin;

-- ----------------------------------------------------------------------------
-- 1. Post-lock administrator authorization helper
-- ----------------------------------------------------------------------------

-- Acquires a lock on the caller's app_users row (when not already held) and
-- revalidates live session token, active status, and admin role AFTER the
-- transaction-scoped admin advisory lock is held.
create or replace function app.require_admin_locked()
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id   bigint := app.session_user_id();
  v_role text;
begin
  if v_id is null then
    raise exception 'Not authenticated' using errcode = '28000';
  end if;

  select u.role into v_role
    from public.app_users u
   where u.id = v_id
     and u.is_active is true
   for update;

  if not found then
    raise exception 'Not authenticated' using errcode = '28000';
  end if;

  -- Re-check session validity after acquiring the row lock in case the session
  -- was revoked concurrently just before the lock was granted.
  if app.session_user_id() is distinct from v_id then
    raise exception 'Not authenticated' using errcode = '28000';
  end if;

  if v_role is distinct from 'admin' then
    raise exception 'Admin access required' using errcode = '42501';
  end if;

  return v_id;
end;
$$;

-- ----------------------------------------------------------------------------
-- 1b. Hardened app_login() without global app_sessions cleanup & dedicated
--     non-blocking session cleanup maintenance helper
-- ----------------------------------------------------------------------------

create index if not exists idx_app_sessions_expires_at
  on public.app_sessions(expires_at);

create or replace function public.app_login(p_username text, p_password text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user     public.app_users;
  v_token    text;
  v_attempts integer;
begin
  if p_username is null
     or p_password is null
     or length(trim(p_username)) = 0
     or length(p_password) = 0 then
    return jsonb_build_object(
      'ok', false, 'code', 'invalid_request',
      'error', 'Username and password are required');
  end if;

  -- Lock the user row FOR UPDATE first (no pre-lock global app_sessions DELETE)
  -- so app_login() follows the same app_users -> app_sessions lock direction
  -- as app_change_password() and administrator user-management RPCs.
  select * into v_user
    from public.app_users
   where lower(username) = lower(trim(p_username))
   for update;

  if not found then
    perform extensions.crypt(p_password, extensions.gen_salt('bf', 12));
    return jsonb_build_object(
      'ok', false, 'code', 'invalid_credentials',
      'error', 'Invalid username or password');
  end if;

  if v_user.locked_until is not null and v_user.locked_until > now() then
    return jsonb_build_object(
      'ok', false, 'code', 'locked',
      'error', 'Too many failed attempts. Try again in '
               || ceil(extract(epoch from (v_user.locked_until - now())) / 60)::int
               || ' minute(s).',
      'lockedUntil', v_user.locked_until);
  end if;

  if not v_user.is_active then
    return jsonb_build_object(
      'ok', false, 'code', 'disabled',
      'error', 'This account has been disabled');
  end if;

  if v_user.password_hash is distinct from extensions.crypt(p_password, v_user.password_hash) then
    v_attempts := case
                    when v_user.locked_until is not null and v_user.locked_until <= now()
                    then 1
                    else v_user.failed_attempts + 1
                  end;

    update public.app_users
       set failed_attempts = v_attempts,
           locked_until = case when v_attempts >= 5
                               then now() + interval '5 minutes'
                               else null
                          end,
           updated_at = now()
     where id = v_user.id;

    if v_attempts >= 5 then
      return jsonb_build_object(
        'ok', false, 'code', 'locked',
        'error', 'Too many failed attempts. This account is locked for 5 minutes.');
    end if;

    return jsonb_build_object(
      'ok', false, 'code', 'invalid_credentials',
      'error', 'Invalid username or password');
  end if;

  update public.app_users
     set failed_attempts = 0,
         locked_until = null,
         last_login_at = now(),
         updated_at = now()
   where id = v_user.id;

  v_token := encode(extensions.gen_random_bytes(32), 'hex');

  insert into public.app_sessions (user_id, token_hash, expires_at, user_agent)
  values (
    v_user.id,
    encode(extensions.digest(v_token, 'sha256'), 'hex'),
    now() + interval '7 days',
    nullif(current_setting('request.headers', true), '')::json ->> 'user-agent'
  );

  return jsonb_build_object(
    'ok', true,
    'token', v_token,
    'user', jsonb_build_object(
      'id', v_user.id,
      'username', v_user.username,
      'name', v_user.name,
      'role', v_user.role,
      'mustChangePassword', v_user.must_change_password
    )
  );
end;
$$;

-- Dedicated out-of-band maintenance function for pruning old expired sessions.
-- Uses FOR UPDATE SKIP LOCKED in bounded batches so cleanup never contends with
-- concurrent logins, password changes, or admin revocations.
-- Optional pg_cron schedule (run manually if pg_cron is enabled):
--   select cron.schedule(
--     'frm-cleanup-expired-sessions',
--     '15 3 * * *',
--     $$select app.cleanup_expired_sessions(interval '30 days', 1000);$$
--   );
create or replace function app.cleanup_expired_sessions(
  p_retention   interval default interval '30 days',
  p_batch_limit integer  default 1000
)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_deleted bigint := 0;
  v_limit   integer := greatest(1, least(coalesce(p_batch_limit, 1000), 10000));
begin
  if p_retention is null or p_retention < interval '1 day' then
    raise exception 'Retention interval must be at least 1 day' using errcode = '22023';
  end if;

  with expired_batch as (
    select id
      from public.app_sessions
     where expires_at < now() - p_retention
     order by expires_at asc
     limit v_limit
     for update skip locked
  )
  delete from public.app_sessions s
   using expired_batch b
   where s.id = b.id;

  get diagnostics v_deleted = row_count;
  return v_deleted;
end;
$$;

-- ----------------------------------------------------------------------------
-- 2. Deadlock-free, serialized Administrator RPCs
-- ----------------------------------------------------------------------------

create or replace function public.app_admin_create_user(
  p_username text,
  p_password text,
  p_name     text default '',
  p_role     text default 'user'
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin bigint;
  v_role  text := coalesce(nullif(trim(p_role), ''), 'user');
  v_id    bigint;
begin
  -- Fast pre-check so non-admins cannot contend on the admin advisory lock.
  perform app.require_admin();

  if p_username is null then
    raise exception 'Username is required' using errcode = '22023';
  end if;

  perform app.assert_username(trim(p_username));
  perform app.assert_password(p_password);

  if v_role not in ('admin', 'user') then
    raise exception 'Invalid role' using errcode = '22023';
  end if;

  -- Serialize admin user-management mutations and revalidate live admin auth.
  perform pg_advisory_xact_lock(
    hashtextextended('flat_rent_manager:admin_user_mgmt', 0)
  );
  v_admin := app.require_admin_locked();

  begin
    insert into public.app_users (
      username, password_hash, name, role, must_change_password
    )
    values (
      trim(p_username),
      extensions.crypt(p_password, extensions.gen_salt('bf', 12)),
      coalesce(p_name, ''),
      v_role,
      true
    )
    returning id into v_id;
  exception when unique_violation then
    raise exception 'Username "%" is already taken', trim(p_username)
      using errcode = '23505';
  end;

  return jsonb_build_object(
    'id', v_id,
    'username', trim(p_username),
    'name', coalesce(p_name, ''),
    'role', v_role,
    'must_change_password', true
  );
end;
$$;

create or replace function public.app_admin_update_user(
  p_id        bigint,
  p_name      text    default null,
  p_role      text    default null,
  p_password  text    default null,
  p_is_active boolean default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin        bigint;
  v_user         public.app_users;
  v_active_admin integer;
  v_role_changed boolean;
begin
  -- Fast pre-check so non-admins cannot contend on the admin advisory lock.
  perform app.require_admin();

  if p_id is null then
    raise exception 'User not found' using errcode = 'P0002';
  end if;

  if p_role is not null and p_role not in ('admin', 'user') then
    raise exception 'Invalid role' using errcode = '22023';
  end if;

  if p_password is not null then
    perform app.assert_password(p_password);
  end if;

  -- Serialize all admin user-management mutations globally before row locking.
  perform pg_advisory_xact_lock(
    hashtextextended('flat_rent_manager:admin_user_mgmt', 0)
  );

  -- Lock caller, target, and active admins in deterministic ascending id order
  -- so concurrent admin mutations and single-row logins/password changes can
  -- never form a lock-order deadlock.
  perform 1
    from public.app_users u
   where u.id = p_id
      or u.id = app.session_user_id()
      or (u.role = 'admin' and u.is_active is true)
   order by u.id asc
   for update;

  -- Revalidate caller's live session, active status, and admin role AFTER locks.
  v_admin := app.require_admin_locked();

  if p_id = v_admin and p_role is not null and p_role <> 'admin' then
    raise exception 'You cannot remove your own admin role' using errcode = '22023';
  end if;

  if p_id = v_admin and p_is_active is false then
    raise exception 'You cannot disable your own account' using errcode = '22023';
  end if;

  select * into v_user
    from public.app_users
   where id = p_id;

  if not found then
    raise exception 'User not found' using errcode = 'P0002';
  end if;

  if v_user.role = 'admin'
     and v_user.is_active is true
     and ((p_role is not null and p_role <> 'admin') or p_is_active is false) then
    select count(*) into v_active_admin
      from public.app_users
     where role = 'admin'
       and is_active is true;

    if v_active_admin <= 1 then
      raise exception 'Cannot demote or disable the last active admin'
        using errcode = '22023';
    end if;
  end if;

  v_role_changed := p_role is not null and p_role is distinct from v_user.role;

  update public.app_users
     set name                 = coalesce(p_name, name),
         role                 = coalesce(p_role, role),
         is_active            = coalesce(p_is_active, is_active),
         password_hash        = case when p_password is null then password_hash
                                     else extensions.crypt(p_password, extensions.gen_salt('bf', 12)) end,
         password_changed_at  = case when p_password is null then password_changed_at else now() end,
         must_change_password = case when p_password is null then must_change_password
                                     else (p_id <> v_admin) end,
         failed_attempts      = case when p_password is null then failed_attempts else 0 end,
         locked_until         = case when p_password is null then locked_until else null end,
         updated_at           = now()
   where id = p_id;

  if p_password is not null or p_is_active is false or v_role_changed then
    update public.app_sessions
       set revoked_at = now()
     where user_id = p_id
       and revoked_at is null;
  end if;

  select * into v_user from public.app_users where id = p_id;

  return jsonb_build_object(
    'id', v_user.id,
    'username', v_user.username,
    'name', v_user.name,
    'role', v_user.role,
    'is_active', v_user.is_active,
    'must_change_password', v_user.must_change_password
  );
end;
$$;

create or replace function public.app_admin_delete_user(p_id bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin        bigint;
  v_user         public.app_users;
  v_active_admin integer;
begin
  -- Fast pre-check so non-admins cannot contend on the admin advisory lock.
  perform app.require_admin();

  if p_id is null then
    raise exception 'User not found' using errcode = 'P0002';
  end if;

  -- Serialize all admin user-management mutations globally before row locking.
  perform pg_advisory_xact_lock(
    hashtextextended('flat_rent_manager:admin_user_mgmt', 0)
  );

  -- Lock caller, target, and active admins strictly in ascending id order.
  perform 1
    from public.app_users u
   where u.id = p_id
      or u.id = app.session_user_id()
      or (u.role = 'admin' and u.is_active is true)
   order by u.id asc
   for update;

  -- Revalidate caller's live session, active status, and admin role AFTER locks.
  v_admin := app.require_admin_locked();

  if p_id = v_admin then
    raise exception 'You cannot delete your own account' using errcode = '22023';
  end if;

  select * into v_user
    from public.app_users
   where id = p_id;

  if not found then
    raise exception 'User not found' using errcode = 'P0002';
  end if;

  if v_user.role = 'admin' and v_user.is_active is true then
    select count(*) into v_active_admin
      from public.app_users
     where role = 'admin'
       and is_active is true;

    if v_active_admin <= 1 then
      raise exception 'Cannot delete the last admin' using errcode = '22023';
    end if;
  end if;

  delete from public.app_users where id = p_id;
end;
$$;

-- ----------------------------------------------------------------------------
-- 3. Enhanced Cross-User & Payment-to-Lease Ownership Trigger
-- ----------------------------------------------------------------------------

create or replace function app.enforce_row_ownership()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_owner         bigint;
  v_payment_owner bigint;
  v_payment_lease bigint;
  v_lease_owner   bigint;
begin
  if tg_table_name = 'flats' then
    select b.user_id into v_owner
      from public.buildings b
     where b.id = new."buildingId";
    if v_owner is distinct from new.user_id then
      raise exception 'Cross-account building reference is not allowed'
        using errcode = '42501';
    end if;

  elsif tg_table_name = 'leases' then
    select f.user_id into v_owner
      from public.flats f
     where f.id = new."flatId";
    if v_owner is distinct from new.user_id then
      raise exception 'Cross-account flat reference is not allowed'
        using errcode = '42501';
    end if;

    select t.user_id into v_owner
      from public.tenants t
     where t.id = new."tenantId";
    if v_owner is distinct from new.user_id then
      raise exception 'Cross-account tenant reference is not allowed'
        using errcode = '42501';
    end if;

  elsif tg_table_name = 'rent_payments' then
    select l.user_id into v_owner
      from public.leases l
     where l.id = new."leaseId";
    if v_owner is distinct from new.user_id then
      raise exception 'Cross-account lease reference is not allowed'
        using errcode = '42501';
    end if;

  elsif tg_table_name = 'payment_allocations' then
    -- 1. Verify referenced payment exists and belongs to the same owner.
    select rp.user_id, rp."leaseId"
      into v_payment_owner, v_payment_lease
      from public.rent_payments rp
     where rp.id = new."paymentId";

    if v_payment_owner is null or v_payment_owner is distinct from new.user_id then
      raise exception 'Cross-account payment reference is not allowed'
        using errcode = '42501';
    end if;

    -- 2. Independently verify referenced lease exists and belongs to the same owner.
    select l.user_id into v_lease_owner
      from public.leases l
     where l.id = new."leaseId";

    if v_lease_owner is null or v_lease_owner is distinct from new.user_id then
      raise exception 'Cross-account lease reference is not allowed'
        using errcode = '42501';
    end if;

    -- 3. Enforce payment-to-lease consistency (advance credits and settlements
    --    apply strictly within the same lease agreement).
    if v_payment_lease is distinct from new."leaseId" then
      raise exception 'Payment allocation lease must match the referenced payment lease'
        using errcode = '23514';
    end if;
  end if;

  return new;
end;
$$;

-- Re-assert trigger presence on all four child tables (INSERT and UPDATE).
do $$
declare
  t text;
begin
  foreach t in array array['flats', 'leases', 'rent_payments', 'payment_allocations']
  loop
    if to_regclass(format('public.%I', t)) is not null then
      execute format('drop trigger if exists trg_enforce_row_ownership on public.%I', t);
      execute format(
        'create trigger trg_enforce_row_ownership
           before insert or update on public.%I
           for each row execute function app.enforce_row_ownership()',
        t
      );
    end if;
  end loop;
end $$;

-- ----------------------------------------------------------------------------
-- 4. Lock down new internal helper & preserve existing RPC grants
-- ----------------------------------------------------------------------------

revoke all on function app.require_admin_locked() from public, anon, authenticated;
revoke all on function app.cleanup_expired_sessions(interval, integer) from public, anon, authenticated;
revoke all on function app.enforce_row_ownership() from public, anon, authenticated;

revoke all on function public.app_login(text, text) from public;
revoke all on function public.app_admin_create_user(text, text, text, text) from public;
revoke all on function public.app_admin_update_user(bigint, text, text, text, boolean) from public;
revoke all on function public.app_admin_delete_user(bigint) from public;

grant execute on function public.app_login(text, text) to anon, authenticated;
grant execute on function public.app_admin_create_user(text, text, text, text) to anon, authenticated;
grant execute on function public.app_admin_update_user(bigint, text, text, text, boolean) to anon, authenticated;
grant execute on function public.app_admin_delete_user(bigint) to anon, authenticated;

commit;

notify pgrst, 'reload schema';
