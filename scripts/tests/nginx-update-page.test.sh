#!/bin/bash
# nginx-update-page.test.sh: nginx.conf's answer while an update or a
# rollback has Captua down (NEH-411), against the real nginx.
#
# The image docker-compose.pi.yml pins is started with this checkout's
# nginx.conf and a directory of the test's own mounted where the Pi mounts
# /run/captua-nginx-page. Nothing listens upstream: the frontend and the
# backend names resolve to the container itself, where nothing answers, so
# every proxied request fails as it does while Captua is stopped.
#
# Cases: with the page in the directory (index.html as update.sh copies it,
# state.json {"state":"updating"}), a page request gets the page with 200,
# state.json gets itself, and /api/health gets the page server's 503 JSON
# body, all with Cache-Control: no-store, as scripts/update-page/serve.py
# answers; with the directory empty, the same requests get nginx's 502, with
# no no-store header, as without this change; and the page coming and going
# needs no reload of nginx.
#
# Needs docker, curl and the pinned nginx image on this machine (the bench Pi
# has them, and CI's docker job pulls the image); exits 2, having run
# nothing, without them.
#
# Version: 0.4.0

set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPTS="$(dirname "$HERE")"
ROOT="$(dirname "$SCRIPTS")"
PASS=0; FAIL=0
CASE=""
ok()   { PASS=$((PASS + 1)); echo "  ok    $CASE: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL  $CASE: $1"; }
eq()   { if [ "$1" = "$2" ]; then ok "$3"; else fail "$3: got '$1', expected '$2'"; fi; }

IMAGE="$(sed -n 's/^ *image: \(nginx:[^ ]*@sha256:[0-9a-f]\{64\}\).*/\1/p' "$ROOT/docker-compose.pi.yml" | head -n 1)"
if [ -z "$IMAGE" ] || ! command -v docker >/dev/null 2>&1 || ! command -v curl >/dev/null 2>&1 \
        || ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
    echo "nginx-update-page: needs docker, curl and the pinned image ${IMAGE:-(not found in docker-compose.pi.yml)} on this machine; nothing run."
    exit 2
fi
MOUNT="$(sed -n 's/^ *- \/run\/captua-nginx-page:\(\/[^:]*\):ro$/\1/p' "$ROOT/docker-compose.pi.yml" | head -n 1)"
if [ -z "$MOUNT" ]; then
    echo "nginx-update-page: docker-compose.pi.yml mounts no /run/captua-nginx-page read-only"
    exit 1
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/nginx-update-page.XXXXXX")"
chmod 755 "$WORK"
PAGE="$WORK/page"
mkdir -p "$PAGE"
chmod 755 "$PAGE"
CONTAINER="nginx-update-page-$$"
trap 'docker rm -f "$CONTAINER" >/dev/null 2>&1; rm -rf "$WORK"' EXIT

docker run -d --name "$CONTAINER" --pull never \
    --add-host frontend:127.0.0.1 --add-host host.docker.internal:127.0.0.1 \
    -v "$ROOT/nginx.conf:/etc/nginx/nginx.conf:ro" -v "$PAGE:$MOUNT:ro" \
    -p 127.0.0.1::80 "$IMAGE" >/dev/null \
    || { echo "nginx-update-page: the container could not be started"; exit 2; }
PORT=""
for _ in $(seq 1 30); do
    PORT="$(docker port "$CONTAINER" 80/tcp 2>/dev/null | sed -n 's/^127\.0\.0\.1:\([0-9]*\)$/\1/p' | head -n 1)"
    [ -n "$PORT" ] && curl -s -o /dev/null --max-time 2 "http://127.0.0.1:$PORT/" && break
    sleep 1
done
if [ -z "$PORT" ]; then
    echo "nginx-update-page: nginx did not answer; its log:"
    docker logs "$CONTAINER" 2>&1 | tail -n 20
    exit 1
fi

# get <path>: leaves CODE, BODY and HEADERS (lower-cased names).
get() {
    local out="$WORK/body" hdr="$WORK/headers"
    CODE="$(curl -s -o "$out" -D "$hdr" -w '%{http_code}' --max-time 5 "http://127.0.0.1:$PORT$1")"
    BODY="$(cat "$out" 2>/dev/null)"
    HEADERS="$(tr -d '\r' < "$hdr" | tr '[:upper:]' '[:lower:]')"
}
header() { printf '%s\n' "$HEADERS" | sed -n "s/^$1: //p" | head -n 1; }

page_absent() {
    CASE="no page ($1)"
    for path in / /dashboard /state.json /api/health /api/cameras/capture; do
        get "$path"
        eq "$CODE" 502 "$path answers 502"
        case "$BODY" in *"502 Bad Gateway"*) ok "$path: nginx's 502 page" ;; *) fail "$path: body is '$BODY'" ;; esac
        eq "$(header cache-control)" "" "$path: no Cache-Control"
    done
}

page_absent "before"

CASE="the page in place"
cp "$SCRIPTS/update-page/index.html" "$PAGE/index.html"
printf '{"state":"updating"}\n' > "$PAGE/state.json"
chmod 644 "$PAGE/index.html" "$PAGE/state.json"
for path in / /dashboard "/dashboard/projects/1?x=2" /index.html; do
    get "$path"
    eq "$CODE" 200 "$path answers 200"
    if [ "$BODY" = "$(cat "$SCRIPTS/update-page/index.html")" ]; then ok "$path: the update page"; else fail "$path: not the update page"; fi
    case "$(header content-type)" in text/html*) ok "$path: text/html" ;; *) fail "$path: content-type '$(header content-type)'" ;; esac
    eq "$(header cache-control)" "no-store" "$path: Cache-Control no-store"
    eq "$(header x-content-type-options)" "nosniff" "$path: nosniff"
done
get /state.json
eq "$CODE" 200 "/state.json answers 200"
eq "$BODY" '{"state":"updating"}' "/state.json is itself"
eq "$(header content-type)" "application/json" "/state.json: application/json"
eq "$(header cache-control)" "no-store" "/state.json: no-store"
for path in /api/health /api/cameras /api/cameras/capture /api/records/images/5/thumbnail; do
    get "$path"
    eq "$CODE" 503 "$path answers 503"
    eq "$BODY" '{"status":"unavailable","detail":"Captua is stopped for an update."}' "$path: the page server's body"
    eq "$(header content-type)" "application/json" "$path: application/json"
    eq "$(header cache-control)" "no-store" "$path: no-store"
done

# The page goes as update.sh removes it, files first, the directory kept.
rm -f "$PAGE/index.html" "$PAGE/state.json"
page_absent "after, with no reload"

echo ""
echo "nginx-update-page: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
