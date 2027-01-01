// Isolated PostgreSQL (PGlite) verification for
// auth_concurrency_ownership_hardening.sql and auth_concurrency_ownership_verify.sql.
const { PGlite } = require('../.dart_tool/rate-db/node_modules/@electric-sql/pglite');
const { pgcrypto } = require('../.dart_tool/rate-db/node_modules/@electric-sql/pglite/dist/contrib/pgcrypto.cjs');
const { readFileSync } = require('node:fs');
const assert = require('node:assert/strict');

async function setToken(db, token) {
  const headers = token ? JSON.stringify({ 'x-app-token': token }) : '{}';
  await db.query(`select set_config('request.headers', $1, false)`, [headers]);
}

async function expectError(fn, expectedCode, label) {
  let caught = null;
  try {
    await fn();
  } catch (e) {
    caught = e;
  }
  assert.ok(caught, `Expected error for: ${label}`);
  assert.equal(
    caught.code,
    expectedCode,
    `${label}: expected SQLSTATE ${expectedCode}, got ${caught.code} (${caught.message})`,
  );
}

async function setupDb() {
  const db = new PGlite({ extensions: { pgcrypto } });
  await db.exec(`
    create schema if not exists extensions;
    create extension if not exists pgcrypto with schema extensions;
    create role anon;
    create role authenticated;
  `);

  const freshSql = readFileSync('supabase_fresh_install.sql', 'utf8')
    .replace(/drop trigger if exists on_auth_user_created on auth\.users;/gi, '')
    .replace(/notify pgrst[^;]*;/gi, '');
  await db.exec(freshSql);

  for (const file of [
    'lease_rates.sql',
    'payment_settlement.sql',
    'atomic_tenant_operations.sql',
    'document_loading_optimization.sql',
    'auth_security_hardening.sql',
    'auth_concurrency_ownership_hardening.sql',
    // Re-apply to verify idempotency.
    'auth_concurrency_ownership_hardening.sql',
  ]) {
    const sql = readFileSync(file, 'utf8').replace(/notify pgrst[^;]*;/gi, '');
    await db.exec(sql);
  }
  return db;
}

