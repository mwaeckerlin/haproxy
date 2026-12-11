# Sourced by the runners of tests/: every compose stack of a runner belongs to
# the checkout. Its project name carries the hash of the path of the checkout,
# the image under test carries it as its tag (the build of
# tests/docker-compose.yml gives it that tag alone), each container carries it
# as the label haproxy.e2e-owner and the run of
# the machine queue as claude.machine-run, one command of a stack runs at a
# time under its flock, and a stack is removed only after its containers were
# listed and every one of them carries this checkout; a listing that fails keeps
# the stack.

HAPROXY_ROOT="$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")"
E2E_OWNER="$(printf '%s' "${HAPROXY_ROOT}" | sha256sum | cut -c1-8)"
export E2E_OWNER
# the images of tests/docker-compose.yml, one set per checkout: the image under
# test, the images derived from it with a test configuration, and the peers
export E2E_IMAGE="mwaeckerlin/haproxy:e2e-${E2E_OWNER}"
export E2E_IMAGE_FORWARD="mwaeckerlin/haproxy:e2e-forward-${E2E_OWNER}"
export E2E_IMAGE_NOHEALTH="mwaeckerlin/haproxy:e2e-nohealth-${E2E_OWNER}"
export E2E_IMAGE_BROKEN="mwaeckerlin/haproxy:e2e-broken-${E2E_OWNER}"
export E2E_IMAGE_EXAMPLE="mwaeckerlin/haproxy:e2e-example-${E2E_OWNER}"
export E2E_IMAGE_PEER="mwaeckerlin/haproxy:e2e-peer-${E2E_OWNER}"
STACK_IMAGES=("${E2E_IMAGE_FORWARD}" "${E2E_IMAGE_NOHEALTH}" "${E2E_IMAGE_BROKEN}" "${E2E_IMAGE_EXAMPLE}" "${E2E_IMAGE_PEER}" "${E2E_IMAGE}")

# stack_use <name> <compose file>: the project of the stack <name> of this
# checkout, under its lock, held until the runner ends
stack_use() {
    STACK_FILE="$2"
    export COMPOSE_PROJECT_NAME="$1-${E2E_OWNER}"
    local lock="${E2E_LOCK_DIR:-${HAPROXY_ROOT}/build}/e2e-$1.lock"
    STACK_LOCK="${lock}"
    mkdir -p "$(dirname "${lock}")"
    exec 9> "${lock}"
    if ! flock -n 9; then
        echo "FAIL  another command of the stack $1 of this checkout runs"
        exit 1
    fi
}

# _owned_containers: the containers of the stack were listed, and each one carries
# the owner label of this checkout
_owned_containers() {
    local listing line
    if ! listing=$(docker ps -a --filter "label=com.docker.compose.project=${COMPOSE_PROJECT_NAME}" --format '{{.ID}} {{.Label "haproxy.e2e-owner"}}'); then
        echo "the containers of the stack ${COMPOSE_PROJECT_NAME} could not be listed, so the stack stays" >&2
        return 1
    fi
    while IFS= read -r line; do
        [[ -z "${line}" ]] && continue
        if [[ "${line}" != *" "* || "${line#* }" != "${E2E_OWNER}" ]]; then
            echo "the stack ${COMPOSE_PROJECT_NAME} holds a container of another owner, or of none, and stays" >&2
            return 1
        fi
    done <<< "${listing}"
}

# _owned_resources <volume|network> <filter>: the volumes or networks that a
# listing names carry the owner label of this checkout, each of them; a listing
# that fails keeps everything. A listing by the name filter matches parts of
# names, so only the names that start with the project name and an underscore count.
_owned_resources() {
    local kind="$1" filter="$2" listing line name
    if ! listing=$(docker "${kind}" ls --filter "${filter}" --format '{{.Name}} {{.Label "haproxy.e2e-owner"}}'); then
        echo "the ${kind}s of the stack ${COMPOSE_PROJECT_NAME} could not be listed (${filter}), so the stack stays" >&2
        return 1
    fi
    while IFS= read -r line; do
        [[ -z "${line}" ]] && continue
        name="${line%% *}"
        if [[ "${filter}" == name=* && "${name}" != "${COMPOSE_PROJECT_NAME}_"* ]]; then
            continue
        fi
        if [[ "${line}" != *" "* || "${line#* }" != "${E2E_OWNER}" ]]; then
            echo "the ${kind} ${name} of the stack ${COMPOSE_PROJECT_NAME} is of another owner, or of none, and stays" >&2
            return 1
        fi
    done <<< "${listing}"
}

# stack_owned: nothing of the stack is of another owner: the containers, and the
# volumes and networks that Compose down would remove, found by the project label
# and by the name prefix of the project
stack_owned() {
    _owned_containers || return 1
    local kind
    for kind in volume network; do
        _owned_resources "${kind}" "label=com.docker.compose.project=${COMPOSE_PROJECT_NAME}" || return 1
        _owned_resources "${kind}" "name=${COMPOSE_PROJECT_NAME}_" || return 1
    done
}

# stack_images_down: removes the images of STACK_IMAGES that exist; an image is
# absent only when the listing succeeded and printed nothing, so a failed
# listing and a failed removal both fail
stack_images_down() {
    local image listing
    for image in "${STACK_IMAGES[@]}"; do
        if ! listing=$(docker image ls --quiet --filter "reference=${image}"); then
            echo "the image ${image} could not be looked up, so it stays" >&2
            return 1
        fi
        if [[ -n "${listing}" ]]; then
            docker image rm "${image}" > /dev/null || return 1
        fi
    done
    return 0
}

# stack_down: removes the stack of STACK_FILE with its volumes and then the
# images of this checkout, when the stack is this checkout's; a failed stack
# removal keeps the images, and a failed removal of the stack or of an image is
# the result
stack_down() {
    stack_owned || return 1
    docker compose -f "${STACK_FILE}" down --volumes --remove-orphans || return 1
    stack_images_down
}

# stack_exit: the EXIT trap of a runner; it removes the stack, a failed cleanup
# turns a green run red, and a red run keeps its status
stack_exit() {
    local status=$?
    trap - EXIT
    if ! stack_down; then
        echo "FAIL  the cleanup of the stack ${COMPOSE_PROJECT_NAME} failed" >&2
        [[ ${status} -ne 0 ]] || status=1
    fi
    exit "${status}"
}
