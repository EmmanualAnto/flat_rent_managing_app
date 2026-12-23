// Isolated PostgreSQL (PGlite) verification & payload benchmark for
// document_loading_optimization.sql across legacy-migrated and fresh-install schemas.
const { PGlite } = require('../.dart_tool/rate-db/node_modules/@electric-sql/pglite');
const { readFileSync } = require('node:fs');
const { createHash } = require('node:crypto');
const assert = require('node:assert/strict');

function sha256(str) {
  return createHash('sha256').update(str, 'utf8').digest('hex');
}

async function setupBaseDb({ freshInstall = false } = {}) {
  const db = new PGlite();
  const schema = readFileSync('supabase_fresh_install.sql', 'utf8');
  let tablesSql;
  if (freshInstall) {
    tablesSql = schema.slice(
      schema.indexOf('create table if not exists public.buildings'),
      schema.indexOf('-- Indexes for RLS'),
    );
  } else {
    const legacy = readFileSync('supabase_schema.legacy.sql', 'utf8');
    tablesSql = legacy
      .slice(legacy.indexOf('CREATE TABLE IF NOT EXISTS public.buildings'), legacy.indexOf('-- Indices'))
      .replaceAll(
        'user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE',
        'user_id BIGINT NOT NULL REFERENCES public.app_users(id) ON DELETE CASCADE',
      );
  }

  await db.exec(`
    create role anon;
    create role authenticated;
    create schema app;
    create table app_users(id bigint primary key);
    create function app.session_user_id() returns bigint language sql as $$
      select nullif(current_setting('app.uid', true), '')::bigint
    $$;
    set app.uid = '1';
    ${tablesSql}
    insert into app_users values (1), (2);
    insert into buildings(user_id, "buildingName") values (1, 'Tower A'), (2, 'Tower B');
    insert into flats(user_id, "buildingId", "flatNumber", status) values
      (1, 1, '101', 'vacant'),
      (1, 1, '102', 'vacant'),
      (2, 2, '201', 'vacant');
    grant all on buildings, flats, tenants, leases, rent_payments, payment_allocations to anon, authenticated;
  `);

  await db.exec(readFileSync('lease_rates.sql', 'utf8'));
  await db.exec(readFileSync('payment_settlement.sql', 'utf8'));
  await db.exec(readFileSync('atomic_tenant_operations.sql', 'utf8'));
  return db;
}

