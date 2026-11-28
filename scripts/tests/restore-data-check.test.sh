#!/bin/bash
# restore-data-check.test.sh: rollback-across-merge.sh's check that a
# restored database is the dump's, against a real Postgres.
#
# The script's own digest code and check are extracted from
# scripts/rollback-across-merge.sh and run against a throwaway container of
# the image the unit's Compose file pins, with no network and nothing
# pulled. The dump comes from a small schema that reproduces both effects a
# reload has on a real unit: a CHECK constraint over ANY(ARRAY[...]), which
# Postgres writes back in another, equivalent form, and a circular foreign
# key, for which pg_dump orders tables differently in its data-only mode.
#
# Cases: a dump and its reload pass; a changed row, a deleted row and a
# changed sequence value each fail, naming both data digests.
#
# Needs docker and the pinned postgres image on this machine (the bench Pi
# has both); exits 2, having run nothing, without them.
#
# Version: 0.4.0

set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPTS="$(dirname "$HERE")"
ROOT="$(dirname "$SCRIPTS")"
PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); echo "  ok    $CASE: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL  $CASE: $1"; }

IMAGE="$(sed -n 's/^ *image: \(postgres:[^ ]*@sha256:[0-9a-f]\{64\}\).*/\1/p' "$ROOT/docker-compose.yml" | head -n 1)"
if [ -z "$IMAGE" ] || ! command -v docker >/dev/null 2>&1 || ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
    echo "restore-data-check: needs docker and the pinned image ${IMAGE:-(not found in docker-compose.yml)} on this machine; nothing run."
    exit 2
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/restore-data-check.XXXXXX")"
chmod 700 "$WORK"
CONTAINER="restore-data-check-$$"
trap 'docker rm -f "$CONTAINER" >/dev/null 2>&1; rm -rf "$WORK"' EXIT

# The script's digest code and check, as the script has them.
{
    awk '/^DIGEST_PY=/ { p = 1 } p { print } p && /^'"'"'$/ { exit }' "$SCRIPTS/rollback-across-merge.sh"
    for fn in dump_digest db_digest dump_data_digest db_data_digest db_restore_check; do
        awk -v f="$fn" '$0 ~ "^"f"\\(\\) \\{" { p = 1 } p { print } p && /^}/ { exit }' "$SCRIPTS/rollback-across-merge.sh"
    done
} > "$WORK/functions.sh"

# COMPOSE stand-in: `exec -T db <command>` runs <command> in the container.
cat > "$WORK/compose" <<EOF
#!/bin/sh
[ "\$1" = exec ] && [ "\$2" = -T ] && [ "\$3" = db ] || { echo "compose stand-in: \$*" >&2; exit 2; }
shift 3
exec docker exec -i $CONTAINER "\$@"
EOF
chmod +x "$WORK/compose"

BACKUP_DIR="$WORK/backups"; mkdir -m 700 "$BACKUP_DIR"
DUMP="$BACKUP_DIR/pre-update-20260101-000000.for-crossed-merge.sql.gz"
COMPOSE="$WORK/compose"
DATABASE_USER=dtkadmin
DATABASE_NAME=digitization_toolkit
# shellcheck source=/dev/null
. "$WORK/functions.sh"

psql_c() { docker exec -i "$CONTAINER" psql -U "$DATABASE_USER" -v ON_ERROR_STOP=1 -q "$@"; }

docker run -d --name "$CONTAINER" --network none --pull never \
    -e POSTGRES_USER="$DATABASE_USER" -e POSTGRES_PASSWORD=test -e POSTGRES_DB=postgres "$IMAGE" >/dev/null \
    || { echo "restore-data-check: the container could not be started"; exit 2; }
# The image's entrypoint starts a server, runs its init, then restarts it:
# ready means answering twice, a few seconds apart.
ready() { local i; for i in $(seq 1 60); do psql_c -d postgres -tAc 'select 1' >/dev/null 2>&1 && return 0; sleep 1; done; return 1; }
ready && sleep 3 && ready || { echo "restore-data-check: the server did not become ready"; exit 2; }

