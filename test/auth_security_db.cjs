// Isolated PostgreSQL (PGlite) verification for auth_security_hardening.sql
// and read-only auth_security_verify.sql.
const { PGlite } = require('../.dart_tool/rate-db/node_modules/@electric-sql/pglite');
const { pgcrypto } = require('../.dart_tool/rate-db/node_modules/@electric-sql/pglite/dist/contrib/pgcrypto.cjs');
const { readFileSync } = require('node:fs');
const assert = require('node:assert/strict');

async function setToken(db, token) {
  const headers = token ? JSON.stringify({ 'x-app-token': token }) : '{}';
  await db.query(`select set_config('request.headers', $1, false)`, [headers]);
}

async function expectError(fn, codeOrPattern, label) {
  let caught = null;
  try {
    await fn();
  } catch (e) {
    caught = e;
  }
  assert.ok(caught, `Expected error for: ${label}`);
  if (typeof codeOrPattern === 'string') {
    assert.equal(
      caught.code,
      codeOrPattern,
      `${label}: expected SQLSTATE ${codeOrPattern}, got ${caught.code} (${caught.message})`,
    );
  } else if (codeOrPattern instanceof RegExp) {
    assert.match(caught.message, codeOrPattern, `${label}: unexpected message`);
  }
}

async function setupDb() {
  const db = new PGlite({ extensions: { pgcrypto } });
  await db.exec(`
    create schema if not exists extensions;
    create extension if not exists pgcrypto with schema extensions;
    create role anon;
    create role authenticated;
  `);

  // Apply fresh install schema (auth + business tables + RLS + seed admin),
  // stripping the Supabase-only `auth.users` trigger drop and `notify pgrst`.
  const freshSql = readFileSync('supabase_fresh_install.sql', 'utf8')
    .replace(/drop trigger if exists on_auth_user_created on auth\.users;/gi, '')
    .replace(/notify pgrst[^;]*;/gi, '');
  await db.exec(freshSql);

  // Apply all subsequent production migrations in order.
  for (const file of [
    'lease_rates.sql',
    'payment_settlement.sql',
    'atomic_tenant_operations.sql',
    'document_loading_optimization.sql',
    'auth_security_hardening.sql',
  ]) {
    const sql = readFileSync(file, 'utf8').replace(/notify pgrst[^;]*;/gi, '');
    await db.exec(sql);
  }

  return db;
}

