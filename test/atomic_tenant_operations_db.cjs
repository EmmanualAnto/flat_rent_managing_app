// Isolated PostgreSQL (PGlite) verification for atomic_tenant_operations.sql.
// Tests BOTH the migrated legacy schema (advanceMonths DOUBLE PRECISION, nullable updatedAt)
// and the fresh-install schema, on top of lease_rates.sql + payment_settlement.sql.
const { PGlite } = require('../.dart_tool/rate-db/node_modules/@electric-sql/pglite');
const { readFileSync } = require('node:fs');
const assert = require('node:assert/strict');

async function setupDb({ freshInstall = false } = {}) {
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

  // Simulate legacy rows with NULL updatedAt — including a historical moved-out
  // lease with NULL updatedAt while protect_agreement is active!
  if (!freshInstall) {
    await db.exec(`
      insert into tenants(user_id, name, phone, "updatedAt") values (1, 'Legacy Null TS', '+919999900000', null);
      insert into flats(user_id, "buildingId", "flatNumber", status) values (1, 1, '199', 'vacant');
      insert into leases(user_id, "tenantId", "flatId", "leaseStart", "leaseEnd", "monthlyRent", "moveOutDate", "updatedAt")
        values (1, 1, 4, '2025-01-01', '2025-12-31', 10000, '2025-12-31', null);
    `);
  }

  await db.exec(readFileSync('lease_rates.sql', 'utf8'));
  await db.exec(readFileSync('payment_settlement.sql', 'utf8'));
  await db.exec(readFileSync('atomic_tenant_operations.sql', 'utf8'));
  return db;
}

