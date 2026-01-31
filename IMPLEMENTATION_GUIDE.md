# Enhanced Message Display - Implementation Guide

## 📦 Files Created

1. **ENHANCED_MESSAGE_DISPLAY_PROPOSAL.md** - Full feature specification
2. **EnhancedMessageStructures.swift** - Data models with rich metadata
3. **EnhancedMessageView.swift** - SwiftUI components for display
4. **IMPLEMENTATION_GUIDE.md** - This file

## 🎯 What's Enhanced

### Before (Current)
```
You
hello

You
morning

You
good afternoon
```

### After (Enhanced)
```
┌─────────────────────────────────────────────────┐
│ 👤 You • 10:01 AM • ~/projects/test            │
├─────────────────────────────────────────────────┤
│ we have the stop hook as defined here          │
│ ~/.claude/setting.json but currently it        │
│ does not send the message to our app           │
└─────────────────────────────────────────────────┘

┌─────────────────────────────────────────────────┐
│ ✨ Claude • 10:01 AM                           │
│ 🤖 Sonnet 4.5 • 📊 42.9K→1 (99% cached)       │
├─────────────────────────────────────────────────┤
│ I'll help you investigate why the stop hook    │
│ isn't sending messages to your app. Let me     │
│ first check your settings configuration.       │
│                                                 │
│ 🔧 Tools: Read (2), Grep (3), Bash (1)        │
│ 🔗 req_011CXfGCqz6vCRhBuMsugQMK               │
└─────────────────────────────────────────────────┘
```

## 🚀 Key Features

### 1. Rich Metadata
- ⏰ **Timestamps** - See when each message was sent
- 📂 **Working Directory** - Track directory changes
- 🤖 **Model Info** - Which Claude model responded
- 📊 **Token Usage** - Monitor costs and cache efficiency
- 🆔 **Request IDs** - Debug and trace conversations

### 2. Tool Call Visibility
- See which tools were used (Read, Write, Bash, etc.)
- View tool inputs/outputs
- Track file operations
- Monitor command execution

### 3. Session Analytics
- Total message count
- Token usage statistics
- Cache efficiency metrics
- Session duration
- Tool usage breakdown

### 4. Smart Display
- Collapsible messages
- Markdown rendering for Claude
- Syntax highlighting for code
- Copy buttons for content

## 📝 Integration Steps

### Step 1: Add Model Files to Project

1. Open your Xcode project
2. Add these files to your project:
   - `EnhancedMessageStructures.swift`
   - `EnhancedMessageView.swift`

### Step 2: Update Webhook Parsing

Modify `TerminalWebhookServer.swift` → `handleClaudeCodeContext`:

```swift
private func handleClaudeCodeContext(_ data: [String: Any], connection: NWConnection) {
    // ... existing code ...

    // Parse messages array with enhanced metadata
    let messages = data["messages"] as? [[String: Any]] ?? []
    let enhancedMessages = messages.compactMap { entry -> EnhancedClaudeMessage? in
        EnhancedClaudeMessage.from(transcriptEntry: entry)
    }

    // Store enhanced messages instead of simple ones
    for enhancedMsg in enhancedMessages {
        conversationStore.addEnhancedMessage(enhancedMsg, to: sessionId)
    }

    // ... rest of existing code ...
}
```

### Step 3: Update SessionConversationStore

Add support for enhanced messages:

```swift
class SessionConversationStore: ObservableObject {
    // Add new method
    func addEnhancedMessage(_ message: EnhancedClaudeMessage, to sessionId: String) {
        var conversation = conversations[sessionId] ?? []

        // Convert to storable format (or create new StoredEnhancedMessage type)
        let stored = StoredEnhancedMessage(from: message)
        conversation.append(stored)

        conversations[sessionId] = conversation
        objectWillChange.send()
        saveToMemory(sessionId: sessionId)
    }

    // Update existing methods to work with enhanced messages
}
```

### Step 4: Update NativeAppsView

Replace the simple message view with enhanced one:

```swift
// In NativeAppsView.swift

// Change this:
@State private var claudeConversation: [ClaudeMessage] = []

// To this:
@State private var claudeConversation: [EnhancedClaudeMessage] = []

// Update the conversation view:
ScrollView {
    LazyVStack(alignment: .leading, spacing: 12) {
        // Add session summary at top
        if !claudeConversation.isEmpty {
            SessionSummaryView(
                summary: SessionSummary.calculate(from: claudeConversation)
            )
            .padding(.horizontal)
        }

        // Enhanced message display
        ForEach(claudeConversation) { message in
            EnhancedMessageView(message: message)
                .id(message.id)
        }
    }
    .padding(.vertical, 8)
}
```

