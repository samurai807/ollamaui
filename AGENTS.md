# Repository Guidelines

## Project Structure & Module Organization
The main Swift sources live in `Ollama UI/`, split into focused folders: `Views/` contains SwiftUI screens, `Models/` defines chat, model, and settings data, `Managers/` holds persistence/network controllers, and `API/` wraps Ollama requests. Assets are under `Assets.xcassets`, while `ContentView.swift` and `Ollama_UIApp.swift` host the entry experience. Platform entitlements sit in `Ollama_UI.entitlements`, and Xcode targets `Ollama UITests/` plus `Ollama UIUITests/` store logic and UI specs respectively.

## Build, Test, and Development Commands
- `open "Ollama UI.xcodeproj"` launches the workspace in Xcode for day-to-day development.
- `xcodebuild -scheme "Ollama UI" -destination 'platform=macOS,arch=arm64' build` performs a CI-friendly build.
- `xcodebuild test -scheme "Ollama UI" -destination 'platform=macOS' -only-testing:"Ollama UITests"` runs unit coverage, while swapping in `Ollama UIUITests` executes UI regressions.
Keep an Ollama server available locally (`ollama serve` and `ollama pull llama3.1:8b`) so runtime checks succeed.

## Coding Style & Naming Conventions
Follow Swift API Design Guidelines: 4-space indentation, PascalCase for types (e.g., `ChatDetailView`), camelCase for properties/functions, and one view struct per file inside `Views/`. Use SwiftUI modifiers fluently, keep view state in `@StateObject` managers that live in `Managers/`, and mirror data structs to the payloads defined under `Models/`. Rely on Xcode’s built-in “Editor ▸ Structure ▸ Re-Indent” before committing; no external formatter is currently enforced.

## Testing Guidelines
Add focused XCTest cases under `Ollama UITests/` for persistence, API contracts, and managers, naming files `<Subject>Tests.swift`. UI automation belongs in `Ollama UIUITests/` with scenario-based methods such as `testChatStreamStopsGracefully()`. Aim to cover new state mutations and edge cases (offline server, missing models). Run `xcodebuild test` locally before every PR and attach simulator screenshots for UI-visible changes.

## Commit & Pull Request Guidelines
Commits should stay short and imperative, mirroring the existing `Initial Commit` style (“Add streaming progress HUD”). Each PR must describe motivation, highlight major files touched, list manual test steps, and link the related issue or roadmap item. Include screenshots or screen recordings when UI behavior changes, mention any new assets or entitlements, and call out follow-up work if the change is part of a larger feature slice.
