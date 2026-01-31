# Enhanced Claude Code Message Display Proposal

## Current State
Currently displaying only:
- User message text
- Basic "You" label
- Simple avatar

## Enhanced Display Features

### 1. Message Metadata Header
Each message should show:
```
┌─ [User/Claude] • 10:01 AM • /projects/test
│  Message content here...
└─ Model: sonnet-4-5 • Tokens: 42K→1 • Cached: 42.9K
```

### 2. User Messages Enhancement
```swift
struct EnhancedUserMessage {
    // Existing
    let content: String
    let timestamp: Date

    // New
    let workingDirectory: String?
    let hasAttachments: Bool
    let todos: [String]?
}
```

**Display**:
- Show timestamp (HH:mm format)
- Show working directory if it changed from previous message
- Show todo indicators if present
- Truncate long messages with "Show more" button

### 3. Assistant Messages Enhancement
```swift
struct EnhancedAssistantMessage {
    // Existing
    let content: String
    let timestamp: Date

    // New
    let model: String
    let requestId: String
    let tokenUsage: TokenUsage
    let toolCalls: [ToolCall]
    let stopReason: String?
}

struct TokenUsage {
    let inputTokens: Int
    let outputTokens: Int
    let cacheRead: Int
    let cacheCreated: Int
}
```

**Display**:
- Show model name (e.g., "Sonnet 4.5")
- Show token usage with cache efficiency
  - Example: "📊 42K→1 (99% cached)"
- Show tool calls summary
  - Example: "🔧 3 files modified • Read config.json"
- Markdown rendering for code blocks
- Collapsible for long responses

### 4. Tool Call Visualization
```
🔧 Tool Used: Read
   └─ file: ~/.claude/settings.json

🔧 Tool Used: Write
   └─ file: /tmp/test.sh (231 lines)

🔧 Tool Used: Bash
   └─ command: npm install
   └─ exit: 0
```

### 5. Session Insights Panel
At the top of conversation:
```
┌─ Session Summary ─────────────────────────
│ 📊 Total messages: 42
│ 💬 User: 21 • Claude: 21
│ 🔧 Tools used: 15 (Read: 8, Write: 4, Bash: 3)
│ 📈 Total tokens: 2.1M (1.8M cached, 86% efficiency)
│ ⏱️  Duration: 1h 24m
└───────────────────────────────────────────
```

### 6. Smart Message Grouping
Group related messages:
- User question + Claude's immediate response
- Multi-turn conversations about same file
- Tool call sequences (read → analyze → write)

### 7. Search & Filter
- 🔍 Search message content
- 🏷️ Filter by type (user, assistant, tool calls)
- 📁 Filter by file mentioned
- 📅 Filter by time range

## Implementation Plan

### Phase 1: Enhanced Data Model
1. Update `ClaudeMessage` struct to include metadata
2. Update `StoredClaudeMessage` to persist new fields
3. Update webhook parsing to extract metadata

### Phase 2: Visual Enhancements
1. Add timestamp display (relative + absolute)
2. Add model badge for assistant messages
3. Add token usage display with cache efficiency
4. Style improvements (colors, spacing, icons)

### Phase 3: Interactive Features
1. Collapsible long messages
2. Copy message content button
3. Copy tool call commands
4. Jump to file references

### Phase 4: Analytics
1. Session summary panel
2. Token usage charts
3. Tool usage breakdown
4. Conversation timeline

## Mockup Examples

### User Message (Enhanced)
```
┌─────────────────────────────────────────┐
│ 👤 You • 10:01:39 • ~/projects/test     │
├─────────────────────────────────────────┤
│ we have the stop hook as defined       │
│ here ~/.claude/setting.json but        │
│ currently it does not send the          │
│ message to our app                      │
└─────────────────────────────────────────┘
```

### Assistant Message (Enhanced)
```
┌─────────────────────────────────────────┐
│ ✨ Claude • 10:01:48                    │
│ 🤖 Sonnet 4.5 • 📊 42.9K→1 (99% cache)│
├─────────────────────────────────────────┤
│ I'll help you investigate why the       │
│ stop hook isn't sending messages.       │
│                                         │
│ 🔧 Tools used:                          │
│  • Read ~/.claude/settings.json         │
│  • Grep for "api/claude/context"        │
├─────────────────────────────────────────┤
│ 🔗 req_011CXfGCqz6vCRhBuMsugQMK        │
└─────────────────────────────────────────┘
```

### Tool Call Message (New)
```
┌─────────────────────────────────────────┐
│ 🔧 Read File • 10:01:47                 │
├─────────────────────────────────────────┤
│ ~/.claude/settings.json                 │
│ 📄 15 lines read                        │
│ ✅ Success                              │
└─────────────────────────────────────────┘
```

## Benefits

1. **Better Context**: See when and where commands were run
2. **Performance Insights**: Track token usage and cache efficiency
3. **Debugging**: Request IDs and tool call details
4. **Learning**: Understand what Claude is doing under the hood
5. **Cost Tracking**: Monitor token usage across sessions

## Technical Considerations

### Data Migration
- Existing messages lack metadata → graceful fallback
- Store metadata in separate fields with optional types
- Backward compatible with current message format

### Performance
- Lazy loading for large conversations
- Virtualized scrolling for 100+ messages
- Efficient markdown rendering
- Cache parsed markdown

### Storage
- Estimated 2-3x storage increase for metadata
- Consider compression for old sessions
- Archive old conversations to disk
