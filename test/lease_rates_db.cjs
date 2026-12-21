// Run from repo root after installing PGlite in .dart_tool/rate-db.
const {PGlite}=require('../.dart_tool/rate-db/node_modules/@electric-sql/pglite');
const {readFileSync}=require('node:fs');
const assert=require('node:assert/strict');

// Matches production Supabase column types (supabase_schema.legacy.sql + supabase_2_migrate.sql)
// where leases."advanceMonths" is DOUBLE PRECISION and legacy numeric/text columns are nullable.
async function setupDb({ freshInstall = false } = {}) {
 const db=new PGlite();
 const schema=readFileSync('supabase_fresh_install.sql','utf8');
 let tablesSql;
 if (freshInstall) {
  tablesSql = schema.slice(schema.indexOf('create table if not exists public.buildings'),schema.indexOf('-- Indexes for RLS'));
 } else {
  const legacy=readFileSync('supabase_schema.legacy.sql','utf8');
  tablesSql = legacy
    .slice(legacy.indexOf('CREATE TABLE IF NOT EXISTS public.buildings'), legacy.indexOf('-- Indices'))
    .replaceAll('user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE', 'user_id BIGINT NOT NULL REFERENCES public.app_users(id) ON DELETE CASCADE');
 }
 await db.exec(`create role anon; create role authenticated; create schema app;
 create table app_users(id bigint primary key);
 create function app.session_user_id() returns bigint language sql as $$ select nullif(current_setting('app.uid', true), '')::bigint $$;
 set app.uid='1';
 ${tablesSql}
 insert into app_users values (1),(2);
 insert into buildings(user_id,"buildingName") values(1,'Test'),(2,'User2 Bldg');
 insert into flats(user_id,"buildingId","flatNumber") values(1,1,'101'),(2,2,'201');
 insert into tenants(user_id,name,phone) values(1,'A','123'),(2,'B','456');
 insert into leases(user_id,"tenantId","flatId","leaseStart","leaseEnd","monthlyRent") values(1,1,1,'2026-11-01','2099-01-01',15000);
 insert into leases(user_id,"tenantId","flatId","leaseStart","leaseEnd","monthlyRent") values(2,2,2,'2026-11-01','2099-01-01',10000);
 grant all on rent_payments,payment_allocations to anon,authenticated;`);
 return db;
}