async function runSuite(label, { freshInstall }) {
  const db = await setupDb({ freshInstall });

  // 1. Legacy null updatedAt backfill check
  if (!freshInstall) {
    const legacyRow = (await db.query(`select "updatedAt" from tenants where name = 'Legacy Null TS'`)).rows[0];
    assert.ok(legacyRow.updatedAt !== null, `${label}: legacy NULL updatedAt must be backfilled`);
  }

  // 2. Permission checks: anon/authenticated cannot access app.move_in_requests or app.is_valid_iso_date
  for (const role of ['anon', 'authenticated']) {
    await db.exec(`reset role; set role ${role}`);
    await assert.rejects(db.exec('select * from app.move_in_requests'), /permission/);
    await assert.rejects(db.exec(`select app.is_valid_iso_date('2026-11-01')`), /permission/);
  }

  await db.exec("reset role; set role anon; set app.uid = '1'");

  const moveIn = (key, tenant, lease) =>
    db.query('select move_in_tenant($1, $2::jsonb, $3::jsonb) as res', [
      key,
      JSON.stringify(tenant),
      JSON.stringify(lease),
    ]);

  const edit = (tid, tenant, tAt, lid = null, lease = null, lAt = null) =>
    db.query('select update_tenant_and_lease($1, $2::jsonb, $3::timestamptz, $4, $5::jsonb, $6::timestamptz) as res', [
      tid,
      JSON.stringify(tenant),
      tAt,
      lid,
      lease ? JSON.stringify(lease) : null,
      lAt,
    ]);

  const baseTenant = {
    name: 'Aarav Nair',
    phone: '+919876543210',
    phone2: '',
    ksebNo: 'KSEB-1',
    address: 'Kochi',
    idProof: '',
    documents: [],
    amenities: [],
  };
  const baseLease = {
    flatId: 1,
    leaseStart: '2026-11-01',
    leaseEnd: '2027-10-31',
    monthlyRent: 15000,
    advanceMonths: 1,
    securityDeposit: 30000,
  };

  // 3. Unauthenticated & cross-user authorization checks
  await db.exec("set app.uid = ''");
  await assert.rejects(moveIn('movein_unauth_key_0001', baseTenant, baseLease), /Not authenticated/);
  await db.exec("set app.uid = '2'");
  await assert.rejects(moveIn('movein_other_user_0001', baseTenant, baseLease), /Flat not found/);

  // 4. Validation + full transaction rollback (no orphan tenants on invalid lease fields)
  await db.exec("set app.uid = '1'");
  const countTenantsBefore = Number((await db.query('select count(*) as c from tenants')).rows[0].c);
  await assert.rejects(moveIn('short', baseTenant, baseLease), /Invalid move-in request key/);
  await assert.rejects(moveIn('movein_bad_date_000001', baseTenant, { ...baseLease, leaseStart: '2026-02-30' }), /Invalid lease start/);
  await assert.rejects(moveIn('movein_bad_order_00001', baseTenant, { ...baseLease, leaseEnd: '2026-10-01' }), /precede/);
  await assert.rejects(moveIn('movein_bad_rent_000001', baseTenant, { ...baseLease, monthlyRent: 0 }), /Invalid agreed rent/);
  await assert.rejects(moveIn('movein_bad_adv_0000001', baseTenant, { ...baseLease, advanceMonths: 1.5 }), /Invalid advance months/);
  await assert.rejects(moveIn('movein_bad_dep_0000001', baseTenant, { ...baseLease, securityDeposit: -10 }), /Invalid security deposit/);
  assert.equal(Number((await db.query('select count(*) as c from tenants')).rows[0].c), countTenantsBefore, 'Failed move-ins must roll back completely');
  assert.equal((await db.query('select status from flats where id = 1')).rows[0].status, 'vacant');

  // 5. Valid atomic move-in
  const key1 = 'movein_valid_key_000001';
  const r1 = (await moveIn(key1, baseTenant, baseLease)).rows[0].res;
  assert.equal(r1.tenant.name, 'Aarav Nair');
  assert.equal(Number(r1.lease.monthlyRent), 15000);
  assert.equal(r1.flat.status, 'occupied');
  assert.ok(r1.tenant.updatedAt, 'tenant updatedAt returned');
  assert.ok(r1.lease.updatedAt, 'lease updatedAt returned');

  // 6. Idempotent retry recovery (same key + same payload returns exact same IDs, no duplicate rows)
  const r1Retry = (await moveIn(key1, baseTenant, baseLease)).rows[0].res;
  assert.equal(r1Retry.tenant.id, r1.tenant.id);
  assert.equal(r1Retry.lease.id, r1.lease.id);
  assert.equal(Number((await db.query('select count(*) as c from tenants')).rows[0].c), countTenantsBefore + 1);

  // 7. Key reuse with different payload rejected (23505)
  await assert.rejects(
    moveIn(key1, { ...baseTenant, name: 'Different Name' }, baseLease),
    /Duplicate move-in request key/,
  );

  // 8. Concurrent / duplicate move-in on occupied flat rejected, zero orphan tenants
  await assert.rejects(
    moveIn('movein_occupied_000001', { ...baseTenant, name: 'Second Applicant' }, baseLease),
    /Flat is already occupied/,
  );
  assert.equal(Number((await db.query('select count(*) as c from tenants')).rows[0].c), countTenantsBefore + 1);

  // 9. Mandatory concurrency token on update_tenant_and_lease (NO null bypass!)
  await assert.rejects(
    edit(r1.tenant.id, { ...baseTenant, name: 'Bypass Attempt' }, null),
    /Expected tenant timestamp is required/,
  );
  await assert.rejects(
    edit(r1.tenant.id, { ...baseTenant, name: 'Bypass Lease' }, r1.tenant.updatedAt, r1.lease.id, { securityDeposit: 40000 }, null),
    /Expected lease timestamp is required/,
  );

  // 10. Valid combined atomic edit advances updatedAt monotonically
  const e1 = (await edit(
    r1.tenant.id,
    { ...baseTenant, name: 'Aarav Updated' },
    r1.tenant.updatedAt,
    r1.lease.id,
    { leaseStart: '2026-11-01', leaseEnd: '2027-11-30', advanceMonths: 1, securityDeposit: 45000 },
    r1.lease.updatedAt,
  )).rows[0].res;
  assert.equal(e1.tenant.name, 'Aarav Updated');
  assert.equal(Number(e1.lease.securityDeposit), 45000);
  assert.notEqual(e1.tenant.updatedAt, r1.tenant.updatedAt, 'tenant updatedAt must advance');
  assert.notEqual(e1.lease.updatedAt, r1.lease.updatedAt, 'lease updatedAt must advance');

  // 11. Stale edit rejection (old tenant OR old lease timestamp -> 40001, zero partial update!)
  await assert.rejects(
    edit(
      r1.tenant.id,
      { ...baseTenant, name: 'Stale Overwrite' },
      r1.tenant.updatedAt,
      r1.lease.id,
      { securityDeposit: 99999 },
      e1.lease.updatedAt,
    ),
    /modified in another session/,
  );
  await assert.rejects(
    edit(
      r1.tenant.id,
      { ...baseTenant, name: 'Stale Lease Overwrite' },
      e1.tenant.updatedAt,
      r1.lease.id,
      { securityDeposit: 99999 },
      r1.lease.updatedAt,
    ),
    /modified in another session/,
  );
  // Confirm zero partial update occurred
  assert.equal((await db.query('select name from tenants where id = $1', [r1.tenant.id])).rows[0].name, 'Aarav Updated');
  assert.equal(Number((await db.query('select "securityDeposit" from leases where id = $1', [r1.lease.id])).rows[0].securityDeposit), 45000);

  // 12. Unauthorized user 2 cannot edit user 1's tenant/lease
  await db.exec("set app.uid = '2'");
  await assert.rejects(
    edit(r1.tenant.id, { ...baseTenant, name: 'Hacked' }, e1.tenant.updatedAt, r1.lease.id, { securityDeposit: 1 }, e1.lease.updatedAt),
    /Lease not found/,
  );
  await db.exec("set app.uid = '1'");

  // 13. Financial protection: after a payment is recorded, altering leaseStart in update_tenant_and_lease
  //     is rejected by protect_agreement AND tenant name edit rolls back atomically!
  const payItem = [{
    leaseId: r1.lease.id,
    monthlyRent: 15000,
    year: 2026,
    month: 12,
    amount: 15000,
    amountPaid: 15000,
    balance: 0,
    status: 'paid',
    settled: true,
    discount: 0,
    paymentDate: '2026-12-05',
    paymentMethod: 'UPI',
    payment_key: 'atomic_test_payment_key_01',
    advance_credit: 0,
  }];
  await db.query("select * from record_lease_payments($1, '2026-11-01', '{}', '{}', $2::jsonb)", [
    r1.lease.id,
    JSON.stringify(payItem),
  ]);
  await assert.rejects(
    edit(
      r1.tenant.id,
      { ...baseTenant, name: 'Should Roll Back' },
      e1.tenant.updatedAt,
      r1.lease.id,
      { leaseStart: '2026-10-01', leaseEnd: '2027-11-30', advanceMonths: 1, securityDeposit: 45000 },
      e1.lease.updatedAt,
    ),
    /Cannot rewrite lease agreement/,
  );
  assert.equal((await db.query('select name from tenants where id = $1', [r1.tenant.id])).rows[0].name, 'Aarav Updated', 'Tenant edit must roll back when lease trigger rejects');

  // 14. Deleted-record idempotency retention: move in flat 2, then delete lease & tenant;
  //     replaying the old request key MUST be rejected and NEVER recreate deleted records!
  const key2 = 'movein_delete_replay_001';
  const r2 = (await moveIn(key2, { ...baseTenant, name: 'Temp Tenant' }, { ...baseLease, flatId: 2 })).rows[0].res;
  await db.exec('reset role');
  await db.query('delete from leases where id = $1', [r2.lease.id]);
  await db.query('delete from tenants where id = $1', [r2.tenant.id]);
  await db.query("update flats set status = 'vacant' where id = 2");
  await db.exec("set role anon; set app.uid = '1'");

  const countBeforeReplay = Number((await db.query('select count(*) as c from tenants')).rows[0].c);
  await assert.rejects(
    moveIn(key2, { ...baseTenant, name: 'Temp Tenant' }, { ...baseLease, flatId: 2 }),
    /later deleted/,
  );
  assert.equal(Number((await db.query('select count(*) as c from tenants')).rows[0].c), countBeforeReplay, 'Replay after deletion must NEVER recreate deleted tenant');
  assert.equal((await db.query('select status from flats where id = 2')).rows[0].status, 'vacant');

  await db.close();
  console.log(`PASS [${label}]`);
}

(async () => {
  await runSuite('legacy-migrated-schema', { freshInstall: false });
  await runSuite('fresh-install-schema', { freshInstall: true });
  console.log('All atomic_tenant_operations.sql PGlite tests passed!');
})().catch((err) => {
  console.error(err);
  process.exit(1);
});
