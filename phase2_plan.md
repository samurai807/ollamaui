# Phase 2 – Wide Research Scheduler (Implementation Plan)

## Goals
- Introduce a task-graph scheduler that can execute multiple tool calls concurrently with dependency tracking.
- Persist execution metadata in the session workspace (`session/<timestamp>/`) so subsequent phases can reason over artifacts.
- Keep UI feedback responsive by streaming task progress/results back into the conversation view and Agent Console.

## Work Breakdown

### 1. Task Graph Engine
1. Define `AgentTaskNode` + `AgentTaskDependency` models (id, tool name, arguments, dependencies, status).
2. Implement `AgentScheduler`:
   - Accepts an array of nodes and executes them using `withThrowingTaskGroup`.
   - Respects dependencies by only scheduling nodes whose prerequisites have succeeded.
   - Publishes progress through a delegate/closure so `AgentManager` can update `AgentTask` UI.

### 2. Parallel Executors
1. Integrate the scheduler into `AgentManager.executeToolCalls(parsedCalls:)` by mapping each parsed tool call to a node.
2. Allow `run_python` (and future tools) to run concurrently; throttle concurrency with a configurable limit (default 4).
3. Surface ongoing runs in the Agent Console (e.g., “Task #2 started… Task #2 completed”).

### 3. Shared Knowledge Base
1. Extend the session workspace:
   - Create `session_<timestamp>/plan`, `scratch`, `artifacts`, `logs`, `python_runs`.
   - Add `session.json` manifest that records every tool execution (tool, args, output path, status).
2. After every tool call, append an entry to `session.json`; include pointers to generated files under `artifacts/`.
3. Provide a helper to open the manifest/location from the console (prep for download/export features).

### 4. UI Feedback
1. Update `MessageView` to display parallel task updates (e.g., list of tool nodes and statuses).
2. Ensure the existing tool-result card aggregates all records returned by the scheduler.

### 5. Docs & Smoke Test
1. Add a README note describing the new scheduler + session manifest.
2. Manually test with two simultaneous tool calls (e.g., two `run_python` snippets) and confirm `session.json` captures both.

## Deliverables
- `AgentScheduler` capable of executing multiple tool calls concurrently with dependency awareness.
- Session manifest (`session.json`) tracking each tool invocation.
- Conversation/console updates reflecting parallel task progress.
- Documentation explaining the new behavior.
