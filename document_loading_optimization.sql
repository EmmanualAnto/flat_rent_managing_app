-- Additive migration: secure on-demand tenant document loading, permanent
-- unique document IDs, explicit deletion guards, base64 upload validation,
-- direct-write protection, and idempotent uploads.
-- Apply once AFTER supabase_schema.sql (or supabase_fresh_install.sql),
-- lease_rates.sql, payment_settlement.sql, and atomic_tenant_operations.sql.
-- Retains existing JSONB storage in public.tenants.documents; preserves all
-- original bytes, extra JSONB metadata, and existing move-in idempotency hashes.

begin;

-- Persistent idempotency ledger for document uploads (private app schema).
create table if not exists app.document_upload_requests (
  user_id      bigint      not null references public.app_users(id) on delete cascade,
  request_key  text        not null check (request_key ~ '^[a-zA-Z0-9_-]{16,100}$'),
  tenant_id    bigint      references public.tenants(id) on delete set null,
  payload_hash text        not null,
  created_at   timestamptz not null default now(),
  primary key (user_id, request_key)
);

revoke all on table app.document_upload_requests from public, anon, authenticated;

-- Safe byte-length helper for historical/stored documents (never fails on legacy data).
create or replace function app.doc_byte_size(elem jsonb)
returns bigint
language sql
immutable
set search_path = ''
as $$
  select case
    when length(coalesce(elem ->> 'data', '')) > 0 then
      greatest(
        0,
        ((octet_length(elem ->> 'data')::bigint * 3) / 4)
        - (case
            when right(elem ->> 'data', 2) = '==' then 2
            when right(elem ->> 'data', 1) = '=' then 1
            else 0
          end)
      )
    when coalesce(elem ->> 'size', '') ~ '^[0-9]+$' then
      (elem ->> 'size')::bigint
    else 0
  end;
$$;

-- Strict base64 validator & decoded byte-size calculator for NEWLY uploaded attachments.
-- Rejects empty, malformed, non-base64, or oversized payloads without touching historical data.
create or replace function app.validate_base64_attachment(raw_data text)
returns bigint
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_bytes bytea;
  v_len   bigint;
begin
  if raw_data is null or length(raw_data) = 0 then
    raise exception 'New document upload must include attachment content' using errcode = '22023';
  end if;

  if octet_length(raw_data) > 15000000 then
    raise exception 'Document attachment exceeds maximum allowed size' using errcode = '22023';
  end if;

  -- Strict standard base64 format check (no whitespace, valid alphabet, 4-char blocks, valid padding).
  if raw_data !~ '^[A-Za-z0-9+/]+={0,2}$' or (octet_length(raw_data) % 4) <> 0 then
    raise exception 'Invalid base64 attachment content' using errcode = '22023';
  end if;

  begin
    v_bytes := pg_catalog.decode(raw_data, 'base64');
  exception when others then
    raise exception 'Invalid base64 attachment content' using errcode = '22023';
  end;

  v_len := octet_length(v_bytes)::bigint;
  if v_len <= 0 then
    raise exception 'New document upload must include non-empty attachment content' using errcode = '22023';
  end if;

  return v_len;
end;
$$;

-- One-time non-destructive backfill:
-- 1. Detects and resolves missing OR duplicate IDs within each tenant's documents
--    array while preserving the first occurrence of every valid unique ID.
-- 2. Extends each original JSONB document object (elem || ...) rather than
--    reconstructing from selected fields, preserving all custom metadata & bytes.
-- 3. Leaves public.tenants."updatedAt" untouched.
do $$
declare
  v_tenant   record;
  v_rec      record;
  v_seen     text[];
  v_raw_id   text;
  v_id       text;
  v_needs_up boolean;
  v_next     jsonb;
