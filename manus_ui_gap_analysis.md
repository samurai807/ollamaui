# Manus UI Gap Analysis & Enhancement Plan

## Current State Analysis

### What We Have (Ollama UI)
- Chat interface with message bubbles
- Agent mode toggle
- Browser preview (sandbox)
- Agent console (terminal output)
- Task tracking (basic AgentTask)
- Tools: `run_python`, `read_file`, `load_url`
- Markdown rendering in messages

### What Manus Has (From Screenshot)
1. **Split-View Layout**: Chat left, Live Workspace right
2. **Activity Status Bar**: Shows current tool/action in real-time
3. **Expandable Task Cards**: Rich progress UI with sub-actions
4. **Live File Viewer**: Real-time file creation/editing display
5. **Playback System**: Replay task execution step-by-step
6. **Structured Todos**: Markdown checkboxes with phases
7. **Progress Indicators**: Step counters (9/9)
8. **Publishing Feature**: Deploy to public URL

---

## Gap Analysis

| Feature | Manus | Ollama UI | Gap |
|---------|-------|-----------|-----|
| Split-view layout | ✅ Chat + Workspace | ❌ Chat only | HIGH |
| Activity status bar | ✅ "Using Editor..." | ❌ None | HIGH |
| Expandable task cards | ✅ Rich with sub-actions | ⚠️ Basic list | MEDIUM |
| Live file viewer | ✅ Shows file content | ❌ Console only | HIGH |
| Task replay | ✅ Watch again | ❌ None | MEDIUM |
| Progress indicators | ✅ Step counter | ⚠️ Basic progress | LOW |
| File write tool | ✅ Creates files | ❌ Read only | HIGH |
| Markdown todos | ✅ Checkbox lists | ⚠️ Basic markdown | MEDIUM |
| Publishing | ✅ Deploy to URL | ❌ None | LOW |

---

## Enhancement Plan

### Phase 1: Core Layout & Status (Priority: HIGH)

#### 1.1 Split-View Workspace Layout
**Files to create/modify:**
- `Views/AgentWorkspaceView.swift` - New workspace panel
- `Views/AgentSplitView.swift` - Split view container
- `ContentView.swift` - Integrate split view when agent mode active

**Implementation:**
```
┌─────────────────────────────────────────────────────────────┐
│ Chat Header                                                  │
├─────────────────────────┬───────────────────────────────────┤
│                         │  Agent's Computer              □ X │
│   Chat Messages         │  ─────────────────────────────────│
│                         │  Status: Using Python | Running... │
│   [Message bubbles]     │  ─────────────────────────────────│
│                         │  [File Viewer / Browser / Console] │
│                         │                                    │
│                         │  [Tab: Files] [Browser] [Console]  │
├─────────────────────────┴───────────────────────────────────┤
│ Composer Input                                               │
└─────────────────────────────────────────────────────────────┘
```

#### 1.2 Activity Status Bar
**Files to create:**
- `Views/AgentStatusBar.swift` - Real-time activity indicator

**Features:**
- Current tool being used (icon + name)
- Current action description
- Animated activity indicator
- File path being operated on

#### 1.3 Live File Viewer
**Files to create:**
- `Views/WorkspaceFileViewer.swift` - File content display
- `Views/WorkspaceFileTree.swift` - File tree sidebar

**Features:**
- Syntax-highlighted code display
- Real-time updates when files change
- File tree navigation
- Tab-based file switching

---

### Phase 2: Enhanced Task UI (Priority: MEDIUM)

#### 2.1 Rich Task Cards
**Files to modify:**
- `Views/AgentTaskView.swift` - Enhance with expandable UI
- `Models/AgentTask.swift` - Add more metadata

**Features:**
- Expandable/collapsible cards
- Checkmark animations on completion
- Sub-action display (Creating file, Searching...)
- Progress ring visualization
- Timing information

#### 2.2 Task Actions Display
**New model:**
```swift
struct TaskAction: Identifiable {
    let id: UUID
    let type: ActionType  // creating, searching, executing, etc.
    let description: String
    let filePath: String?
    let status: ActionStatus
    let timestamp: Date
}

enum ActionType {
    case creatingFile
    case editingFile
    case searching
    case executing
    case browsing
}
```

---

### Phase 3: File Operations (Priority: HIGH)

#### 3.1 Write File Tool
**Files to create:**
- `Tools/Definitions/WriteFileTool.swift`

