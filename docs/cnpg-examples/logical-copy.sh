#!/usr/bin/env bash
# Logical dump/restore helper for the CNPG migration.
# Read docs/immich-pg19.md before running this. It does not scale apps,
# delete objects, drop databases, or touch PVCs.
#
# Run it from a pod whose clients match the target (PostgreSQL 19 for Immich),
# or any host that has pg_dump, pg_restore, and psql on PATH.
#
# Required environment (never pass passwords on the command line):
#   SOURCE_HOST SOURCE_USER SOURCE_DB SOURCE_PASSWORD
#   TARGET_HOST TARGET_USER TARGET_DB TARGET_PASSWORD   # dump is source-only
# Optional:
#   SOURCE_PORT TARGET_PORT   default 5432
#   DUMP_DIR                  default ./cnpg-dumps (must not be the source PVC)
#   DUMP_FILE                 reuse one archive; dump skips a non-empty file
#   FORCE_DUMP=1              overwrite DUMP_FILE
set -euo pipefail
umask 077

LIVE_SERVICES=(
  immich-db-rw
  immich-db-rw.default
  immich-db-rw.default.svc
  immich-db-rw.default.svc.cluster.local
  immich-database.default.svc.cluster.local
  silo-database.default.svc.cluster.local
  bookorbit-database.default.svc.cluster.local
)

usage() {
  cat <<'EOF'
Usage: logical-copy.sh dump|restore|inventory

  dump       pg_dump -Fc from SOURCE_* into DUMP_DIR. Read-only on the source.
  restore    pg_restore that archive into an empty TARGET_* database.
             Refuses known live endpoints and requires PostgreSQL 19 for Immich.
             Refuses a target that already has user tables.
             Extensions are left to the CloudNativePG Database CR: their TOC
             entries are commented out before restore.
  inventory  Print version, size, extensions, table counts and sequence values for
             SOURCE_*. Read-only. Diff this output before and after restore.

A dump taken while the app is still writing is a rehearsal archive.
The cutover archive is the one taken after writers are stopped.
EOF
}

die() {
  printf 'logical-copy: %s\n' "$*" >&2
  exit 2
}

need() {
  local name="$1"
  if [[ -z "${!name:-}" ]]; then
    die "set ${name}"
  fi
}

normalize_host() {
  local host="$1"
  host="${host%.}"
  printf '%s' "$host"
}

require_bin() {
  local bin version
  for bin in "$@"; do
    command -v "$bin" >/dev/null 2>&1 || die "missing ${bin} on PATH (use the target PostgreSQL client)"
    if [[ "${SOURCE_DB:-}" == immich || "${TARGET_DB:-}" == immich || "${TARGET_USER:-}" == immich ]]; then
      version="$("$bin" --version)"
      [[ "$version" == *" (PostgreSQL) 19."* ]] || die "Immich migration requires PostgreSQL 19 clients, found $version"
    fi
  done
}

reject_same_host() {
  local source_address target_address
  source_address="$(normalize_host "$SOURCE_HOST")"
  target_address="$(normalize_host "$TARGET_HOST")"
  if [[ "$source_address" == "$target_address" && "${SOURCE_PORT:-5432}" == "${TARGET_PORT:-5432}" ]]; then
    die "SOURCE_HOST and TARGET_HOST are the same (${source_address}). Refusing."
  fi
}

reject_live_target() {
  local destination_host="${1,,}"
  local live
  for live in "${LIVE_SERVICES[@]}"; do
    if [[ "$destination_host" == "$live" ]]; then
      die "refusing to restore into live service ${destination_host}"
    fi
  done
}

psql_of() {
  local prefix="$1"
  local host_var="${prefix}_HOST"
  local port_var="${prefix}_PORT"
  local user_var="${prefix}_USER"
  local db_var="${prefix}_DB"
  local pass_var="${prefix}_PASSWORD"
  need "$host_var"
  need "$user_var"
  need "$db_var"
  need "$pass_var"
  PGPASSWORD="${!pass_var}" \
    PGHOST="$(normalize_host "${!host_var}")" \
    PGPORT="${!port_var:-5432}" \
    PGUSER="${!user_var}" \
    PGDATABASE="${!db_var}" \
    psql -v ON_ERROR_STOP=1 -X "$@"
}

dump_path() {
  if [[ -n "${DUMP_FILE:-}" ]]; then
    printf '%s' "$DUMP_FILE"
    return
  fi
  local dir="${DUMP_DIR:-./cnpg-dumps}"
  mkdir -p "$dir"
  printf '%s/%s-%s.dump' "$dir" "$(normalize_host "$SOURCE_HOST")" "$(date -u +%Y%m%dT%H%M%SZ)"
}

