# Flat Rent Manager

Flutter app for managing buildings, flats, tenants, leases and rent collection,
backed by Supabase (Postgres + PostgREST).

![Login screen](docs/screenshots/login.png)

## What it does

- Buildings → flats → tenants → leases, with move-in and move-out flows.
- Rent collection with partial payments, payment history and receipts.
- Per-tenant ledgers and monthly reports.
- WhatsApp rent reminders.
- Admin and user roles, plus user management.
- Local cache with a pending-operations queue so the UI stays usable when the
  database is slow.

## Authentication

The app does **not** use Supabase Auth and does not use email addresses.
Users sign in with a **username and password** that are verified inside the
database.

How it fits together:

| Piece | What it does |
| --- | --- |
| `public.app_users` | Username, bcrypt hash, role (`admin`/`user`), active flag, lockout counters |
| `public.app_sessions` | One row per sign-in. Stores only the SHA-256 of the token |
| `public.app_login(username, password)` | Verifies the hash, opens a session, returns the raw token |
| `x-app-token` header | The app sends the token on every request |
| `app.session_user_id()` | Turns the header back into a user id for RLS |
| RLS policies | `user_id = app.session_user_id()` on every data table |

Other behaviour:

- Usernames are case-insensitive (`Admin` == `admin`).
- Passwords: anything the admin types — no length or complexity rules. Only a
  completely blank password is refused.
- 5 consecutive wrong passwords lock the account for 5 minutes. Once the lock
  expires the counter restarts, so you get 5 fresh attempts.
- Sessions last 7 days and slide forward while in use.
- Changing a password signs every other device out.
- `app_users` and `app_sessions` are not readable through the REST API at all.

### First run (Fresh Database)

For a brand-new Supabase or PostgreSQL database, run **`supabase_fresh_install.sql`**
in the SQL editor. It is self-contained and idempotent: it creates `app_users`,
`app_sessions`, all 6 domain tables (`buildings`, `flats`, `tenants`, `leases`,
`rent_payments`, `payment_allocations`), indexes, `app.*` helpers, `app_*` RPCs,
token-based RLS policies, and seeds the default `admin` user.

Expected notice at the bottom of the output:
`NOTICE: Fresh install ready: 1 user(s), 0 session(s). Sign in with username "admin".`

1. Sign in with **`admin` / `admin123`**. The app immediately asks you to change it.
2. Create further users from **Users → Add User** (admin only).

> **Legacy / migration scripts (preserved untouched):**
> `supabase_1_auth.sql`, `supabase_2_migrate.sql`, and `supabase_schema.sql`
> upgrade an existing database that already has domain tables from
> `supabase_schema.legacy.sql` (they skip creating missing domain tables).

## Environments & Local Development

Connection details are configured via `--dart-define` / `--dart-define-from-file`
and validated in `lib/app_config.dart` and `lib/supabase_config.dart`.
Template placeholders and missing credentials are rejected before startup.

| Mode | Command | Backend |
| --- | --- | --- |
| **Demo (default)** | `flutter run` or `flutter run --dart-define-from-file=env.demo.json` | Offline only (`DataStore` in `SharedPreferences`, zero network calls) |
| **Development** | `flutter run --dart-define-from-file=env.dev.json` | Local Supabase (`127.0.0.1:54321`) or dedicated dev Supabase project |
| **Production** | `flutter run --dart-define-from-file=env.prod.json` | Production Supabase project (`env.prod.json`, gitignored) |

### Setting up an independent Development database

1. **Provision an isolated Supabase instance:**
   - **Local Docker (Supabase CLI):** run `supabase init` and `supabase start`.
     The local API URL is `http://127.0.0.1:54321` (use `http://10.0.2.2:54321` on Android Emulator).
   - **Separate Dev Cloud Project:** create a dedicated Supabase project for development.
2. **Apply the schema:** run `supabase_fresh_install.sql` in the local Studio or dev SQL editor.
3. **Create your local config file (gitignored):**
   ```bash
   cp env.dev.example.json env.dev.json
   ```
   Fill in `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY` from your dev instance.
   (For production builds, copy `env.prod.example.json` to `env.prod.json`.)
4. **Run against development:**
   ```bash
   flutter run --dart-define-from-file=env.dev.json
   ```

### Demo Mode Behavior

- Running `flutter run` with no flags starts in offline **Demo Mode**.
- Demo data is seeded once per user namespace; edits, new records, and demo user changes persist locally across restarts.
- Logout, login (`admin` / `admin123` or any locally created demo user), password change, and the **Users** tab all work offline without network calls.
- Use the **Reset demo data** (`↻`) button in the top bar to restore the baseline sample dataset.

## Validation

```bash
flutter pub get
flutter analyze
flutter test
```

The unit and widget tests run without a database:

- `test/app_config_test.dart` — environment resolution (`demo`/`dev`/`prod`) and credential validation.
- `test/demo_mode_test.dart` — offline demo seeding, persistence across restarts, deliberate reset, offline login/logout, and local demo user CRUD.
- `test/login_screen_test.dart` — form rendering, required fields, password visibility.
- `test/auth_provider_test.dart` — credential validation and signed-out state.


## Demo video

<video src="https://raw.githubusercontent.com/sanjayksanthosh/flat-rent-manager/master/docs/video/flat-brag.mp4" poster="https://raw.githubusercontent.com/sanjayksanthosh/flat-rent-manager/master/docs/video/flat-brag.jpg" controls width="100%"></video>

[Download the MP4](docs/video/flat-brag.mp4) · [Poster](docs/video/flat-brag.jpg)

## License

MIT — see [LICENSE](LICENSE).
