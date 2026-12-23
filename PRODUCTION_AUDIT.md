# Flat Rent Manager — Final Production-Readiness Audit

**Audit Date:** 2026-12-23  
**Platform Stack:** Flutter 3.41.9 (Dart 3.11.5) · Supabase PostgreSQL 17.12 · Vercel Web/PWA  
**Scope:** Complete 9-phase production audit + final release gate verification (read-only live Supabase RPC probe, OSV dependency CVE audit, real Chrome headless release-build verification, secret/artifact hygiene check, external `.backup/` archiving, and corrected rollback procedures). No migrations or deployments were executed automatically.

---

## 1. Executive Summary

Flat Rent Manager has completed its 9-phase production-readiness audit and final release gate checks:

- **Application Code, Financial Logic, Security & Tests:** Zero Critical or High defects in the Flutter client or SQL migration scripts. All **205 / 205 Flutter tests**, **`flutter analyze`** (0 issues), **3 PGlite PostgreSQL suites** (legacy-migrated + fresh-install), **Docker Supabase PostgreSQL 17.12 multi-session concurrency tests**, **OSV CVE audit** (0 vulnerabilities across 141 hosted Pub packages), and the **production web release build** (`flutter build web --release --dart-define-from-file=env.prod.json`) passed cleanly.
- **Live Supabase Migration & RPC Verification (Read-Only Probe — Confirmed):** Read-only unauthenticated `POST /rest/v1/rpc/<fn>` probes against the Supabase project configured in `env.prod.json` confirmed that **all 9 expected production RPCs** (`list_tenants_metadata`, `get_tenant_document`, `add_tenant_documents`, `delete_tenant_document`, 7-arg `update_tenant_and_lease(..., p_removed_doc_ids)`, `move_in_tenant`, `record_lease_payments`, `change_lease_rate`, and `ack_lease_rates`) are live in PostgREST's schema cache and reject unauthenticated requests with **`HTTP 403`** (all prior `404 / PGRST202` errors resolved).
- **Repository Hygiene:** All 9 confirmed obsolete/generated root files (349.9 KB) were removed after creating a recoverable checkpoint, and `.backup/` (12 historical `.zip` archives, 7.85 MB) was archived externally to `C:\Users\Emmanual\Downloads\flat-rent-manager-backups` with SHA-256 verification. Source & assets size dropped from **14.67 MB -> 6.86 MB**.

---

## 2. Production Readiness Verdict

| Release Target | Verdict | Notes |
| --- | --- | --- |
| **Web / PWA (Vercel + Supabase)** | **PRODUCTION READY** | Zero Critical or High issues. All migrations including `document_loading_optimization.sql` are verified live on the target Supabase project (`9/9` RPCs returning `HTTP 403` to unauthenticated probes). Ready for manual Vercel deployment of `build/web`. |
| **Android (APK / AAB)** | **CONDITIONAL — NOT READY FOR PLAY STORE** | Replace debug signing in `android/app/build.gradle.kts` with a real release keystore, enable release lint checks, and build/test on an Android SDK host. |
| **iOS (IPA)** | **UNVERIFIED** | Build, sign, and test on macOS/Xcode. |

---

## 3. Findings by Severity

### Critical
*None remaining.*  
*(Resolved: Prior read-only probe detected `HTTP 404 / PGRST202` for the 5 `document_loading_optimization.sql` RPCs; after applying `document_loading_optimization.sql` to the target Supabase project, re-probing confirmed all 9 production RPCs resolve in PostgREST and return `HTTP 403` to unauthenticated callers.)*

### High
*None remaining in application code or SQL scripts.*

### Medium
1. **Android release signing uses debug keys (`android/app/build.gradle.kts`)**  
   `buildTypes.release.signingConfig` uses `signingConfigs.getByName("debug")` and `lint { checkReleaseBuilds = false; abortOnError = false }`. Must be replaced with a production keystore before Play Store distribution.
2. **Wasm dry-run incompatibility in third-party `image-4.3.0`**  
   Standard JS web release (`main.dart.js`) builds and runs cleanly; `--wasm` remains blocked by upstream `image-4.3.0` lints.
3. **JSONB document storage ceiling**  
   Attachments remain base64-encoded inside `public.tenants.documents` (10 MB decoded / 15 MB encoded cap per file). On-demand loading eliminates startup/list overhead (-99.79%), while Supabase Storage migration remains a recommended future phase.

