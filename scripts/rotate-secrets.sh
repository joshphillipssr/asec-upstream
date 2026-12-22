#!/usr/bin/env bash
# Atomically rotate ASEC's jwt.key and secret.key, re-encrypting database
# secrets at rest and invalidating all active web/API sessions.
#
# Usage:
#   scripts/rotate-secrets.sh [--key-dir DIR] [--dsn DSN] [--asec-bin PATH] [--files-only]
#
# Environment:
#   ASEC_JWT_KEY_DIR  Key directory containing jwt.key and secret.key (default: ./keys)
#   ASEC_PG_DSN       PostgreSQL DSN (or ASEC_PG_HOST/USER/DBNAME/PASSWORD, ASEC_CONFIG)
#   ASEC_BIN          Path to the asec binary (default: auto-detected or `go run ./cmd/asec`)
#
# Guarantees:
#   1. Tightens KEY_DIR to 0700 and creates staged keys with umask 077 (0600).
#   2. When a database config is set (and --files-only is not set), re-encrypts
#      all sealed DB values and bumps auth.password_version BEFORE moving
#      secret.key into place; fails closed if secret.key exists without DB config.
#   3. Replaces jwt.key and secret.key via POSIX atomic rename (mv within KEY_DIR).
#   4. Invalidates existing JWT sessions; restart asec to load the new keys.
set -euo pipefail
umask 077

KEY_DIR="${ASEC_JWT_KEY_DIR:-./keys}"
DSN="${ASEC_PG_DSN:-}"
ASEC_BIN="${ASEC_BIN:-}"
FILES_ONLY=0

usage() {
  sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'
}

while [ $# -gt 0 ]; do
  case "$1" in
    --key-dir)    KEY_DIR="$2"; shift 2 ;;
    --dsn)        DSN="$2"; shift 2 ;;
    --asec-bin)  ASEC_BIN="$2"; shift 2 ;;
    --files-only) FILES_ONLY=1; shift ;;
    -h|--help)    usage; exit 0 ;;
    *) echo "rotate-secrets.sh: unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

mkdir -p "$KEY_DIR"
chmod 0700 "$KEY_DIR"
# The `go run` fallback runs from the repository root, where a relative path names another directory.
KEY_DIR="$(CDPATH='' cd -- "$KEY_DIR" && pwd)"

JWT_PATH="$KEY_DIR/jwt.key"
SECRET_PATH="$KEY_DIR/secret.key"
TMP_JWT="$KEY_DIR/.jwt.key.new.$$"
TMP_SECRET="$KEY_DIR/.secret.key.new.$$"

cleanup() {
  rm -f "$TMP_JWT" "$TMP_SECRET"
}
trap cleanup EXIT

gen_jwt_key() {
  # 32 bytes hex = 64 alphanumeric chars (satisfies loadOrCreateJWTKey >= 32 bytes)
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -hex 32
  else
    python3 -c 'import secrets; print(secrets.token_hex(32))'
  fi
}

gen_secret_key() {
  # 32 random bytes base64-encoded (matches db.ParseSecretKey / loadSecretKey)
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -base64 32
  else
    python3 -c 'import base64, os; print(base64.b64encode(os.urandom(32)).decode("ascii"))'
  fi
}

# Stage new keys in the same directory as targets so rename(2) is atomic.
gen_jwt_key > "$TMP_JWT"
chmod 0600 "$TMP_JWT"

gen_secret_key > "$TMP_SECRET"
chmod 0600 "$TMP_SECRET"

has_db_config() {
  [ -n "$DSN" ] \
    || [ -n "${ASEC_PG_HOST:-}" ] \
    || [ -n "${ASEC_PG_USER:-}" ] \
    || [ -n "${ASEC_PG_DBNAME:-}" ] \
    || [ -n "${ASEC_CONFIG:-}" ]
}

run_rotate_db() {
  if [ -n "$DSN" ]; then
    export ASEC_PG_DSN="$DSN"
  fi
  if [ -n "$ASEC_BIN" ]; then
    "$ASEC_BIN" -rotate-secrets -rotate-old-secret-file "$OLD_SECRET_FOR_DB" -rotate-new-secret-file "$TMP_SECRET"
  elif command -v asec >/dev/null 2>&1; then
    asec -rotate-secrets -rotate-old-secret-file "$OLD_SECRET_FOR_DB" -rotate-new-secret-file "$TMP_SECRET"
  else
    REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
    if [ -f "${ASEC_CONFIG:-}" ]; then
      ASEC_CONFIG="$(CDPATH='' cd -- "$(dirname -- "$ASEC_CONFIG")" && pwd)/$(basename -- "$ASEC_CONFIG")"
      export ASEC_CONFIG
    fi
    (cd "$REPO_ROOT" && go run ./cmd/asec -rotate-secrets -rotate-old-secret-file "$OLD_SECRET_FOR_DB" -rotate-new-secret-file "$TMP_SECRET")
  fi
}

# Re-encrypt DB secrets and invalidate active sessions BEFORE replacing secret.key on disk.
if [ "$FILES_ONLY" -eq 0 ] && has_db_config; then
  if [ -f "$SECRET_PATH" ]; then
    OLD_SECRET_FOR_DB="$SECRET_PATH"
  else
    # First-time DB with no prior secret.key file: pass staged key as both old/new
    # so backfill/session invalidation still runs atomically.
    OLD_SECRET_FOR_DB="$TMP_SECRET"
  fi
  run_rotate_db
elif [ "$FILES_ONLY" -eq 0 ] && [ -f "$SECRET_PATH" ]; then
  echo "[rotate-secrets] ERROR: existing $SECRET_PATH will not be overwritten without database re-encryption." >&2
  echo "[rotate-secrets] ERROR: pass --dsn / ASEC_PG_DSN (or set ASEC_PG_HOST/ASEC_CONFIG), or pass --files-only to replace key files without updating PostgreSQL." >&2
  exit 1
fi

# Atomic POSIX rename into place; sync directory metadata if python3 is available.
mv -f "$TMP_SECRET" "$SECRET_PATH"
mv -f "$TMP_JWT" "$JWT_PATH"
chmod 0600 "$SECRET_PATH" "$JWT_PATH"
chmod 0700 "$KEY_DIR"

if command -v python3 >/dev/null 2>&1; then
  python3 - "$KEY_DIR" <<'PY'
import os, sys
fd = os.open(sys.argv[1], os.O_RDONLY)
try:
    os.fsync(fd)
finally:
    os.close(fd)
PY
fi

echo "[rotate-secrets] rotated $JWT_PATH and $SECRET_PATH (mode 0600 in 0700 dir)."
echo "[rotate-secrets] all existing JWT sessions are invalidated; restart ASEC to load the new keys."
