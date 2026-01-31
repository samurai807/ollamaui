#!/usr/bin/env bash

set -euo pipefail

CONTAINER_NAME="ollama-ui-browser-sandbox"
IMAGE_NAME="browserless/chrome:latest"
HOST_PORT="${AGENT_BROWSERLESS_PORT:-3000}"
CONTAINER_PORT=3000
PYTHON_CONTAINER_NAME="ollama-ui-python-executor"
PYTHON_IMAGE="ollama-ui-agent-executor:latest"
PYTHON_IMAGE_FALLBACK="python:3.11-slim"
APP_SUPPORT_DIR="${HOME}/Library/Application Support/OllamaUI"
PORT_FILE="${APP_SUPPORT_DIR}/agent-port"
WORKSPACE_DIR="${APP_SUPPORT_DIR}/workspace"
WORKSPACE_SUBDIRS=("plan" "documents" "images" "code" "artifacts" "sessions" "python_runs" "node_runs")
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PYTHON_HELPERS_DIR="${SCRIPT_DIR}/python_helpers"

info() { printf "\033[1;34m[setup-agent]\033[0m %s\n" "$*"; }
err() { printf "\033[1;31m[setup-agent]\033[0m %s\n" "$*" >&2; }

require_docker() {
    if ! command -v docker >/dev/null 2>&1; then
        err "Docker CLI not found in PATH."
        exit 1
    fi

    if ! docker info >/dev/null 2>&1; then
        err "Docker daemon not reachable. Start Docker Desktop first."
        exit 1
    fi
}

pull_image_if_needed() {
    local image="$1"
    if docker image inspect "$image" >/dev/null 2>&1; then
        info "Image $image already present."
    else
        info "Pulling $image..."
        docker pull "$image"
    fi
}

build_agent_executor_image() {
    local dockerfile="${SCRIPT_DIR}/Dockerfile.agent-executor"

    if [[ ! -f "$dockerfile" ]]; then
        info "Dockerfile.agent-executor not found, using fallback image..."
        PYTHON_IMAGE="$PYTHON_IMAGE_FALLBACK"
        return
    fi

    if docker image inspect "$PYTHON_IMAGE" >/dev/null 2>&1; then
        info "Agent executor image already built."
        return
    fi

    info "Building agent executor image (includes Python + Node.js)..."
    info "This may take a few minutes on first run..."

    if docker build -t "$PYTHON_IMAGE" -f "$dockerfile" "$SCRIPT_DIR"; then
        info "Agent executor image built successfully."
    else
        err "Failed to build agent executor image, falling back to $PYTHON_IMAGE_FALLBACK"
        PYTHON_IMAGE="$PYTHON_IMAGE_FALLBACK"
    fi
}

container_exists() {
    docker ps -a --format '{{.Names}}' | grep -Fxq "$CONTAINER_NAME"
}

get_container_host_port() {
    docker inspect -f '{{range $p,$cfg := .NetworkSettings.Ports}}{{if eq $p "3000/tcp"}}{{(index $cfg 0).HostPort}}{{end}}{{end}}' "$CONTAINER_NAME" 2>/dev/null || true
}

container_workspace_mount() {
    docker inspect -f '{{range .Mounts}}{{if eq .Destination "/workspace"}}{{.Source}}{{end}}{{end}}' "$CONTAINER_NAME" 2>/dev/null || true
}

ensure_port_free() {
    if lsof -nP -i TCP:"$HOST_PORT" | grep LISTEN >/dev/null 2>&1; then
        err "Host port ${HOST_PORT} is already in use. Set AGENT_BROWSERLESS_PORT to a free port and rerun."
        exit 1
    fi
}

setup_workspace() {
    info "Ensuring workspace at ${WORKSPACE_DIR}"
    mkdir -p "${WORKSPACE_DIR}"
    for dir in "${WORKSPACE_SUBDIRS[@]}"; do
        mkdir -p "${WORKSPACE_DIR}/${dir}"
    done
}

ensure_container() {
    if container_exists; then
        status="$(docker inspect -f '{{.State.Status}}' "$CONTAINER_NAME")"
        info "Existing container state: $status"
        mount_source="$(container_workspace_mount)"
        if [[ -z "$mount_source" || "$mount_source" != "$WORKSPACE_DIR" ]]; then
            info "Workspace mount changed; recreating container..."
            docker rm -f "$CONTAINER_NAME" >/dev/null
            create_container
            return
        fi
        case "$status" in
            running)
                info "Container already running."
                ;;
            exited|created|paused)
                info "Starting container..."
                ensure_port_free
                docker start "$CONTAINER_NAME" >/dev/null
                ;;
            *)
                info "Recreating container to match requested configuration..."
                docker rm -f "$CONTAINER_NAME" >/dev/null
                create_container
                ;;
        esac
    else
        create_container
    fi
}

