# Lease rent rollout

The app uses the original lease amount as its opening agreement. A rate takes effect on the first day of a calendar month in India. It runs until the next change on that lease. Monthly arrears cover completed months. The correction preview explicitly includes the current month. Move-out preserves the final billable month and stops subsequent charges. A new occupant starts a separate agreement. The old flat column stays in place with a zero default.

## Manual deployment

1. Stop writes and reconcile unsynced legacy payments on each device before upgrading. The new client refuses to replay those without review. Export a restorable backup including schema, grants, sequences, app users, leases, payments and allocations. Restore it to an isolated staging project first.
2. In Supabase SQL Editor, as database owner, compare the target schema with the custom-session tables in `supabase_fresh_install.sql`. Check camel-case columns, ISO lease dates, the `app.session_user_id()` helper and owner-only policies. For an empty project only, run the fresh install first. Do not rerun it over existing data.
3. Run `lease_rates_preflight.sql` and save the results privately. Check discrepancies against signed agreements, original receipts and backups. A differing flat may simply reflect another tenant. Zero rent, missing dates, prior overwrites, extra decimals, inconsistent ownership or allocations outside the payment ledger require review. Pause rollout for unresolved records. A clean result cannot prove historical rates were never overwritten.
4. Run all of `lease_rates.sql` once in a single SQL Editor execution on staging. It wraps the changes in a transaction. On failure roll back and investigate before retrying. Existing leases use their stored monthly rent without rewriting any payment. No historical rates are inferred. For verified older rates, prepare a separate reviewed import with acknowledged records and reconcile balances before launch.
   Then run all of `payment_settlement.sql` once in a single SQL Editor execution. If the lease migration is already installed, verify its functions and run only the payment migration. It adds a request key and an explicit advance amount, replaces the batch RPC and leaves earlier rows intact. Review historical negative balances, payments above net rent and allocations outside the payment month against original receipts. Do not backfill an assumed split.
5. Use the upgraded client on staging to test two users, a rent change, stale collection rejection, a discounted payment and a restart. Check totals, exports and receipts. Inspect the RLS policies and API grants. Direct payment and allocation writes are revoked, so retire older clients and coordinate any other writers before switching. Test two open forms for one month. After one saves, the other must refresh and request review. Verify a retry creates no second row.
6. Only after explicit approval repeat the backup, preflight and migration on production during a write freeze, then release the matching client. If rollback is needed, keep writes stopped and restore the tested backup and prior app together. Preserve any newer transactions for reconciliation first.

The session model gives each lease a single user owner. Acknowledgement is stored on that owner's individual rate row. If shared portfolios are introduced later, use a separate acknowledgement per viewer. Cancelled and superseded schedules remain in the database for audit. The demo caches the current schedule and acknowledgement under the signed-in user.

## Local checks

Run `flutter run -d chrome --dart-define-from-file=env.demo.json`. Open a current tenant, choose Change Rent, and expand Rent Change History. Select the future month in Collect Rent to verify the rate without collecting money.

Run `flutter analyze`, then `flutter test test/lease_rates_test.dart`, then `flutter test`. For the isolated database checks run `npm.cmd install --prefix .dart_tool/rate-db --ignore-scripts @electric-sql/pglite@0.6.3` followed by `node test/lease_rates_db.cjs`. These checks use an in-memory Postgres instance with a simulated session and no external database connection.

## Calculation and review notes

The previous provider preferred a positive flat rent, copied edits between the flat and lease, and used one amount for all completed months. Reports multiplied that amount by the elapsed month count and credited future payments against earlier months. A payment's original rent also disappeared when the local cache was serialized.

The resolver starts at the lease's agreed rent and takes the latest applicable effective date. November and December at ₹15,000 plus January at ₹17,000 give ₹47,000 outstanding at the beginning of February. A ₹1,000 discount and ₹46,000 payment clear those periods. The discount is excluded from cash received. An extra ₹2,000 carries forward. A payment explicitly recorded against a future rental month stays with that month.

As with the dashboard, an ongoing lease remains active until move-out. The planned lease end is informational. A report includes every lease billable in the selected month. Two different leases touching the same month can therefore have separate full-month entries for one flat. Check same-month handovers before rollout. No daily proration is performed.

SQL validation uses a lock per lease, compares the expected schedule and transaction IDs, and rechecks the price and amount due. A stale collection should be refreshed and reviewed. A lost connection after sending a payment can leave the outcome unknown. Refresh the ledger before retrying.

## Changed files

- `lib/models/flat_model.dart`, `lib/providers/app_provider.dart` and `lib/utils/rent_calculator.dart` hold rates, persistence coordination and calculations.
- The modified files under `lib/services/` are `api_service.dart`, `data_store.dart`, `receipt_service.dart` and `whatsapp_helper.dart`.
- The modified screens under `lib/screens/` are `add_edit_flat_screen.dart`, `building_details_screen.dart`, `collect_rent_screen.dart`, `home_screen.dart`, `main_shell.dart`, `move_in_screen.dart`, `move_out_screen.dart`, `properties_screen.dart`, `reports_screen.dart` and `tenant_details_screen.dart`.
- Widget changes cover `lease_rates.dart`, `edit_tenant_dialog.dart`, `rent_receipt_widget.dart`, `document_attachments.dart` and `exit_confirmation_scope.dart`.
- Database scripts are `lease_rates_preflight.sql` and `lease_rates.sql`. Tests include `test/lease_rates_db.cjs`, `test/lease_rates_test.dart` and the existing CRUD, discount, loading, allocation, payment, phase 2A, phase 2B and collection progress tests.

## Payment settlement

The selected month receives only its unpaid rent after discounts and prior credit. A ₹13,000 payment against ₹10,000 due records ₹13,000 cash, a ₹10,000 rent allocation and ₹3,000 advance. Subsequent rent of ₹10,000 needs ₹7,000 cash. The report shows ₹10,000 settled and ₹7,000 received for that period. Total Pending covers completed unpaid months in order, with any confirmed excess on the last allocation. Credit flows forward within the lease and skips the portion already covered by cash. It never pays earlier arrears.

The carry calculation reads transaction cash once. Do not add allocation rows or advance columns to cash received. Cash received in a monthly export groups transactions by rental period, irrespective of payment date. Legacy signed balances remain available for receipt display. After a network timeout, check the ledger before starting a new transaction. Resubmitting the same request key cannot insert another payment.