begin
  for v_tenant in
    select id, documents
      from public.tenants
     where documents is not null
       and jsonb_typeof(documents) = 'array'
       and jsonb_array_length(documents) > 0
  loop
    v_seen     := '{}';
    v_needs_up := false;
    v_next     := '[]'::jsonb;

    for v_rec in
      select elem, ord::integer as ord
        from jsonb_array_elements(v_tenant.documents) with ordinality as d(elem, ord)
       order by ord
    loop
      if jsonb_typeof(v_rec.elem) <> 'object' then
        v_next := v_next || jsonb_build_array(v_rec.elem);
        continue;
      end if;

      v_raw_id := nullif(trim(v_rec.elem ->> 'id'), '');
      if v_raw_id is null or v_raw_id = any(v_seen) then
        v_id := 'doc_' || replace(gen_random_uuid()::text, '-', '');
        v_needs_up := true;
      else
        v_id := v_raw_id;
      end if;
      v_seen := array_append(v_seen, v_id);

      if nullif(trim(v_rec.elem ->> 'size'), '') is null
         or coalesce(v_rec.elem ->> 'hasData', '') not in ('true', 'false') then
        v_needs_up := true;
      end if;

      -- Extend original JSONB object in place to preserve ALL original keys and bytes.
      v_next := v_next || jsonb_build_array(
        v_rec.elem || jsonb_build_object(
          'id',      v_id,
          'size',    app.doc_byte_size(v_rec.elem)::text,
          'hasData', case when length(coalesce(v_rec.elem ->> 'data', '')) > 0 then 'true' else 'false' end
        )
      );
    end loop;

    if v_needs_up then
      update public.tenants
         set documents = v_next
       where id = v_tenant.id;
    end if;
  end loop;
end;
$$;

