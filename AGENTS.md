# Repository Guidelines

## Project Structure & Module Organization
The main Swift sources live in `Ollama UI/`. `Views/` contains SwiftUI screens, with Agent Mode UI under `Views/Agent/` (including the DAG visualizations in `Views/Agent/DAG/`). `Models/` defines chat, agent, tool, browser, and settings data, while `Managers/` covers persistence plus agent scheduling, tool execution, browser automation, voice, and context orchestration. `API/` wraps provider clients (Ollama, OpenAI, Anthropic, OpenRouter, Cerebras, ZAI), and `Tools/` holds the tool protocol, registry, and definitions. Assets are under `Assets.xcassets`, while `ContentView.swift` and `Ollama_UIApp.swift` host the entry experience. Platform entitlements sit in `Ollama_UI.entitlements`, and hook templates/scripts live in `Resources/ClaudeHooks/` with backups under `.claude/`. Supporting automation and Docker helpers live in `scripts/`, and Playwright dependencies are tracked in `package.json`. Xcode targets `Ollama UITests/` and `Ollama UIUITests/` store unit and UI specs respectively.

## Build, Test, and Development Commands
- `open "Ollama UI.xcodeproj"` launches the workspace in Xcode for day-to-day development.
- `xcodebuild -scheme "Ollama UI" -destination 'platform=macOS,arch=arm64' build` performs a CI-friendly build.
- `xcodebuild test -scheme "Ollama UI" -destination 'platform=macOS' -only-testing:"Ollama UITests"` runs unit coverage, while swapping in `Ollama UIUITests` executes UI regressions.
- `cd scripts && AGENT_BROWSERLESS_PORT=3333 ./setup-agent-container.sh` provisions Agent Mode containers (Browserless + Python executor) and the shared workspace; omit the env var to use the default port.
Keep an Ollama server available locally (`ollama serve` and `ollama pull llama3.1:8b`) so runtime checks succeed. For Agent Mode, ensure Docker is running and the setup script has been executed at least once.

## Coding Style & Naming Conventions
Follow Swift API Design Guidelines: 4-space indentation, PascalCase for types (e.g., `ChatDetailView`), camelCase for properties/functions, and one view struct per file inside `Views/` (Agent Mode views stay in `Views/Agent/`). Use SwiftUI modifiers fluently, keep view state in `@StateObject` managers that live in `Managers/`, and mirror data structs to the payloads defined under `Models/` and `Tools/`. Rely on Xcode’s built-in “Editor ▸ Structure ▸ Re-Indent” before committing; no external formatter is currently enforced.

## Testing Guidelines
Add focused XCTest cases under `Ollama UITests/` for persistence, API contracts, tool parsing, and managers, naming files `<Subject>Tests.swift`. UI automation belongs in `Ollama UIUITests/` with scenario-based methods such as `testChatStreamStopsGracefully()`. Aim to cover new state mutations and edge cases (offline server, missing models, tool execution failures). Run `xcodebuild test` locally before every PR and attach simulator screenshots for UI-visible changes.

## Commit & Pull Request Guidelines
Commits should stay short and imperative, mirroring the existing `Initial Commit` style (“Add streaming progress HUD”). Each PR must describe motivation, highlight major files touched, list manual test steps, and link the related issue or roadmap item. Include screenshots or screen recordings when UI behavior changes, mention any new assets or entitlements, and call out follow-up work if the change is part of a larger feature slice.
