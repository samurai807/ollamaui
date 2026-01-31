# Phase 1 – CodeAct Executor Implementation Plan

## Goals
- Provide a persistent Python sandbox (CodeAct interpreter) inside the agent Docker environment.
- Allow the agent to write code to disk, execute it, and stream stdout/stderr into the console.
- Expose the interpreter as a first-class tool (`run_python`) so LLMs can solve complex tasks programmatically.

## Work Breakdown

### 1. Docker & Provisioning
1. Update `scripts/setup-agent-container.sh` to:
   - Pull `python:3.11-slim`.
   - Start a container named `ollama-ui-python-executor` that mounts the same workspace (`~/Library/Application Support/OllamaUI/workspace`) and stays running.
   - Validate both containers (browser + python) when the script runs.
2. Document the new container in README (requirements + troubleshooting).

### 2. Runtime Services
1. Add `PythonExecutor.swift`:
   - Tracks the workspace path and container name.
   - Provides `ensureReady()` to check Docker status.
   - Provides `run(code:metadata:)` that writes a `.py` file inside the workspace, runs it via `docker exec`, and streams stdout/stderr.
2. Enhance `DockerManager` with helper accessors (workspace path) already present, plus convenience methods for running commands against arbitrary containers.

### 3. Tooling Integration
1. Create `RunPythonTool` implementing `AgentTool`:
   - Parameters: `code` (string), optional `entrypoint` or `args`.
   - Uses `PythonExecutor` to run code and return output/error metadata.
2. Register the tool inside `ToolRegistry.registerBuiltInTools()`.
3. Update `AgentManager.initializeWorkspaceSession()` to instantiate a `PythonExecutor`, call `ensureReady()`, and log status to the console.

### 4. UI & Console
1. Extend `AgentConsoleView` to detect code executions (tagged messages) and highlight them (monospace block + status).
2. Add a “Re-run last code” action that replays the previous snippet using `PythonExecutor`.

### 5. Testing & Docs
1. Smoke-test via a dummy tool call (e.g., `print("hello")`) to confirm output reaches the console.
2. Update `README.md` and `manus_local.md` (Phase 1 status) with instructions on provisioning and using the Python executor.

## Deliverables
- Running python container managed by the setup script.
- `PythonExecutor` service + `run_python` tool.
- Console output integrated with the executor.
- Documentation covering setup and troubleshooting.