**Implementation:**
```swift
struct WriteFileTool: AgentTool {
    static var name = "write_file"
    static var description = "Create or overwrite a file"
    static var parameters = [
        ToolParameter(name: "file_path", type: .string, description: "Path to file"),
        ToolParameter(name: "content", type: .string, description: "File content")
    ]
}
```

#### 3.2 Edit File Tool
**Files to create:**
- `Tools/Definitions/EditFileTool.swift`

**Features:**
- Search and replace
- Insert at line
- Append content
- Diff generation

#### 3.3 List Directory Tool
**Files to create:**
- `Tools/Definitions/ListDirectoryTool.swift`

---

### Phase 4: Playback System (Priority: MEDIUM)

#### 4.1 Action Recording
**Files to create:**
- `Models/AgentSession.swift` - Session recording model
- `Managers/SessionRecorder.swift` - Records all actions

**Model:**
```swift
struct AgentSession: Codable {
    let id: UUID
    let startTime: Date
    let actions: [RecordedAction]
    let files: [SessionFile]
}

struct RecordedAction: Codable {
    let timestamp: Date
    let type: String
    let toolName: String?
    let input: [String: Any]
    let output: String?
    let duration: TimeInterval
}
```

#### 4.2 Playback Controls
**Files to create:**
- `Views/SessionPlaybackView.swift`

**Features:**
- Play/pause/step controls
- Timeline scrubber
- Speed control (1x, 2x, 0.5x)
- "Watch again" button
- Export session

---

### Phase 5: Polish & Extras (Priority: LOW)

#### 5.1 Progress Indicators
- Step counter (3/10)
- Time elapsed
- Estimated time remaining

#### 5.2 Enhanced Markdown
- Interactive checkboxes in rendered markdown
- Phase headers with colors
- Collapsible sections

#### 5.3 Publishing Feature
- Simple static file server
- Ngrok/Cloudflare tunnel integration
- Share link generation

---

## Implementation Priority

### Immediate (Week 1-2)
1. ✅ Fix tool calling (DONE)
2. Split-view layout with workspace panel
3. Activity status bar
4. Write file tool

### Short-term (Week 3-4)
5. Live file viewer with syntax highlighting
6. Enhanced task cards
7. Edit file tool
8. List directory tool

### Medium-term (Week 5-6)
9. Task action display
10. File tree navigation
11. Session recording

### Long-term (Week 7+)
12. Playback system
13. Publishing feature
14. Multi-tab workspace

---

## File Structure Addition

```
Ollama UI/
├── Views/
│   ├── Agent/
│   │   ├── AgentSplitView.swift        # Main split container
│   │   ├── AgentWorkspaceView.swift    # Right panel
│   │   ├── AgentStatusBar.swift        # Activity indicator
│   │   ├── WorkspaceFileViewer.swift   # File content display
│   │   ├── WorkspaceFileTree.swift     # File navigation
│   │   ├── EnhancedTaskCard.swift      # Rich task UI
│   │   └── SessionPlaybackView.swift   # Replay controls
├── Tools/
│   ├── Definitions/
│   │   ├── WriteFileTool.swift         # NEW
│   │   ├── EditFileTool.swift          # NEW
│   │   └── ListDirectoryTool.swift     # NEW
├── Models/
│   ├── AgentSession.swift              # NEW - Session recording
│   ├── TaskAction.swift                # NEW - Sub-actions
└── Managers/
    └── SessionRecorder.swift           # NEW - Recording logic
```

---

## Quick Wins (Can Do Today)

1. **Activity Status in Header** - Add current tool name to ChatHeaderView
2. **File Path Display** - Show workspace path in agent console
3. **Task Card Polish** - Add expand/collapse animation
4. **Write File Tool** - Enable file creation in workspace

---

## Technical Notes

### Split View Implementation
Use `HSplitView` or `NavigationSplitView` for macOS:
```swift
HSplitView {
    ChatView()
        .frame(minWidth: 400)

    if agentManager.isAgentModeActive {
        AgentWorkspaceView()
            .frame(minWidth: 350)
    }
}
```

### Real-time File Updates
Use `FileSystemWatcher` or `DispatchSource.makeFileSystemObjectSource` to monitor workspace changes.

### Status Bar Updates
Publish tool execution status via `AgentManager`:
```swift
@Published var currentActivity: AgentActivity?

struct AgentActivity {
    let tool: String
    let action: String
    let target: String?  // file path, URL, etc.
}
```
