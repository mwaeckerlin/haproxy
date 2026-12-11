#!/usr/bin/env bash
# Functional e2e tests for mwaeckerlin/haproxy.
# Usage: bash tests/run.sh
set -euo pipefail

cd "$(dirname "$0")/.."
COMPOSE="tests/docker-compose.yml"

source tests/stack.sh
stack_use haproxy-e2e "$COMPOSE"
stack_down || exit 1
trap stack_exit EXIT

PASS=0
FAIL=0
_pass() { PASS=$((PASS + 1)); echo "  PASS  $1"; }
_fail() { FAIL=$((FAIL + 1)); echo "  FAIL  $1: $2"; }

_compose() { docker compose -f "$COMPOSE" "$@"; }
_client() { _compose exec -T client python3 /usr/local/bin/proxy-client.py "$@"; }
# every container of the service, also a stopped one, so that each case runs
# and reports when a container ended
_container() { _compose ps -a -q "$1"; }
_health() { docker inspect --format '{{.State.Health.Status}}' "$(_container "$1")" 2>/dev/null || true; }
_ip() { docker inspect --format '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$(_container "$1")" 2>/dev/null || true; }

# _wait_healthy <service>: the health state of the image's HEALTHCHECK, or of
# the last state seen after 90 s (start period 10 s, interval 30 s)
_wait_healthy() {
    local state=""
    for _ in $(seq 1 90); do
        state="$(_health "$1")"
        [[ "$state" == "healthy" ]] && break
        sleep 1
    done
    echo "$state"
}

echo "==> Building the image under test..."
_compose build haproxy
_compose --profile once build forward nohealth broken example peer

echo "==> Starting test stack..."
_compose up -d haproxy forward nohealth peer client

# 1. the built-in configuration starts and turns healthy from the image's own
# HEALTHCHECK, without root and without any capability
STATE="$(_wait_healthy haproxy)"
if [[ "$STATE" == "healthy" ]]; then
    _pass "default_config_healthy"
else
    _fail "default_config_healthy" "health state «${STATE}»: $(_compose logs --no-color --tail 10 haproxy 2>&1)"
fi

# 2. a configuration of the swarm form turns healthy, also with a backend
# service that does not exist
STATE="$(_wait_healthy forward)"
if [[ "$STATE" == "healthy" ]]; then
    _pass "forward_config_healthy_with_absent_backend"
else
    _fail "forward_config_healthy_with_absent_backend" "health state «${STATE}»: $(_compose logs --no-color --tail 10 forward 2>&1)"
fi

# 3. the backend gets the PROXY protocol v2 header with the address and the
# port of the client, which differ from those of haproxy
OUT="$(_client forward 10025 hello-through-haproxy 2>&1 || true)"
LOCAL="$(sed -n 's/^local=//p' <<< "$OUT")"
ANSWER="$(sed -n 's/^answer=//p' <<< "$OUT")"
CLIENT_IP="$(_ip client)"
FORWARD_IP="$(_ip forward)"
if [[ -n "$LOCAL" && "${LOCAL%:*}" == "$CLIENT_IP" && "$CLIENT_IP" != "$FORWARD_IP" \
        && "$ANSWER" == "PROXY v2 TCP4 src=${LOCAL} dst="*":10025 data=hello-through-haproxy" ]]; then
    _pass "send_proxy_v2_carries_client_address"
else
    _fail "send_proxy_v2_carries_client_address" "client ${CLIENT_IP} (${LOCAL}), haproxy ${FORWARD_IP}, answer «${ANSWER}»"
fi

# 4. control of the peer: a connection that reaches it without the header is
# answered as such, so the answer of case 3 comes from the header of haproxy
OUT="$(_client peer 10025 direct-connection-without-any-header 2>&1 || true)"
ANSWER="$(sed -n 's/^answer=//p' <<< "$OUT")"
if [[ "$ANSWER" == "NO PROXY V2 HEADER" ]]; then
    _pass "peer_refuses_connection_without_header"
else
    _fail "peer_refuses_connection_without_header" "answer «${ANSWER}»"
fi

# 5. the log of haproxy names the client of each forwarded connection; the
# line is written when the connection ends, so the check repeats for up to 10 s
LOGGED=no
for _ in $(seq 1 10); do
    LOG="$(_compose logs --no-color forward 2>&1 || true)"
    if [[ -n "$LOCAL" && "$LOG" == *"${LOCAL} ["* ]]; then
        LOGGED=yes
        break
    fi
    sleep 1
done
if [[ "$LOGGED" == yes ]]; then
    _pass "log_names_client_address"
else
    _fail "log_names_client_address" "no log line with ${LOCAL}: $(_compose logs --no-color --tail 5 forward 2>&1)"
fi

# 6. a frontend whose backend service does not exist closes the connection
# and leaves the other frontends working
OUT="$(_client forward 10143 to-nowhere 2>&1 || true)"
ANSWER="$(sed -n 's/^answer=//p' <<< "$OUT")"
END="$(sed -n 's/^end=//p' <<< "$OUT")"
if [[ "$OUT" == *"local="* && -z "$ANSWER" && "$END" == closed ]]; then
    _pass "absent_backend_closes_connection"
else
    _fail "absent_backend_closes_connection" "output «${OUT}»"
fi

# 7. the health check fails on a running haproxy whose configuration has no
# frontend health
RUNNING="$(docker inspect --format '{{.State.Running}}' "$(_container nohealth)" 2>&1 || true)"
PROBE_OUT="$(_compose exec -T nohealth /usr/bin/init --healthcheck 2>&1)" && PROBE_STATUS=0 || PROBE_STATUS=$?
if [[ "$RUNNING" == true && "$PROBE_STATUS" -ne 0 && "$PROBE_OUT" == *"nothing answers on 127.0.0.1:8404"* ]]; then
    _pass "healthcheck_fails_without_health_frontend"
else
    _fail "healthcheck_fails_without_health_frontend" "running «${RUNNING}», status ${PROBE_STATUS}: ${PROBE_OUT}"
fi
if _compose exec -T forward /usr/bin/init --healthcheck; then
    _pass "healthcheck_passes_with_health_frontend"
else
    _fail "healthcheck_passes_with_health_frontend" "the check failed"
fi

# 8. a configuration that haproxy refuses stops the container with its alert
BROKEN_OUT="$(_compose --profile once run -T --rm --no-deps broken 2>&1)" && BROKEN_STATUS=0 || BROKEN_STATUS=$?
if [[ "$BROKEN_STATUS" -ne 0 && "$BROKEN_OUT" == *"[ALERT]"*"no-such-keyword"* ]]; then
    _pass "broken_config_stops_with_alert"
else
    _fail "broken_config_stops_with_alert" "status ${BROKEN_STATUS}: ${BROKEN_OUT}"
fi

# the example of the README for a swarm is a valid configuration, also while
# none of its backend services exists
EXAMPLE_OUT="$(_compose --profile once run -T --rm --no-deps example -c 2>&1)" && EXAMPLE_STATUS=0 || EXAMPLE_STATUS=$?
if [[ "$EXAMPLE_STATUS" -eq 0 && "$EXAMPLE_OUT" != *"[ALERT]"* ]]; then
    _pass "swarm_example_is_valid"
else
    _fail "swarm_example_is_valid" "status ${EXAMPLE_STATUS}: ${EXAMPLE_OUT}"
fi

# 9. an argument goes to haproxy: -c checks the configuration and ends, with
# status 0 for the built-in one and with the alert for a broken one
CHECK_OUT="$(_compose run -T --rm --no-deps haproxy -c 2>&1)" && CHECK_STATUS=0 || CHECK_STATUS=$?
BAD_OUT="$(_compose --profile once run -T --rm --no-deps broken -c 2>&1)" && BAD_STATUS=0 || BAD_STATUS=$?
if [[ "$CHECK_STATUS" -eq 0 && "$CHECK_OUT" != *"[ALERT]"* && "$BAD_STATUS" -ne 0 && "$BAD_OUT" == *"[ALERT]"*"no-such-keyword"* ]]; then
    _pass "argument_c_checks_configuration"
else
    _fail "argument_c_checks_configuration" "built-in: status ${CHECK_STATUS}: ${CHECK_OUT}; broken: status ${BAD_STATUS}: ${BAD_OUT}"
fi

# 10. the user the server runs as, and its uid, in the image and in the process
PASSWD="$(_compose cp haproxy:/etc/passwd - | tar -xO || true)"
RUN_UID="$(awk -F: '$1 == "somebody" { print $3 }' <<< "$PASSWD")"
IMAGE_USER="$(docker image inspect --format '{{.Config.User}}' "$E2E_IMAGE")"
# docker top needs the column pid beside the uid
PROCESS_UIDS="$(docker top "$(_container haproxy)" -o pid,uid 2>&1 | awk 'NR > 1 { print $2 }' | sort -u | tr -d '\n' || true)"
if [[ "$IMAGE_USER" == "somebody" && "$RUN_UID" == "100" && "$PROCESS_UIDS" == "100" ]]; then
    _pass "runs_as_somebody_uid_100"
else
    _fail "runs_as_somebody_uid_100" "image user «${IMAGE_USER}», uid in /etc/passwd «${RUN_UID}», uids of the processes «${PROCESS_UIDS}»"
fi

# 11. the container that forwards holds no capability, cannot gain one, and
# runs on a read-only root file system
CAPS="$(docker inspect --format '{{.HostConfig.CapAdd}} {{.HostConfig.CapDrop}} {{.HostConfig.SecurityOpt}} {{.HostConfig.ReadonlyRootfs}} {{.HostConfig.Privileged}}' "$(_container forward)" 2>&1 || true)"
if [[ "$CAPS" == "[] [ALL] [no-new-privileges:true] true false" ]]; then
    _pass "no_capability_read_only"
else
    _fail "no_capability_read_only" "«${CAPS}»"
fi

# 12. every port that the containers of the image accept from the network lies
# above 1024: the forwarding one accepts 10025 and 10143 and nothing below,
# the health frontend is not reachable from the network
OPEN_FORWARD="$(_compose exec -T client python3 /usr/local/bin/open-ports.py forward 1 10200 2>&1 | tr '\n' ' ' || true)"
OPEN_DEFAULT="$(_compose exec -T client python3 /usr/local/bin/open-ports.py haproxy 1 10200 2>&1 | tr '\n' ' ' || true)"
if [[ "$OPEN_FORWARD" == "10025 10143 " && -z "$OPEN_DEFAULT" ]]; then
    _pass "listens_only_above_1024"
else
    _fail "listens_only_above_1024" "forward accepts «${OPEN_FORWARD}», haproxy accepts «${OPEN_DEFAULT}»"
fi

# 13. headless: no shell, no busybox, no package manager in the image
for probe in /bin/sh /bin/busybox /bin/bash /sbin/apk; do
    status=0
    docker run --rm --pull=never --cap-drop ALL --label "claude.machine-run=${PACTA_LOCK_HOLDER_MACHINE:-}" \
        --label "haproxy.e2e-owner=${E2E_OWNER}" --entrypoint "$probe" "$E2E_IMAGE" -c : > /dev/null 2>&1 || status=$?
    # docker reports 127 when the program cannot be found
    if [[ "$status" -eq 127 ]]; then
        _pass "no_${probe##*/}"
    else
        _fail "no_${probe##*/}" "docker run ended with status ${status}"
    fi
done

echo ""
echo "==> Functional results: ${PASS} passed, ${FAIL} failed"
[[ ${FAIL} -eq 0 ]] || exit 1