### Low
1. **`UsersScreen._load()` error mapping for PostgreSQL codes** *(Fixed)* — mapped `PostgrestException` codes `'42501'` and `'28000'` in `lib/screens/users_screen.dart`.
2. **Obsolete root files & generated logs** *(Fixed)* — removed 9 files (349.9 KB) after checkpointing.
3. **Historical `.backup/` zip archives** *(Fixed)* — archived externally to `C:\Users\Emmanual\Downloads\flat-rent-manager-backups` (SHA-256 verified) and removed from repo.

---

## 4. Confirmed Root Causes & Corrections

1. **Legacy document backfill duplicate IDs & metadata preservation** (`document_loading_optimization.sql`): In-place JSONB extension (`elem || jsonb_build_object(...)`) with per-tenant duplicate-ID resolution; preserves all original bytes, custom JSONB keys, and `"updatedAt"`.
2. **`p_removed_doc_ids` SQL 3VL immunity** (`document_loading_optimization.sql`): Rejects `NULL`, blank, duplicate, nonexistent, and kept+removed entries (`22023`) and wraps omission checks in `coalesce(..., false)`.
3. **Strict base64 validation on new uploads** (`document_loading_optimization.sql`): `app.validate_base64_attachment(text)` enforced across `move_in_tenant`, `add_tenant_documents`, and `update_tenant_and_lease` while preserving historical bytes untouched.
4. **Legacy index-based document access guard** (`document_loading_optimization.sql`, `lib/providers/app_provider.dart`): Rejects index-only access (`40001`) on migrated documents that have permanent IDs; Flutter rejects missing IDs in live mode and refreshes via `loadAll()`.
5. **Direct table mutation protection** (`document_loading_optimization.sql`, `lib/services/api_service.dart`): `trg_protect_tenant_documents` (`SECURITY INVOKER`) blocks direct `anon`/`authenticated` `INSERT` with documents or `UPDATE` modifying `documents` (`42501`); `'documents'` stripped from `ApiService.updateTenant`.
6. **Admin user-list error handling** (`lib/screens/users_screen.dart`): Added PostgreSQL `'42501'` and `'28000'` mapping.

---

## 5. Financial Correctness Verification

Verified across `RentCalculator`, `payment_settlement.sql`, `lease_rates.sql`, `test/lease_rates_db.cjs`, and Flutter financial regression suites:
- Completed-month billing convention preserved (November rent billable in December; current/future prepayments displayed as available advance without double counting).
- Move-in advance months (0, 1, 2, 3+) counted once at opening agreed rent; monetary value preserved across scheduled rent changes; security deposits strictly separate.
- Discounts never counted as cash received or advance credit; fully settled months reject over-collection; excess cash becomes unallocated advance credit; moved-out tenants can settle historical arrears without allowing new rent obligations or rate changes; vacant flats generate ₹0 obligations.
- Month-end, year-end, leap-year, and IST (`Asia/Kolkata`) boundaries verified identical between Flutter and PostgreSQL.

---

## 6. Security, Dependency & Database Audit Results

