#!/bin/sh
# Black-box smoke tests for the squid-alpine-ssl image.
# Usage: sh tests/smoke.sh [test_name ...]     (names with or without the t_ prefix)
# Env:   IMAGE=squid-alpine-ssl:test   SKIP_BUILD=1 to skip `docker build`
# Exit:  0 all pass/skip, 1 any failure or build failure, 2 unknown test name.

IMAGE=${IMAGE:-squid-alpine-ssl:test}
NET=squid-smoke
LABEL=squid-smoke-run=$$
ROOT=$(cd "$(dirname "$0")/.." && pwd)
FIXTURES=$ROOT/tests/fixtures
# Keep Git Bash/MSYS from rewriting container paths such as /etc/squid-cert.
export MSYS_NO_PATHCONV=1

ALL_TESTS="http_plain https_tunnel https_bumped runs_as_squid key_permissions image_size restart_keeps_ca fast_stop foreign_owned_mounts custom_subject nobump_splices old_config_clear_error restart_after_kill partial_cache_repaired cert_only_private_pem intermediate_fetching deny_to_localhost no_version_string"

# --- helpers ---------------------------------------------------------------

# host_path <path>: path form that `docker run -v` accepts on this host.
host_path() {
    if command -v cygpath >/dev/null 2>&1; then
        cygpath -m "$1"
    else
        printf '%s\n' "$1"
    fi
}

# skip <reason>: call from a test to report SKIP (return code 200).
skip() {
    printf '%s\n' "$*" > "$WORK/skip_reason"
    return 200
}

cleanup() {
    ids=$(docker ps -aq --filter "label=$LABEL" 2>/dev/null)
    if [ -n "$ids" ]; then docker rm -f -v $ids >/dev/null 2>&1; fi
    docker network rm "$NET" >/dev/null 2>&1
    vols=$(docker volume ls -q --filter "label=$LABEL" 2>/dev/null)
    if [ -n "$vols" ]; then docker volume rm -f $vols >/dev/null 2>&1; fi
    if [ -n "$WORK" ]; then rm -rf "$WORK"; fi
}

wait_healthy() {
    i=0
    while [ "$i" -lt 60 ]; do
        st=$(docker inspect -f '{{.State.Health.Status}}' "$1" 2>/dev/null)
        [ "$st" = healthy ] && return 0
        sleep 1
        i=$((i + 1))
    done
    echo "container $1 never became healthy (last status: ${st:-none})" >&2
    docker logs --tail 20 "$1" >&2 2>&1
    return 1
}

# start_proxy <name> [extra docker run args...]
start_proxy() {
    name=$1; shift
    vol=squid-smoke-$$-$name
    docker volume create --label "$LABEL" "$vol" >/dev/null || return 1
    docker run -d --name "$name" --network "$NET" --label "$LABEL" \
        -v "$vol":/etc/squid-cert "$@" "$IMAGE" >/dev/null || return 1
    wait_healthy "$name"
}

# client_curl <curl args...>   (CA dir is mounted at /ca)
client_curl() {
    docker run --rm --network "$NET" -v "$(host_path "$CA_DIR")":/ca:ro \
        curlimages/curl --max-time 20 "$@"
}

# client_issuer <proxy_host:port> <host>
client_issuer() {
    docker run --rm --network "$NET" --entrypoint sh alpine/openssl -c \
        'timeout 20 openssl s_client -proxy "$1" -connect "$2:443" -servername "$2" </dev/null 2>/dev/null | openssl x509 -noout -issuer' \
        sh "$1" "$2"
}

# issuer_not_squid <proxy_host:port> <host>: succeeds only if an issuer line was
# obtained AND it is not the squid CA (empty/failed output must not pass).
issuer_not_squid() {
    out=$(client_issuer "$1" "$2") || return 1
    case $out in issuer=*) ;; *) return 1 ;; esac
    ! printf '%s\n' "$out" | grep -q "CN *= *squid.local"
}

# fetch_ca <name> <dest_dir>
fetch_ca() {
    docker cp "$1:/etc/squid-cert/CA.pem" "$(host_path "$2")/CA.pem"
}

# --- tests -----------------------------------------------------------------