create_container() {
    info "Creating container $CONTAINER_NAME..."
    ensure_port_free
    docker run -d \
        --name "$CONTAINER_NAME" \
        -p "${HOST_PORT}:${CONTAINER_PORT}" \
        -v "${WORKSPACE_DIR}:/workspace" \
        --shm-size 2gb \
        -e DEFAULT_LAUNCH_ARGS='["--no-sandbox"]' \
        "$IMAGE_NAME" >/dev/null
}

verify_running() {
    status="$(docker inspect -f '{{.State.Status}}' "$CONTAINER_NAME")"
    if [[ "$status" != "running" ]]; then
        err "Container failed to reach running state (status: $status)."
        exit 1
    fi

    info "Container is running on http://localhost:${HOST_PORT}"
}

python_container_exists() {
    docker ps -a --format '{{.Names}}' | grep -Fxq "$PYTHON_CONTAINER_NAME"
}

create_python_container() {
    info "Creating container $PYTHON_CONTAINER_NAME..."
    docker run -d \
        --name "$PYTHON_CONTAINER_NAME" \
        -v "${WORKSPACE_DIR}:/workspace" \
        -w /workspace \
        "$PYTHON_IMAGE" \
        tail -f /dev/null >/dev/null
}

ensure_python_container() {
    if python_container_exists; then
        status="$(docker inspect -f '{{.State.Status}}' "$PYTHON_CONTAINER_NAME")"
        info "Python container state: $status"
        case "$status" in
            running)
                info "Python executor already running."
                ;;
            exited|created|paused)
                info "Starting python executor..."
                docker start "$PYTHON_CONTAINER_NAME" >/dev/null
                ;;
            *)
                info "Recreating python executor container..."
                docker rm -f "$PYTHON_CONTAINER_NAME" >/dev/null
                create_python_container
                ;;
        esac
    else
        create_python_container
    fi
}

verify_python_running() {
    status="$(docker inspect -f '{{.State.Status}}' "$PYTHON_CONTAINER_NAME")"
    if [[ "$status" != "running" ]]; then
        err "Python executor container failed to start (status: $status)."
        exit 1
    fi

    info "Python executor ready (container: $PYTHON_CONTAINER_NAME)."
}

install_python_helpers() {
    if [[ ! -f "${PYTHON_HELPERS_DIR}/agent_tools.py" ]]; then
        info "No agent_tools.py found at ${PYTHON_HELPERS_DIR}; skipping helper install."
        return
    fi

    info "Installing agent_tools library in Python container..."

    # Copy the helper library to the container's site-packages
    docker cp "${PYTHON_HELPERS_DIR}/agent_tools.py" \
        "${PYTHON_CONTAINER_NAME}:/usr/local/lib/python3.11/site-packages/agent_tools.py"

    # Verify the install
    if docker exec "$PYTHON_CONTAINER_NAME" python3 -c "import agent_tools; print('agent_tools loaded')" >/dev/null 2>&1; then
        info "agent_tools library installed successfully."
    else
        err "Failed to install agent_tools library."
        exit 1
    fi
}

persist_port_preference() {
    mkdir -p "${APP_SUPPORT_DIR}"
    printf "%s" "$HOST_PORT" > "${PORT_FILE}"
    info "Saved preferred port (${HOST_PORT}) to ${PORT_FILE}."

    if command -v defaults >/dev/null 2>&1; then
        defaults write com.padaize.Ollama-UI AgentBrowserlessPort -int "$HOST_PORT" >/dev/null
        info "Stored port in defaults domain com.padaize.Ollama-UI."
    else
        info "defaults command not available; skipping defaults persistence."
    fi
}

rebuild_agent_image() {
    info "Forcing rebuild of agent executor image..."
    docker rmi -f "$PYTHON_IMAGE" 2>/dev/null || true
    docker rm -f "$PYTHON_CONTAINER_NAME" 2>/dev/null || true
    build_agent_executor_image
}

main() {
    # Handle --rebuild flag to force image rebuild
    if [[ "${1:-}" == "--rebuild" ]]; then
        require_docker
        rebuild_agent_image
        shift
    fi

    require_docker
    setup_workspace
    pull_image_if_needed "$IMAGE_NAME"
    ensure_container
    verify_running
    build_agent_executor_image
    ensure_python_container
    verify_python_running
    install_python_helpers
    persist_port_preference

    info ""
    info "Available runtimes in agent executor:"
    docker exec "$PYTHON_CONTAINER_NAME" python3 --version 2>/dev/null || true
    docker exec "$PYTHON_CONTAINER_NAME" node --version 2>/dev/null || true
    docker exec "$PYTHON_CONTAINER_NAME" npm --version 2>/dev/null | xargs -I{} echo "npm {}" || true
}

main "$@"