# The source database and its dump, as the unit takes one.
psql_c -d postgres -c "CREATE DATABASE src" >/dev/null
psql_c -d src >/dev/null <<'SQL'
CREATE TABLE projects (id serial PRIMARY KEY, name text NOT NULL, cover_collection_id integer);
CREATE TABLE collections (id serial PRIMARY KEY, project_id integer NOT NULL REFERENCES projects (id), name text NOT NULL);
ALTER TABLE projects ADD CONSTRAINT projects_cover_fk FOREIGN KEY (cover_collection_id) REFERENCES collections (id);
CREATE TABLE adoption_requests (
    id serial PRIMARY KEY,
    collection_id integer REFERENCES collections (id),
    outcome character varying(20),
    CONSTRAINT check_adoption_request_outcome CHECK (outcome IN ('applied', 'rejected', 'withdrawn'))
);
INSERT INTO projects (name) VALUES ('Visitas'), ('Notaría');
INSERT INTO collections (project_id, name) VALUES (1, 'Caja 1'), (1, 'Caja 2'), (2, 'Tomo 3');
UPDATE projects SET cover_collection_id = 1 WHERE id = 1;
INSERT INTO adoption_requests (collection_id, outcome) VALUES (1, 'applied'), (2, 'rejected'), (3, NULL);
SELECT setval('adoption_requests_id_seq', 40);
SQL
docker exec "$CONTAINER" pg_dump -U "$DATABASE_USER" -d src | gzip > "$DUMP"

# reload: the database dropped, created and loaded from the dump, as the
# rollback does.
reload() {
    psql_c -d postgres -c "DROP DATABASE IF EXISTS \"$DATABASE_NAME\"" -c "CREATE DATABASE \"$DATABASE_NAME\" OWNER \"$DATABASE_USER\"" >/dev/null 2>&1
    gunzip -c "$DUMP" | psql_c -d "$DATABASE_NAME" >/dev/null
}
# check: the script's check that the database is the dump's. Against a
# script without db_restore_check, the comparison its callers make there:
# a fresh pg_dump's digest against the dump's.
check() {
    if declare -F db_restore_check >/dev/null; then
        OUT="$(db_restore_check "$DUMP" 2>&1)"; RC=$?
    else
        local now want
        now="$(db_digest)"; want="$(dump_digest "$DUMP")"
        OUT="digest $now, the dump's $want"
        [ -n "$now" ] && [ "$now" = "$want" ]; RC=$?
    fi
}
names_both() {  # names_both: a refusal's message names two different data digests
    if [ "$(printf '%s\n' "$OUT" | grep -oE '[0-9a-f]{64}' | sort -u | wc -l)" -eq 2 ]; then ok "the refusal names both data digests"
    else fail "the refusal does not name two data digests: $OUT"; fi
}

echo "── restore-data-check (rollback-across-merge.sh, $IMAGE) ──"

CASE="fixture"
reload
gunzip -c "$DUMP" | grep -q "ANY ((ARRAY\[" && ok "the dump writes the CHECK over ANY ((ARRAY[...])::text[])" || fail "the dump has no ANY(ARRAY) CHECK"
if [ "$(docker exec "$CONTAINER" pg_dump -U "$DATABASE_USER" -d "$DATABASE_NAME" | grep -c 'check_adoption_request_outcome')" -ge 1 ] \
        && ! cmp -s <(gunzip -c "$DUMP" | grep 'check_adoption_request_outcome') <(docker exec "$CONTAINER" pg_dump -U "$DATABASE_USER" -d "$DATABASE_NAME" | grep 'check_adoption_request_outcome'); then
    ok "after a reload the CHECK is written in another form"
else fail "the reload writes the CHECK as the dump does: the fixture does not reproduce the unit"; fi
if docker exec "$CONTAINER" pg_dump -U "$DATABASE_USER" -d "$DATABASE_NAME" --data-only 2>&1 >/dev/null | grep -q "circular foreign-key"; then
    ok "the schema has a circular foreign key"
else fail "no circular foreign key"; fi

CASE="a dump and its reload"
reload
check
if [ "$RC" -eq 0 ]; then ok "the check passes"; else fail "the check fails ($OUT)"; fi
CASE="a dump and its reload, checked again"
check
if [ "$RC" -eq 0 ]; then ok "the check passes again"; else fail "the check fails ($OUT)"; fi

CASE="a changed row"
reload
psql_c -d "$DATABASE_NAME" -c "UPDATE collections SET name = 'Caja 9' WHERE id = 2" >/dev/null
check
if [ "$RC" -ne 0 ]; then ok "the check fails"; else fail "the check passes"; fi
names_both