async function main() {
  const db = await setupDb();
  await db.exec(`set role anon`);
  await setToken(db, null);

  // 1. Login as seeded admin1, create admin2 and regular user staff1.
  const admin1Login = (await db.query(`select public.app_login('admin', 'admin123') as r`)).rows[0].r;
  assert.equal(admin1Login.ok, true);
  const admin1Token = admin1Login.token;
  const admin1Id = admin1Login.user.id;

  await setToken(db, admin1Token);
  const admin2 = (
    await db.query(`select public.app_admin_create_user('admin2', 'AdminTwo1', 'Admin Two', 'admin') as r`)
  ).rows[0].r;
  const staff1 = (
    await db.query(`select public.app_admin_create_user('staff1', 'StaffOne1', 'Staff One', 'user') as r`)
  ).rows[0].r;

  await setToken(db, null);
  const admin2Token = (await db.query(`select public.app_login('admin2', 'AdminTwo1') as r`)).rows[0].r.token;
  const staff1Token = (await db.query(`select public.app_login('staff1', 'StaffOne1') as r`)).rows[0].r.token;

  // 2. Verify app.require_admin_locked() and app.cleanup_expired_sessions()
  //    are not directly callable by anon.
  await setToken(db, admin1Token);
  await expectError(
    () => db.query(`select app.require_admin_locked()`),
    '42501',
    'app.require_admin_locked() must be revoked from anon',
  );
  await expectError(
    () => db.query(`select app.cleanup_expired_sessions()`),
    '42501',
    'app.cleanup_expired_sessions() must be revoked from anon',
  );

  // Verify out-of-band session cleanup deletes only expired sessions older than retention
  // and leaves active/recent sessions intact.
  await db.exec(`reset role`);
  await db.query(
    `insert into public.app_sessions (user_id, token_hash, expires_at)
     values ($1, 'expired_old_hash_test_1', now() - interval '45 days'),
            ($1, 'expired_recent_hash_test_2', now() - interval '5 days')`,
    [staff1.id],
  );
  const pruned = (await db.query(`select app.cleanup_expired_sessions(interval '30 days', 100) as n`)).rows[0].n;
  assert.equal(Number(pruned), 1, 'Only the 45-day expired session should be pruned');
  const remainingTestSessions = (
    await db.query(
      `select token_hash from public.app_sessions where token_hash in ('expired_old_hash_test_1', 'expired_recent_hash_test_2')`,
    )
  ).rows;
  assert.equal(remainingTestSessions.length, 1);
  assert.equal(remainingTestSessions[0].token_hash, 'expired_recent_hash_test_2');
  await db.exec(`set role anon`);
  await setToken(db, admin1Token);

  // 3. Admin1 disables Admin2 -> Admin2's session is immediately revoked and
  //    Admin2 cannot perform any admin operation.
  await db.query(`select public.app_admin_update_user($1, p_is_active => false)`, [admin2.id]);
  await setToken(db, admin2Token);
  await expectError(
    () => db.query(`select public.app_admin_delete_user($1)`, [staff1.id]),
    '28000',
    'Disabled admin2 must be rejected on delete_user',
  );
  await expectError(
    () => db.query(`select public.app_admin_update_user($1, p_name => 'Nope')`, [staff1.id]),
    '28000',
    'Disabled admin2 must be rejected on update_user',
  );

  // 4. Re-enable Admin2, login again, then Admin1 demotes Admin2 -> Admin2 rejected.
  await setToken(db, admin1Token);
  await db.query(`select public.app_admin_update_user($1, p_is_active => true)`, [admin2.id]);
  await setToken(db, null);
  const admin2TokenB = (await db.query(`select public.app_login('admin2', 'AdminTwo1') as r`)).rows[0].r.token;

  await setToken(db, admin1Token);
  await db.query(`select public.app_admin_update_user($1, p_role => 'user')`, [admin2.id]);
  await setToken(db, admin2TokenB);
  await expectError(
    () => db.query(`select public.app_admin_create_user('rogue1', 'RoguePass1', 'Rogue', 'admin')`),
    '28000',
    'Demoted admin2 session must be revoked',
  );

  // 5. Last active admin protection (admin1 is now the sole active admin).
  await setToken(db, admin1Token);
  await expectError(
    () => db.query(`select public.app_admin_update_user($1, p_is_active => false)`, [admin1Id]),
    '22023',
    'Cannot disable own/last admin account',
  );
  await expectError(
    () => db.query(`select public.app_admin_update_user($1, p_role => 'user')`, [admin1Id]),
    '22023',
    'Cannot demote own/last admin account',
  );
  await expectError(
    () => db.query(`select public.app_admin_delete_user($1)`, [admin1Id]),
    '22023',
    'Cannot delete own/last admin account',
  );

  // Delete inactive/demoted admin2 succeeds cleanly.
  await db.query(`select public.app_admin_delete_user($1)`, [admin2.id]);

  // 6. Payment allocation ownership & payment-to-lease consistency tests!
  // Admin1 creates Building 1 -> Flat 101 -> Move-In Lease L1 -> valid payment + advance via record_rent_payment.
  const b1 = (
    await db.query(
      `insert into public.buildings (user_id, "buildingName") values (app.session_user_id(), 'Tower A') returning id`,
    )
  ).rows[0].id;
  const f1 = (
    await db.query(
      `insert into public.flats (user_id, "buildingId", "flatNumber", status) values (app.session_user_id(), $1, '101', 'vacant') returning id`,
      [b1],
    )
  ).rows[0].id;
  const f1b = (
    await db.query(
      `insert into public.flats (user_id, "buildingId", "flatNumber", status) values (app.session_user_id(), $1, '102', 'vacant') returning id`,
      [b1],
    )
  ).rows[0].id;

  const moveIn1 = (
    await db.query(
      `select public.move_in_tenant(
         'movein_req_key_000000000001',
         jsonb_build_object('name', 'Alice', 'phone', '+919876543210'),
         jsonb_build_object('flatId', $1::bigint, 'leaseStart', '2026-10-01', 'leaseEnd', '2027-09-30', 'monthlyRent', 10000, 'advanceMonths', 0, 'securityDeposit', 20000)
       ) as r`,
      [f1],
    )
  ).rows[0].r;
  const leaseA1 = moveIn1.lease.id;

  const moveIn1b = (
    await db.query(
      `select public.move_in_tenant(
         'movein_req_key_000000000002',
         jsonb_build_object('name', 'Bob', 'phone', '+919876543211'),
         jsonb_build_object('flatId', $1::bigint, 'leaseStart', '2026-10-01', 'leaseEnd', '2027-09-30', 'monthlyRent', 12000, 'advanceMonths', 0, 'securityDeposit', 24000)
       ) as r`,
      [f1b],
    )
  ).rows[0].r;
  const leaseA2 = moveIn1b.lease.id;

  // Record valid payment with excess advance credit via record_rent_payment (must succeed!).
  const pmtRes = await db.query(
    `select * from public.record_lease_payments(
       $1::bigint, '2026-10-01'::text, '{}'::bigint[], '{}'::bigint[],
       jsonb_build_array(jsonb_build_object(
         'leaseId', $1::bigint,
         'month', 10,
         'year', 2026,
         'amount', 10000,
         'amountPaid', 13000,
         'balance', 0,
         'discount', 0,
         'monthlyRent', 10000,
         'advance_credit', 3000,
         'paymentDate', '2026-11-05',
         'paymentMethod', 'UPI',
         'payment_key', 'pmt_req_key_000000000001'
       ))
     )`,
    [leaseA1],
  );
  assert.equal(pmtRes.rows.length, 1);
  const paymentA1Id = pmtRes.rows[0].id;
  const allocsA1 = (
    await db.query(`select * from public.payment_allocations where "paymentId" = $1`, [paymentA1Id])
  ).rows;
  assert.equal(allocsA1.length, 1);
  assert.equal(Number(allocsA1[0].allocatedAmount), 10000);
  const allocA1Id = allocsA1[0].id;

  // As ROLE anon, direct writes to payment_allocations are blocked at privilege layer (42501).
  await expectError(
    () => db.query(
      `insert into public.payment_allocations (user_id, "paymentId", "leaseId", month, year, "allocatedAmount")
       values (app.session_user_id(), $1, $2, 11, 2026, 1000)`,
      [paymentA1Id, leaseA2],
    ),
    '42501',
    'ROLE anon direct INSERT on payment_allocations blocked by privilege layer',
  );

  // As privileged owner (bypassing anon grants, simulating internal/SECURITY DEFINER writes),
  // trg_enforce_row_ownership must still enforce paymentId, leaseId, and payment-to-lease consistency!
  await db.exec(`reset role`);
  await expectError(
    () => db.query(
      `insert into public.payment_allocations (user_id, "paymentId", "leaseId", month, year, "allocatedAmount")
       values ($1, $2, $3, 11, 2026, 1000)`,
      [admin1Id, paymentA1Id, leaseA2],
    ),
    '23514',
    'Same-user payment_allocations INSERT with mismatched leaseId rejected by trigger',
  );

  await expectError(
    () => db.query(
      `update public.payment_allocations set "leaseId" = $1 where id = $2`,
      [leaseA2, allocA1Id],
    ),
    '23514',
    'Same-user payment_allocations UPDATE with mismatched leaseId rejected by trigger',
  );

  // Staff1 creates own building/flat/lease/payment and tests cross-account payment_allocations!
  await db.exec(`set role anon`);
  await setToken(db, staff1Token);
  const b2 = (
    await db.query(
      `insert into public.buildings (user_id, "buildingName") values (app.session_user_id(), 'Tower B') returning id`,
    )
  ).rows[0].id;
  const f2 = (
    await db.query(
      `insert into public.flats (user_id, "buildingId", "flatNumber", status) values (app.session_user_id(), $1, '201', 'vacant') returning id`,
      [b2],
    )
  ).rows[0].id;
  const moveIn2 = (
    await db.query(
      `select public.move_in_tenant(
         'movein_req_key_000000000003',
         jsonb_build_object('name', 'Charlie', 'phone', '+919876543212'),
         jsonb_build_object('flatId', $1::bigint, 'leaseStart', '2026-10-01', 'leaseEnd', '2027-09-30', 'monthlyRent', 9000, 'advanceMonths', 0, 'securityDeposit', 18000)
       ) as r`,
      [f2],
    )
  ).rows[0].r;
  const leaseB1 = moveIn2.lease.id;

  const pmtB = await db.query(
    `select * from public.record_lease_payments(
       $1::bigint, '2026-10-01'::text, '{}'::bigint[], '{}'::bigint[],
       jsonb_build_array(jsonb_build_object(
         'leaseId', $1::bigint,
         'month', 10,
         'year', 2026,
         'amount', 9000,
         'amountPaid', 9000,
         'balance', 0,
         'discount', 0,
         'monthlyRent', 9000,
         'advance_credit', 0,
         'paymentDate', '2026-11-05',
         'paymentMethod', 'Cash',
         'payment_key', 'pmt_req_key_000000000002'
       ))
     )`,
    [leaseB1],
  );
  const paymentB1Id = pmtB.rows[0].id;
  const allocB1Id = (
    await db.query(`select id from public.payment_allocations where "paymentId" = $1`, [paymentB1Id])
  ).rows[0].id;

  // Test trigger-level cross-account enforcement directly as table owner (bypassing RLS/grants).
  await db.exec(`reset role`);
  await expectError(
    () => db.query(
      `insert into public.payment_allocations (user_id, "paymentId", "leaseId", month, year, "allocatedAmount")
       values ($1, $2, $3, 10, 2026, 500)`,
      [staff1.id, paymentB1Id, leaseA1],
    ),
    '42501',
    'Cross-account leaseId on payment_allocations INSERT rejected by trigger',
  );

  await expectError(
    () => db.query(
      `insert into public.payment_allocations (user_id, "paymentId", "leaseId", month, year, "allocatedAmount")
       values ($1, $2, $3, 10, 2026, 500)`,
      [staff1.id, paymentA1Id, leaseB1],
    ),
    '42501',
    'Cross-account paymentId on payment_allocations INSERT rejected by trigger',
  );

  await expectError(
    () => db.query(
      `update public.payment_allocations set "leaseId" = $1 where id = $2`,
      [leaseA1, allocB1Id],
    ),
    '42501',
    'Cross-account leaseId on payment_allocations UPDATE rejected by trigger',
  );

  // 7. Run BOTH read-only verification scripts and assert 100% PASS!
  await db.exec(`reset role`);
  let passCount = 0;
  for (const verifyFile of [
    'auth_security_verify.sql',
    'auth_concurrency_ownership_verify.sql',
  ]) {
    const sql = readFileSync(verifyFile, 'utf8');
    const results = await db.exec(sql);
    for (const res of results) {
      for (const row of res.rows) {
        passCount++;
        assert.equal(
          row.status,
          'PASS',
          `${verifyFile} failed on row: ${JSON.stringify(row)}`,
        );
      }
    }
  }
  console.log(`AUTH_CONCURRENCY_OWNERSHIP_TESTS_PASSED (${passCount} verification checks all PASS)`);
  await db.close();
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