async function runSuite(label, { freshInstall }) {
  const db = await setupBaseDb({ freshInstall });

  // 1. Seed legacy tenants BEFORE applying document_loading_optimization.sql so we verify
  //    one-time permanent UUID backfill, duplicate ID resolution, extra metadata preservation,
  //    exact byte integrity, and Move In idempotency compatibility!
  const bigBase64 = Buffer.alloc(150 * 1024, 65).toString('base64'); // ~200 KB base64
  const secondBase64 = Buffer.from('second-legacy-attachment-bytes').toString('base64');
  const legacyDocs = [
    {
      id: 'legacy_dup_id',
      name: 'Aadhaar Card',
      fileName: 'aadhaar.pdf',
      type: 'pdf',
      mime: 'application/pdf',
      uploadedBy: 'owner-1',
      category: 'kyc',
      data: bigBase64,
    },
    { name: 'Empty Legacy', fileName: 'empty.jpg', type: 'image', mime: 'image/jpeg', note: 'historical-empty', data: '' },
    {
      id: 'legacy_dup_id', // duplicate ID within same tenant!
      name: 'Electricity Bill',
      fileName: 'kseb.pdf',
      type: 'pdf',
      mime: 'application/pdf',
      verifiedAt: '2026-01-15',
      data: secondBase64,
    },
  ];
  await db.query(
    `insert into tenants(user_id, name, phone, documents) values (1, 'Legacy Owner Tenant', '+919876543210', $1::jsonb)`,
    [JSON.stringify(legacyDocs)],
  );
  const preMigrationTenant = (await db.query(`select id, "updatedAt", documents from tenants where name = 'Legacy Owner Tenant'`)).rows[0];
  const preMigrationHashes = preMigrationTenant.documents.map((d) => sha256(d.data || ''));

  // Commit a move_in_tenant BEFORE applying document_loading_optimization.sql to verify
  // existing Move In idempotency hashes remain 100% compatible after migration.
  const preMoveInKey = 'pre_migration_movein_key_0001';
  const preMoveInTenantPayload = {
    name: 'PreMigration MoveIn',
    phone: '+919876511111',
    documents: [{ name: 'PreDoc', fileName: 'pre.pdf', type: 'pdf', mime: 'application/pdf', data: secondBase64 }],
  };
  const preMoveInLeasePayload = {
    flatId: 2,
    leaseStart: '2026-11-01',
    leaseEnd: '2027-10-31',
    monthlyRent: 11000,
    advanceMonths: 0,
    securityDeposit: 20000,
  };
  await db.exec("set role anon; set app.uid = '1'");
  const preMoveInRes = (await db.query(
    'select move_in_tenant($1, $2::jsonb, $3::jsonb) as res',
    [preMoveInKey, JSON.stringify(preMoveInTenantPayload), JSON.stringify(preMoveInLeasePayload)],
  )).rows[0].res;
  await db.exec('reset role');

  // Seed 8 more tenants with 200 KB docs (10 user-1 tenants total)
  for (let i = 0; i < 8; i++) {
    await db.query(
      `insert into tenants(user_id, name, phone, documents) values (1, $1, $2, $3::jsonb)`,
      [
        `Bulk Tenant ${i}`,
        `+91987650000${i}`,
        JSON.stringify([{ name: `ID ${i}`, fileName: `id_${i}.pdf`, type: 'pdf', mime: 'application/pdf', data: bigBase64 }]),
      ],
    );
  }
  await db.query(
    `insert into tenants(user_id, name, phone, documents) values (2, 'User 2 Secret', '+919999988888', $1::jsonb)`,
    [JSON.stringify([{ name: 'Secret Doc', fileName: 'secret.pdf', type: 'pdf', mime: 'application/pdf', data: bigBase64 }])],
  );

  // NOW apply document_loading_optimization.sql
  await db.exec(readFileSync('document_loading_optimization.sql', 'utf8'));

  // 2. Verify backfill resolved duplicate IDs, preserved valid first ID, preserved ALL extra JSONB metadata,
  //    and left original bytes and updatedAt untouched!
  const postMigrationTenant = (await db.query(`select id, "updatedAt", documents from tenants where id = $1`, [preMigrationTenant.id])).rows[0];
  assert.equal(
    new Date(postMigrationTenant.updatedAt).toISOString(),
    new Date(preMigrationTenant.updatedAt).toISOString(),
    'Backfill must not alter existing tenant updatedAt',
  );
  const postMigrationHashes = postMigrationTenant.documents.map((d) => sha256(d.data || ''));
  assert.deepEqual(postMigrationHashes, preMigrationHashes, 'Original attachment bytes must be bit-for-bit identical after migration');
  const idsAfterBackfill = postMigrationTenant.documents.map((d) => d.id);
  assert.equal(new Set(idsAfterBackfill).size, 3, 'Every backfilled document must have a unique permanent ID');
  assert.equal(idsAfterBackfill[0], 'legacy_dup_id', 'First occurrence of valid existing ID must be preserved');
  assert.match(idsAfterBackfill[1], /^doc_[0-9a-f]{32}$/, 'Missing ID must get permanent UUID');
  assert.match(idsAfterBackfill[2], /^doc_[0-9a-f]{32}$/, 'Duplicate ID must be reassigned to a new unique permanent UUID');
  // Verify extra custom metadata keys survived backfill intact!
  assert.equal(postMigrationTenant.documents[0].uploadedBy, 'owner-1');
  assert.equal(postMigrationTenant.documents[0].category, 'kyc');
  assert.equal(postMigrationTenant.documents[1].note, 'historical-empty');
  assert.equal(postMigrationTenant.documents[2].verifiedAt, '2026-01-15');
  assert.equal(postMigrationTenant.documents[0].hasData, 'true');
  assert.equal(Number(postMigrationTenant.documents[0].size), 150 * 1024);
  assert.equal(postMigrationTenant.documents[1].hasData, 'false');
  assert.equal(Number(postMigrationTenant.documents[1].size), 0);

  // Verify re-running migration is idempotent and does NOT regenerate permanent IDs
  await db.exec(readFileSync('document_loading_optimization.sql', 'utf8'));
  const afterRerun = (await db.query(`select documents from tenants where id = $1`, [preMigrationTenant.id])).rows[0];
  assert.deepEqual(
    afterRerun.documents.map((d) => d.id),
    idsAfterBackfill,
    'Re-running migration must preserve permanent IDs untouched',
  );

  // 3. Helper functions & private ledger must be restricted from anon/authenticated
  for (const role of ['anon', 'authenticated']) {
    await db.exec(`reset role; set role ${role}`);
    await assert.rejects(db.exec(`select app.strip_document_data('[]'::jsonb)`), /permission/);
    await assert.rejects(db.exec(`select app.merge_tenant_documents('[]'::jsonb, '[]'::jsonb)`), /permission/);
    await assert.rejects(db.exec(`select app.normalize_uploaded_documents('[]'::jsonb)`), /permission/);
    await assert.rejects(db.exec(`select * from app.document_upload_requests`), /permission/);
  }

  await db.exec("reset role; set role anon; set app.uid = '1'");

  // 4. Verify pre-migration move_in_tenant idempotency replay STILL succeeds post-migration!
  const replayPreMoveIn = (await db.query(
    'select move_in_tenant($1, $2::jsonb, $3::jsonb) as res',
    [preMoveInKey, JSON.stringify(preMoveInTenantPayload), JSON.stringify(preMoveInLeasePayload)],
  )).rows[0].res;
  assert.equal(replayPreMoveIn.tenant.id, preMoveInRes.tenant.id);
  assert.equal(replayPreMoveIn.lease.id, preMoveInRes.lease.id);
  assert.equal(replayPreMoveIn.tenant.documents[0].data, undefined, 'Replayed move_in_tenant returns metadata-only docs');

  // 5. Payload benchmark: full table select vs list_tenants_metadata()
  const rawRows = (await db.query('select * from tenants where user_id = 1 order by id')).rows;
  const fullBytes = Buffer.byteLength(JSON.stringify(rawRows), 'utf8');

  const metaRes = (await db.query('select list_tenants_metadata() as res')).rows[0].res;
  const metaBytes = Buffer.byteLength(JSON.stringify(metaRes), 'utf8');
  const reductionPct = ((1 - metaBytes / fullBytes) * 100).toFixed(2);
  console.log(`BENCH [${label}] 10 tenants w/ 200KB docs: before=${fullBytes} B -> after=${metaBytes} B (-${reductionPct}%)`);

  assert.equal(metaRes.length, 10, 'User 1 must see only their 10 tenants');
  assert.ok(metaBytes < fullBytes * 0.02, 'Metadata payload must be >98% smaller than full payload');

  const t1 = metaRes.find((x) => x.id === preMigrationTenant.id);
  assert.equal(t1.documents.length, 3);
  assert.equal(t1.documents[0].data, undefined);
  assert.equal(t1.documents[0].id, idsAfterBackfill[0]);
  assert.equal(t1.documents[1].hasData, 'false');

  // 6. Strict ID retrieval & index-only protection:
  //    - Valid ID succeeds and preserves extra JSONB metadata.
  //    - WRONG ID with valid index MUST fail with P0002 (no index fallback!).
  //    - Index-only lookup (p_doc_id IS NULL) on a document that has a permanent ID MUST fail with 40001
  //      so stale clients refresh instead of targeting the wrong attachment after deletion/reordering.
  const fetched = (await db.query('select get_tenant_document($1, $2, 0) as doc', [t1.id, idsAfterBackfill[0]])).rows[0].doc;
  assert.equal(fetched.data, bigBase64);
  assert.equal(fetched.uploadedBy, 'owner-1');
  assert.equal(fetched.category, 'kyc');
  assert.equal(t1.documents[0].uploadedBy, 'owner-1', 'list_tenants_metadata must preserve extra metadata');

  await assert.rejects(
    db.query('select get_tenant_document($1, $2, 0)', [t1.id, 'doc_deleted_or_wrong_id']),
    (err) => err.code === 'P0002',
    'Wrong doc_id with valid doc_index must raise P0002 instead of silently returning index 0',
  );

  await assert.rejects(
    db.query('select get_tenant_document($1, null, 2)', [t1.id]),
    (err) => err.code === '40001' && /outdated/.test(err.message),
    'Index-only lookup on a document with permanent ID must raise 40001',
  );

  await assert.rejects(
    db.query('select delete_tenant_document($1, null, $2::timestamptz, 0)', [t1.id, t1.updatedAt]),
    (err) => err.code === '40001' && /outdated/.test(err.message),
    'Index-only delete on a document with permanent ID must raise 40001',
  );

  // 6b. Direct table write protections (anon/authenticated cannot bypass RPCs for documents)
  await assert.rejects(
    db.query(`update tenants set documents = '[]'::jsonb where id = $1`, [t1.id]),
    (err) => err.code === '42501' && /Direct modification/.test(err.message),
    'Direct UPDATE modifying tenants.documents as anon must be rejected with 42501',
  );
  await assert.rejects(
    db.query(
      `insert into tenants(user_id, name, phone, documents) values (1, 'Direct Bypass', '+919999900001', $1::jsonb)`,
      [JSON.stringify([{ name: 'Bad', fileName: 'b.pdf', data: 'not-base64!!!' }])],
    ),
    (err) => err.code === '42501' && /Direct insertion/.test(err.message),
    'Direct INSERT with non-empty documents as anon must be rejected with 42501',
  );

  // 7. Cross-user & unauthenticated security checks
  await db.exec("set app.uid = '2'");
  await assert.rejects(db.query('select get_tenant_document($1, $2, null)', [t1.id, idsAfterBackfill[0]]), /Tenant not found/);
  await assert.rejects(
    db.query('select delete_tenant_document($1, $2, $3::timestamptz, null)', [t1.id, idsAfterBackfill[0], t1.updatedAt]),
    /Tenant not found/,
  );
  await db.exec("set app.uid = ''");
  await assert.rejects(db.query('select list_tenants_metadata()'), /Not authenticated/);
  await assert.rejects(db.query('select get_tenant_document($1, $2, null)', [t1.id, idsAfterBackfill[0]]), /Not authenticated/);
  await db.exec("set app.uid = '1'");

  // 8. Accidental deletion guard & 3VL immunity in update_tenant_and_lease:
  //    - Omitting an existing doc WITHOUT p_removed_doc_ids MUST fail (40001)
  //    - NULL, blank, duplicate, nonexistent, or kept+removed entries in p_removed_doc_ids MUST fail (22023)
  await assert.rejects(
    db.query(
      'select update_tenant_and_lease($1, $2::jsonb, $3::timestamptz, null, null, null, null)',
      [
        t1.id,
        JSON.stringify({
          name: 'Legacy Owner Tenant',
          phone: '+919876543210',
          amenities: [],
          documents: [t1.documents[0], t1.documents[2]], // omitted doc[1] without declaring removal!
        }),
        t1.updatedAt,
      ],
    ),
    (err) => err.code === '40001' && /without explicit deletion/.test(err.message),
  );

  // SQL three-valued logic attack: ARRAY[NULL] MUST NOT bypass explicit deletion!
  await assert.rejects(
    db.query(
      'select update_tenant_and_lease($1, $2::jsonb, $3::timestamptz, null, null, null, ARRAY[NULL]::text[])',
      [
        t1.id,
        JSON.stringify({
          name: 'Legacy Owner Tenant',
          phone: '+919876543210',
          amenities: [],
          documents: [t1.documents[0]],
        }),
        t1.updatedAt,
      ],
    ),
    (err) => err.code === '22023' && /Invalid removed document id/.test(err.message),
  );

  // Blank, duplicate, nonexistent, and kept+removed entries in p_removed_doc_ids MUST be rejected (22023)
  await assert.rejects(
    db.query(
      'select update_tenant_and_lease($1, $2::jsonb, $3::timestamptz, null, null, null, $4::text[])',
      [t1.id, JSON.stringify({ name: 'Legacy Owner Tenant', phone: '+919876543210', amenities: [], documents: t1.documents }), t1.updatedAt, ['   ']],
    ),
    (err) => err.code === '22023' && /Invalid removed document id/.test(err.message),
  );
  await assert.rejects(
    db.query(
      'select update_tenant_and_lease($1, $2::jsonb, $3::timestamptz, null, null, null, $4::text[])',
      [t1.id, JSON.stringify({ name: 'Legacy Owner Tenant', phone: '+919876543210', amenities: [], documents: [t1.documents[1], t1.documents[2]] }), t1.updatedAt, [idsAfterBackfill[0], idsAfterBackfill[0]]],
    ),
    (err) => err.code === '22023' && /Duplicate removed document id/.test(err.message),
  );
  await assert.rejects(
    db.query(
      'select update_tenant_and_lease($1, $2::jsonb, $3::timestamptz, null, null, null, $4::text[])',
      [t1.id, JSON.stringify({ name: 'Legacy Owner Tenant', phone: '+919876543210', amenities: [], documents: t1.documents }), t1.updatedAt, ['doc_does_not_exist']],
    ),
    (err) => err.code === '22023' && /Removed document id not found/.test(err.message),
  );
  await assert.rejects(
    db.query(
      'select update_tenant_and_lease($1, $2::jsonb, $3::timestamptz, null, null, null, $4::text[])',
      [t1.id, JSON.stringify({ name: 'Legacy Owner Tenant', phone: '+919876543210', amenities: [], documents: t1.documents }), t1.updatedAt, [idsAfterBackfill[0]]],
    ),
    (err) => err.code === '22023' && /both kept and removed/.test(err.message),
  );

  // Malformed base64 upload via Edit Tenant MUST be rejected (22023)
  await assert.rejects(
    db.query(
      'select update_tenant_and_lease($1, $2::jsonb, $3::timestamptz, null, null, null, null)',
      [
        t1.id,
        JSON.stringify({
          name: 'Legacy Owner Tenant',
          phone: '+919876543210',
          amenities: [],
          documents: [...t1.documents, { name: 'Bad B64', fileName: 'bad.pdf', data: 'not-valid-base64!!!' }],
        }),
        t1.updatedAt,
      ],
    ),
    (err) => err.code === '22023' && /Invalid base64/.test(err.message),
  );

  // Duplicate IDs and metadata-only stubs without matching existing ID MUST be rejected
  await assert.rejects(
    db.query(
      'select update_tenant_and_lease($1, $2::jsonb, $3::timestamptz, null, null, null, null)',
      [
        t1.id,
        JSON.stringify({
          name: 'Legacy Owner Tenant',
          phone: '+919876543210',
          amenities: [],
          documents: [t1.documents[0], t1.documents[0], t1.documents[1], t1.documents[2]],
        }),
        t1.updatedAt,
      ],
    ),
    (err) => err.code === '22023' && /Duplicate document id/.test(err.message),
  );

  await assert.rejects(
    db.query(
      'select update_tenant_and_lease($1, $2::jsonb, $3::timestamptz, null, null, null, null)',
      [
        t1.id,
        JSON.stringify({
          name: 'Legacy Owner Tenant',
          phone: '+919876543210',
          amenities: [],
          documents: [...t1.documents, { id: 'doc_bogus_stub', name: 'Ghost', fileName: 'g.pdf', hasData: 'true' }],
        }),
        t1.updatedAt,
      ],
    ),
    /Cannot overwrite or submit unloaded document/,
  );

  // Explicit deletion with p_removed_doc_ids + reordering + preserving empty legacy doc works cleanly AND keeps IDs stable
  const newSmallB64 = Buffer.from('hello-pdf-bytes').toString('base64');
  const editExplicit = (await db.query(
    'select update_tenant_and_lease($1, $2::jsonb, $3::timestamptz, null, null, null, $4::text[]) as res',
    [
      t1.id,
      JSON.stringify({
        name: 'Legacy Renamed',
        phone: '+919876543210',
        amenities: [],
        documents: [
          t1.documents[2], // reordered to index 0!
          t1.documents[1], // genuinely empty historical doc preserved!
          { name: 'PAN Card', fileName: 'pan.pdf', type: 'pdf', mime: 'application/pdf', data: newSmallB64 },
        ],
      }),
      t1.updatedAt,
      [idsAfterBackfill[0]], // explicit deletion of Aadhaar
    ],
  )).rows[0].res;
  assert.equal(editExplicit.tenant.documents.length, 3);
  assert.equal(editExplicit.tenant.documents[0].id, idsAfterBackfill[2], 'Reordered doc must keep its exact permanent ID');
  assert.equal(editExplicit.tenant.documents[1].id, idsAfterBackfill[1], 'Empty legacy doc must keep its exact permanent ID');
  assert.equal(editExplicit.tenant.documents[1].hasData, 'false');
  const reorderedDoc = (await db.query('select get_tenant_document($1, $2, null) as doc', [t1.id, idsAfterBackfill[2]])).rows[0].doc;
  assert.equal(reorderedDoc.data, secondBase64);

  // Deleted Aadhaar ID must now raise P0002 (never fall back to index 0!)
  await assert.rejects(
    db.query('select get_tenant_document($1, $2, 0)', [t1.id, idsAfterBackfill[0]]),
    (err) => err.code === 'P0002',
  );

  // 9. add_tenant_documents: reject invalid/empty/non-base64 uploads, verify idempotent lost-response recovery & 23505 mismatch
  await assert.rejects(
    db.query(
      'select add_tenant_documents($1, $2::jsonb, $3::timestamptz, $4)',
      [t1.id, JSON.stringify([{ name: 'Empty Stub', fileName: 'empty.pdf', data: '' }]), editExplicit.tenant.updatedAt, 'upload_key_invalid_1'],
    ),
    (err) => err.code === '22023' && /must include attachment content/.test(err.message),
  );
  await assert.rejects(
    db.query(
      'select add_tenant_documents($1, $2::jsonb, $3::timestamptz, $4)',
      [t1.id, JSON.stringify([{ name: 'Malformed', fileName: 'bad.pdf', data: '%%%invalid%%%' }]), editExplicit.tenant.updatedAt, 'upload_key_invalid_2'],
    ),
    (err) => err.code === '22023' && /Invalid base64/.test(err.message),
  );

  const uploadKey = 'upload_idempotent_key_0001';
  const uploadPayload = [{ name: 'Agreement', fileName: 'agree.pdf', type: 'pdf', mime: 'application/pdf', data: newSmallB64 }];
  const add1 = (await db.query(
    'select add_tenant_documents($1, $2::jsonb, $3::timestamptz, $4) as res',
    [t1.id, JSON.stringify(uploadPayload), editExplicit.tenant.updatedAt, uploadKey],
  )).rows[0].res;
  assert.equal(add1.documents.length, 4);

  // Retry with the SAME request key and ORIGINAL (now-stale!) updatedAt simulates lost-response recovery:
  // MUST return the already-committed tenant with 4 docs (NOT 5!)
  const addRetry = (await db.query(
    'select add_tenant_documents($1, $2::jsonb, $3::timestamptz, $4) as res',
    [t1.id, JSON.stringify(uploadPayload), editExplicit.tenant.updatedAt, uploadKey],
  )).rows[0].res;
  assert.equal(addRetry.documents.length, 4, 'Idempotent retry must NOT duplicate attachments');
  assert.equal(addRetry.documents[3].id, add1.documents[3].id);

  // Reusing the SAME request key with a DIFFERENT payload MUST fail with 23505
  await assert.rejects(
    db.query(
      'select add_tenant_documents($1, $2::jsonb, $3::timestamptz, $4)',
      [
        t1.id,
        JSON.stringify([{ name: 'Different Doc', fileName: 'diff.pdf', type: 'pdf', mime: 'application/pdf', data: newSmallB64 }]),
        add1.updatedAt,
        uploadKey,
      ],
    ),
    (err) => err.code === '23505',
  );

  // 10. Strict delete_tenant_document: wrong ID with valid index MUST raise P0002 (no accidental deletion!)
  await assert.rejects(
    db.query(
      'select delete_tenant_document($1, $2, $3::timestamptz, 0)',
      [t1.id, 'doc_nonexistent_id', add1.updatedAt],
    ),
    (err) => err.code === 'P0002',
  );

  const delRes = (await db.query(
    'select delete_tenant_document($1, $2, $3::timestamptz, null) as res',
    [t1.id, add1.documents[3].id, add1.updatedAt],
  )).rows[0].res;
  assert.equal(delRes.documents.length, 3);

  // 11. Fresh move_in_tenant rejects invalid base64, assigns permanent UUIDs, and returns metadata-only response
  await assert.rejects(
    db.query(
      'select move_in_tenant($1, $2::jsonb, $3::jsonb)',
      [
        'movein_bad_b64_key_0001',
        JSON.stringify({
          name: 'Bad MoveIn',
          phone: '+919876599998',
          documents: [{ name: 'Bad', fileName: 'bad.pdf', data: 'not_valid_base64!' }],
        }),
        JSON.stringify({ flatId: 1, leaseStart: '2026-11-01', leaseEnd: '2027-10-31', monthlyRent: 12000, advanceMonths: 0, securityDeposit: 20000 }),
      ],
    ),
    (err) => err.code === '22023' && /Invalid base64/.test(err.message),
  );

  const mvRes = (await db.query(
    'select move_in_tenant($1, $2::jsonb, $3::jsonb) as res',
    [
      'movein_doc_opt_key_0001',
      JSON.stringify({
        name: 'MoveIn With Doc',
        phone: '+919876599999',
        documents: [{ name: 'MoveIn ID', fileName: 'mid.pdf', type: 'pdf', mime: 'application/pdf', data: bigBase64 }],
      }),
      JSON.stringify({ flatId: 1, leaseStart: '2026-11-01', leaseEnd: '2027-10-31', monthlyRent: 12000, advanceMonths: 0, securityDeposit: 20000 }),
    ],
  )).rows[0].res;
  assert.equal(mvRes.tenant.documents.length, 1);
  assert.match(mvRes.tenant.documents[0].id, /^doc_[0-9a-f]{32}$/);
  assert.equal(mvRes.tenant.documents[0].data, undefined);
  const mvFetched = (await db.query('select get_tenant_document($1, $2, null) as doc', [mvRes.tenant.id, mvRes.tenant.documents[0].id])).rows[0].doc;
  assert.equal(mvFetched.data, bigBase64);

  await db.close();
  console.log(`PASS [${label}]`);
}

(async () => {
  await runSuite('legacy-migrated-schema', { freshInstall: false });
  await runSuite('fresh-install-schema', { freshInstall: true });
  console.log('All document_loading_optimization.sql PGlite tests passed!');
})().catch((err) => {
  console.error(err);
  process.exit(1);
});