(async()=>{
 // --- 1. Main migration, settlement, retry recovery, move-out, advanceMonths & auth ---
 const db=await setupDb();
 await db.exec(readFileSync('lease_rates_preflight.sql','utf8'));
 await db.exec(readFileSync('lease_rates.sql','utf8'));
 await db.exec('set role anon');
 const change=(rates,paid,old,date,price,lid=1,start='2026-11-01')=>
   db.query("select * from change_lease_rate($1,$2,$3,$4,$5,$6,$7)",[lid,start,rates,paid,old,date,price]);
 const item={leaseId:1,monthlyRent:17000,year:2090,month:2,amount:17000,amountPaid:500,balance:16500,status:'partial',settled:false,discount:0,paymentDate:'2026-12-01',paymentMethod:'Cash'};
 const save=(rows,rates=[1])=>db.query("select * from record_lease_payments(1,'2026-11-01',$1,'{}',$2)",[rates,JSON.stringify(rows)]);

 // Scheduled rent increase & concurrent rent change rejection (stale snapshot).
 await change([],[],null,'2090-02-01',17000);
 await assert.rejects(change([],[],null,'2090-03-01',20000),/Refresh/);
 await assert.rejects(change([1],[],null,'2090-02-01',20000),/Duplicate/);
 // Concurrent payment with stale rate snapshot rejected.
 await assert.rejects(save([item],[]),/Refresh/);
 await assert.rejects(save([item,item]),/Outstanding/);
 const payment=(await save([item])).rows[0];
 assert.equal(Number(payment.monthlyRent),17000);
 await assert.rejects(save([item]),/Refresh/);
 await assert.rejects(change([1],[payment.id],1,null,null),/payment/);

 // Direct-write restrictions for anon and authenticated on all financial tables.
 for (const role of ['anon', 'authenticated']) {
  await db.exec(`reset role; set role ${role}`);
  await assert.rejects(db.exec('delete from rent_payments'),/permission/);
  await assert.rejects(db.exec(`insert into rent_payments(user_id,"leaseId",month,year,"paymentDate") values(1,1,11,2026,'2026-11-01')`),/permission/);
  await assert.rejects(db.exec('update rent_payments set amount=0'),/permission/);
  await assert.rejects(db.exec('delete from payment_allocations'),/permission/);
  await assert.rejects(db.exec(`insert into payment_allocations(user_id,"paymentId","leaseId",month,year,"allocatedAmount") values(1,1,1,11,2026,100)`),/permission/);
  await assert.rejects(db.exec(`insert into lease_rates(lease_id,user_id,effective,amount) values(1,1,'2091-01-01',16000)`),/permission/);
  await assert.rejects(db.exec('update lease_rates set amount=1'),/permission/);
  await assert.rejects(db.exec('delete from lease_rates'),/permission/);
 }

 // Apply payment_settlement.sql on top of lease_rates.sql.
 await db.exec('reset role');
 await db.exec(readFileSync('payment_settlement.sql','utf8'));
 await db.exec('set role anon');
 const ids=[payment.id];
 const record=(rows,snapshot=ids,lid=1,start='2026-11-01',rates=[1])=>
   db.query("select * from record_lease_payments($1,$2,$3,$4,$5)",[lid,start,rates,snapshot,JSON.stringify(rows)]);

 // Partial payment, concurrent collection with stale snapshot, and retry recovery.
 const december={...item,monthlyRent:15000,year:2026,month:12,amount:15000,amountPaid:4000,balance:11000,payment_key:'december-first-payment',advance_credit:0};
 // paymentDate & paymentMethod validation in record_lease_payments.
 await assert.rejects(record([{...december,paymentDate:null,payment_key:'bad-date-null-test-key'}],ids),/Invalid payment date or method/);
 await assert.rejects(record([{...december,paymentDate:'',payment_key:'bad-date-empty-test-key'}],ids),/Invalid payment date or method/);
 await assert.rejects(record([{...december,paymentDate:'0000-01-01',payment_key:'bad-date-yr0-test-key'}],ids),/Invalid payment date or method/);
 await assert.rejects(record([{...december,paymentDate:'2026-02-30',payment_key:'bad-date-feb30-test-key'}],ids),/Invalid payment date or method/);
 await assert.rejects(record([{...december,paymentMethod:null,payment_key:'bad-method-null-test-key'}],ids),/Invalid payment date or method/);
 await assert.rejects(record([{...december,paymentMethod:'   ',payment_key:'bad-method-blank-test-key'}],ids),/Invalid payment date or method/);
 // New lease insert with fractional advanceMonths is rejected by protect_agreement.
 await db.exec('reset role');
 await assert.rejects(db.exec(`insert into leases(user_id,"tenantId","flatId","leaseStart","leaseEnd","monthlyRent","advanceMonths") values(1,1,1,'2027-01-01','2027-12-31',10000,1.5)`),/Invalid advance months/);
 await db.exec('set role anon');
 const stale=[...ids];
 const first=(await record([december],stale)).rows[0];
 ids.push(first.id);

 // Retry recovery: lost response retry with original stale snapshot & exact payload returns existing row.
 const recovered=(await record([december],stale)).rows;
 assert.equal(recovered.length,1);
 assert.equal(recovered[0].id,first.id);

 // Reusing payment_key for a different payload (any financial field) MUST be rejected.
 await assert.rejects(record([{...december,amountPaid:4001,balance:10999}],stale),/Duplicate payment request key/);
 await assert.rejects(record([{...december,amount:14999,balance:10999}],stale),/Duplicate payment request key/);
 await assert.rejects(record([{...december,discount:100,amount:14900,balance:10900}],stale),/Duplicate payment request key/);
 await assert.rejects(record([{...december,advance_credit:100}],stale),/Duplicate payment request key/);
 await assert.rejects(record([{...december,monthlyRent:16000}],stale),/Duplicate payment request key/);
 await assert.rejects(record([{...december,month:11}],stale),/Duplicate payment request key/);
 await assert.rejects(record([{...december,year:2027}],stale),/Duplicate payment request key/);
 await assert.rejects(record([{...december,paymentMethod:'UPI'}],stale),/Duplicate payment request key/);
 await assert.rejects(record([{...december,paymentDate:'2026-12-02'}],stale),/Duplicate payment request key/);

 const second={...december,amount:11000,amountPaid:11000,balance:0,payment_key:'december-second-payment'};
 // Concurrent collection using stale snapshot with a new payment key rejected.
 await assert.rejects(record([second],stale),/Refresh/);
 await assert.rejects(record([{...second,payment_key:first.payment_key}]),/Duplicate/);
 ids.push((await record([second])).rows[0].id);

 // Advance credit validation & retry recovery on advance-only topup.
 const extra={...second,amount:0,amountPaid:3000,payment_key:'separate-advance-payment'};
 await assert.rejects(record([extra]),/advance/);
 await assert.rejects(record([{...extra,amountPaid:0}]),/Invalid/);
 const topup={...extra,advance_credit:3000};
 const beforeTopup=[...ids];
 const topupRow=(await record([topup],beforeTopup)).rows[0];
 ids.push(topupRow.id);
 // Exact-payload retry recovers existing topup row without creating a duplicate.
 const recoveredTopup=(await record([topup],beforeTopup)).rows;
 assert.equal(recoveredTopup.length,1);
 assert.equal(recoveredTopup[0].id,topupRow.id);
 // Different payload with topup key rejected.
 await assert.rejects(record([{...topup,amountPaid:3500,advance_credit:3500}]),/Duplicate/);

 // Carry forward into Jan 2027 (15000 - 3000 credit = 12000), discount + advance in Feb 2027.
 const january={...second,month:1,year:2027,amount:12000,amountPaid:12000,payment_key:'january-after-advance'};
 const february={...january,month:2,payment_key:'february-wrong-amount'};
 await assert.rejects(record([january,february]),/Balance/);
 ids.push((await record([january])).rows[0].id);
 const split={...february,amount:13000,discount:2000,amountPaid:16000,advance_credit:3000};
 ids.push((await record([split])).rows[0].id);

 // Verify allocations & row count (no duplicates created by retries).
 await db.exec('reset role');
 const allocations=(await db.query('select "allocatedAmount" as value from payment_allocations order by id')).rows;
 assert.deepEqual(allocations.map(r=>Number(r.value)),[4000,11000,12000,13000]);
 assert.equal((await db.query('select count(*)::int as n from rent_payments')).rows[0].n,ids.length);

 // --- 2. Two-user isolation & unauthorized / unauthenticated requests ---
 await db.exec("set role anon; set app.uid='2'");
 await assert.rejects(change([1],ids,null,'2091-01-01',10000),/no rows/);
 await assert.rejects(record([{...january,month:3,payment_key:'user2-steal-user1-lease'}],ids),/no rows/);
 assert.equal((await db.query('select * from lease_rates')).rows.length,0);
 // User 2 can operate independently on their own lease (id=2).
 const u2Pay={leaseId:2,monthlyRent:10000,year:2026,month:11,amount:10000,amountPaid:10000,balance:0,status:'paid',settled:false,discount:0,paymentDate:'2026-11-05',paymentMethod:'UPI',payment_key:'user2-own-nov-payment',advance_credit:0};
 const u2Saved=(await record([u2Pay],[],2,'2026-11-01',[])).rows[0];
 assert.equal(Number(u2Saved.amountPaid),10000);
 // Unauthenticated session (app.uid cleared) rejected on all financial RPCs.
 await db.exec("set app.uid=''");
 await assert.rejects(change([1],ids,null,'2091-01-01',10000),/Not authenticated/);
 await assert.rejects(record([u2Pay],[],2,'2026-11-01',[]),/Not authenticated/);
 await assert.rejects(db.query('select ack_lease_rates(array[1]::bigint[])'),/Not authenticated/);
 assert.equal((await db.query('select * from lease_rates')).rows.length,0);

 // --- 3. Moved-out tenant settlement vs post-move-out blocks ---
 await db.exec("reset role; set app.uid='1'");
 await assert.rejects(db.exec('update leases set "monthlyRent"=1 where id=1'),/rewrite/);
 await assert.rejects(db.exec('update leases set "advanceMonths"=1 where id=1'),/rewrite/);
 // Move out lease 1 on 2027-03-15. Nov 2026 (15000) is still unpaid; Mar 2027 has 3000 carry -> 12000 due.
 await db.exec(`update leases set "moveOutDate"='2027-03-15' where id=1`);
 assert.equal((await db.query('select status from flats where id=1')).rows[0].status,'vacant');
 await db.exec('set role anon');
 // Rent change after move-out MUST be rejected.
 await assert.rejects(change([1],ids,null,'2027-04-01',18000),/ended/);
 // Post-move-out period (Apr 2027) MUST be rejected.
 const aprAfterMoveOut={...january,month:4,year:2027,amount:15000,amountPaid:15000,balance:0,payment_key:'april-after-move-out-rej',advance_credit:0};
 await assert.rejects(record([aprAfterMoveOut]),/after move-out/);
 // Overpayment / extra advance collection after move-out MUST be rejected.
 const marOverpay={...january,month:3,year:2027,amount:12000,amountPaid:15000,balance:0,payment_key:'march-moveout-overpay-rej',advance_credit:3000};
 await assert.rejects(record([marOverpay]),/advance payment after move-out/);
 // Advance-only collection on already-settled month after move-out MUST be rejected.
 const decExtraAfterMoveOut={...december,amount:0,amountPaid:1000,balance:0,payment_key:'dec-moveout-advance-rej',advance_credit:1000};
 await assert.rejects(record([decExtraAfterMoveOut]),/advance payment after move-out/);
 // Settling legitimate unpaid historical months (Nov 2026 + Mar 2027) on moved-out lease SUCCEEDS!
 const novArrear={...december,month:11,year:2026,amount:14000,discount:1000,amountPaid:14000,balance:0,payment_key:'nov-moveout-settlement',advance_credit:0};
 const marFinal={...january,month:3,year:2027,amount:12000,discount:0,amountPaid:12000,balance:0,payment_key:'mar-moveout-settlement',advance_credit:0};
 const beforeMoveOutSettle=[...ids];
 const settledMoveOut=(await record([novArrear,marFinal],beforeMoveOutSettle)).rows;
 assert.equal(settledMoveOut.length,2);
 ids.push(...settledMoveOut.map(r=>r.id));
 // Multi-row batch retry recovery also works!
 const recoveredBatch=(await record([novArrear,marFinal],beforeMoveOutSettle)).rows;
 assert.deepEqual(recoveredBatch.map(r=>r.id),settledMoveOut.map(r=>r.id));

 // --- 4. Move-in advanceMonths included once; securityDeposit kept separate ---
 await db.exec('reset role');
 const advLeaseId=(await db.query(`insert into leases(user_id,"tenantId","flatId","leaseStart","leaseEnd","monthlyRent","advanceMonths","securityDeposit")
   values(1,1,1,'2027-04-01','2099-01-01',9000,2,50000) returning id`)).rows[0].id;
 assert.equal((await db.query('select status from flats where id=1')).rows[0].status,'occupied');
 // New lease has advanceMonths=2 (18000 opening advance) and securityDeposit=50000 (separate).
 const carryApr=Number((await db.query(`select app.carry(l,'2027-04-01') as c from leases l where id=$1`,[advLeaseId])).rows[0].c);
 const carryMay=Number((await db.query(`select app.carry(l,'2027-05-01') as c from leases l where id=$1`,[advLeaseId])).rows[0].c);
 const carryJun=Number((await db.query(`select app.carry(l,'2027-06-01') as c from leases l where id=$1`,[advLeaseId])).rows[0].c);
 assert.equal(carryApr,18000);
 assert.equal(carryMay,9000);
 assert.equal(carryJun,0); // Security deposit of 50000 is NOT included.
 // Ack check + User 2 cannot ack User 1's rate.
 const advRateId=(await db.query(`insert into lease_rates(lease_id,user_id,effective,amount) values($1,1,'2020-01-01',8200) returning id`,[advLeaseId])).rows[0].id;
 await db.exec(`set role anon; set app.uid='2'`);
 await assert.rejects(db.query('select ack_lease_rates(array[$1]::bigint[])',[advRateId]),/Refresh/);
 await db.exec(`set app.uid='1'`);
 await db.query('select ack_lease_rates(array[$1]::bigint[])',[advRateId]);
 assert.equal((await db.query('select acknowledged from lease_rates where id=$1',[advRateId])).rows[0].acknowledged,true);

 // Month 3 (June 2027) on advLease: advance covered Apr (8200) + May (8200) = 16400 -> 1600 carry enters Jun -> due = 8200 - 1600 = 6600!
 await assert.rejects(db.query(`select app.carry(l,'2027-06-01') from leases l where id=$1`,[advLeaseId]),/permission/);
 await db.exec('reset role');
 const junCarryWithRate=Number((await db.query(`select app.carry(l,'2027-06-01') as c from leases l where id=$1`,[advLeaseId])).rows[0].c);
 assert.equal(junCarryWithRate,1600);
 await db.exec(`set role anon; set app.uid='1'`);
 const junPay={leaseId:advLeaseId,monthlyRent:8200,year:2027,month:6,amount:6600,amountPaid:6600,balance:0,status:'paid',settled:false,discount:0,paymentDate:'2027-06-05',paymentMethod:'Cash',payment_key:'lease3-june-after-movein-adv',advance_credit:0};
 const junSaved=(await record([junPay],[],advLeaseId,'2027-04-01',[advRateId])).rows[0];
 assert.equal(Number(junSaved.amountPaid),6600);
 await db.close();

 // --- 5. Read-only preflight audit exception-safety on production-typed schema with deliberately malformed records ---
 const dirty=await setupDb(); // production double precision advanceMonths, no legacy check constraints
 await dirty.exec(`
  -- Valid leap-year lease (2024-02-29) must NOT be flagged by date check
  insert into leases(user_id,"tenantId","flatId","leaseStart","leaseEnd","monthlyRent") values(1,1,1,'2024-02-29','2025-02-28',15000);
  -- Deliberately malformed dates: nonnumeric, year-0000, impossible calendar dates, end < start, moveOut < start
  insert into leases(user_id,"tenantId","flatId","leaseStart","leaseEnd","monthlyRent") values(1,1,1,'not-a-date','2026-12-31',10000);
  insert into leases(user_id,"tenantId","flatId","leaseStart","leaseEnd","monthlyRent") values(1,1,1,'abcd-ef-gh','2026-04-31',10000);
  insert into leases(user_id,"tenantId","flatId","leaseStart","leaseEnd","monthlyRent") values(1,1,1,'0000-01-01','2026-12-31',10000);
  insert into leases(user_id,"tenantId","flatId","leaseStart","leaseEnd","monthlyRent") values(1,1,1,'2026-01-01','0000-02-29',10000);
  insert into leases(user_id,"tenantId","flatId","leaseStart","leaseEnd","monthlyRent","moveOutDate") values(1,1,1,'2026-01-01','2026-12-31',10000,'0000-01-01');
  insert into leases(user_id,"tenantId","flatId","leaseStart","leaseEnd","monthlyRent") values(1,1,1,'2026-02-29','2026-12-31',10000);
  insert into leases(user_id,"tenantId","flatId","leaseStart","leaseEnd","monthlyRent") values(1,1,1,'2026-02-31','2026-12-31',10000);
  insert into leases(user_id,"tenantId","flatId","leaseStart","leaseEnd","monthlyRent") values(1,1,1,'2026-10-01','2026-09-01',10000);
  insert into leases(user_id,"tenantId","flatId","leaseStart","leaseEnd","monthlyRent","moveOutDate") values(1,1,1,'2026-10-01','2027-10-01',10000,'2026-09-15');
  insert into leases(user_id,"tenantId","flatId","leaseStart","leaseEnd","monthlyRent","moveOutDate") values(1,1,1,'2026-10-01','2027-10-01',10000,'bad-moveout');
  -- Invalid rents (0, >2dp precision, NaN, Infinity) and advanceMonths reconciliation cases (whole, duplicate, fractional)
  insert into leases(user_id,"tenantId","flatId","leaseStart","leaseEnd","monthlyRent") values(1,1,1,'2026-01-01','2026-12-31',0);
  insert into leases(user_id,"tenantId","flatId","leaseStart","leaseEnd","monthlyRent") values(1,1,1,'2026-01-01','2026-12-31',10000.123);
  insert into leases(user_id,"tenantId","flatId","leaseStart","leaseEnd","monthlyRent") values(1,1,1,'2026-01-01','2026-12-31','NaN'::float8);
  insert into leases(user_id,"tenantId","flatId","leaseStart","leaseEnd","monthlyRent") values(1,1,1,'2026-01-01','2026-12-31','Infinity'::float8);
  insert into leases(user_id,"tenantId","flatId","leaseStart","leaseEnd","monthlyRent","advanceMonths","securityDeposit") values(1,1,1,'2026-01-01','2026-12-31',10000,2,20000);
  insert into leases(user_id,"tenantId","flatId","leaseStart","leaseEnd","monthlyRent","advanceMonths","securityDeposit") values(1,1,1,'2026-01-01','2026-12-31',10000,2,20000);
  insert into leases(user_id,"tenantId","flatId","leaseStart","leaseEnd","monthlyRent","advanceMonths","securityDeposit") values(1,1,1,'2026-01-01','2026-12-31',10000,1.5,20000);
  -- Ownership inconsistency (lease user 1 pointing to tenant user 2)
  insert into leases(user_id,"tenantId","flatId","leaseStart","leaseEnd","monthlyRent") values(1,2,1,'2026-01-01','2026-12-31',10000);
  -- Malformed payments: invalid month (0, 13), out-of-range year (0, 100000), year-0000 paymentDate, malformed paymentDate, overpayment, plus early payment on second whole advanceMonths lease
  insert into rent_payments(user_id,"leaseId",month,year,amount,"amountPaid",balance,"paymentDate","paymentMethod",status)
    values(1,1,11,2026,15000,18000,-3000,'2026-11-05','Cash','paid'),
          (1,1,13,2026,15000,15000,0,'2026-11-05','Cash','paid'),
          (1,1,0,2026,15000,15000,0,'2026-11-05','Cash','paid'),
          (1,1,1,100000,15000,15000,0,'2026-11-05','Cash','paid'),
          (1,1,1,2026,15000,15000,0,'0000-01-01','Cash','paid'),
          (1,1,1,2026,15000,15000,0,'2026-02-30','Cash','paid'),
          (1,1,1,2026,15000,15000,0,'not-a-date','Cash','paid'),
          (1,(select max(id) from leases where "advanceMonths"=2),1,2026,10000,10000,0,'2026-01-05','Cash','paid');
  -- Invalid & mismatched allocations (0, NaN, mismatched period/lease/owner, exceeds amountPaid)
  insert into payment_allocations(user_id,"paymentId","leaseId",month,year,"allocatedAmount")
    values(1,1,1,11,2026,0),(1,1,1,11,2026,'NaN'::float8),(1,1,1,12,2026,20000),(2,1,2,11,2026,1000);
 `);
 const beforeCounts=(await dirty.query(`select (select count(*) from leases)::int as l, (select count(*) from rent_payments)::int as p, (select count(*) from payment_allocations)::int as a`)).rows[0];
 const preflightSql=readFileSync('lease_rates_preflight.sql','utf8');
 const preflightResults=await dirty.exec(preflightSql);
 // Verify all 9 audit queries ran without throwing on any malformed record and detected every anomaly.
 assert.equal(preflightResults.length,9);
 assert.equal(preflightResults[0].rows.length,10,'Preflight must flag all 10 invalid-date leases (incl. year-0000) and NOT the valid leap-year lease');
 assert.ok(preflightResults[1].rows.some(r=>/Fractional advanceMonths/.test(r.review_flag)),'Query 2 must flag fractional advanceMonths');
 assert.ok(preflightResults[1].rows.length>=5,'Preflight must detect 0, >2dp, NaN, Infinity rents, and fractional advanceMonths');
 assert.ok(preflightResults[2].rows.length>=2,'Preflight must detect ownership inconsistencies & duplicate active leases');
 assert.ok(preflightResults[3].rows.length>=7,'Preflight must detect invalid months, out-of-range years, year-0000/malformed paymentDates, and overpayments');
 assert.ok(preflightResults[4].rows.length>=1,'Preflight must detect monthly aggregates exceeding agreement rent');
 assert.equal(preflightResults[5].rows.length,3,'Preflight Query 6 must flag whole, duplicate, and fractional advanceMonths leases');
 assert.match(preflightResults[5].rows[0].review_flag,/Verify advanceMonths/);
 assert.match(preflightResults[5].rows[1].review_flag,/Possible duplicate advance/);
 assert.match(preflightResults[5].rows[2].review_flag,/Fractional advanceMonths/);
 assert.ok(preflightResults[6].rows.length>=4,'Preflight must detect 0, NaN, and mismatched allocations');
 assert.ok(preflightResults[7].rows.length>=1,'Preflight must detect allocated total exceeding amountPaid');
 assert.ok(preflightResults[8].rows.length>=1,'Preflight must list existing external allocations');
 const afterCounts=(await dirty.query(`select (select count(*) from leases)::int as l, (select count(*) from rent_payments)::int as p, (select count(*) from payment_allocations)::int as a`)).rows[0];
 assert.deepEqual(afterCounts,beforeCounts,'Preflight must be strictly read-only');
 await dirty.close();

 // Also verify all 9 preflight queries + migrations succeed on fresh-install schema (integer advanceMonths).
 const fresh=await setupDb({ freshInstall: true });
 await fresh.exec(`insert into leases(user_id,"tenantId","flatId","leaseStart","leaseEnd","monthlyRent","advanceMonths") values(1,1,1,'2026-01-01','2026-12-31',10000,2)`);
 const freshPreflight=await fresh.exec(preflightSql);
 assert.equal(freshPreflight.length,9);
 await fresh.exec(readFileSync('lease_rates.sql','utf8'));
 await fresh.exec(readFileSync('payment_settlement.sql','utf8'));
 await fresh.close();

 // --- 6. Upgrade compatibility: original lease_rates.sql -> payment_settlement.sql ---
 const upg=await setupDb();
 await upg.exec(readFileSync('lease_rates.sql','utf8'));
 // Simulate an already-installed ORIGINAL lease_rates.sql (old protect_agreement, old lock_agreement,
 // old change_lease_rate without moveOut guard, old ack_lease_rates without explicit auth check).
 await upg.exec(`
  create or replace function app.protect_agreement() returns trigger language plpgsql security definer set search_path='' as $$
  begin
   if tg_op='UPDATE' and (old."monthlyRent",old."tenantId",old."flatId",old.user_id) is distinct from (new."monthlyRent",new."tenantId",new."flatId",new.user_id)
   then raise exception 'Cannot rewrite lease agreement'; end if;
   return new;
  end $$;
  create or replace function app.lock_agreement(lid bigint,expected_start text,rates bigint[],paid bigint[])
  returns public.leases language plpgsql set search_path='' as $$
  declare l public.leases;
  begin
   select * into strict l from public.leases where id=lid and user_id=app.session_user_id() and "moveOutDate" is null for update;
   return l;
  end $$;
  create or replace function public.change_lease_rate(lid bigint,expected_start text,rates bigint[],paid bigint[],old_id bigint,starts date,price numeric)
  returns setof public.lease_rates language plpgsql security definer set search_path='' as $$
  declare l public.leases;
  begin
   l:=app.lock_agreement(lid,expected_start,rates,paid);
   insert into public.lease_rates(lease_id,user_id,effective,amount,acknowledged) values(lid,l.user_id,starts,price,false);
   return query select * from public.lease_rates where lease_id=lid;
  end $$;
 `);
 // Now apply payment_settlement.sql on top of the simulated original lease_rates.sql.
 await upg.exec(readFileSync('payment_settlement.sql','utf8'));
 await upg.exec(`update leases set "moveOutDate"='2026-12-15' where id=1`);
 await upg.exec('set role anon');
 // Updated change_lease_rate MUST reject moved-out lease.
 await assert.rejects(upg.query("select * from change_lease_rate(1,'2026-11-01','{}','{}',null,'2027-01-01',16000)"),/ended/);
 // Updated ack_lease_rates MUST reject unauthenticated session.
 await upg.exec("set app.uid=''");
 await assert.rejects(upg.query('select ack_lease_rates(array[1]::bigint[])'),/Not authenticated/);
 // Updated protect_agreement MUST reject advanceMonths rewrite after payment exists.
 await upg.exec("reset role; set app.uid='1'");
 await upg.exec('set role anon');
 const upgPay={leaseId:1,monthlyRent:15000,year:2026,month:11,amount:15000,amountPaid:15000,balance:0,status:'paid',settled:false,discount:0,paymentDate:'2026-11-05',paymentMethod:'Cash',payment_key:'upg-nov-moveout-settle',advance_credit:0};
 await upg.query("select * from record_lease_payments(1,'2026-11-01','{}','{}',$1)",[JSON.stringify([upgPay])]);
 await upg.exec('reset role');
 await assert.rejects(upg.exec('update leases set "advanceMonths"=1 where id=1'),/rewrite/);
 await upg.close();

 // --- 7. Full production reset + migration sequence (reset_test_data -> preflight -> lease_rates -> payment_settlement) ---
 const rst=await setupDb(); // production double precision schema
 await rst.exec(`
  update public.tenants set documents='[{"name":"Test ID","fileName":"id.png","type":"image","mime":"image/png","data":"AAAA"}]'::jsonb where id=1;
  insert into rent_payments(user_id,"leaseId",month,year,amount,"amountPaid",balance,"paymentDate","paymentMethod",status)
    values(1,1,11,2026,15000,15000,0,'2026-11-05','Cash','paid');
  insert into payment_allocations(user_id,"paymentId","leaseId",month,year,"allocatedAmount")
    values(1,1,1,11,2026,15000);
 `);
 const resetSql=readFileSync('reset_test_data.sql','utf8');
 const resetOut=await rst.exec(resetSql);
 const opCounts=resetOut[resetOut.length-2].rows;
 const userCounts=resetOut[resetOut.length-1].rows;
 for (const r of opCounts) assert.equal(Number(r.row_count),0,`Expected ${r.table_name} to be empty after reset`);
 assert.equal(Number(userCounts[0].row_count),2,'Expected app_users to remain intact after reset');
 // Step 2: preflight on clean DB returns 0 flagged rows across all 9 queries.
 const cleanPre=await rst.exec(preflightSql);
 assert.equal(cleanPre.length,9);
 for (let i=0;i<9;i++) assert.equal(cleanPre[i].rows.length,0,`Expected preflight query ${i+1} to return 0 rows after reset`);
 // Steps 3 & 4: lease_rates.sql -> payment_settlement.sql succeed cleanly.
 await rst.exec(readFileSync('lease_rates.sql','utf8'));
 await rst.exec(readFileSync('payment_settlement.sql','utf8'));
 // Verify sequences reset to 1 (next building gets id=1) and reset_test_data.sql also works when lease_rates has rows (ON DELETE RESTRICT).
 const newBldId=(await rst.query(`insert into buildings(user_id,"buildingName") values(1,'Fresh') returning id`)).rows[0].id;
 assert.equal(Number(newBldId),1,'Operational ID sequence must reset to 1');
 await rst.exec(`
  insert into flats(user_id,"buildingId","flatNumber") values(1,1,'F1');
  insert into tenants(user_id,name,phone) values(1,'T1','999');
  insert into leases(user_id,"tenantId","flatId","leaseStart","leaseEnd","monthlyRent") values(1,1,1,'2026-11-01','2027-10-31',10000);
  insert into lease_rates(lease_id,user_id,effective,amount) values(1,1,'2027-01-01',11000);
 `);
 await rst.exec(resetSql);
 assert.equal((await rst.query('select count(*)::int as n from lease_rates')).rows[0].n,0);
 assert.equal((await rst.query('select count(*)::int as n from app_users')).rows[0].n,2);
 await rst.close();

 console.log('All PostgreSQL audit checks passed');
})().catch(e=>{console.error(e.message,e.where);process.exitCode=1;});
