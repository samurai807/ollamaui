# Ollama Chat for macOS

A native macOS application that provides a ChatGPT-style interface for local large language models running via Ollama.

## Features

### Core Features (Implemented)
- **Model Management**: List, pull, and delete Ollama models
- **Chat Interface**: Stream responses with real-time token display
- **Conversation Management**: Create, rename, duplicate, and delete chats
- **Sidebar Navigation**: Search and browse chat history with pinning support
- **Per-Chat Settings**: Customize system prompts and sampling parameters
- **SQLite Persistence**: Local storage of all conversations
- **Markdown Support**: Basic markdown rendering in messages
- **Keyboard Shortcuts**: 
  - ⌘N - New chat
  - ⌘F - Search chats
  - ⌘↵ - Send message

### Model Features
- View installed models with metadata (size, quantization, parameters)
- Pull new models with progress tracking
- Delete unused models
- Model-specific badges in chat interface

### Chat Features
- Real-time streaming responses
- Stop generation mid-stream
- Regenerate last assistant response
- Edit and resend user messages
- Copy messages to clipboard
- Token counting and latency display

### Settings Per Chat
- System prompt customization
- Temperature control (0-2)
- Top-p sampling (0-1)
- Top-k selection
- Repeat penalty (0.5-2)
- Seed for reproducibility
- Max tokens limit
- Context window size

## Prerequisites

1. **Install Ollama**: Download and install from [ollama.ai](https://ollama.ai)
2. **Start Ollama Server**: Run `ollama serve` in Terminal
3. **Pull a Model**: Run `ollama pull llama3.1:8b` or use the in-app model manager

## Agent Mode Setup

Agent Mode streams a sandboxed browser and Python executor via Docker. Run the helper script once to pull both images and create the reusable containers:

```bash
cd scripts
AGENT_BROWSERLESS_PORT=3333 ./setup-agent-container.sh  # omit env var to use port 3000
```

The script verifies Docker, ensures the containers named `ollama-ui-browser-sandbox` (Browserless) and `ollama-ui-python-executor` (CodeAct interpreter) are running, and saves the selected port into the app’s preferences so the macOS client connects to the same instance on future launches. Re-run the script anytime you change ports or want to recreate the containers.

## Agent Workspace & Console

The setup script also mounts a persistent workspace at `~/Library/Application Support/OllamaUI/workspace` with directories for `plan/`, `documents/`, `images/`, `code/`, `artifacts/`, and per-session folders (`sessions/session_<timestamp>/`). Each Agent Mode activation creates a session directory containing `plan`, `scratch`, `artifacts`, `logs`, `python_runs`, plus a `session.json` manifest that records every tool invocation (tool name, arguments, output/error, timestamp). The Workspace panel now offers buttons to open the current session or manifest in Finder, while the Agent Console streams every command (with a “Re-run last code” option) so you can inspect or download artifacts quickly.

## Building from Source

1. Open `Ollama UI.xcodeproj` in Xcode
2. Select your development team in project settings
3. Build and run (⌘R)

## Usage

1. **First Launch**:
   - The app will check for running Ollama server
   - If no models are installed, use the Model Manager to pull one
   - Common models: `llama3.1:8b`, `mistral:7b`, `phi3:mini`, `qwen2:7b`

2. **Creating Chats**:
   - Click "New Chat" or press ⌘N
   - Select a model from the dropdown
   - Start typing your message
   - Press ⌘↵ to send

3. **Managing Conversations**:
   - Pin important chats for quick access
   - Search through chat history
   - Duplicate chats to create variations
   - Export chats (coming soon)

4. **Customizing Responses**:
   - Click the settings icon in chat header
   - Adjust system prompt for persona/behavior
   - Tune temperature for creativity vs consistency
   - Set max tokens for response length

## Troubleshooting

### "Ollama server is offline"
- Ensure `ollama serve` is running
- Check that port 11434 is not blocked
- Verify server is accessible at http://127.0.0.1:11434

### "Model not found"
- Pull the model using Model Manager
- Or run `ollama pull <model-name>` in Terminal

### GPU Out of Memory
- Try a smaller quantization (e.g., Q4 instead of Q6)
- Reduce context window size in settings
- Switch to CPU-only mode (if available)

## Data Storage

All data is stored locally in:
```
~/Library/Application Support/OllamaChat/chats.db
```

## Privacy

- **100% Local**: All conversations stay on your machine
- **No Cloud**: Never sends data to external servers
- **Offline-First**: Works without internet (except model downloads)

## Planned Features

- Advanced markdown and code syntax highlighting
- Export to Markdown/JSON
- Import from ChatGPT exports
- Prompt library and templates
- Menu bar quick access
- Attachments for local RAG
- Multi-modal support (images)

## License

MIT

## Contributing

Pull requests welcome! Please check existing issues first.

## Support

Report issues at: [GitHub Issues](https://github.com/yourusername/ollama-ui/issues)

## Stagehand Parity Harness

To validate that the Swift Stagehand integration behaves exactly like the upstream
TypeScript release, follow the workflow described in [STAGEHAND_PARITY.md](STAGEHAND_PARITY.md).
It explains how to export canonical eval runs from the `stagehand/` workspace and
replay them via `StagehandParityTests` inside `Ollama UITests`.