async function main() {
  const db = await setupDb();

  // 1. Seeded admin login & missing/NULL credential rejection (as role anon).
  await db.exec(`set role anon`);
  await setToken(db, null);

  const nullUserRes = (await db.query(`select public.app_login(null, 'admin123') as r`)).rows[0].r;
  assert.equal(nullUserRes.ok, false);
  assert.equal(nullUserRes.code, 'invalid_request');

  const nullPassRes = (await db.query(`select public.app_login('admin', null) as r`)).rows[0].r;
  assert.equal(nullPassRes.ok, false);
  assert.equal(nullPassRes.code, 'invalid_request');

  const emptyPassRes = (await db.query(`select public.app_login('admin', '') as r`)).rows[0].r;
  assert.equal(emptyPassRes.ok, false);
  assert.equal(emptyPassRes.code, 'invalid_request');

  // Admin logs in on 2 devices.
  const adminLogin1 = (await db.query(`select public.app_login('admin', 'admin123') as r`)).rows[0].r;
  assert.equal(adminLogin1.ok, true);
  assert.equal(adminLogin1.user.mustChangePassword, true);
  const adminToken1 = adminLogin1.token;

  const adminLogin2 = (await db.query(`select public.app_login('admin', 'admin123') as r`)).rows[0].r;
  assert.equal(adminLogin2.ok, true);
  const adminToken2 = adminLogin2.token;

  // 2. NULL-safe current password verification in app_change_password().
  await setToken(db, adminToken1);
  await expectError(
    () => db.query(`select public.app_change_password(null, 'NewSecure1')`),
    '22023',
    'NULL current password must be rejected',
  );
  await expectError(
    () => db.query(`select public.app_change_password('', 'NewSecure1')`),
    '22023',
    'Empty current password must be rejected',
  );
  await expectError(
    () => db.query(`select public.app_change_password('wrongpass1', 'NewSecure1')`),
    '28000',
    'Wrong current password must be rejected',
  );

  // Weak passwords rejected by app.assert_password().
  for (const [badPwd, label] of [
    [null, 'NULL new password'],
    ['   ', 'blank new password'],
    ['Ab12345', '7 chars (<8)'],
    ['abcdefgh', 'letters only'],
    ['12345678', 'digits only'],
    ['A1' + 'x'.repeat(71), '73 ASCII bytes (>72)'],
    ['A1' + 'é'.repeat(36), '74 UTF-8 bytes (>72)'],
  ]) {
    await expectError(
      () => db.query(`select public.app_change_password('admin123', $1)`, [badPwd]),
      '22023',
      `Weak password rejected: ${label}`,
    );
  }

  // Valid password change succeeds, clears must_change_password, revokes device 2, keeps device 1.
  await db.query(`select public.app_change_password('admin123', 'AdminNew123')`);
  const meAfterChange = (await db.query(`select public.app_me() as r`)).rows[0].r;
  assert.equal(meAfterChange.mustChangePassword, false);

  await setToken(db, adminToken2);
  await expectError(
    () => db.query(`select public.app_me()`),
    '28000',
    'Other device session must be revoked after password change',
  );

  // 3. Admin creates disposable regular user (`staff1`), verifies must_change_password = true.
  await setToken(db, adminToken1);
  const createdStaff = (
    await db.query(`select public.app_admin_create_user('staff1', 'TempPass1', 'Staff One', 'user') as r`)
  ).rows[0].r;
  assert.equal(createdStaff.role, 'user');
  assert.equal(createdStaff.must_change_password, true);
  const staffId = createdStaff.id;

  // Verify legacy short password still logs in (existing users not broken).
  await db.exec(`reset role`);
  await db.query(
    `insert into public.app_users (username, password_hash, name, role)
     values ('legacy1', extensions.crypt('short', extensions.gen_salt('bf', 10)), 'Legacy', 'user')`,
  );
  await db.exec(`set role anon`);
  await setToken(db, null);
  const legacyLogin = (await db.query(`select public.app_login('legacy1', 'short') as r`)).rows[0].r;
  assert.equal(legacyLogin.ok, true, 'Existing legacy password must still be accepted by app_login');

  // 4. Five-attempt lockout on staff1 (including parallel Promise.all invocations).
  const wrongResults = await Promise.all([
    db.query(`select public.app_login('staff1', 'WrongPass1') as r`),
    db.query(`select public.app_login('staff1', 'WrongPass2') as r`),
    db.query(`select public.app_login('staff1', 'WrongPass3') as r`),
    db.query(`select public.app_login('staff1', 'WrongPass4') as r`),
    db.query(`select public.app_login('staff1', 'WrongPass5') as r`),
  ]);
  const codes = wrongResults.map((x) => x.rows[0].r.code);
  assert.equal(codes.filter((c) => c === 'locked').length, 1, '5th failed login must lock account');

  const lockedAttempt = (await db.query(`select public.app_login('staff1', 'TempPass1') as r`)).rows[0].r;
  assert.equal(lockedAttempt.ok, false);
  assert.equal(lockedAttempt.code, 'locked');

  // Admin resets staff1 password -> clears lock, sets must_change_password = true.
  await setToken(db, adminToken1);
  const resetRes = (
    await db.query(`select public.app_admin_update_user($1, p_password => 'ResetPass2') as r`, [staffId])
  ).rows[0].r;
  assert.equal(resetRes.must_change_password, true);

  // staff1 logs in cleanly after admin reset.
  await setToken(db, null);
  const staffLogin = (await db.query(`select public.app_login('staff1', 'ResetPass2') as r`)).rows[0].r;
  assert.equal(staffLogin.ok, true);
  assert.equal(staffLogin.user.mustChangePassword, true);
  const staffToken = staffLogin.token;

  // 5. Regular user cannot call any admin RPC.
  await setToken(db, staffToken);
  await expectError(() => db.query(`select * from public.app_admin_list_users()`), '42501', 'list_users blocked for user');
  await expectError(
    () => db.query(`select public.app_admin_create_user('xuser', 'ValidPass1', 'X', 'user')`),
    '42501',
    'create_user blocked for user',
  );
  await expectError(
    () => db.query(`select public.app_admin_update_user(1, p_name => 'Hacked')`),
    '42501',
    'update_user blocked for user',
  );
  await expectError(
    () => db.query(`select public.app_admin_delete_user(1)`),
    '42501',
    'delete_user blocked for user',
  );

  // 6. Cross-user data & FK ownership isolation + TRUNCATE revocation.
  await setToken(db, adminToken1);
  const b1 = (
    await db.query(
      `insert into public.buildings (user_id, "buildingName")
       values (app.session_user_id(), 'Admin Tower') returning id`,
    )
  ).rows[0].id;
  const f1 = (
    await db.query(
      `insert into public.flats (user_id, "buildingId", "flatNumber", status)
       values (app.session_user_id(), $1, '101', 'vacant') returning id`,
      [b1],
    )
  ).rows[0].id;
  const t1 = (
    await db.query(
      `insert into public.tenants (user_id, name, phone)
       values (app.session_user_id(), 'Admin Tenant', '+919876543210') returning id`,
    )
  ).rows[0].id;

  // Switch to staff1: cannot see Admin's rows, cannot TRUNCATE, cannot insert cross-account FK!
  await setToken(db, staffToken);
  assert.equal((await db.query(`select * from public.buildings`)).rows.length, 0);
  assert.equal((await db.query(`select * from public.flats`)).rows.length, 0);
  assert.equal((await db.query(`select * from public.tenants`)).rows.length, 0);

  await expectError(() => db.query(`truncate table public.buildings`), '42501', 'TRUNCATE buildings blocked');
  await expectError(() => db.query(`truncate table public.rent_payments`), '42501', 'TRUNCATE rent_payments blocked');

  await expectError(
    () => db.query(
      `insert into public.flats (user_id, "buildingId", "flatNumber", status)
       values (app.session_user_id(), $1, '999', 'vacant')`,
      [b1],
    ),
    '42501',
    'Cross-account flat->building FK blocked by ownership trigger',
  );

  // Staff creates own building/flat and tries cross-account lease pointing to Admin's tenant.
  const b2 = (
    await db.query(
      `insert into public.buildings (user_id, "buildingName")
       values (app.session_user_id(), 'Staff Tower') returning id`,
    )
  ).rows[0].id;
  const f2 = (
    await db.query(
      `insert into public.flats (user_id, "buildingId", "flatNumber", status)
       values (app.session_user_id(), $1, '201', 'vacant') returning id`,
      [b2],
    )
  ).rows[0].id;
  await expectError(
    () => db.query(
      `insert into public.leases (user_id, "tenantId", "flatId", "leaseStart", "leaseEnd", "monthlyRent")
       values (app.session_user_id(), $1, $2, '2026-01-01', '2026-12-31', 10000)`,
      [t1, f2],
    ),
    '42501',
    'Cross-account lease->tenant FK blocked by ownership trigger',
  );

  // Internal app helpers & auth tables inaccessible to anon.
  await expectError(() => db.query(`select app.request_token_hash()`), '42501', 'request_token_hash revoked');
  await expectError(() => db.query(`select app.require_admin()`), '42501', 'require_admin revoked');
  await expectError(() => db.query(`select app.assert_password('ValidPass1')`), '42501', 'assert_password revoked');
  await expectError(() => db.query(`select * from public.app_users`), '42501', 'app_users revoked');
  await expectError(() => db.query(`select * from public.app_sessions`), '42501', 'app_sessions revoked');
  await expectError(() => db.query(`select * from app.move_in_requests`), '42501', 'move_in_requests revoked');

  // 7. app.session_user_id() independently rejects disabled users even if session row is unrevoked.
  await db.exec(`reset role`);
  await db.query(`update public.app_users set is_active = false where id = $1`, [staffId]);
  await db.exec(`set role anon`);
  await setToken(db, staffToken);
  const uidDisabled = (await db.query(`select app.session_user_id() as uid`)).rows[0].uid;
  assert.equal(uidDisabled, null, 'Disabled user must yield NULL from app.session_user_id()');
  assert.equal((await db.query(`select * from public.buildings`)).rows.length, 0);
  await expectError(() => db.query(`select public.app_me()`), '28000', 'Disabled user rejected by app_me');

  // 8. Expired and revoked sessions rejected.
  await db.exec(`reset role`);
  await db.query(`update public.app_users set is_active = true where id = $1`, [staffId]);
  await db.query(
    `update public.app_sessions set expires_at = now() - interval '1 minute' where user_id = $1`,
    [staffId],
  );
  await db.exec(`set role anon`);
  await setToken(db, staffToken);
  assert.equal((await db.query(`select app.session_user_id() as uid`)).rows[0].uid, null);
  await expectError(() => db.query(`select public.app_me()`), '28000', 'Expired session rejected');

  // Logout revokes active session.
  await setToken(db, adminToken1);
  await db.query(`select public.app_logout()`);
  await expectError(() => db.query(`select public.app_me()`), '28000', 'Revoked session rejected');
  await expectError(() => db.query(`select * from public.app_admin_list_users()`), '28000', 'Revoked admin rejected');

  // 9. Run read-only auth_security_verify.sql and verify EVERY check returns PASS!
  await db.exec(`reset role`);
  const verifySql = readFileSync('auth_security_verify.sql', 'utf8');
  const results = await db.exec(verifySql);
  let totalChecks = 0;
  for (const res of results) {
    for (const row of res.rows) {
      totalChecks++;
      assert.equal(
        row.status,
        'PASS',
        `Verification failed on row: ${JSON.stringify(row)}`,
      );
    }
  }
  assert.ok(totalChecks >= 25, `Expected >=25 verification rows, got ${totalChecks}`);
  console.log(`AUTH_SECURITY_DB_TESTS_PASSED (${totalChecks} verification checks all PASS)`);
  await db.close();
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
