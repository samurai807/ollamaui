# Claude Code Stop Hook Fix Summary

**Date**: 2026-01-31
**Issue**: Stop hook not sending conversation messages to Ollama UI app
**Status**: ✅ FIXED

## Problem Diagnosis

### Symptoms
- Hook was being called successfully (HTTP 200 responses)
- Transcript file was being read (673KB+ of data)
- But app received `message_count: 0` every time
- App logs showed: "📺 Visible conversation count after: 0"

### Root Cause

The issue was in the payload construction at line 185 of the original hook:

```bash
transcript_data = '''$transcript_data'''
```

When `$transcript_data` (a JSON string containing the parsed transcript) was embedded directly into a Python heredoc using triple quotes, the JSON's internal quotes and special characters broke the Python string literal, causing a `JSONDecodeError`.

### Evidence

Debug test showed:
```
json.decoder.JSONDecodeError: Expecting ',' delimiter: line 1 column 1152 (char 1151)
```

The payload ended up being only 239 bytes instead of the expected 5775+ bytes, resulting in an empty message array.

## Solution

### Fix Strategy

Instead of embedding JSON data directly in a Python heredoc (which is unsafe), the fixed version:

1. Writes the transcript data to a temporary file
2. Reads that file from Python using `json.load()`
3. Properly cleans up the temp file on exit

### Key Changes

**Old (Broken) Approach:**
```bash
transcript_data=$(...python script...)

payload=$(/usr/bin/python3 << PYTHON_PAYLOAD
transcript_data = '''$transcript_data'''  # ❌ BREAKS with quotes in JSON
parsed_transcript = json.loads(transcript_data)
...
PYTHON_PAYLOAD
)
```

**New (Fixed) Approach:**
```bash
# Write to temp file
temp_transcript_data=$(mktemp)
trap "rm -f $temp_transcript_data" EXIT

/usr/bin/python3 << 'PYTHON_SCRIPT' > "$temp_transcript_data"
# Parse transcript and output JSON
...
PYTHON_SCRIPT

# Read from temp file in payload construction
export TEMP_TRANSCRIPT_DATA="$temp_transcript_data"
payload=$(/usr/bin/python3 << 'PYTHON_PAYLOAD'
with open(os.environ['TEMP_TRANSCRIPT_DATA'], 'r') as f:
    parsed_transcript = json.load(f)  # ✅ Safe JSON parsing
...
PYTHON_PAYLOAD
)
```

## Files Modified

1. **Global Hook**: `~/.claude/hooks/notify-with-context.sh`
   - Backup created: `notify-with-context.sh.backup`
   - Fixed version: `notify-with-context-fixed.sh`
   - Active version: Updated to use fixed approach

2. **Project Hook**: `/Users/benlin/projects/OllamaUI/Ollama UI/Resources/ClaudeHooks/notify-with-context.sh`
   - Updated to match global hook

3. **Settings**: `~/.claude/settings.json`
   - Already correctly configured to use the hook

## Verification

Test command:
```bash
echo '{"session_id":"test","transcript_path":"~/.claude/projects/-Users-benlin-projects-test/SESSION_ID.jsonl","cwd":"/path","tty":"/dev/ttys004"}' | ~/.claude/hooks/notify-with-context.sh
```

Expected output:
```
Context sent successfully to Ollama UI
```

App should now receive:
- ✅ Correct message_count (e.g., 7 instead of 0)
- ✅ Full conversation messages array
- ✅ Last assistant response
- ✅ Tool calls information

## Next Steps

1. **Test with real Claude Code session**: Run a Claude Code command and verify the app receives the full conversation
2. **Monitor app logs**: Check that `message_count > 0` in the NativeAppsView logs
3. **Verify UI display**: Ensure conversations are visible in the app interface

## Technical Notes

### Why the Original Approach Failed

Embedding multi-line JSON with nested quotes into a bash heredoc using triple-quote Python strings is inherently fragile:
- JSON can contain `'''` sequences
- Escaped characters in JSON (e.g., `\n`, `\"`) conflict with bash and Python escaping
- No reliable way to escape all possible JSON content

### Why the Fix Works

Using a temporary file as an intermediary:
- Avoids all string escaping issues
- Python's `json.load()` handles the parsing safely
- Clean separation between data and code
- Proper cleanup with `trap` ensures no temp files are left behind

## Related Issues

This same pattern occurs in other hooks. Consider auditing:
- `enhanced-notify-with-context.sh` (if being used)
- Any other hooks that embed JSON in heredocs

The safer pattern should be applied consistently across all hooks.