t_http_plain()      { [ "$(client_curl -s -o /dev/null -w '%{http_code}' -x http://sq:3128 http://example.com)" = 200 ]; }
t_https_tunnel()    { issuer_not_squid sq:3128 example.com; }
t_https_bumped()    { client_issuer sq:4128 example.com | grep -q "CN *= *squid.local" &&
                      [ "$(client_curl --cacert /ca/CA.pem -s -o /dev/null -w '%{http_code}' -x http://sq:4128 https://example.com)" = 200 ]; }
t_runs_as_squid()   { p=$(docker exec sq ps -o user,pid,args)   # squid -N is PID 1 and runs as squid, nothing squid-related as root
                      printf '%s\n' "$p" | grep -E '^squid +1 +squid -N' >/dev/null &&
                      ! printf '%s\n' "$p" | grep -E '^root .*squid' >/dev/null; }
t_key_permissions() { [ "$(docker exec sq stat -c %a /etc/squid-cert/private.pem)" = 600 ]; }
t_image_size()      { [ "$(docker image inspect -f '{{.Size}}' "$IMAGE")" -lt 41943040 ]; }   # < 40 MiB

t_restart_keeps_ca()    { a=$(docker exec sq openssl x509 -in /etc/squid-cert/CA.pem -noout -fingerprint -sha256)
                          docker restart sq >/dev/null && wait_healthy sq
                          b=$(docker exec sq openssl x509 -in /etc/squid-cert/CA.pem -noout -fingerprint -sha256)
                          [ -n "$a" ] && [ "$a" = "$b" ]; }
t_fast_stop()           { start_proxy sq2 || return 1
                          s=$(date +%s); docker stop sq2 >/dev/null; [ $(( $(date +%s) - s )) -lt 10 ]; }
t_foreign_owned_mounts(){ d=$(mktemp -d); chmod 755 "$d"; mkdir -p "$d/log" "$d/cache"
                          hd=$(host_path "$d")
                          docker run --rm -v "$hd:/d" alpine chown -R 4242:4242 /d
                          uid=$(docker run --rm -v "$hd:/d" alpine stat -c %u /d/log)
                          if [ "$uid" != 4242 ]; then
                              rm -rf "$d"
                              skip "bind-mount ownership cannot be emulated on this host (uid seen: $uid)"; return $?
                          fi
                          start_proxy sq3 -v "$hd/log:/var/log/squid" -v "$hd/cache:/var/cache/squid" &&
                          client_curl -s -o /dev/null -x http://sq3:3128 http://example.com &&
                          docker exec sq3 test -s /var/log/squid/access.log; rc=$?
                          docker rm -f -v sq3 >/dev/null 2>&1
                          docker run --rm -v "$hd:/d" alpine chown -R "$(id -u):$(id -g)" /d; rm -rf "$d"; return $rc; }
t_custom_subject()      { start_proxy sq4 -e CN=test.example -e O=Acme &&
                          docker exec sq4 openssl x509 -in /etc/squid-cert/CA.pem -noout -subject | grep -q "CN *= *test.example"; }

t_nobump_splices()      { start_proxy sq5 -v "$(host_path "$FIXTURES")/nobump-test.txt:/etc/squid/nobump.txt:ro" &&
                          issuer_not_squid sq5:4128 example.com; }
t_old_config_clear_error() {
                          docker run -d --name sq6 --network "$NET" --label "$LABEL" \
                              -v "$(host_path "$FIXTURES")/squid-r3.conf:/etc/squid/squid.conf:ro" "$IMAGE" >/dev/null || return 1
                          i=0
                          while [ "$i" -lt 60 ] && [ "$(docker inspect -f '{{.State.Running}}' sq6)" = true ]; do sleep 1; i=$((i + 1)); done
                          [ "$(docker inspect -f '{{.State.ExitCode}}' sq6)" = 78 ] &&
                          docker logs sq6 2>&1 | grep -q "Upgrading from r3"; }

t_restart_after_kill()  { start_proxy sq7 || return 1
                          docker kill sq7 >/dev/null && docker start sq7 >/dev/null && wait_healthy sq7; }