cmd_inventory() {
  require_bin psql
  need SOURCE_HOST
  need SOURCE_USER
  need SOURCE_DB
  need SOURCE_PASSWORD
  printf 'host=%s db=%s\n' "$(normalize_host "$SOURCE_HOST")" "$SOURCE_DB"
  psql_of SOURCE -c 'SELECT version();'
  psql_of SOURCE -c 'SELECT pg_database_size(current_database()) AS bytes;'
  psql_of SOURCE -c '\dx'
  psql_of SOURCE <<'SQL'
SELECT n.nspname AS schema,
       c.relname AS table,
       (xpath('/row/c/text()', query_to_xml(format('SELECT count(*) AS c FROM %I.%I', n.nspname, c.relname), false, true, '')))[1]::text AS rows
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE c.relkind = 'r'
  AND n.nspname NOT IN ('pg_catalog', 'information_schema')
ORDER BY 1, 2;

SELECT schemaname, sequencename, last_value
FROM pg_sequences
WHERE schemaname NOT IN ('pg_catalog', 'information_schema')
ORDER BY 1, 2;
SQL
}

cmd_dump() {
  require_bin pg_dump pg_restore
  need SOURCE_HOST
  need SOURCE_USER
  need SOURCE_DB
  need SOURCE_PASSWORD
  local out
  out="$(dump_path)"
  if [[ -s "$out" && "${FORCE_DUMP:-0}" != "1" ]]; then
    printf 'logical-copy: dump already present, skipping (%s)\n' "$out" >&2
    printf '%s\n' "$out"
    return
  fi
  printf 'logical-copy: dumping %s/%s (writers still running means this is a rehearsal)\n' \
    "$(normalize_host "$SOURCE_HOST")" "$SOURCE_DB" >&2
  partial="$(mktemp "${out}.partial.XXXXXX")"
  trap 'rm -f -- "$partial"' EXIT
  PGPASSWORD="$SOURCE_PASSWORD" \
    pg_dump \
      --host="$(normalize_host "$SOURCE_HOST")" \
      --port="${SOURCE_PORT:-5432}" \
      --username="$SOURCE_USER" \
      --dbname="$SOURCE_DB" \
      --format=custom \
      --no-owner \
      --no-privileges \
      --verbose \
      --file="$partial"
  [[ -s "$partial" ]] || die "dump file is empty: ${partial}"
  pg_restore --list "$partial" >/dev/null
  mv "$partial" "$out"
  trap - EXIT
  printf '%s\n' "$out"
}

filter_extension_toc() {
  local archive="$1"
  local toc="$2"
  pg_restore --list "$archive" >"$toc"
  local tmp
  tmp="$(mktemp)"
  awk '
    $0 ~ / EXTENSION / && $0 !~ /^;/ { print ";" $0; next }
    { print }
  ' "$toc" >"$tmp"
  mv "$tmp" "$toc"
}

target_table_count() {
  # Extension objects (deptype e) are created by the Database CR before restore
  # and are not a reason to refuse. Any other user table means a previous load.
  psql_of TARGET -At <<'SQL'
SELECT count(*)
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE c.relkind = 'r'
  AND n.nspname NOT IN ('pg_catalog', 'information_schema')
  AND NOT EXISTS (
    SELECT 1 FROM pg_depend d
    WHERE d.objid = c.oid AND d.deptype = 'e'
  );
SQL
}

cmd_restore() {
  need SOURCE_HOST
  need TARGET_HOST
  need TARGET_USER
  need TARGET_DB
  need TARGET_PASSWORD
  need DUMP_FILE
  reject_same_host
  local destination_host
  destination_host="$(normalize_host "$TARGET_HOST")"
  reject_live_target "$destination_host"
  [[ -s "$DUMP_FILE" ]] || die "DUMP_FILE is missing or empty: ${DUMP_FILE}"
  require_bin pg_restore psql

  # A local port forward can hide the source service name.
  if [[ "$TARGET_USER" == immich || "$TARGET_DB" == immich ]]; then
    [[ "$(psql_of TARGET -Atc 'SHOW server_version_num')" == 19???? ]] ||
      die "Immich restore requires a PostgreSQL 19 target"
  fi

  local tables
  tables="$(target_table_count | tr -d '[:space:]')"
  if [[ "$tables" != "0" ]]; then
    die "target ${destination_host}/${TARGET_DB} already has ${tables} user tables. Refusing to load on top of them."
  fi

  local toc status
  toc="$(mktemp)"
  filter_extension_toc "$DUMP_FILE" "$toc"
  printf 'logical-copy: restoring into %s/%s\n' "$destination_host" "$TARGET_DB" >&2
  set +e
  PGPASSWORD="$TARGET_PASSWORD" \
    pg_restore \
      --host="$destination_host" \
      --port="${TARGET_PORT:-5432}" \
      --username="$TARGET_USER" \
      --dbname="$TARGET_DB" \
      --no-owner \
      --no-privileges \
      --single-transaction \
      --verbose \
      --use-list="$toc" \
      "$DUMP_FILE"
  status=$?
  set -e
  rm -f "$toc"
  [[ "$status" -eq 0 ]] || exit "$status"
}

main() {
  local cmd="${1:-}"
  case "$cmd" in
    dump) cmd_dump ;;
    restore) cmd_restore ;;
    inventory) cmd_inventory ;;
    ""|-h|--help|help) usage ;;
    *) die "unknown command: ${cmd}" ;;
  esac
}

main "$@"
