#!/bin/bash
# rename-paths-sql.test.sh: the paths row SQL of the rename phase and of its
# rollback (captua-rename.sh's rename_paths_sql), against a real Postgres.
#
# The function and its quoting helper are extracted from
# scripts/captua-rename.sh and their SQL run against a throwaway container
# of the image the unit's Compose file pins, with no network and nothing
# pulled, in tables shaped as the two the row rewrites (record_images,
# colour_card_shots).
#
# Cases: a card path and a drive path move to /var/lib/captua/; a path under
# another root, one under /var/lib/dtkx/ and a NULL thumbnail are left; a
# path holding % and _ is rewritten as text; the counts it prints are the
# rows it changed; a second run changes nothing and prints zeros; a table
# left out of the list is not touched; the count mode counts only exact
# prefixes; the reverse run (/var/lib/captua/ to /var/lib/dtk/) gives back
# the table as it was before the forward run, with a row written after the
# forward run brought to /var/lib/dtk/ too, and a path under
# /var/lib/captuax/ left.
#
# Needs docker and the pinned postgres image on this machine (the bench Pi
# has both); exits 2, having run nothing, without them.
#
# Version: 0.3.3

set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPTS="$(dirname "$HERE")"
ROOT="$(dirname "$SCRIPTS")"
PASS=0; FAIL=0
CASE=""
ok()   { PASS=$((PASS + 1)); echo "  ok    $CASE: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL  $CASE: $1"; }
eq()   { if [ "$1" = "$2" ]; then ok "$3"; else fail "$3: got '$1', expected '$2'"; fi; }

IMAGE="$(sed -n 's/^ *image: \(postgres:[^ ]*@sha256:[0-9a-f]\{64\}\).*/\1/p' "$ROOT/docker-compose.yml" | head -n 1)"
if [ -z "$IMAGE" ] || ! command -v docker >/dev/null 2>&1 || ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
    echo "rename-paths-sql: needs docker and the pinned image ${IMAGE:-(not found in docker-compose.yml)} on this machine; nothing run."
    exit 2
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/rename-paths-sql.XXXXXX")"
chmod 700 "$WORK"
CONTAINER="rename-paths-sql-$$"
trap 'docker rm -f "$CONTAINER" >/dev/null 2>&1; rm -rf "$WORK"' EXIT

# The functions, as captua-rename.sh has them.
for fn in rename_sql_quote rename_paths_sql; do
    awk -v f="$fn" '$0 ~ "^"f"\\(\\) \\{" { p = 1 } p { print } p && /^}/ { exit }' "$SCRIPTS/captua-rename.sh"
done > "$WORK/functions.sh"
grep -q '^rename_paths_sql() {' "$WORK/functions.sh" || { echo "rename-paths-sql: rename_paths_sql not found in captua-rename.sh"; exit 1; }
# shellcheck source=/dev/null
. "$WORK/functions.sh"

psql_c() { docker exec -i "$CONTAINER" psql -U test -d paths -v ON_ERROR_STOP=1 -qAt "$@"; }

docker run -d --name "$CONTAINER" --network none --pull never \
    -e POSTGRES_USER=test -e POSTGRES_PASSWORD=test -e POSTGRES_DB=paths "$IMAGE" >/dev/null \
    || { echo "rename-paths-sql: the container could not be started"; exit 2; }
ready() { local i; for i in $(seq 1 60); do psql_c -c 'select 1' >/dev/null 2>&1 && return 0; sleep 1; done; return 1; }
ready && sleep 3 && ready || { echo "rename-paths-sql: the server did not become ready"; exit 2; }

psql_c >/dev/null <<'SQL'
CREATE TABLE record_images (id integer PRIMARY KEY, file_path varchar(512) NOT NULL, thumbnail_path varchar(512));
CREATE TABLE colour_card_shots (id integer PRIMARY KEY, file_path varchar(512) NOT NULL, preview_path varchar(512));
INSERT INTO record_images VALUES
  (1, '/var/lib/dtk/projects/p1/img.tif', '/var/lib/dtk/projects/p1/thumbnails/img.jpg'),
  (2, '/var/lib/dtk/mounts/sda1/dtk-projects/p2/x.tif', NULL),
  (3, '/media/other/y.tif', '/media/other/y.jpg'),
  (4, '/var/lib/dtkx/projects/z.tif', '/var/lib/dtkx/projects/z.jpg'),
  (5, '/var/lib/dtk/projects/100%_done/a_b%.tif', '/var/lib/dtk/projects/100%_done/t.jpg'),
  (6, '/var/lib/dtk', NULL),
  (7, '/x/var/lib/dtk/projects/q.tif', NULL),
  (8, '/var/lib/dtk/' || repeat('a', 496), NULL),
  (9, '/var/lib/dtk/' || repeat('b', 499), NULL);