### Step 5: Update Message Parsing

Ensure the webhook extracts all metadata:

```swift
// In handleClaudeCodeContext, enhance the parsing:
let messages = data["messages"] as? [[String: Any]] ?? []

let enhancedMessages = messages.compactMap { entry -> EnhancedClaudeMessage? in
    // Use the built-in parser
    return EnhancedClaudeMessage.from(transcriptEntry: entry)
}
```

## 🎨 Customization Options

### Colors
Adjust colors in `EnhancedMessageView.swift`:
- `avatarColor` - Message avatar colors
- `messageBackground` - Message background colors
- `modelColor` - Model badge colors

### Formatting
Modify display formats:
- `timeLabel` - Time format (12h/24h)
- `shortenPath` - Path display logic
- `formattedUsage` - Token display format

### Layout
Adjust spacing and sizing:
- Message padding
- Font sizes
- Avatar dimensions
- Badge styles

## 📊 Data Flow

```
Claude Code Session Ends
         ↓
    Stop Hook Fires
         ↓
  notify-with-context.sh reads transcript
         ↓
  Sends JSON with full message metadata
         ↓
  TerminalWebhookServer receives
         ↓
  Parses to EnhancedClaudeMessage
         ↓
  Stores in SessionConversationStore
         ↓
  NativeAppsView displays with EnhancedMessageView
```

## 🧪 Testing

### Test with Sample Data

```swift
// Create test message
let testMessage = EnhancedClaudeMessage(
    role: .assistant,
    content: "Test response",
    timestamp: Date(),
    model: "claude-sonnet-4-5-20250929",
    tokenUsage: TokenUsage(
        inputTokens: 1000,
        outputTokens: 100,
        cacheReadTokens: 800,
        cacheCreationTokens: 200
    ),
    toolCalls: [
        ToolCallSummary(toolName: "Read", input: "test.swift")
    ]
)

// Display in view
EnhancedMessageView(message: testMessage)
```

### Verify Webhook Data

Check the hook is sending full metadata:

```bash
# Test the fixed hook
echo '{"session_id":"test","transcript_path":"~/.claude/projects/.../session.jsonl","cwd":"/test","tty":"/dev/ttys004"}' | ~/.claude/hooks/notify-with-context.sh

# Check app received enhanced data
# Look for model, tokenUsage, requestId fields in logs
```

## 🔍 Troubleshooting

### Messages Show But No Metadata

**Problem**: Messages display but model/tokens/tools missing
**Solution**: Ensure webhook is sending full transcript entries, not just text

```swift
// Check if messages have metadata
if let model = message.model {
    print("✅ Has model: \(model)")
} else {
    print("❌ Missing model metadata")
}
```

### Token Usage Not Showing

**Problem**: Token usage badge not appearing
**Solution**: Verify `usage` field is in message JSON

```swift
// Debug token parsing
if let usage = message.tokenUsage {
    print("Tokens: \(usage.formattedUsage)")
} else {
    print("No token usage data")
}
```

### Performance Issues

**Problem**: Slow scrolling with many messages
**Solution**: Use virtualized list and lazy loading

```swift
ScrollView {
    LazyVStack {  // Already using LazyVStack ✅
        ForEach(claudeConversation) { message in
            EnhancedMessageView(message: message)
        }
    }
}
```

## 📈 Future Enhancements

1. **Search & Filter**
   - Search message content
   - Filter by role, tool, file
   - Date range filtering

2. **Export**
   - Export conversation as Markdown
   - Export with metadata as JSON
   - Share specific messages

3. **Analytics Dashboard**
   - Token usage over time
   - Most used tools
   - Response time analysis
   - Cache efficiency trends

4. **Inline Actions**
   - Click file path to open
   - Rerun tool calls
   - Copy code blocks
   - Fork conversation

## 🎯 Next Steps

1. ✅ Add files to Xcode project
2. ✅ Update webhook parsing to use EnhancedClaudeMessage
3. ✅ Test with current session
4. ✅ Verify metadata displays correctly
5. ✅ Customize styling to match your app theme

## 💡 Tips

- Start with basic integration, add features gradually
- Keep backward compatibility with existing messages
- Monitor performance with large conversations
- Use session summary to understand patterns
- Cache parsed markdown for better performance

---

**Ready to integrate?** Start with Step 1 and test incrementally!
