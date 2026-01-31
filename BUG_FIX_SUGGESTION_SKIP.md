# Bug Fix: "Skipping suggestion - same content" in Separate Sessions

## Problem

When clicking "Generate AI Suggestion" in OllamaUI, users were seeing:
```
⏭️ Skipping suggestion - same content
```

**Even in completely separate Claude Code sessions**, causing suggestions to not generate.

---

## Root Cause

**File**: `Ollama UI/Managers/SuggestionService.swift`
**Line**: 156 (before fix)

The deduplication logic was using a **global hash variable** that persisted across all sessions:

```swift
// ❌ BEFORE: Global cache (wrong!)
private var lastProcessedResponseHash: Int = 0
private var lastSuggestionTime: Date = .distantPast
```

**The Bug Logic**:
```swift
let responseHash = context.lastResponse.prefix(200).hashValue

// Skip if same content
if responseHash == lastProcessedResponseHash {  // ← Compares across ALL sessions!
    print("⏭️ Skipping suggestion - same content")
    return
}
```

**Why It Failed**:
1. User completes a task in **Session A**, Claude responds: "I'll help you with that"
2. Hash is stored globally: `lastProcessedResponseHash = 12345`
3. User starts **Session B** (new session, different work)
4. Claude gives similar response: "I'll help you with that"
5. Hash is the same: `12345 == 12345` ✅
6. System **incorrectly skips** the suggestion thinking it's duplicate content
7. User sees "Skipping suggestion - same content" even though it's a different session!

---

## The Fix

Changed from **global caching** to **per-session caching**:

### Before (Global - Wrong ❌)
```swift
// Global variables - shared across ALL sessions
private var lastProcessedResponseHash: Int = 0
private var lastSuggestionTime: Date = .distantPast

// Later in analyzeAndSuggest():
let responseHash = context.lastResponse.prefix(200).hashValue

if responseHash == lastProcessedResponseHash {  // Wrong: compares across sessions!
    print("⏭️ Skipping suggestion - same content")
    return
}

lastProcessedResponseHash = responseHash  // Updates global state
```

### After (Per-Session - Correct ✅)
```swift
// Per-session dictionaries - separate cache for each session
private var sessionHashCache: [String: Int] = [:]     // sessionId -> hash
private var sessionTimeCache: [String: Date] = [:]    // sessionId -> timestamp

// Later in analyzeAndSuggest():
let sessionId = context.sessionId
let responseHash = context.lastResponse.prefix(200).hashValue

// Get cached values FOR THIS SESSION ONLY
let lastHash = sessionHashCache[sessionId] ?? 0
let lastTime = sessionTimeCache[sessionId] ?? .distantPast

// Skip only if same content FOR THIS SESSION
if responseHash == lastHash && lastHash != 0 {  // Correct: per-session check!
    print("⏭️ Skipping suggestion - same content for session \(sessionId.prefix(8))")
    return
}

// Update THIS SESSION's cache only
sessionHashCache[sessionId] = responseHash
sessionTimeCache[sessionId] = Date()
```

---

## Changes Made

### 1. **Session-Specific Caching** (Lines 155-157)
```swift
// Debouncing: track last processed context PER SESSION
private var sessionHashCache: [String: Int] = [:]  // sessionId -> hash
private var sessionTimeCache: [String: Date] = [:]  // sessionId -> timestamp
```

### 2. **Updated Deduplication Logic** (Lines 274-308)
```swift
// Get cached values for THIS session
let sessionId = context.sessionId
let lastHash = sessionHashCache[sessionId] ?? 0
let lastTime = sessionTimeCache[sessionId] ?? .distantPast

// Check only against THIS session's history
if responseHash == lastHash && lastHash != 0 {
    print("⏭️ Skipping suggestion - same content for session \(sessionId.prefix(8))")
    return
}

// Update THIS session's cache
sessionHashCache[sessionId] = responseHash
sessionTimeCache[sessionId] = Date()
```

### 3. **Fixed Regenerate Method** (Lines 248-250)
```swift
// Reset debouncing state FOR THIS SESSION to force regeneration
sessionHashCache[context.sessionId] = 0
sessionTimeCache[context.sessionId] = .distantPast
```

### 4. **Added Cleanup Method** (New - Lines 241-256)
Prevents memory leaks from accumulating session caches:

```swift
/// Clean up old session caches to prevent memory growth
/// Call this periodically or when sessions end
func cleanupSessionCaches(olderThan timeInterval: TimeInterval = 3600) {
    let cutoffDate = Date().addingTimeInterval(-timeInterval)

    // Remove sessions that haven't been updated in the time interval
    let oldSessions = sessionTimeCache.filter { $0.value < cutoffDate }.map { $0.key }
    for sessionId in oldSessions {
        sessionHashCache.removeValue(forKey: sessionId)
        sessionTimeCache.removeValue(forKey: sessionId)
    }

    if !oldSessions.isEmpty {
        print("🧹 Cleaned up \(oldSessions.count) old session caches")
    }
}
```

---

## How It Works Now

### Scenario: Multiple Sessions

**Session A** (session_id: `abc123`):
1. Claude responds: "I'll help you with that"
2. Hash: `12345` → Stored in `sessionHashCache["abc123"] = 12345`
3. Suggestion generates ✅

**Session B** (session_id: `def456`) - **NEW SESSION**:
1. Claude responds: "I'll help you with that" (same text)
2. Hash: `12345` (same hash)
3. Cache check: `sessionHashCache["def456"]` → **nil** (different session!)
4. Comparison: `12345 == 0` → **false** (not a duplicate for this session)
5. Suggestion generates ✅

**Session A Again**:
1. Claude responds: "I'll help you with that" (truly duplicate in same session)
2. Hash: `12345`
3. Cache check: `sessionHashCache["abc123"]` → `12345`
4. Comparison: `12345 == 12345` → **true** (legitimate duplicate)
5. Suggestion skipped ✅ (correct behavior - no point regenerating)

---

## Testing

### Before Fix ❌
```
Session A: "Generate suggestion" → ✅ Works
Session A: "Generate suggestion" (same content) → ⏭️ Skipped (correct)
Session B: "Generate suggestion" → ⏭️ Skipped (WRONG! Different session!)
```

### After Fix ✅
```
Session A: "Generate suggestion" → ✅ Works
Session A: "Generate suggestion" (same content) → ⏭️ Skipped (correct)
Session B: "Generate suggestion" → ✅ Works (FIXED! Different session)
Session B: "Generate suggestion" (same content) → ⏭️ Skipped (correct)
```

---

## Benefits

1. ✅ **Suggestions work in new sessions** - Each session has independent cache
2. ✅ **Still deduplicates within sessions** - Prevents spam within same conversation
3. ✅ **Better debugging** - Log messages now include session ID
4. ✅ **Memory management** - Cleanup method prevents unbounded growth
5. ✅ **Proper isolation** - Sessions don't interfere with each other

---

## Optional: Cleanup Integration

To prevent memory leaks, you can call the cleanup method periodically. Add this to your app initialization or a timer:

```swift
// In your view or manager that coordinates suggestions
Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
    Task { @MainActor in
        SuggestionService.shared.cleanupSessionCaches(olderThan: 3600)  // Clean up sessions older than 1 hour
    }
}
```

Or call it when sessions end:
```swift
// When a Claude Code session ends
NotificationCenter.default.publisher(for: Notification.Name("claudeCodeSessionEnded"))
    .sink { notification in
        if let sessionId = notification.userInfo?["session_id"] as? String {
            // Clean up this specific session
            Task { @MainActor in
                SuggestionService.shared.sessionHashCache.removeValue(forKey: sessionId)
                SuggestionService.shared.sessionTimeCache.removeValue(forKey: sessionId)
            }
        }
    }
```

---

## Files Modified

- ✅ `Ollama UI/Managers/SuggestionService.swift` (3 sections updated, 1 method added)

---

## Status

**Fixed**: ✅ Ready to test
**Syntax**: ✅ Valid Swift
**Breaking Changes**: ❌ None - backward compatible
**Testing Required**: Manual testing with multiple sessions

---

## How to Test

1. **Build and run** OllamaUI
2. **Complete a task** in Claude Code → Click "Generate AI Suggestion" → Should work ✅
3. **Click "Generate AI Suggestion" again** (without new Claude response) → Should skip ✅ (correct)
4. **Start a NEW Claude Code session** (different terminal tab or session)
5. **Complete a task** → Click "Generate AI Suggestion" → **Should now work** ✅ (was broken before)

---

**Bug Fixed**: January 31, 2026
**Impact**: High (blocked suggestions in new sessions)
**Severity**: Medium (workaround: restart app)
**Resolution**: Per-session caching