CASE="a deleted row"
reload
psql_c -d "$DATABASE_NAME" -c "DELETE FROM adoption_requests WHERE id = 3" >/dev/null
check
if [ "$RC" -ne 0 ]; then ok "the check fails"; else fail "the check passes"; fi
names_both

CASE="a changed sequence value"
reload
psql_c -d "$DATABASE_NAME" -c "SELECT setval('adoption_requests_id_seq', 41)" >/dev/null
check
if [ "$RC" -ne 0 ]; then ok "the check fails"; else fail "the check passes"; fi
names_both

# ── What the check does not cover is refused, not skipped ──────────────────
# variant <name> <stamp>: a source database <name> with the base schema and
# the SQL on stdin, dumped as the unit dumps, into a backup named with
# <stamp>; its path in VARIANT.
BASE_SQL="$(cat <<'SQL'
CREATE TABLE projects (id serial PRIMARY KEY, name text NOT NULL);
CREATE TABLE collections (id serial PRIMARY KEY, project_id integer NOT NULL REFERENCES projects (id), name text NOT NULL);
INSERT INTO projects (name) VALUES ('Visitas');
INSERT INTO collections (project_id, name) VALUES (1, 'Caja 1');
SQL
)"
variant() {
    psql_c -d postgres -c "CREATE DATABASE $1" >/dev/null </dev/null
    { printf '%s\n' "$BASE_SQL"; cat; } | psql_c -d "$1" >/dev/null
    VARIANT="$BACKUP_DIR/pre-update-$2.for-crossed-merge.sql.gz"
    docker exec "$CONTAINER" pg_dump -U "$DATABASE_USER" -d "$1" | gzip > "$VARIANT"
}
# refused_by <dump> <text>: the dump reloaded; the check refuses it, naming
# <text>, with no digest comparison.
refused_by() {
    local d="$1" text="$2"
    psql_c -d postgres -c "DROP DATABASE IF EXISTS \"$DATABASE_NAME\"" -c "CREATE DATABASE \"$DATABASE_NAME\" OWNER \"$DATABASE_USER\"" >/dev/null 2>&1
    gunzip -c "$d" | psql_c -d "$DATABASE_NAME" >/dev/null
    OUT="$(db_restore_check "$d" "$(dump_digest "$d")" 2>&1)"; RC=$?
    if [ "$RC" -ne 0 ]; then ok "the check refuses"; else fail "the check passes"; fi
    case "$OUT" in *"$text"*) ok "it names the rule: $text" ;; *) fail "it does not name the rule '$text': $OUT" ;; esac
    if printf '%s\n' "$OUT" | grep -qE '[0-9a-f]{64}'; then fail "it prints a digest: $OUT"; else ok "it prints no digest comparison"; fi
}

CASE="a table whose name holds a newline"
variant odd_name 20260102-000000 <<'SQL'
CREATE TABLE "odd
name" (id integer);
INSERT INTO "odd
name" VALUES (1);
SQL
refused_by "$VARIANT" "CREATE TABLE"

CASE="a large object"
variant large_object 20260103-000000 <<'SQL'
SELECT lo_from_bytea(0, '\x68656c6c6f'::bytea);
SQL
refused_by "$VARIANT" "large object"

CASE="a function whose body holds COPY-like text"
variant copy_function 20260104-000000 <<'SQL'
CREATE FUNCTION fake_rows() RETURNS text LANGUAGE sql AS $f$ SELECT 'COPY public.collections (id, project_id, name) FROM stdin;
2	1	Caja 2
\.' $f$;
SQL
refused_by "$VARIANT" "function"

CASE="a dump with a carriage return"
OUT="$(printf 'COPY public.t (v) FROM stdin;\r\nabc\r\n\\.\r\n' | python3 -c "$DIGEST_PY" data-stdin 2>&1)"; RC=$?
if [ "$RC" -ne 0 ]; then ok "the extractor refuses"; else fail "the extractor passes it ($OUT)"; fi
case "$OUT" in *"carriage return"*) ok "it names the rule: carriage return" ;; *) fail "it does not name the rule: $OUT" ;; esac

echo ""
echo "restore-data-check: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
