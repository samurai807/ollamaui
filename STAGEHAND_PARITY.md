# Stagehand Parity Harness

This repository now contains an end-to-end parity harness that lets the Swift
`StagehandIntegration` replay the exact eval corpus that ships with the upstream
TypeScript Stagehand package. It works in two phases:

1. **Export canonical scenarios from the TypeScript eval runner.**
2. **Replay those scenarios in Swift and assert that the same actions succeed.**

Follow the steps below whenever you need to validate a new Stagehand build or
refresh the reference data.

## 1. Export the Reference Scenarios

From the `stagehand/` directory run the new parity exporter. It wraps the existing
eval tasks, records every `goto/act/extract/observe` call (including variable
substitutions), and captures any custom DOM verifications the task registers.

```bash
cd stagehand

# Install dependencies and make sure Stagehand can reach your LLM provider
PNPM_HOME="$PWD/.pnpm-home" PATH="$PWD/.npm-global/bin:$PNPM_HOME:$PATH" pnpm install

# Export a single eval (name must match a file under packages/evals/tasks/)
PNPM_HOME="$PWD/.pnpm-home" \
PATH="$PWD/.npm-global/bin:$PNPM_HOME:$PATH" \
pnpm --filter @browserbasehq/stagehand-evals run parity:export name=login

# Artifacts land in stagehand/parity/reference/<task>.json
ls parity/reference
```

Each JSON artifact contains:

- The exact navigation + natural-language instructions executed by the eval
- Stagehand’s per-step success/failure metadata
- The task’s own DOM verification expressed as a JavaScript snippet
- The original eval result payload for traceability

Add additional tasks (e.g. `dropdown`, `iframe_form_filling`) by running the
exporter with the appropriate `name=` argument. If a task needs to check DOM
state, call `recordParityVerification({...})` inside the task so the exporter
knows which script/expected value to use (see `packages/evals/tasks/login.ts`
for an example).

### Using OpenRouter

The Stagehand evaluator can now route through [OpenRouter](https://openrouter.ai).
Set the following environment variables before running the exporter or CLI tests:

```bash
export OPENROUTER_API_KEY="sk-or-..."
# Optional, but improves ranking on openrouter.ai:
export OPENROUTER_REFERRER="https://your-site-url"
export OPENROUTER_SITE_TITLE="Your App Name"

# Choose an OpenRouter-backed model
export EVAL_MODELS="openrouter/openai/gpt-5.2"
```

Any model string that begins with `openrouter/` is forwarded to OpenRouter with
the remainder passed as the upstream model identifier.

## 2. Run the Swift Parity Tests

The Swift test target now includes `StagehandParityTests.swift`, which:

1. Loads every JSON artifact from `stagehand/parity/reference/`
2. Spins up Agent Mode via `DockerManager`
3. Replays the recorded `goto/act/observe/extract` steps through
   `StagehandIntegration`
4. Executes each verification’s JavaScript snippet inside the same browser
   session and compares the value to the reference expectation

To run the suite:

```bash
# Ensure the reference data exists and Docker Agent mode containers are running.
export STAGEHAND_PARITY_ROOT="$PWD/stagehand/parity/reference"
xcodebuild test \
  -scheme "Ollama UI" \
  -destination 'platform=macOS' \
  -only-testing:"Ollama UITests/StagehandParityTests"
```

If `STAGEHAND_PARITY_ROOT` is not set, the tests will automatically look for
`stagehand/parity/reference` relative to the repo root. When the directory is
missing the suite is skipped, so CI jobs can decide when to enable parity.

## Keeping the Two Worlds in Sync

- Whenever upstream Stagehand adds or modifies an eval, rerun the exporter and
  commit the refreshed JSON artifacts.
- If a task introduces new DOM validation logic, emit it via
  `recordParityVerification` so the Swift runner knows what to assert.
- The Swift parity test only depends on the JSON schema defined in
  `StagehandParityScenario`, so additional metadata can be added without
  touching the app code.

With this flow in place you can prove that the macOS implementation continues
to behave exactly like the canonical Stagehand release before shipping new
Agent features.
