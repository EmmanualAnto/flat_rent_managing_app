#!/usr/bin/env bash
set -euo pipefail

# Automated Vercel Flutter Web build script for Flat Rent Manager.
# - Production (VERCEL_ENV=production or APP_ENV=prod): requires valid frontend-safe
#   Supabase production env vars and FAILS FAST if missing/invalid (never silently
#   falls back to demo mode).
# - Preview (VERCEL_ENV=preview): defaults to safe offline demo mode unless dedicated
#   Preview-scoped dev Supabase variables (APP_ENV=dev, DEMO_MODE=false) are configured,
#   preventing preview deployments from writing test records into production.
# - Never prints secret or key values into build logs.

VERCEL_TARGET="${VERCEL_ENV:-production}"
TARGET_APP_ENV="${APP_ENV:-}"
TARGET_DEMO_MODE="${DEMO_MODE:-}"
TARGET_SUPABASE_URL="${SUPABASE_URL:-}"
TARGET_SUPABASE_KEY="${SUPABASE_PUBLISHABLE_KEY:-${SUPABASE_ANON_KEY:-}}"

echo "[vercel_build] Target VERCEL_ENV=${VERCEL_TARGET}"

# Determine build mode strictly from environment scope.
if [[ "${VERCEL_TARGET}" == "production" ]]; then
  if [[ "${TARGET_DEMO_MODE}" == "true" ]]; then
    echo "[vercel_build] ERROR: DEMO_MODE=true is forbidden in production deployments." >&2
    exit 1
  fi
  if [[ -n "${TARGET_APP_ENV}" && "${TARGET_APP_ENV}" != "prod" ]]; then
    echo "[vercel_build] ERROR: APP_ENV must be 'prod' for Vercel production deployments (got '${TARGET_APP_ENV}')." >&2
    exit 1
  fi
  RESOLVED_ENV="prod"
  RESOLVED_DEMO="false"
elif [[ "${VERCEL_TARGET}" == "preview" ]]; then
  if [[ "${TARGET_APP_ENV}" == "prod" ]]; then
    echo "[vercel_build] ERROR: Preview deployments must not target APP_ENV=prod. Configure Preview with APP_ENV=dev (isolated dev Supabase) or APP_ENV=demo." >&2
    exit 1
  fi
  if [[ "${TARGET_APP_ENV}" == "dev" && "${TARGET_DEMO_MODE}" == "false" ]]; then
    RESOLVED_ENV="dev"
    RESOLVED_DEMO="false"
  else
    RESOLVED_ENV="demo"
    RESOLVED_DEMO="true"
  fi
else
  if [[ "${TARGET_APP_ENV}" == "prod" || "${TARGET_APP_ENV}" == "dev" ]] && [[ "${TARGET_DEMO_MODE}" == "false" ]]; then
    RESOLVED_ENV="${TARGET_APP_ENV}"
    RESOLVED_DEMO="false"
  else
    RESOLVED_ENV="demo"
    RESOLVED_DEMO="true"
  fi
fi

# Validate live Supabase credentials before compiling (fail fast; never log values).
DART_DEFINES=(
  "--dart-define=APP_ENV=${RESOLVED_ENV}"
  "--dart-define=DEMO_MODE=${RESOLVED_DEMO}"
)

if [[ "${RESOLVED_DEMO}" == "false" ]]; then
  if [[ -z "${TARGET_SUPABASE_URL}" ]]; then
    echo "[vercel_build] ERROR: SUPABASE_URL is required when DEMO_MODE=false (APP_ENV=${RESOLVED_ENV})." >&2
    exit 1
  fi
  if [[ ! "${TARGET_SUPABASE_URL}" =~ ^https://[^[:space:]]+$ ]]; then
    echo "[vercel_build] ERROR: SUPABASE_URL must be a valid https:// URL." >&2
    exit 1
  fi
  UPPER_URL="$(printf '%s' "${TARGET_SUPABASE_URL}" | tr '[:lower:]' '[:upper:]')"
  if [[ "${UPPER_URL}" == *"REPLACE_WITH_"* || "${UPPER_URL}" == *"YOUR-PROJECT"* ]]; then
    echo "[vercel_build] ERROR: SUPABASE_URL contains a template placeholder." >&2
    exit 1
  fi

  if [[ -z "${TARGET_SUPABASE_KEY}" ]]; then
    echo "[vercel_build] ERROR: SUPABASE_PUBLISHABLE_KEY is required when DEMO_MODE=false (APP_ENV=${RESOLVED_ENV})." >&2
    exit 1
  fi
  UPPER_KEY="$(printf '%s' "${TARGET_SUPABASE_KEY}" | tr '[:lower:]' '[:upper:]')"
  if [[ "${UPPER_KEY}" == *"REPLACE_WITH_"* || "${UPPER_KEY}" == *"YOUR-PROJECT"* ]]; then
    echo "[vercel_build] ERROR: SUPABASE_PUBLISHABLE_KEY contains a template placeholder." >&2
    exit 1
  fi
  if [[ "${TARGET_SUPABASE_KEY}" == sb_secret_* || "${TARGET_SUPABASE_KEY}" == *"service_role"* ]]; then
    echo "[vercel_build] ERROR: Refusing to bundle a privileged Supabase secret/service_role key into the web client. Use SUPABASE_PUBLISHABLE_KEY only." >&2
    exit 1
  fi

  DART_DEFINES+=(
    "--dart-define=SUPABASE_URL=${TARGET_SUPABASE_URL}"
    "--dart-define=SUPABASE_PUBLISHABLE_KEY=${TARGET_SUPABASE_KEY}"
  )
  echo "[vercel_build] Live Supabase configuration validated (APP_ENV=${RESOLVED_ENV}, DEMO_MODE=false, credentials redacted)."
else
  echo "[vercel_build] Building safe offline Demo Mode for ${VERCEL_TARGET} (APP_ENV=demo, DEMO_MODE=true)."
fi

# Dry-run hook for automated verification without running a full Flutter build.
if [[ "${VERCEL_BUILD_DRY_RUN:-0}" == "1" ]]; then
  echo "[vercel_build] Dry run succeeded (mode=${RESOLVED_ENV}, demo=${RESOLVED_DEMO})."
  exit 0
fi

# Ensure exact tested Flutter SDK version (3.41.9) is available on Vercel's Linux build image.
FLUTTER_VERSION="${FLUTTER_VERSION:-3.41.9}"
if ! command -v flutter >/dev/null 2>&1; then
  FLUTTER_DIR="${VERCEL_FLUTTER_DIR:-$PWD/.flutter-sdk}"
  if [[ ! -x "${FLUTTER_DIR}/bin/flutter" ]]; then
    echo "[vercel_build] Installing Flutter ${FLUTTER_VERSION} SDK..."
    git clone --depth 1 --branch "${FLUTTER_VERSION}" https://github.com/flutter/flutter.git "${FLUTTER_DIR}"
  fi
  export PATH="${FLUTTER_DIR}/bin:${PATH}"
fi

flutter --version
flutter config --enable-web --no-analytics
flutter pub get
flutter build web --release "${DART_DEFINES[@]}"

# Verify required release artifacts exist in build/web.
for artifact in "build/web/index.html" "build/web/main.dart.js" "build/web/manifest.json" "build/web/splash_animation.mp4" "build/web/splash_poster.png"; do
  if [[ ! -f "${artifact}" ]]; then
    echo "[vercel_build] ERROR: Expected build artifact missing: ${artifact}" >&2
    exit 1
  fi
done

echo "[vercel_build] Production web build completed cleanly into build/web."