INSERT INTO colour_card_shots VALUES
  (1, '/var/lib/dtk/projects/p1/card.dng', '/var/lib/dtk/projects/p1/card.jpg'),
  (2, '/var/lib/dtkx/card.dng', NULL);
SQL
before_cards="$(psql_c -c "SELECT string_agg(id || ':' || file_path || ':' || coalesce(preview_path, '-'), ' ' ORDER BY id) FROM colour_card_shots")"

CASE="overflow"
eq "$(psql_c -c "SELECT length(file_path) FROM record_images WHERE id IN (8, 9) ORDER BY id" | paste -sd ' ' -)" "509 512" "a 509-character and a 512-character matching path"
eq "$(rename_paths_sql overflow /var/lib/dtk/ /var/lib/captua/ record_images colour_card_shots | psql_c | paste -sd ' ' -)" \
    "record_images.file_path=1 record_images.thumbnail_path=0 colour_card_shots.file_path=0 colour_card_shots.preview_path=0" \
    "the 512-character one is counted: it would not fit once rewritten"
psql_c -c "DELETE FROM record_images WHERE id = 9" >/dev/null
# The tables before any forward run, for the reverse run's round trip.
snapshot() { psql_c -c "SELECT string_agg(r::text, ' ' ORDER BY id) FROM record_images r"; psql_c -c "SELECT string_agg(c::text, ' ' ORDER BY id) FROM colour_card_shots c"; }
original="$(snapshot)"

CASE="count"
eq "$(rename_paths_sql count /var/lib/dtk/ /var/lib/captua/ record_images colour_card_shots | psql_c)" 8 "eight values begin with exactly /var/lib/dtk/"
eq "$(rename_paths_sql count '/var/lib/dtk/projects/100%_' /x/ record_images | psql_c)" 2 "% and _ in a prefix are text, not wildcards"

CASE="first run, record_images only"
out="$(rename_paths_sql update /var/lib/dtk/ /var/lib/captua/ record_images | psql_c)"
eq "$(printf '%s' "$out" | paste -sd ' ' -)" "record_images.file_path=4 record_images.thumbnail_path=2" "it prints the rows it changed, per column"
row() { psql_c -c "SELECT file_path || ' ' || coalesce(thumbnail_path, 'NULL') FROM record_images WHERE id = $1"; }
eq "$(row 1)" "/var/lib/captua/projects/p1/img.tif /var/lib/captua/projects/p1/thumbnails/img.jpg" "a card path and its thumbnail move"
eq "$(row 2)" "/var/lib/captua/mounts/sda1/dtk-projects/p2/x.tif NULL" "a drive path moves, a NULL thumbnail stays NULL"
eq "$(row 3)" "/media/other/y.tif /media/other/y.jpg" "a path under another root is left"
eq "$(row 4)" "/var/lib/dtkx/projects/z.tif /var/lib/dtkx/projects/z.jpg" "/var/lib/dtkx/ is left"
eq "$(row 5)" "/var/lib/captua/projects/100%_done/a_b%.tif /var/lib/captua/projects/100%_done/t.jpg" "a path holding % and _ is rewritten as text"
eq "$(row 6)" "/var/lib/dtk NULL" "the bare directory, without its slash, is left"
eq "$(row 7)" "/x/var/lib/dtk/projects/q.tif NULL" "the prefix elsewhere in a path is left"
eq "$(psql_c -c "SELECT length(file_path) FROM record_images WHERE id = 8")" 512 "the 509-character path is rewritten to 512"
eq "$(psql_c -c "SELECT string_agg(id || ':' || file_path || ':' || coalesce(preview_path, '-'), ' ' ORDER BY id) FROM colour_card_shots")" "$before_cards" "a table left out of the list is not touched"

