-- ============================================================================
-- Flat Rent Manager — Consolidated Authentication & Authorization Hardening
-- ----------------------------------------------------------------------------
-- Additive, idempotent, transaction-safe migration for manual execution in the
-- Supabase SQL Editor.
--
-- What this migration hardens:
--   1. NULL-safe current-password verification + row locking in
--      public.app_change_password() (rejects NULL/blank current passwords).
--   2. Row-level locking (FOR UPDATE) in public.app_login() so parallel failed
--      logins cannot lose updates or bypass the 5-attempt lockout.
--   3. Independent active-user verification in app.session_user_id() (joins
--      public.app_users and requires u.is_active IS TRUE alongside token hash,
--      expiry, and revocation checks).
--   4. Concurrency-safe session revocation and last-admin protection in
--      public.app_admin_update_user() and public.app_admin_delete_user().
--   5. Strengthened server-side password policy in app.assert_password()
--      (8+ chars, <=72 UTF-8 bytes for bcrypt safety, non-blank, letter+digit)
--      without invalidating existing users' passwords.
--   6. Accurate must_change_password lifecycle on admin user creation and
--      admin password resets for other accounts.
--   7. Tightened internal `app` schema & auth table privileges while preserving
--      the x-app-token custom authentication flow for anon/authenticated.
--   8. Cross-user foreign-key ownership triggers on flats, leases,
--      rent_payments, and payment_allocations.
--   9. Safe search_path ('') on all auth/security SECURITY DEFINER functions.
--  10. Synchronized TRUNCATE revocation from PUBLIC, anon, and authenticated
--      on the six business tables.
--
-- Does NOT touch customer data or migrate away from x-app-token custom auth.
-- ============================================================================

begin;

-- ----------------------------------------------------------------------------
-- 1. Hardened internal auth helpers (search_path = '')
-- ----------------------------------------------------------------------------

create or replace function app.request_token_hash()
returns text
language sql
stable
set search_path = ''
as $$
  select encode(
           extensions.digest(
             coalesce(
               nullif(current_setting('request.headers', true), '')::json ->> 'x-app-token',
               ''
             ),
             'sha256'
           ),
           'hex'
         );
$$;

-- Independently verifies session token hash, expiry, revocation AND that the
-- backing app_users row still exists and is active.
create or replace function app.session_user_id()
returns bigint
language sql
stable
security definer
set search_path = ''
as $$
  select s.user_id
    from public.app_sessions s
    join public.app_users u on u.id = s.user_id
   where s.revoked_at is null
     and s.expires_at > now()
     and u.is_active is true
     and s.token_hash = app.request_token_hash()
   limit 1;
$$;

create or replace function app.session_user_role()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select u.role
    from public.app_users u
   where u.id = app.session_user_id()
     and u.is_active is true;
$$;

create or replace function app.require_admin()
returns bigint
language plpgsql
stable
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
     and u.is_active is true;

  if v_role is distinct from 'admin' then
    raise exception 'Admin access required' using errcode = '42501';
  end if;

  return v_id;
end;
$$;

create or replace function app.assert_username(p_username text)
returns void
language plpgsql
immutable
set search_path = ''
as $$
begin
  if p_username is null or p_username !~ '^[A-Za-z0-9._-]{3,32}$' then
    raise exception 'Username must be 3-32 characters (letters, numbers, dot, dash or underscore)'
      using errcode = '22023';
  end if;
end;
$$;

-- Enforces minimum strength and bcrypt's 72-byte input limit for all new,
-- changed, and reset passwords. Never called by app_login(), so existing
-- user passwords are never invalidated automatically.
create or replace function app.assert_password(p_password text)
returns void
language plpgsql
immutable
set search_path = ''
as $$
begin
  if p_password is null or length(trim(p_password)) = 0 then
    raise exception 'Password is required' using errcode = '22023';
  end if;

  if char_length(p_password) < 8 then
    raise exception 'Password must be at least 8 characters' using errcode = '22023';
  end if;

  if octet_length(p_password) > 72 then
    raise exception 'Password must be 72 bytes or fewer' using errcode = '22023';
  end if;

  if p_password !~ '[A-Za-z]' or p_password !~ '[0-9]' then
    raise exception 'Password must include at least one letter and one number'
      using errcode = '22023';
  end if;
end;
$$;

-- ----------------------------------------------------------------------------
-- 2. Hardened Auth RPCs (concurrency-safe & NULL-safe)
-- ----------------------------------------------------------------------------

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

  -- Opportunistic cleanup so the session table does not grow forever.
  delete from public.app_sessions where expires_at < now() - interval '30 days';

  -- Lock the user row FOR UPDATE so parallel login attempts serialize cleanly
  -- and cannot lose failed_attempts increments or bypass the 5-attempt lockout.
  select * into v_user
    from public.app_users
   where lower(username) = lower(trim(p_username))
   for update;

  if not found then
    -- Spend roughly the same time as a real bcrypt check so an attacker cannot
    -- distinguish unknown usernames from wrong passwords by response timing.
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

  -- NULL-safe hash comparison; failures return instead of raising so the
  -- failed_attempts / locked_until update commits atomically.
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

