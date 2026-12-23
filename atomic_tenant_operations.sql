-- Additive migration: atomic tenant move-in and combined tenant/lease update RPCs.
-- Apply once AFTER supabase_schema.sql (or supabase_fresh_install.sql),
-- lease_rates.sql, and payment_settlement.sql.
-- Does not modify existing financial RPCs or previous migration files.

begin;

-- Ensure legacy rows with nullable "updatedAt" have a valid concurrency token
-- without altering any existing non-null timestamps.
update public.tenants
   set "updatedAt" = coalesce("createdAt", now())
 where "updatedAt" is null;

update public.leases
   set "updatedAt" = coalesce("createdAt", now())
 where "updatedAt" is null
   and "moveOutDate" is null;

-- Persistent idempotency ledger for move-in requests (private app schema).
-- Uses ON DELETE SET NULL so deleting a tenant or lease never erases the
-- completed request record (replaying an old key will never recreate deleted rows).
create table if not exists app.move_in_requests (
  user_id            bigint      not null references public.app_users(id) on delete cascade,
  request_key        text        not null check (request_key ~ '^[a-zA-Z0-9_-]{16,100}$'),
  payload_hash       text        not null,
  original_tenant_id bigint      not null,
  original_lease_id  bigint      not null,
  tenant_id          bigint      references public.tenants(id) on delete set null,
  lease_id           bigint      references public.leases(id) on delete set null,
  created_at         timestamptz not null default now(),
  primary key (user_id, request_key)
);

revoke all on table app.move_in_requests from public, anon, authenticated;