CASE="both tables"
out="$(rename_paths_sql update /var/lib/dtk/ /var/lib/captua/ record_images colour_card_shots | psql_c)"
eq "$(printf '%s' "$out" | paste -sd ' ' -)" "record_images.file_path=0 record_images.thumbnail_path=0 colour_card_shots.file_path=1 colour_card_shots.preview_path=1" "record_images is done already; the shots move"
eq "$(psql_c -c "SELECT file_path || ' ' || coalesce(preview_path, 'NULL') FROM colour_card_shots WHERE id = 1")" "/var/lib/captua/projects/p1/card.dng /var/lib/captua/projects/p1/card.jpg" "a shot and its preview move"
eq "$(psql_c -c "SELECT file_path FROM colour_card_shots WHERE id = 2")" "/var/lib/dtkx/card.dng" "a shot under /var/lib/dtkx/ is left"

CASE="second run"
snap="$(psql_c -c "SELECT md5(string_agg(r::text, ',' ORDER BY id)) FROM record_images r")$(psql_c -c "SELECT md5(string_agg(c::text, ',' ORDER BY id)) FROM colour_card_shots c")"
out="$(rename_paths_sql update /var/lib/dtk/ /var/lib/captua/ record_images colour_card_shots | psql_c)"
eq "$(printf '%s' "$out" | paste -sd ' ' -)" "record_images.file_path=0 record_images.thumbnail_path=0 colour_card_shots.file_path=0 colour_card_shots.preview_path=0" "it changes nothing and says so"
eq "$(psql_c -c "SELECT md5(string_agg(r::text, ',' ORDER BY id)) FROM record_images r")$(psql_c -c "SELECT md5(string_agg(c::text, ',' ORDER BY id)) FROM colour_card_shots c")" "$snap" "the tables are as the first run left them"

CASE="one transaction"
# A failing statement inside rolls the whole of it back.
out="$( { rename_paths_sql update /var/lib/captua/ /var/lib/dtk/ record_images | sed 's/^COMMIT;$/SELECT 1\/0;\nCOMMIT;/'; } | psql_c 2>&1)"
eq "$(row 1)" "/var/lib/captua/projects/p1/img.tif /var/lib/captua/projects/p1/thumbnails/img.jpg" "an error before COMMIT leaves every column as it was"

CASE="reverse"
psql_c >/dev/null <<'SQL'
INSERT INTO record_images VALUES
  (10, '/var/lib/captua/projects/p1/written-after.tif', '/var/lib/captua/projects/p1/thumbnails/written-after.jpg'),
  (11, '/var/lib/captuax/projects/w.tif', NULL);
SQL
eq "$(rename_paths_sql overflow /var/lib/captua/ /var/lib/dtk/ record_images colour_card_shots | psql_c | paste -sd ' ' -)" \
    "record_images.file_path=0 record_images.thumbnail_path=0 colour_card_shots.file_path=0 colour_card_shots.preview_path=0" \
    "nothing overflows: the old prefix is the shorter"
eq "$(rename_paths_sql count /var/lib/captua/ /var/lib/dtk/ record_images colour_card_shots | psql_c)" 10 "ten values begin with exactly /var/lib/captua/"
out="$(rename_paths_sql update /var/lib/captua/ /var/lib/dtk/ record_images colour_card_shots | psql_c)"
eq "$(printf '%s' "$out" | paste -sd ' ' -)" "record_images.file_path=5 record_images.thumbnail_path=3 colour_card_shots.file_path=1 colour_card_shots.preview_path=1" "it prints the rows it changed, per column"
eq "$(row 10)" "/var/lib/dtk/projects/p1/written-after.tif /var/lib/dtk/projects/p1/thumbnails/written-after.jpg" "a row written after the forward run carries /var/lib/dtk/"
eq "$(row 11)" "/var/lib/captuax/projects/w.tif NULL" "/var/lib/captuax/ is left"
psql_c -c "DELETE FROM record_images WHERE id IN (10, 11)" >/dev/null
eq "$(snapshot)" "$original" "the round trip gives back the tables as they were"
out="$(rename_paths_sql update /var/lib/captua/ /var/lib/dtk/ record_images colour_card_shots | psql_c)"
eq "$(printf '%s' "$out" | paste -sd ' ' -)" "record_images.file_path=0 record_images.thumbnail_path=0 colour_card_shots.file_path=0 colour_card_shots.preview_path=0" "a second reverse run changes nothing"

echo ""
echo "rename-paths-sql: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