- **Authentication & RLS**: bcrypt (cost 12) + SHA-256 256-bit tokens in `app_sessions` (7-day sliding expiry, 5-attempt / 5-minute lockout). `app_users` and `app_sessions` have RLS enabled and all `anon`/`authenticated` grants revoked. All operational tables enforce `user_id = app.session_user_id()`.
- **Direct-write & RPC boundaries**: `rent_payments` and `lease_rates` direct writes revoked; `leases` guarded by `app.protect_agreement` + `app.lease_occupancy`; `tenants.documents` guarded by `trg_protect_tenant_documents`; private `app.*` helpers and idempotency ledgers revoked from `public, anon, authenticated`; all `SECURITY DEFINER` functions enforce explicit safe `search_path`.
- **Dependency Vulnerability Audit (OSV)**: All **141 hosted Pub packages** in `pubspec.lock` (direct + transitive) were queried against `https://api.osv.dev/v1/querybatch` -> **0 known vulnerabilities**.
- **Secrets & Build Hygiene Audit**:
  - Tracked git files (`git ls-files`): **0** private env files, backups, keystores, or result logs.
  - Deployable `build/web`: **0** `.backup`, `.sql`, `.env`, or credential files; **0** `service_role` or `sb_secret_` secrets (the 2 occurrences of `"sb_secret_"` in `main.dart.js` were verified to be `supabase_flutter`'s SDK prefix-validation logic).

---

## 7. Performance & Real Browser Verification

### Performance Measurements
| Metric | Before | After | Source |
| --- | --- | --- | --- |
| Tenant list payload (10 tenants × 200 KB docs) | `1,847,587 B` (PGlite) / `2,052,306 B` (PG 17) | `4,283 B` (PGlite) / `4,404 B` (PG 17) | Measured (`-99.77%` / `-99.79%`) |
| In-DB tenant list serialization (PG 17.12) | `39.05 ms` (`SELECT *` JSON) | `0.01 ms` (`list_tenants_metadata()`, O(1)) | Measured in Docker PG 17.12 |
| Authenticated Collect Rent (live Supabase) | `>20 s` | `~1.04 s` | Prior live browser measurement |
| Authenticated Move In (live Supabase) | Multi-request + reload | `~1.25 s` | Prior live browser measurement |
| Web release bundle (`build/web`) | — | `main.dart.js`: `4.93 MB`; icons tree-shaken (`-98.2%` / `-99.4%`) | Measured (`flutter build web --release`) |

### Local Real-Browser Verification (`build/web` on Vercel-Parity Server)
Served `build/web` locally (`http://127.0.0.1:4173`) enforcing the exact `web/vercel.json` `Cache-Control: public, max-age=0, must-revalidate` rules and SPA fallback rewrite `/(.*) -> /index.html`:
- **HTTP & Asset Verification**: All 12 tested endpoints (`/`, `/index.html`, `/main.dart.js`, `/flutter_bootstrap.js`, `/manifest.json`, `/favicon.png`, `/apple-touch-icon.png`, `/splash_poster.png`, `/splash_animation.mp4`, `/icons/Icon-192.png`, `/icons/Icon-512.png`, and SPA deep-link `/tenants/123`) returned **HTTP 200** with exact `Cache-Control` revalidation headers on PWA/icon/HTML routes.
- **Google Chrome 159 (`--headless=new`) Execution**:
  - `http://127.0.0.1:4173/`: `DOM_LEN=18798`, `flutter-view=true`, `flt-glass-pane=true`, `splash_removed=true` (web splash transitioned and dismissed cleanly), `manifest=true`, `title=true`.
  - `http://127.0.0.1:4173/tenants/123`: `DOM_LEN=18798`, `flutter-view=true`, `flt-glass-pane=true`, `splash_removed=true`, `manifest=true`, `title=true` (SPA routing works cleanly without broken relative assets).

---

## 8. Test Results (Exact Pass/Fail Counts)

| Test Suite | Command / Environment | Passed | Failed |
| --- | --- | ---: | ---: |
| Flutter Static Analysis | `flutter analyze --no-pub --suppress-analytics` | 0 issues | 0 |
| Complete Flutter Test Suite | `flutter test --no-pub` | **205** | **0** |
| Financial & Lease-Rate SQL Audit | `node test/lease_rates_db.cjs` (PGlite) | All checks | 0 |
| Atomic Move-In & Edit SQL Suite | `node test/atomic_tenant_operations_db.cjs` (PGlite, legacy + fresh) | 2 / 2 schemas | 0 |
| Document Loading & Integrity SQL Suite | `node test/document_loading_db.cjs` (PGlite, legacy + fresh) | 2 / 2 schemas | 0 |
| Multi-Session Concurrency Suite | Docker Supabase PostgreSQL **17.12** | All 3 concurrency scenarios + backfill | 0 |
| OSV Dependency Security Scan | `api.osv.dev/v1/querybatch` (`pubspec.lock`) | 141 / 141 clean | 0 CVEs |
| Production Web Release Build | `flutter build web --release --no-pub --dart-define-from-file=env.prod.json` | Built `build/web` | 0 |
| Chrome 159 Release-Bundle Smoke Check | `--headless=new --dump-dom` (`/` & `/tenants/123`) | 2 / 2 routes | 0 |
| Live Supabase RPC Availability Probe | Read-only unauthenticated `POST /rest/v1/rpc/<fn>` (`env.prod.json`) | **9 / 9 (`HTTP 403`)** | 0 (`0 PGRST202`) |

---

## 9. Modified, Removed & Archived Files

### Modified
- `document_loading_optimization.sql`
- `lib/providers/app_provider.dart`, `lib/services/api_service.dart`, `lib/widgets/edit_tenant_dialog.dart`, `lib/widgets/document_attachments.dart`, `lib/screens/users_screen.dart`
- `test/document_loading_db.cjs`, `test/document_loading_test.dart`, `test/crud_performance_benchmark_test.dart`
- `PRODUCTION_AUDIT.md`

### Removed (Recoverable Checkpoint Saved)
Checkpoint: `C:\Users\Emmanual\.gemini\antigravity\brain\3ed2f849-c50a-4cd9-9de4-2ef3956719c8\scratch\cleanup-checkpoint.zip` (24,565 B).
- Generated test logs (gitignored): `analyze-results.txt`, `crud-test-results.txt`, `final-test-results.txt`, `phase2a-results.txt`, `phase2b-results.txt` (341,402 B).
- Unused Neon CLI scaffolding: `neon.ts`, `package.json`, `package-lock.json`, `skills-lock.json` (16,921 B).

### Archived Outside Repository (Not Permanently Deleted)
- `.backup/` (12 historical `.zip` snapshots, `7,849,010 B`) copied to **`C:\Users\Emmanual\Downloads\flat-rent-manager-backups`**, verified via per-file **SHA-256** checksums, then removed from inside the project directory.

---

## 10. Project Size Before & After Cleanup

| Measurement | Before Cleanup | After Cleanup + `.backup/` Archive | Total Reduction |
| --- | ---: | ---: | ---: |
| Source & Assets (excl. `.git`, `build`, `.dart_tool`) | `15,381,411 B` (14.67 MB) | **`7,193,082 B` (6.86 MB)** | **-8,188,329 B (-53.2%)** |

---

## 11. Remaining Limitations & Unverified Areas

- **Interactive authenticated browser session on `build/web`**: Interactive Chrome DevTools automation could not attach because Chrome remote debugging (`DevToolsActivePort`) was not enabled on the host browser. Automated headless Chrome 159 verified startup, splash dismissal, manifest, assets, and SPA routing; interactive post-login document/payment/PWA-install smoke testing should be performed manually after Vercel deployment.
- **Android & iOS native binaries**: Not compiled or tested on physical devices (no Android SDK or macOS/Xcode on this host; Android release keystore not yet configured).

---

## 12. Required Database Migrations & Order

- **Target production Supabase database (`env.prod.json`)**:
  - **No pending migrations.** Confirmed live via read-only RPC probes: `lease_rates.sql`, `payment_settlement.sql`, `atomic_tenant_operations.sql`, and `document_loading_optimization.sql` (`9/9` RPCs live and rejecting unauthenticated requests with `HTTP 403`).
- **Fresh-install Supabase/PostgreSQL database order**:
  1. `supabase_fresh_install.sql`
  2. `lease_rates.sql`
  3. `payment_settlement.sql`
  4. `atomic_tenant_operations.sql`
  5. `document_loading_optimization.sql`

---

## 13. Exact Production Deployment Checklist

1. **Database status (Complete):** `document_loading_optimization.sql` is applied and verified live (`9/9` RPCs returning `HTTP 403` to unauthenticated probes). Do not rerun applied migrations.
2. **Build Web release with production credentials (Verified):**
   ```bash
   flutter build web --release --dart-define-from-file=env.prod.json
   ```
3. **Deploy `build/web` to Vercel** (ensuring `web/vercel.json` cache-revalidation headers and SPA rewrite are active).
4. **Post-deploy manual smoke test in Chrome + installed PWA**:
   - Cold launch splash -> Login -> Home (verify no premature empty-state flash).
   - Open an existing tenant's document preview, upload a new document, and delete it.
   - Verify Collect Rent, Edit Tenant, Move In, and Monthly Reports.
   - Verify non-admin user cannot access admin user management.

---

## 14. Backup & Rollback Instructions

### Pre-Deployment Backup
- Record the exact UTC timestamp and take a manual Supabase backup (Dashboard -> **Database -> Backups**) before any schema change.

### Safe Rollback Procedure (Preserving Post-Backup Transactions)
- **Frontend rollback (zero data loss):** Promote the previous deployment in Vercel Dashboard -> Deployments -> **Instant Rollback**.
- **Database rollback rules:**
  - **DO NOT rerun historical migrations** (`lease_rates.sql`, `payment_settlement.sql`, `atomic_tenant_operations.sql`) on top of a live database — rerunning older migrations can clobber newer triggers, columns, or idempotency ledgers.
  - **DO NOT blindly restore an older database backup / PITR snapshot** if any rent payments, leases, tenants, or documents were recorded after the backup timestamp — a full restore would permanently erase those post-backup financial transactions.
  - **Recommended database recovery (forward-fix):** If a regression is discovered in an RPC or trigger after deployment, apply a targeted, tested **forward-fix SQL patch** (e.g., `CREATE OR REPLACE FUNCTION ...` or `DROP TRIGGER IF EXISTS ...`) inside a transaction without touching any operational table rows.
  - **Catastrophic corruption only (PITR with transaction reconciliation):** If a point-in-time restore is ever unavoidable, first export all post-backup rows (`rent_payments`, `payment_allocations`, `leases`, `lease_rates`, `tenants`, `flats`, `buildings`, `app.move_in_requests`, `app.document_upload_requests` with `created_at`/`updatedAt` after the restore target) to an isolated staging database, perform the PITR restore, and reconcile/replay legitimate post-backup financial records before reopening user traffic.