t_partial_cache_repaired() {
                          cv=squid-smoke-$$-cache8
                          docker volume create --label "$LABEL" "$cv" >/dev/null || return 1
                          start_proxy sq8 -v "$cv":/var/cache/squid || return 1
                          docker stop sq8 >/dev/null
                          docker run --rm -v "$cv":/c alpine sh -c 'test -d /c/0F && rm -rf /c/0F && ! test -d /c/0F' || return 1
                          docker start sq8 >/dev/null && wait_healthy sq8 &&
                          docker exec sq8 test -d /var/cache/squid/0F; }
t_cert_only_private_pem() {
                          vol=squid-smoke-$$-sq9
                          docker volume create --label "$LABEL" "$vol" >/dev/null || return 1
                          docker run --rm --label "$LABEL" -v "$vol":/c --entrypoint sh alpine/openssl -c \
                              'openssl req -x509 -new -newkey rsa:2048 -sha256 -days 30 -nodes -keyout /c/private.pem -out /c/private.pem -subj /CN=user.supplied -addext basicConstraints=critical,CA:TRUE >/dev/null 2>&1' || return 1
                          start_proxy sq9 || return 1
                          a=$(docker exec sq9 openssl x509 -in /etc/squid-cert/private.pem -noout -fingerprint -sha256)
                          b=$(docker exec sq9 openssl x509 -in /etc/squid-cert/CA.pem -noout -fingerprint -sha256)
                          [ -n "$a" ] && [ "$a" = "$b" ] && docker exec sq9 test -s /etc/squid-cert/CA.der; }

# Server sends an incomplete chain; squid must fetch the missing intermediate itself (from PR #10).
t_intermediate_fetching() { [ "$(client_curl --cacert /ca/CA.pem -s -o /dev/null -w '%{http_code}' -x http://sq:4128 https://incomplete-chain.badssl.com/)" = 200 ]; }
# Clients must not reach services on the proxy host via the proxy: 403, not 503 "connection refused" (from PR #5).
t_deny_to_localhost()   { [ "$(client_curl -s -o /dev/null -w '%{http_code}' -x http://sq:3128 http://127.0.0.1:8080/)" = 403 ]; }
# Error pages and headers must not reveal the squid version (from PR #5).
t_no_version_string()   { out=$(client_curl -s -i -x http://sq:3128 http://127.0.0.1:8080/) || return 1
                          case $out in HTTP/*) ;; *) return 1 ;; esac
                          ! printf '%s\n' "$out" | grep -qi 'squid/[0-9]'; }

# --- runner ----------------------------------------------------------------

[ $# -eq 0 ] && set -- $ALL_TESTS
TESTS=
for t in "$@"; do
    t=${t#t_}
    case " $ALL_TESTS " in
        *" $t "*) TESTS="$TESTS $t" ;;
        *) echo "unknown test: $t (available: $ALL_TESTS)" >&2; exit 2 ;;
    esac
done

WORK=$(mktemp -d) || exit 1
CA_DIR=$WORK/ca
mkdir -p "$CA_DIR"
trap cleanup EXIT
trap 'exit 130' INT TERM

if [ "${SKIP_BUILD:-0}" != 1 ]; then
    echo "== docker build -t $IMAGE"
    if ! docker build -t "$IMAGE" "$(host_path "$ROOT")"; then
        echo "FAIL: docker build" >&2
        exit 1
    fi
fi

docker network rm "$NET" >/dev/null 2>&1
docker network create "$NET" >/dev/null || { echo "FAIL: cannot create network $NET" >&2; exit 1; }

echo "== starting default proxy (sq)"
if ! start_proxy sq || ! fetch_ca sq "$CA_DIR"; then
    echo "FAIL: default proxy setup" >&2
    exit 1
fi

pass=0; fail=0; skipped=0
for t in $TESTS; do
    rm -f "$WORK/skip_reason"
    ( "t_$t" )
    rc=$?
    case $rc in
        0)   echo "PASS $t"; pass=$((pass + 1)) ;;
        200) echo "SKIP $t: $(cat "$WORK/skip_reason" 2>/dev/null)"; skipped=$((skipped + 1)) ;;
        *)   echo "FAIL $t"; fail=$((fail + 1)) ;;
    esac
done

echo "== $pass passed, $fail failed, $skipped skipped"
[ "$fail" -eq 0 ]