create or replace function public.app_logout()
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.app_sessions
     set revoked_at = now()
   where token_hash = app.request_token_hash()
     and revoked_at is null;
end;
$$;

create or replace function public.app_me()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id   bigint := app.session_user_id();
  v_user public.app_users;
begin
  if v_id is null then
    raise exception 'Not authenticated' using errcode = '28000';
  end if;

  select * into v_user
    from public.app_users
   where id = v_id
     and is_active is true;

  if not found then
    raise exception 'Not authenticated' using errcode = '28000';
  end if;

  -- Sliding expiry: an active session stays valid for 7 days after last use.
  update public.app_sessions
     set last_seen_at = now(),
         expires_at = now() + interval '7 days'
   where token_hash = app.request_token_hash()
     and revoked_at is null
     and expires_at > now();

  return jsonb_build_object(
    'id', v_user.id,
    'username', v_user.username,
    'name', v_user.name,
    'role', v_user.role,
    'mustChangePassword', v_user.must_change_password
  );
end;
$$;

-- NULL-safe current password verification + FOR UPDATE serialization.
create or replace function public.app_change_password(p_current text, p_new text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id   bigint := app.session_user_id();
  v_user public.app_users;
begin
  if v_id is null then
    raise exception 'Not authenticated' using errcode = '28000';
  end if;

  if p_current is null or length(p_current) = 0 then
    raise exception 'Current password is required' using errcode = '22023';
  end if;

  perform app.assert_password(p_new);

  select * into v_user
    from public.app_users
   where id = v_id
     and is_active is true
   for update;

  if not found then
    raise exception 'Not authenticated' using errcode = '28000';
  end if;

  if v_user.password_hash is distinct from extensions.crypt(p_current, v_user.password_hash) then
    raise exception 'Current password is incorrect' using errcode = '28000';
  end if;

  update public.app_users
     set password_hash = extensions.crypt(p_new, extensions.gen_salt('bf', 12)),
         password_changed_at = now(),
         must_change_password = false,
         failed_attempts = 0,
         locked_until = null,
         updated_at = now()
   where id = v_id;

  -- Changing the password signs every other device out.
  update public.app_sessions
     set revoked_at = now()
   where user_id = v_id
     and revoked_at is null
     and token_hash <> app.request_token_hash();
end;
$$;

-- ----------------------------------------------------------------------------
-- 3. Hardened Admin RPCs (concurrency-safe, temp-password lifecycle)
-- ----------------------------------------------------------------------------

create or replace function public.app_admin_list_users()
returns table (
  id                   bigint,
  username             text,
  name                 text,
  role                 text,
  is_active            boolean,
  must_change_password boolean,
  last_login_at        timestamptz,
  created_at           timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform app.require_admin();

  return query
    select u.id, u.username, u.name, u.role, u.is_active,
           u.must_change_password, u.last_login_at, u.created_at
      from public.app_users u
     order by u.id;
end;
$$;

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
  v_admin bigint := app.require_admin();
  v_role  text   := coalesce(nullif(trim(p_role), ''), 'user');
  v_id    bigint;
begin
  if p_username is null then
    raise exception 'Username is required' using errcode = '22023';
  end if;

  perform app.assert_username(trim(p_username));
  perform app.assert_password(p_password);

  if v_role not in ('admin', 'user') then
    raise exception 'Invalid role' using errcode = '22023';
  end if;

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
    raise exception 'Username "%" is already taken', trim(p_username) using errcode = '23505';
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
  v_admin        bigint := app.require_admin();
  v_user         public.app_users;
  v_active_admin integer;
  v_role_changed boolean;
begin
  if p_id is null then
    raise exception 'User not found' using errcode = 'P0002';
  end if;

  if p_role is not null and p_role not in ('admin', 'user') then
    raise exception 'Invalid role' using errcode = '22023';
  end if;

  if p_id = v_admin and p_role is not null and p_role <> 'admin' then
    raise exception 'You cannot remove your own admin role' using errcode = '22023';
  end if;

  if p_id = v_admin and p_is_active is false then
    raise exception 'You cannot disable your own account' using errcode = '22023';
  end if;

  if p_password is not null then
    perform app.assert_password(p_password);
  end if;

  -- Lock target user row FOR UPDATE to serialize concurrent updates/logins.
  select * into v_user
    from public.app_users
   where id = p_id
   for update;

  if not found then
    raise exception 'User not found' using errcode = 'P0002';
  end if;

  -- Prevent concurrent demotion or disabling of the last active admin.
  if v_user.role = 'admin'
     and v_user.is_active is true
     and ((p_role is not null and p_role <> 'admin') or p_is_active is false) then
    select count(*) into v_active_admin
      from (
        select 1
          from public.app_users
         where role = 'admin'
           and is_active is true
         for update
      ) locked_admins;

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

  -- Password reset, account disable, or role change revokes all open sessions.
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
  v_admin        bigint := app.require_admin();
  v_user         public.app_users;
  v_active_admin integer;
begin
  if p_id is null then
    raise exception 'User not found' using errcode = 'P0002';
  end if;

  if p_id = v_admin then
    raise exception 'You cannot delete your own account' using errcode = '22023';
  end if;

  select * into v_user
    from public.app_users
   where id = p_id
   for update;

  if not found then
    raise exception 'User not found' using errcode = 'P0002';
  end if;

  if v_user.role = 'admin' and v_user.is_active is true then
    select count(*) into v_active_admin
      from (
        select 1
          from public.app_users
         where role = 'admin'
           and is_active is true
         for update
      ) locked_admins;

    if v_active_admin <= 1 then
      raise exception 'Cannot delete the last admin' using errcode = '22023';
    end if;
  end if;

  delete from public.app_users where id = p_id;
end;
$$;

-- ----------------------------------------------------------------------------
-- 4. Cross-User Foreign-Key Ownership Integrity Triggers
-- ----------------------------------------------------------------------------
-- RLS policies verify `user_id = app.session_user_id()` on each row, but
-- standard foreign keys alone do not prevent a user from inserting a row with
-- their own user_id pointing at another user's buildingId, flatId, tenantId,
-- leaseId, or paymentId. This trigger enforces matching parent user_id across
-- all business tables.

create or replace function app.enforce_row_ownership()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_owner bigint;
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
    select rp.user_id into v_owner
      from public.rent_payments rp
     where rp.id = new."paymentId";
    if v_owner is distinct from new.user_id then
      raise exception 'Cross-account payment reference is not allowed'
        using errcode = '42501';
    end if;
  end if;

  return new;
end;
$$;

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
-- 5. Privilege Hardening (app schema, auth tables, TRUNCATE revocation)
-- ----------------------------------------------------------------------------

-- Ensure auth tables are completely inaccessible to PUBLIC, anon, authenticated.
revoke all on table public.app_users from public, anon, authenticated;
revoke all on table public.app_sessions from public, anon, authenticated;

-- Synchronize TRUNCATE revocation on the six business tables.
do $$
declare
  t text;
begin
  foreach t in array array[
    'buildings', 'flats', 'tenants', 'leases',
    'rent_payments', 'payment_allocations'
  ]
  loop
    if to_regclass(format('public.%I', t)) is not null then
      execute format('revoke truncate on table public.%I from public, anon, authenticated', t);
    end if;
  end loop;
end $$;

-- Lock down internal app schema tables (if installed).
do $$
declare
  t text;
begin
  foreach t in array array['move_in_requests', 'document_upload_requests']
  loop
    if to_regclass(format('app.%I', t)) is not null then
      execute format('alter table app.%I enable row level security', t);
      execute format('revoke all on table app.%I from public, anon, authenticated', t);
    end if;
  end loop;
end $$;

-- Keep schema usage for anon/authenticated (needed by RLS calling app.session_user_id),
-- but revoke PUBLIC schema access and revoke direct execution of internal helpers.
revoke all on schema app from public;
grant usage on schema app to anon, authenticated;

revoke all on function app.request_token_hash() from public, anon, authenticated;
revoke all on function app.require_admin() from public, anon, authenticated;
revoke all on function app.assert_username(text) from public, anon, authenticated;
revoke all on function app.assert_password(text) from public, anon, authenticated;
revoke all on function app.enforce_row_ownership() from public, anon, authenticated;

-- Optional internal trigger helpers from prior migrations, if present.
do $$
declare
  fn text;
begin
  foreach fn in array array[
    'app.protect_agreement()',
    'app.lease_occupancy()',
    'app.protect_tenant_documents()'
  ]
  loop
    if to_regprocedure(fn) is not null then
      execute format('revoke all on function %s from public, anon, authenticated', fn);
    end if;
  end loop;
end $$;

-- Session helpers used inside RLS policies: revoke PUBLIC, grant anon/authenticated.
revoke all on function app.session_user_id() from public;
revoke all on function app.session_user_role() from public;
grant execute on function app.session_user_id() to anon, authenticated;
grant execute on function app.session_user_role() to anon, authenticated;

-- Auth RPCs: revoke PUBLIC, grant anon/authenticated for x-app-token auth.
revoke all on function public.app_login(text, text) from public;
revoke all on function public.app_logout() from public;
revoke all on function public.app_me() from public;
revoke all on function public.app_change_password(text, text) from public;
revoke all on function public.app_admin_list_users() from public;
revoke all on function public.app_admin_create_user(text, text, text, text) from public;
revoke all on function public.app_admin_update_user(bigint, text, text, text, boolean) from public;
revoke all on function public.app_admin_delete_user(bigint) from public;

grant execute on function public.app_login(text, text) to anon, authenticated;
grant execute on function public.app_logout() to anon, authenticated;
grant execute on function public.app_me() to anon, authenticated;
grant execute on function public.app_change_password(text, text) to anon, authenticated;
grant execute on function public.app_admin_list_users() to anon, authenticated;
grant execute on function public.app_admin_create_user(text, text, text, text) to anon, authenticated;
grant execute on function public.app_admin_update_user(bigint, text, text, text, boolean) to anon, authenticated;
grant execute on function public.app_admin_delete_user(bigint) to anon, authenticated;

commit;

notify pgrst, 'reload schema';