-- Exception-safe ISO date validator (YYYY-MM-DD, years 1900..9999, valid calendar day).
create or replace function app.is_valid_iso_date(v text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select case
    when v is null then false
    when v ~ '^(19[0-9]{2}|[2-9][0-9]{3})-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$' then
      case
        when substring(v, 6, 2) in ('01','03','05','07','08','10','12') then true
        when substring(v, 6, 2) in ('04','06','09','11') and substring(v, 9, 2) <= '30' then true
        when substring(v, 6, 2) = '02' and substring(v, 9, 2) <= (
          case when (substring(v, 1, 4)::int % 4 = 0
                and (substring(v, 1, 4)::int % 100 <> 0 or substring(v, 1, 4)::int % 400 = 0))
               then '29' else '28' end
        ) then true
        else false
      end
    else false
  end;
$$;

-- Atomic Move In: validates ownership, locks the flat, checks persistent
-- idempotency, creates tenant + lease, and updates flat occupancy in one
-- transaction.
create or replace function public.move_in_tenant(
  p_request_key text,
  p_tenant      jsonb,
  p_lease       jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid            bigint := app.session_user_id();
  v_flat_id      bigint;
  v_flat         public.flats;
  v_tenant       public.tenants;
  v_lease        public.leases;
  v_existing     app.move_in_requests;
  v_name         text;
  v_phone        text;
  v_phone2       text;
  v_kseb         text;
  v_address      text;
  v_id_proof     text;
  v_documents    jsonb;
  v_amenities    jsonb;
  v_lease_start  text;
  v_lease_end    text;
  v_rent         numeric;
  v_advance_raw  numeric;
  v_advance      integer;
  v_deposit      numeric;
  v_canonical    jsonb;
  v_payload_hash text;
  v_rates        jsonb;
begin
  if uid is null then
    raise exception 'Not authenticated' using errcode = '28000';
  end if;

  if p_request_key is null or p_request_key !~ '^[a-zA-Z0-9_-]{16,100}$' then
    raise exception 'Invalid move-in request key' using errcode = '22023';
  end if;

  if p_tenant is null or jsonb_typeof(p_tenant) <> 'object'
     or p_lease is null or jsonb_typeof(p_lease) <> 'object' then
    raise exception 'Invalid move-in payload' using errcode = '22023';
  end if;

  -- Extract & validate tenant fields.
  v_name      := trim(coalesce(p_tenant ->> 'name', ''));
  v_phone     := trim(coalesce(p_tenant ->> 'phone', ''));
  v_phone2    := trim(coalesce(p_tenant ->> 'phone2', ''));
  v_kseb      := trim(coalesce(p_tenant ->> 'ksebNo', ''));
  v_address   := trim(coalesce(p_tenant ->> 'address', ''));
  v_id_proof  := trim(coalesce(p_tenant ->> 'idProof', ''));
  v_documents := coalesce(p_tenant -> 'documents', '[]'::jsonb);
  v_amenities := coalesce(p_tenant -> 'amenities', '[]'::jsonb);

  if length(v_name) = 0 then
    raise exception 'Tenant name is required' using errcode = '22023';
  end if;
  if length(v_phone) = 0 then
    raise exception 'Tenant phone is required' using errcode = '22023';
  end if;
  if jsonb_typeof(v_documents) <> 'array' or jsonb_typeof(v_amenities) <> 'array' then
    raise exception 'Invalid tenant documents or amenities' using errcode = '22023';
  end if;

  -- Extract & validate lease fields.
  begin
    v_flat_id     := (p_lease ->> 'flatId')::bigint;
    v_rent        := (p_lease ->> 'monthlyRent')::numeric;
    v_advance_raw := coalesce((p_lease ->> 'advanceMonths')::numeric, 0);
    v_deposit     := coalesce((p_lease ->> 'securityDeposit')::numeric, 0);
  exception when others then
    raise exception 'Invalid lease numeric parameters' using errcode = '22023';
  end;

  v_lease_start := trim(coalesce(p_lease ->> 'leaseStart', ''));
  v_lease_end   := trim(coalesce(p_lease ->> 'leaseEnd', ''));

  if v_flat_id is null or v_flat_id <= 0 then
    raise exception 'Valid flat is required' using errcode = '22023';
  end if;
  if not app.is_valid_iso_date(v_lease_start) or not app.is_valid_iso_date(v_lease_end) then
    raise exception 'Invalid lease start or end date' using errcode = '22023';
  end if;
  if v_lease_end::date < v_lease_start::date then
    raise exception 'Lease end date cannot precede start date' using errcode = '22023';
  end if;
  if v_rent is null or not (v_rent > 0 and v_rent < 10000000000) or round(v_rent, 2) <> v_rent then
    raise exception 'Invalid agreed rent' using errcode = '22023';
  end if;
  if v_advance_raw < 0 or v_advance_raw > 1200 or trunc(v_advance_raw) <> v_advance_raw then
    raise exception 'Invalid advance months' using errcode = '22023';
  end if;
  v_advance := v_advance_raw::integer;
  if v_deposit < 0 or v_deposit >= 10000000000 or round(v_deposit, 2) <> v_deposit then
    raise exception 'Invalid security deposit' using errcode = '22023';
  end if;

  -- Canonical SHA-256 hash using core pg_catalog.sha256 (no extension dependency).
  v_canonical := jsonb_build_object(
    'flatId', v_flat_id,
    'name', v_name,
    'phone', v_phone,
    'phone2', v_phone2,
    'ksebNo', v_kseb,
    'address', v_address,
    'idProof', v_id_proof,
    'documents', v_documents,
    'amenities', v_amenities,
    'leaseStart', v_lease_start,
    'leaseEnd', v_lease_end,
    'monthlyRent', v_rent,
    'advanceMonths', v_advance,
    'securityDeposit', v_deposit
  );
  v_payload_hash := encode(
    pg_catalog.sha256(convert_to(v_canonical::text, 'UTF8')),
    'hex'
  );

  -- Lock target flat row first (consistent with app.lease_occupancy) to verify
  -- ownership and serialize concurrent move-ins on the same flat.
  select * into v_flat
    from public.flats
   where id = v_flat_id
     and user_id = uid
     for update;

  if not found then
    select * into v_existing
      from app.move_in_requests
     where user_id = uid and request_key = p_request_key;
    if found then
      raise exception 'Duplicate move-in request key with different payload' using errcode = '23505';
    end if;
    raise exception 'Flat not found' using errcode = 'P0002';
  end if;

  -- Persistent idempotency check under flat lock.
  select * into v_existing
    from app.move_in_requests
   where user_id = uid
     and request_key = p_request_key;

  if found then
    if v_existing.payload_hash <> v_payload_hash then
      raise exception 'Duplicate move-in request key with different payload' using errcode = '23505';
    end if;

    -- If the tenant or lease was intentionally deleted later, never recreate it.
    if v_existing.tenant_id is null or v_existing.lease_id is null then
      raise exception 'Move-in request was already completed and its records were later deleted'
        using errcode = 'P0001';
    end if;

    select * into v_tenant
      from public.tenants
     where id = v_existing.tenant_id and user_id = uid;
    if not found then
      raise exception 'Move-in request was already completed and its records were later deleted'
        using errcode = 'P0001';
    end if;

    select * into v_lease
      from public.leases
     where id = v_existing.lease_id and user_id = uid;
    if not found then
      raise exception 'Move-in request was already completed and its records were later deleted'
        using errcode = 'P0001';
    end if;

    select coalesce(jsonb_agg(to_jsonb(r) order by r.effective), '[]'::jsonb)
      into v_rates
      from public.lease_rates r
     where r.lease_id = v_lease.id and r.cancelled_at is null;

    return jsonb_build_object(
      'tenant', to_jsonb(v_tenant),
      'lease', to_jsonb(v_lease) || jsonb_build_object('lease_rates', v_rates),
      'flat', to_jsonb(v_flat)
    );
  end if;

  -- Prevent concurrent/duplicate active lease on the same flat.
  if exists (
    select 1 from public.leases
     where "flatId" = v_flat_id
       and "moveOutDate" is null
  ) then
    raise exception 'Flat is already occupied' using errcode = 'P0001';
  end if;

  -- Create tenant, create lease (fires protect_agreement & lease_occupancy),
  -- and record persistent idempotency entry atomically.
  insert into public.tenants (
    user_id, name, phone, phone2, "ksebNo", address, "idProof", documents, amenities
  ) values (
    uid, v_name, v_phone, v_phone2, v_kseb, v_address, v_id_proof, v_documents, v_amenities
  )
  returning * into v_tenant;

  insert into public.leases (
    user_id, "tenantId", "flatId", "leaseStart", "leaseEnd",
    "monthlyRent", "advanceMonths", "securityDeposit"
  ) values (
    uid, v_tenant.id, v_flat_id, v_lease_start, v_lease_end,
    v_rent, v_advance, v_deposit
  )
  returning * into v_lease;

  insert into app.move_in_requests (
    user_id, request_key, payload_hash,
    original_tenant_id, original_lease_id, tenant_id, lease_id
  ) values (
    uid, p_request_key, v_payload_hash,
    v_tenant.id, v_lease.id, v_tenant.id, v_lease.id
  );

  -- Reload authoritative flat row after lease_occupancy updated status.
  select * into strict v_flat from public.flats where id = v_flat_id;

  return jsonb_build_object(
    'tenant', to_jsonb(v_tenant),
    'lease', to_jsonb(v_lease) || jsonb_build_object('lease_rates', '[]'::jsonb),
    'flat', to_jsonb(v_flat)
  );
end;
$$;

-- Atomic Tenant + Lease Edit: verifies ownership & relationship, enforces
-- MANDATORY full-precision optimistic concurrency (no null bypass) and existing
-- agreement triggers, and updates both rows within one transaction.
create or replace function public.update_tenant_and_lease(
  p_tenant_id                  bigint,
  p_tenant                     jsonb,
  p_expected_tenant_updated_at timestamptz,
  p_lease_id                   bigint      default null,
  p_lease                      jsonb       default null,
  p_expected_lease_updated_at  timestamptz default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid           bigint := app.session_user_id();
  v_tenant      public.tenants;
  v_lease       public.leases;
  v_name        text;
  v_phone       text;
  v_phone2      text;
  v_kseb        text;
  v_address     text;
  v_id_proof    text;
  v_documents   jsonb;
  v_amenities   jsonb;
  v_lease_start text;
  v_lease_end   text;
  v_advance_raw numeric;
  v_advance     integer;
  v_deposit     numeric;
  v_rates       jsonb;
begin
  if uid is null then
    raise exception 'Not authenticated' using errcode = '28000';
  end if;

  if p_tenant_id is null or p_tenant is null or jsonb_typeof(p_tenant) <> 'object' then
    raise exception 'Invalid tenant payload' using errcode = '22023';
  end if;

  if p_expected_tenant_updated_at is null then
    raise exception 'Expected tenant timestamp is required' using errcode = '22023';
  end if;

  if (p_lease_id is null) <> (p_lease is null) then
    raise exception 'Lease id and lease payload must be provided together' using errcode = '22023';
  end if;

  if p_lease is not null and jsonb_typeof(p_lease) <> 'object' then
    raise exception 'Invalid lease payload' using errcode = '22023';
  end if;

  if p_lease_id is not null and p_expected_lease_updated_at is null then
    raise exception 'Expected lease timestamp is required' using errcode = '22023';
  end if;

  -- Lock lease FIRST (matching app.lock_agreement lock order to prevent deadlocks
  -- with concurrent rent changes and payment settlement), then lock tenant.
  if p_lease_id is not null then
    select * into v_lease
      from public.leases
     where id = p_lease_id
       and user_id = uid
       for update;

    if not found then
      raise exception 'Lease not found' using errcode = 'P0002';
    end if;

    if v_lease."tenantId" <> p_tenant_id then
      raise exception 'Lease does not belong to this tenant' using errcode = '42501';
    end if;

    if v_lease."moveOutDate" is not null then
      raise exception 'Historical moved-out leases cannot be modified' using errcode = 'P0001';
    end if;

    if v_lease."updatedAt" is distinct from p_expected_lease_updated_at then
      raise exception 'Lease was modified in another session. Refresh and retry.'
        using errcode = '40001';
    end if;
  end if;

  select * into v_tenant
    from public.tenants
   where id = p_tenant_id
     and user_id = uid
     for update;

  if not found then
    raise exception 'Tenant not found' using errcode = 'P0002';
  end if;

  if v_tenant."updatedAt" is distinct from p_expected_tenant_updated_at then
    raise exception 'Tenant was modified in another session. Refresh and retry.'
      using errcode = '40001';
  end if;

  -- Validate tenant fields.
  v_name      := trim(coalesce(p_tenant ->> 'name', ''));
  v_phone     := trim(coalesce(p_tenant ->> 'phone', ''));
  v_phone2    := trim(coalesce(p_tenant ->> 'phone2', ''));
  v_kseb      := trim(coalesce(p_tenant ->> 'ksebNo', ''));
  v_address   := trim(coalesce(p_tenant ->> 'address', ''));
  v_id_proof  := case
                   when p_tenant ? 'idProof' then coalesce(p_tenant ->> 'idProof', '')
                   else v_tenant."idProof"
                 end;
  v_documents := coalesce(p_tenant -> 'documents', v_tenant.documents);
  v_amenities := coalesce(p_tenant -> 'amenities', v_tenant.amenities);

  if length(v_name) = 0 then
    raise exception 'Tenant name is required' using errcode = '22023';
  end if;
  if length(v_phone) = 0 then
    raise exception 'Tenant phone is required' using errcode = '22023';
  end if;
  if jsonb_typeof(v_documents) <> 'array' or jsonb_typeof(v_amenities) <> 'array' then
    raise exception 'Invalid tenant documents or amenities' using errcode = '22023';
  end if;

  -- Validate lease fields if updating lease.
  if p_lease_id is not null then
    v_lease_start := trim(coalesce(p_lease ->> 'leaseStart', v_lease."leaseStart"));
    v_lease_end   := trim(coalesce(p_lease ->> 'leaseEnd', v_lease."leaseEnd"));
    begin
      v_advance_raw := coalesce((p_lease ->> 'advanceMonths')::numeric, v_lease."advanceMonths"::numeric);
      v_deposit     := coalesce((p_lease ->> 'securityDeposit')::numeric, v_lease."securityDeposit"::numeric);
    exception when others then
      raise exception 'Invalid lease numeric parameters' using errcode = '22023';
    end;

    if not app.is_valid_iso_date(v_lease_start) or not app.is_valid_iso_date(v_lease_end) then
      raise exception 'Invalid lease start or end date' using errcode = '22023';
    end if;
    if v_lease_end::date < v_lease_start::date then
      raise exception 'Lease end date cannot precede start date' using errcode = '22023';
    end if;
    if v_advance_raw < 0 or v_advance_raw > 1200 or trunc(v_advance_raw) <> v_advance_raw then
      raise exception 'Invalid advance months' using errcode = '22023';
    end if;
    v_advance := v_advance_raw::integer;
    if v_deposit < 0 or v_deposit >= 10000000000 or round(v_deposit, 2) <> v_deposit then
      raise exception 'Invalid security deposit' using errcode = '22023';
    end if;
  end if;

  -- Perform both updates inside this single transaction. Monotonically advance
  -- "updatedAt" by at least 1 microsecond so rapid sequential updates always
  -- invalidate older concurrency tokens.
  update public.tenants
     set name        = v_name,
         phone       = v_phone,
         phone2      = v_phone2,
         "ksebNo"    = v_kseb,
         address     = v_address,
         "idProof"   = v_id_proof,
         documents   = v_documents,
         amenities   = v_amenities,
         "updatedAt" = greatest(now(), coalesce(v_tenant."updatedAt", now()) + interval '1 microsecond')
   where id = p_tenant_id
     and user_id = uid
   returning * into strict v_tenant;

  if p_lease_id is not null then
    update public.leases
       set "leaseStart"      = v_lease_start,
           "leaseEnd"        = v_lease_end,
           "advanceMonths"   = v_advance,
           "securityDeposit" = v_deposit,
           "updatedAt"       = greatest(now(), coalesce(v_lease."updatedAt", now()) + interval '1 microsecond')
     where id = p_lease_id
       and user_id = uid
     returning * into strict v_lease;

    select coalesce(jsonb_agg(to_jsonb(r) order by r.effective), '[]'::jsonb)
      into v_rates
      from public.lease_rates r
     where r.lease_id = v_lease.id and r.cancelled_at is null;
  end if;

  return jsonb_build_object(
    'tenant', to_jsonb(v_tenant),
    'lease', case
      when p_lease_id is null then null
      else to_jsonb(v_lease) || jsonb_build_object('lease_rates', v_rates)
    end
  );
end;
$$;

revoke execute on function app.is_valid_iso_date(text) from public, anon, authenticated;
revoke execute on function public.move_in_tenant(text, jsonb, jsonb) from public;
revoke execute on function public.update_tenant_and_lease(bigint, jsonb, timestamptz, bigint, jsonb, timestamptz) from public;
grant execute on function public.move_in_tenant(text, jsonb, jsonb) to anon, authenticated;
grant execute on function public.update_tenant_and_lease(bigint, jsonb, timestamptz, bigint, jsonb, timestamptz) to anon, authenticated;

notify pgrst, 'reload schema';

commit;