-- Fast O(1) metadata projection (strips ONLY `data` without hashing or decoding base64,
-- while preserving all other original document metadata keys).
create or replace function app.strip_document_data(docs jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select case
    when docs is null or jsonb_typeof(docs) <> 'array' then '[]'::jsonb
    else coalesce(
      (
        select jsonb_agg(
          case
            when jsonb_typeof(elem) = 'object' then
              (elem - 'data') || jsonb_build_object(
                'id',       coalesce(nullif(trim(elem ->> 'id'), ''), ''),
                'name',     coalesce(elem ->> 'name', ''),
                'fileName', coalesce(elem ->> 'fileName', ''),
                'type',     coalesce(elem ->> 'type', ''),
                'mime',     coalesce(elem ->> 'mime', ''),
                'size',     case
                              when coalesce(elem ->> 'size', '') ~ '^[0-9]+$' then elem ->> 'size'
                              else app.doc_byte_size(elem)::text
                            end,
                'hasData',  case
                              when elem ->> 'hasData' in ('true', 'false') then elem ->> 'hasData'
                              when length(coalesce(elem ->> 'data', '')) > 0 then 'true'
                              else 'false'
                            end
              )
            else elem
          end
          order by ord
        )
        from jsonb_array_elements(docs) with ordinality as d(elem, ord)
      ),
      '[]'::jsonb
    )
  end;
$$;

-- Validates and normalizes newly uploaded documents: rejects empty/stub uploads,
-- invalid base64 content, duplicate IDs, oversized payloads, and missing names;
-- preserves extra metadata keys and assigns permanent UUID IDs.
create or replace function app.normalize_uploaded_documents(
  docs         jsonb,
  existing_ids text[] default '{}'
)
returns jsonb
language plpgsql
volatile
set search_path = ''
as $$
declare
  v_result jsonb := '[]'::jsonb;
  v_seen   text[] := coalesce(existing_ids, '{}');
  v_rec    record;
  v_id     text;
  v_name   text;
  v_fname  text;
  v_data   text;
  v_size   bigint;
begin
  if docs is null or jsonb_typeof(docs) <> 'array' then
    raise exception 'Invalid documents array' using errcode = '22023';
  end if;

  for v_rec in
    select elem, ord::integer as ord
      from jsonb_array_elements(docs) with ordinality as d(elem, ord)
     order by ord
  loop
    if jsonb_typeof(v_rec.elem) <> 'object' then
      raise exception 'Invalid document object' using errcode = '22023';
    end if;

    v_name  := trim(coalesce(v_rec.elem ->> 'name', ''));
    v_fname := trim(coalesce(v_rec.elem ->> 'fileName', ''));
    v_data  := coalesce(v_rec.elem ->> 'data', '');

    if length(v_name) = 0 and length(v_fname) = 0 then
      raise exception 'Document name or filename is required' using errcode = '22023';
    end if;

    v_size := app.validate_base64_attachment(v_data);

    v_id := nullif(trim(v_rec.elem ->> 'id'), '');
    if v_id is null then
      v_id := 'doc_' || replace(gen_random_uuid()::text, '-', '');
    end if;

    if coalesce(v_id = any(v_seen), false) then
      raise exception 'Duplicate document id' using errcode = '22023';
    end if;
    v_seen := array_append(v_seen, v_id);

    v_result := v_result || jsonb_build_array(
      v_rec.elem || jsonb_build_object(
        'id',       v_id,
        'name',     case when length(v_name) > 0 then v_name else v_fname end,
        'fileName', case when length(v_fname) > 0 then v_fname else v_name end,
        'type',     coalesce(v_rec.elem ->> 'type', ''),
        'mime',     coalesce(v_rec.elem ->> 'mime', ''),
        'size',     v_size::text,
        'hasData',  'true',
        'data',     v_data
      )
    );
  end loop;

  return v_result;
end;
$$;

-- Safely merges incoming documents with existing stored documents:
-- - Validates removed_doc_ids strictly (rejects NULL, blank, duplicate, unknown, or kept+removed IDs;
--   immune to SQL three-valued logic).
-- - Validates actual base64 for newly uploaded/replaced attachments while preserving historical bytes.
-- - Rejects duplicate IDs and metadata-only stubs without matching existing ID.
-- - Preserves original extra JSONB metadata and genuinely empty historical documents (hasData = 'false').
-- - Requires explicit deletion intent (removed_doc_ids) before removing any existing document.
create or replace function app.merge_tenant_documents(
  existing_docs   jsonb,
  incoming_docs   jsonb,
  removed_doc_ids text[] default '{}'
)
returns jsonb
language plpgsql
volatile
set search_path = ''
as $$
declare
  v_existing      jsonb := case when existing_docs is not null and jsonb_typeof(existing_docs) = 'array' then existing_docs else '[]'::jsonb end;
  v_existing_ids  text[] := '{}';
  v_clean_removed text[] := '{}';
  v_result        jsonb := '[]'::jsonb;
  v_seen_ids      text[] := '{}';
  v_raw_rem       text;
  v_clean_rem     text;
  v_rec           record;
  v_existing_rec  record;
  v_match         jsonb;
  v_data          text;
  v_id            text;
  v_name          text;
  v_fname         text;
  v_size          bigint;
begin
  if incoming_docs is null or jsonb_typeof(incoming_docs) <> 'array' then
    raise exception 'Invalid documents array' using errcode = '22023';
  end if;

  -- Collect existing document IDs once for strict validation.
  for v_existing_rec in
    select nullif(trim(e.elem ->> 'id'), '') as doc_id
      from jsonb_array_elements(v_existing) as e(elem)
  loop
    if v_existing_rec.doc_id is not null then
      v_existing_ids := array_append(v_existing_ids, v_existing_rec.doc_id);
    end if;
  end loop;

  -- Strictly validate removed_doc_ids: reject NULL, blank, duplicate, or nonexistent IDs.
  if removed_doc_ids is not null then
    foreach v_raw_rem in array removed_doc_ids loop
      if v_raw_rem is null or length(trim(v_raw_rem)) = 0 then
        raise exception 'Invalid removed document id' using errcode = '22023';
      end if;
      v_clean_rem := trim(v_raw_rem);
      if v_clean_rem = any(v_clean_removed) then
        raise exception 'Duplicate removed document id' using errcode = '22023';
      end if;
      if not (v_clean_rem = any(v_existing_ids)) then
        raise exception 'Removed document id not found' using errcode = '22023';
      end if;
      v_clean_removed := array_append(v_clean_removed, v_clean_rem);
    end loop;
  end if;

  for v_rec in
    select elem, ord::integer as ord
      from jsonb_array_elements(incoming_docs) with ordinality as d(elem, ord)
     order by ord
  loop
    if jsonb_typeof(v_rec.elem) <> 'object' then
      raise exception 'Invalid document object' using errcode = '22023';
    end if;

    v_data  := coalesce(v_rec.elem ->> 'data', '');
    v_id    := nullif(trim(v_rec.elem ->> 'id'), '');
    v_name  := trim(coalesce(v_rec.elem ->> 'name', ''));
    v_fname := trim(coalesce(v_rec.elem ->> 'fileName', ''));

    if length(v_data) > 0 then
      if length(v_name) = 0 and length(v_fname) = 0 then
        raise exception 'Document name or filename is required' using errcode = '22023';
      end if;

      v_match := null;
      if v_id is not null then
        select e.elem into v_match
          from jsonb_array_elements(v_existing) as e(elem)
         where nullif(trim(e.elem ->> 'id'), '') = v_id
         limit 1;
      end if;

      -- Preserve exact historical bytes untouched if unchanged; validate base64 for all new/replaced uploads.
      if v_match is not null and v_data = coalesce(v_match ->> 'data', '') then
        v_size := app.doc_byte_size(v_match);
      else
        v_size := app.validate_base64_attachment(v_data);
      end if;

      if v_id is null then
        v_id := 'doc_' || replace(gen_random_uuid()::text, '-', '');
      end if;
      if v_id = any(v_seen_ids) then
        raise exception 'Duplicate document id' using errcode = '22023';
      end if;
      v_seen_ids := array_append(v_seen_ids, v_id);

      v_result := v_result || jsonb_build_array(
        coalesce(v_match, '{}'::jsonb) || v_rec.elem || jsonb_build_object(
          'id',       v_id,
          'name',     case when length(v_name) > 0 then v_name else v_fname end,
          'fileName', case when length(v_fname) > 0 then v_fname else v_name end,
          'type',     coalesce(nullif(v_rec.elem ->> 'type', ''), coalesce(v_match ->> 'type', '')),
          'mime',     coalesce(nullif(v_rec.elem ->> 'mime', ''), coalesce(v_match ->> 'mime', '')),
          'size',     v_size::text,
          'hasData',  'true',
          'data',     v_data
        )
      );
    else
      -- Metadata-only reference MUST match an existing stored document by permanent id.
      if v_id is null then
        raise exception 'Cannot submit metadata-only document without id or content' using errcode = '22023';
      end if;
      if v_id = any(v_seen_ids) then
        raise exception 'Duplicate document id' using errcode = '22023';
      end if;
      v_match := null;
      select e.elem into v_match
        from jsonb_array_elements(v_existing) as e(elem)
       where nullif(trim(e.elem ->> 'id'), '') = v_id
       limit 1;

      if v_match is null then
        raise exception 'Cannot overwrite or submit unloaded document without content' using errcode = '22023';
      end if;

      v_seen_ids := array_append(v_seen_ids, v_id);
      -- Preserve all original JSONB keys and original attachment bytes.
      v_result := v_result || jsonb_build_array(
        v_match || (v_rec.elem - 'data' - 'size' - 'hasData') || jsonb_build_object(
          'id',       v_id,
          'name',     coalesce(nullif(v_name, ''), v_match ->> 'name', ''),
          'fileName', coalesce(nullif(v_fname, ''), v_match ->> 'fileName', ''),
          'type',     coalesce(nullif(v_rec.elem ->> 'type', ''), v_match ->> 'type', ''),
          'mime',     coalesce(nullif(v_rec.elem ->> 'mime', ''), v_match ->> 'mime', ''),
          'size',     app.doc_byte_size(v_match)::text,
          'hasData',  case when length(coalesce(v_match ->> 'data', '')) > 0 then 'true' else 'false' end,
          'data',     coalesce(v_match ->> 'data', '')
        )
      );
    end if;
  end loop;

  -- Reject contradictory keep + remove for the same document ID.
  foreach v_clean_rem in array v_clean_removed loop
    if v_clean_rem = any(v_seen_ids) then
      raise exception 'Document cannot be both kept and removed' using errcode = '22023';
    end if;
  end loop;

  -- Require explicit deletion intent for every existing document omitted from incoming_docs.
  -- v_seen_ids and v_clean_removed are guaranteed non-null trimmed arrays (immune to 3VL).
  foreach v_id in array v_existing_ids loop
    if not coalesce(v_id = any(v_seen_ids), false)
       and not coalesce(v_id = any(v_clean_removed), false) then
      raise exception 'Existing document cannot be removed without explicit deletion'
        using errcode = '40001';
    end if;
  end loop;

  return v_result;
end;
$$;

-- Enforce document integrity on direct table writes from anon/authenticated roles so
-- no direct INSERT/UPDATE on public.tenants can bypass document validation or deletion guards.
-- Runs as SECURITY INVOKER so current_user is unforgeable: trusted SECURITY DEFINER RPCs
-- execute as their definer role (not anon/authenticated), while direct client writes
-- execute as anon/authenticated and are rejected with 42501.
create or replace function app.protect_tenant_documents()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if current_user in ('anon', 'authenticated') then
    if tg_op = 'INSERT' then
      if new.documents is null then
        new.documents := '[]'::jsonb;
      elsif jsonb_typeof(new.documents) <> 'array' then
        raise exception 'Invalid documents array' using errcode = '22023';
      elsif jsonb_array_length(new.documents) > 0 then
        raise exception 'Direct insertion of tenant documents is not allowed; use document RPCs'
          using errcode = '42501';
      end if;
    elsif tg_op = 'UPDATE' then
      if new.documents is distinct from old.documents then
        raise exception 'Direct modification of tenant documents is not allowed; use document RPCs'
          using errcode = '42501';
      end if;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_protect_tenant_documents on public.tenants;
create trigger trg_protect_tenant_documents
  before insert or update on public.tenants
  for each row
  execute function app.protect_tenant_documents();

-- 1. Lightweight tenant list RPC: O(1) metadata projection (no base64 transfer or hashing).
create or replace function public.list_tenants_metadata()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  uid bigint := app.session_user_id();
begin
  if uid is null then
    raise exception 'Not authenticated' using errcode = '28000';
  end if;

  return coalesce(
    (
      select jsonb_agg(
        to_jsonb(t) || jsonb_build_object('documents', app.strip_document_data(t.documents))
        order by t.id
      )
      from public.tenants t
      where t.user_id = uid
    ),
    '[]'::jsonb
  );
end;
$$;

-- 2. On-demand single document retrieval RPC: strict ID matching.
--    Never falls back to index when an ID is supplied, and refuses index-only lookup
--    for documents that already have a permanent ID (forcing stale clients to refresh
--    instead of risking targeting the wrong attachment after deletion/reordering).
create or replace function public.get_tenant_document(
  p_tenant_id bigint,
  p_doc_id    text    default null,
  p_doc_index integer default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  uid      bigint := app.session_user_id();
  v_tenant public.tenants;
  v_id     text := nullif(trim(p_doc_id), '');
  v_match  jsonb;
begin
  if uid is null then
    raise exception 'Not authenticated' using errcode = '28000';
  end if;

  if p_tenant_id is null then
    raise exception 'Tenant id is required' using errcode = '22023';
  end if;

  select * into v_tenant
    from public.tenants
   where id = p_tenant_id
     and user_id = uid;

  if not found then
    raise exception 'Tenant not found' using errcode = 'P0002';
  end if;

  if v_tenant.documents is null or jsonb_typeof(v_tenant.documents) <> 'array' then
    raise exception 'Document not found' using errcode = 'P0002';
  end if;

  if v_id is not null then
    select e.elem into v_match
      from jsonb_array_elements(v_tenant.documents) as e(elem)
     where nullif(trim(e.elem ->> 'id'), '') = v_id
     limit 1;
  elsif p_doc_index is not null and p_doc_index >= 0 then
    -- Index-only lookup is ONLY allowed if the target element itself lacks a permanent ID.
    select e.elem into v_match
      from jsonb_array_elements(v_tenant.documents) with ordinality as e(elem, ord)
     where e.ord = p_doc_index + 1
     limit 1;

    if v_match is not null and nullif(trim(v_match ->> 'id'), '') is not null then
      raise exception 'Document metadata is outdated. Refresh and retry with document id.'
        using errcode = '40001';
    end if;
  else
    raise exception 'Document id is required' using errcode = '22023';
  end if;

  if v_match is null then
    raise exception 'Document not found' using errcode = 'P0002';
  end if;

  return v_match || jsonb_build_object(
    'id',       coalesce(nullif(trim(v_match ->> 'id'), ''), ''),
    'name',     coalesce(v_match ->> 'name', ''),
    'fileName', coalesce(v_match ->> 'fileName', ''),
    'type',     coalesce(v_match ->> 'type', ''),
    'mime',     coalesce(v_match ->> 'mime', ''),
    'size',     app.doc_byte_size(v_match)::text,
    'hasData',  case when length(coalesce(v_match ->> 'data', '')) > 0 then 'true' else 'false' end,
    'data',     coalesce(v_match ->> 'data', '')
  );
end;
$$;

-- 3. Dedicated atomic document upload RPC with optional persistent idempotency key
--    (safe lost-response recovery without duplicate attachments) and mandatory updatedAt check.
create or replace function public.add_tenant_documents(
  p_tenant_id                  bigint,
  p_documents                  jsonb,
  p_expected_tenant_updated_at timestamptz,
  p_request_key                text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid            bigint := app.session_user_id();
  v_tenant       public.tenants;
  v_existing     jsonb;
  v_existing_ids text[];
  v_added        jsonb;
  v_next         jsonb;
  v_req_key      text := nullif(trim(p_request_key), '');
  v_req_row      app.document_upload_requests;
  v_payload_hash text;
begin
  if uid is null then
    raise exception 'Not authenticated' using errcode = '28000';
  end if;
  if p_tenant_id is null or p_documents is null or jsonb_typeof(p_documents) <> 'array' then
    raise exception 'Invalid documents payload' using errcode = '22023';
  end if;
  if jsonb_array_length(p_documents) = 0 then
    raise exception 'At least one document is required' using errcode = '22023';
  end if;
  if p_expected_tenant_updated_at is null then
    raise exception 'Expected tenant timestamp is required' using errcode = '22023';
  end if;
  if v_req_key is not null and v_req_key !~ '^[a-zA-Z0-9_-]{16,100}$' then
    raise exception 'Invalid document upload request key' using errcode = '22023';
  end if;

  select * into v_tenant
    from public.tenants
   where id = p_tenant_id
     and user_id = uid
     for update;

  if not found then
    raise exception 'Tenant not found' using errcode = 'P0002';
  end if;

  -- Persistent idempotency recovery BEFORE updatedAt check so lost-response
  -- retries recover the committed upload without creating duplicate attachments.
  if v_req_key is not null then
    v_payload_hash := encode(
      pg_catalog.sha256(
        convert_to(p_tenant_id::text || '|' || p_documents::text, 'UTF8')
      ),
      'hex'
    );
    select * into v_req_row
      from app.document_upload_requests
     where user_id = uid
       and request_key = v_req_key;
    if found then
      if v_req_row.payload_hash <> v_payload_hash or v_req_row.tenant_id is distinct from p_tenant_id then
        raise exception 'Duplicate document upload request key with different payload' using errcode = '23505';
      end if;
      return to_jsonb(v_tenant) || jsonb_build_object(
        'documents', app.strip_document_data(v_tenant.documents)
      );
    end if;
  end if;

  if v_tenant."updatedAt" is distinct from p_expected_tenant_updated_at then
    raise exception 'Tenant was modified in another session. Refresh and retry.'
      using errcode = '40001';
  end if;

  v_existing := case
    when v_tenant.documents is not null and jsonb_typeof(v_tenant.documents) = 'array'
      then v_tenant.documents
    else '[]'::jsonb
  end;

  select coalesce(array_agg(nullif(trim(e.elem ->> 'id'), '')) filter (where nullif(trim(e.elem ->> 'id'), '') is not null), '{}')
    into v_existing_ids
    from jsonb_array_elements(v_existing) as e(elem);

  v_added := app.normalize_uploaded_documents(p_documents, v_existing_ids);
  v_next  := v_existing || v_added;

  update public.tenants
     set documents   = v_next,
         "updatedAt" = greatest(now(), coalesce(v_tenant."updatedAt", now()) + interval '1 microsecond')
   where id = p_tenant_id
     and user_id = uid
   returning * into strict v_tenant;

  if v_req_key is not null then
    insert into app.document_upload_requests (user_id, request_key, tenant_id, payload_hash)
    values (uid, v_req_key, p_tenant_id, v_payload_hash);
  end if;

  return to_jsonb(v_tenant) || jsonb_build_object(
    'documents', app.strip_document_data(v_tenant.documents)
  );
end;
$$;

-- 4. Dedicated atomic document deletion RPC: strict ID matching.
--    Refuses index-only deletion when the target document already has a permanent ID.
create or replace function public.delete_tenant_document(
  p_tenant_id                  bigint,
  p_doc_id                     text,
  p_expected_tenant_updated_at timestamptz,
  p_doc_index                  integer default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid           bigint := app.session_user_id();
  v_tenant      public.tenants;
  v_existing    jsonb;
  v_id          text := nullif(trim(p_doc_id), '');
  v_target      integer;
  v_target_elem jsonb;
  v_next        jsonb;
begin
  if uid is null then
    raise exception 'Not authenticated' using errcode = '28000';
  end if;
  if p_tenant_id is null then
    raise exception 'Tenant id is required' using errcode = '22023';
  end if;
  if p_expected_tenant_updated_at is null then
    raise exception 'Expected tenant timestamp is required' using errcode = '22023';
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

  v_existing := case
    when v_tenant.documents is not null and jsonb_typeof(v_tenant.documents) = 'array'
      then v_tenant.documents
    else '[]'::jsonb
  end;

  if v_id is not null then
    select e.ord::integer into v_target
      from jsonb_array_elements(v_existing) with ordinality as e(elem, ord)
     where nullif(trim(e.elem ->> 'id'), '') = v_id
     limit 1;
  elsif p_doc_index is not null and p_doc_index >= 0 then
    select e.ord::integer, e.elem into v_target, v_target_elem
      from jsonb_array_elements(v_existing) with ordinality as e(elem, ord)
     where e.ord = p_doc_index + 1
     limit 1;

    if v_target_elem is not null and nullif(trim(v_target_elem ->> 'id'), '') is not null then
      raise exception 'Document metadata is outdated. Refresh and retry with document id.'
        using errcode = '40001';
    end if;
  else
    raise exception 'Document id is required' using errcode = '22023';
  end if;

  if v_target is null then
    raise exception 'Document not found' using errcode = 'P0002';
  end if;

  select coalesce(jsonb_agg(e.elem order by e.ord), '[]'::jsonb)
    into v_next
    from jsonb_array_elements(v_existing) with ordinality as e(elem, ord)
   where e.ord <> v_target;

  update public.tenants
     set documents   = v_next,
         "updatedAt" = greatest(now(), coalesce(v_tenant."updatedAt", now()) + interval '1 microsecond')
   where id = p_tenant_id
     and user_id = uid
   returning * into strict v_tenant;

  return to_jsonb(v_tenant) || jsonb_build_object(
    'documents', app.strip_document_data(v_tenant.documents)
  );
end;
$$;

-- 5. Upgrade move_in_tenant: preserves exact existing payload_hash compatibility,
--    validates base64 + assigns permanent unique UUID IDs to uploaded documents,
--    and returns metadata-only documents.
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

  -- Canonical hash preserves exact compatibility with atomic_tenant_operations.sql.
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

  select * into v_existing
    from app.move_in_requests
   where user_id = uid
     and request_key = p_request_key;

  if found then
    if v_existing.payload_hash <> v_payload_hash then
      raise exception 'Duplicate move-in request key with different payload' using errcode = '23505';
    end if;
    if v_existing.tenant_id is null or v_existing.lease_id is null then
      raise exception 'Move-in request was already completed and its records were later deleted'
        using errcode = 'P0001';
    end if;

    select * into v_tenant from public.tenants where id = v_existing.tenant_id and user_id = uid;
    if not found then
      raise exception 'Move-in request was already completed and its records were later deleted'
        using errcode = 'P0001';
    end if;
    select * into v_lease from public.leases where id = v_existing.lease_id and user_id = uid;
    if not found then
      raise exception 'Move-in request was already completed and its records were later deleted'
        using errcode = 'P0001';
    end if;

    select coalesce(jsonb_agg(to_jsonb(r) order by r.effective), '[]'::jsonb)
      into v_rates
      from public.lease_rates r
     where r.lease_id = v_lease.id and r.cancelled_at is null;

    return jsonb_build_object(
      'tenant', to_jsonb(v_tenant) || jsonb_build_object('documents', app.strip_document_data(v_tenant.documents)),
      'lease', to_jsonb(v_lease) || jsonb_build_object('lease_rates', v_rates),
      'flat', to_jsonb(v_flat)
    );
  end if;

  if exists (
    select 1 from public.leases
     where "flatId" = v_flat_id
       and "moveOutDate" is null
  ) then
    raise exception 'Flat is already occupied' using errcode = 'P0001';
  end if;

  insert into public.tenants (
    user_id, name, phone, phone2, "ksebNo", address, "idProof", documents, amenities
  ) values (
    uid, v_name, v_phone, v_phone2, v_kseb, v_address, v_id_proof,
    app.normalize_uploaded_documents(v_documents, '{}'),
    v_amenities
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

  select * into strict v_flat from public.flats where id = v_flat_id;

  return jsonb_build_object(
    'tenant', to_jsonb(v_tenant) || jsonb_build_object('documents', app.strip_document_data(v_tenant.documents)),
    'lease', to_jsonb(v_lease) || jsonb_build_object('lease_rates', '[]'::jsonb),
    'flat', to_jsonb(v_flat)
  );
end;
$$;

-- 6. Upgrade update_tenant_and_lease: requires explicit deletion intent
--    (p_removed_doc_ids) before removing any existing document, validates base64
--    on new uploads, preserves unloaded attachments, and returns metadata-only documents.
create or replace function public.update_tenant_and_lease(
  p_tenant_id                  bigint,
  p_tenant                     jsonb,
  p_expected_tenant_updated_at timestamptz,
  p_lease_id                   bigint      default null,
  p_lease                      jsonb       default null,
  p_expected_lease_updated_at  timestamptz default null,
  p_removed_doc_ids            text[]      default null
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

  v_name      := trim(coalesce(p_tenant ->> 'name', ''));
  v_phone     := trim(coalesce(p_tenant ->> 'phone', ''));
  v_phone2    := trim(coalesce(p_tenant ->> 'phone2', ''));
  v_kseb      := trim(coalesce(p_tenant ->> 'ksebNo', ''));
  v_address   := trim(coalesce(p_tenant ->> 'address', ''));
  v_id_proof  := case
                   when p_tenant ? 'idProof' then coalesce(p_tenant ->> 'idProof', '')
                   else v_tenant."idProof"
                 end;
  v_amenities := coalesce(p_tenant -> 'amenities', v_tenant.amenities);

  if length(v_name) = 0 then
    raise exception 'Tenant name is required' using errcode = '22023';
  end if;
  if length(v_phone) = 0 then
    raise exception 'Tenant phone is required' using errcode = '22023';
  end if;
  if jsonb_typeof(v_amenities) <> 'array' then
    raise exception 'Invalid tenant amenities' using errcode = '22023';
  end if;

  if p_tenant ? 'documents' and (p_tenant -> 'documents') is not null then
    v_documents := app.merge_tenant_documents(
      v_tenant.documents,
      p_tenant -> 'documents',
      p_removed_doc_ids
    );
  else
    v_documents := v_tenant.documents;
  end if;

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
    'tenant', to_jsonb(v_tenant) || jsonb_build_object('documents', app.strip_document_data(v_tenant.documents)),
    'lease', case
      when p_lease_id is null then null
      else to_jsonb(v_lease) || jsonb_build_object('lease_rates', v_rates)
    end
  );
end;
$$;

-- Drop old overloads if present so PostgREST resolves the new signatures unambiguously.
drop function if exists public.update_tenant_and_lease(bigint, jsonb, timestamptz, bigint, jsonb, timestamptz);
drop function if exists public.add_tenant_documents(bigint, jsonb, timestamptz);

revoke execute on function app.doc_byte_size(jsonb) from public, anon, authenticated;
revoke execute on function app.validate_base64_attachment(text) from public, anon, authenticated;
revoke execute on function app.strip_document_data(jsonb) from public, anon, authenticated;
revoke execute on function app.normalize_uploaded_documents(jsonb, text[]) from public, anon, authenticated;
revoke execute on function app.merge_tenant_documents(jsonb, jsonb, text[]) from public, anon, authenticated;
revoke execute on function app.protect_tenant_documents() from public, anon, authenticated;

revoke execute on function public.list_tenants_metadata() from public;
revoke execute on function public.get_tenant_document(bigint, text, integer) from public;
revoke execute on function public.add_tenant_documents(bigint, jsonb, timestamptz, text) from public;
revoke execute on function public.delete_tenant_document(bigint, text, timestamptz, integer) from public;
revoke execute on function public.update_tenant_and_lease(bigint, jsonb, timestamptz, bigint, jsonb, timestamptz, text[]) from public;

grant execute on function public.list_tenants_metadata() to anon, authenticated;
grant execute on function public.get_tenant_document(bigint, text, integer) to anon, authenticated;
grant execute on function public.add_tenant_documents(bigint, jsonb, timestamptz, text) to anon, authenticated;
grant execute on function public.delete_tenant_document(bigint, text, timestamptz, integer) to anon, authenticated;
grant execute on function public.update_tenant_and_lease(bigint, jsonb, timestamptz, bigint, jsonb, timestamptz, text[]) to anon, authenticated;

notify pgrst, 'reload schema';

commit;
