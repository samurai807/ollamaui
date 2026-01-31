# Manus-Style Agent Refactor Plan

## Phase 1 – Persistent CodeAct Executor ✅
1. **Python Interpreter Service**
   - Extend the Docker container with a lightweight Python runtime (uv/virtualenv). ✅
   - Add a Swift `PythonExecutor` that sends code snippets via `docker exec` and streams stdout/stderr back to `AgentManager`. ✅
   - Wire the interpreter into ToolManager as a new tool (`run_python`) so the LLM can write code to call existing helpers (HTTP, filesystem, browser APIs). ✅
2. **Session Filesystem Layout**
   - Formalize `/workspace/session_<timestamp>/` with subfolders `plan/`, `scratch`, `artifacts`, `logs`, `python_runs`. ✅
   - Persist each interpreter run in per-session folders and auto-save generated code for replay. ✅
3. **Console + Debugging UX**
   - Update `AgentConsoleView` to show code blocks, execution status, and retry controls. ✅
   - Add “Rerun snippet” button that replays the last interpreter chunk for self-debugging. ✅

## Phase 2 – Wide Research Scheduler
1. **Task Graph Engine**
   - Replace the single `currentTasks` array with a DAG of `AgentTaskNodes` storing dependencies, status, and owning tool.
   - Build `AgentScheduler` that accepts a goal, creates subtasks (LLM-driven), and enqueues them into a concurrent `TaskGroup`.
2. **Parallel Executors**
   - Allow N `PythonExecutor` instances (per subtask) plus specialized tool runners (browser, shell).
   - Stream progress back to the UI with Combine publishers so the user sees dozens of subtasks in flight.
3. **Shared Knowledge Base**
   - Write intermediate results to `plan/` and reference them in follow-up subtasks; add a manifest `session.json` summarizing outputs for download.

## Phase 3 – Model-Agnostic Orchestration
1. **Reasoning vs Execution Adapters**
   - Introduce `OrchestrationManager` that routes prompts: planning → Claude/Sonnet; execution → Qwen or other specialized models.
   - Store per-model capabilities (supports tool_calls, reasoning tokens) and auto-select based on subtask type.
2. **Tool Call Contracts**
   - Keep using `tools` JSON schema but honor model-specific quirks (e.g., `tool_choice: {"type":"tool","name":...}` for forced actions).
   - Capture `<think>` sections separately to feed into the console for transparency.
3. **Chat vs Agent Prompt Detection**
   - Inspect every incoming prompt before orchestration and classify it as “chat” or “agent” with a lightweight heuristic.
   - If the user only requests text output, treat it as a chat response; if they explicitly ask for assets (web apps, tools, automation), dispatch through the agent workflow.
   - Surface the classification in the UI so the operator can override it when needed.

## Phase 4 – Enhanced Sandbox & Web Autonomy
1. **Browser Use Integration**
   - Add a Browser Use microservice (Playwright) to the Docker image; expose commands like `open_page`, `click`, `fill`, `scrape`.
   - Surface a live browser view plus structured DOM diffs in the console.
2. **Terminal Sessions**
   - Provide multi-tab shell access inside `AgentConsoleView` so the agent (or user) can inspect the environment manually.
3. **Security & Audit**
   - Log every command/tool invocation to `logs/` with timestamps and model attribution.
   - Add a “Download session bundle” button that zips code, artifacts, and logs.

## Phase 5 – Milestones & Rollout
1. **MVP (Phases 1–2)**
   - Ship Python executor + basic parallel scheduler with existing single-model pipeline.
2. **Advanced Orchestration (Phase 3)**
   - Enable multi-model toggles in settings; add metrics for tool success rates.
3. **Full Manus Parity (Phase 4)**
   - Release Browser Use + terminal UI, finalize documentation, and provide sample workflows (build a site, scrape research, etc.).
