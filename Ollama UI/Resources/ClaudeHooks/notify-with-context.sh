#!/bin/bash
#
# Claude Code Full Context Hook for Ollama UI - FIXED VERSION
#
# This hook captures the FULL conversation context from Claude Code
# and sends it to the native app via webhook.
#

# Configuration
OLLAMA_UI_PORT="${OLLAMA_UI_WEBHOOK_PORT:-8080}"
OLLAMA_UI_HOST="${OLLAMA_UI_WEBHOOK_HOST:-localhost}"
ENDPOINT="${OLLAMA_UI_ENDPOINT:-/api/claude/context}"

# Read hook input from stdin (JSON)
input=$(cat)

# Capture TTY
CURRENT_TTY=$(ps -p $PPID -o tty= 2>/dev/null | tr -d ' ')
if [ -z "$CURRENT_TTY" ] || [ "$CURRENT_TTY" = "??" ]; then
    CURRENT_TTY=$(tty 2>/dev/null || echo "not a tty")
fi

# Parse JSON fields
parse_field() {
    echo "$input" | /usr/bin/python3 -c "
import sys, json
try:
    d = json.load(sys.stdin)
    print(d.get('$1', '$2'))
except Exception as e:
    print('$2')
" 2>/dev/null
}

# Extract fields from hook input
session_id=$(parse_field "session_id" "unknown")
transcript_path=$(parse_field "transcript_path" "")
cwd=$(parse_field "cwd" "$PWD")
tty=$(parse_field "tty" "$CURRENT_TTY")
stop_hook_active=$(parse_field "stop_hook_active" "false")

# Capture Terminal window and tab indices
TERMINAL_ID=""
TAB_ID=""

if command -v osascript &> /dev/null && [[ "$tty" != "not a tty" ]] && [[ -n "$tty" ]]; then
    TERMINAL_INFO=$(osascript 2>/dev/null << APPLESCRIPT
tell application "Terminal"
    set targetTTY to "$tty"
    set targetTTYShort to do shell script "echo '$tty' | sed 's|/dev/||'"
    set windowNum to 0
    set tabNum to 0

    repeat with w from 1 to count of windows
        set winTabs to tabs of window w
        repeat with t from 1 to count of winTabs
            try
                set tabTTY to tty of item t of winTabs
                if tabTTY is targetTTY or tabTTY is targetTTYShort or ("/dev/" & tabTTY) is targetTTY then
                    set windowNum to w
                    set tabNum to t
                    exit repeat
                end if
            end try
        end repeat
        if windowNum > 0 then exit repeat
    end repeat

    return (windowNum as string) & ":" & (tabNum as string)
end tell
APPLESCRIPT
)

    if [[ "$TERMINAL_INFO" =~ ^([0-9]+):([0-9]+)$ ]]; then
        TERMINAL_ID="${BASH_REMATCH[1]}"
        TAB_ID="${BASH_REMATCH[2]}"
    fi
fi

# Expand tilde in transcript path
transcript_path_expanded=$(eval echo "$transcript_path")

# Check if we should skip (prevent infinite loops)
if [ "$stop_hook_active" = "true" ] || [ "$stop_hook_active" = "True" ]; then
    echo "Stop hook already active, skipping to prevent loop" >&2
    exit 0
fi

# FIXED: Build the full payload using a safer method
# Write transcript data to temp file and read it in Python
temp_transcript_data=$(mktemp)
trap "rm -f $temp_transcript_data" EXIT

# Export for Python script
export TRANSCRIPT_PATH="$transcript_path_expanded"

# Read and parse the transcript file - output to temp file
/usr/bin/python3 << 'PYTHON_SCRIPT' > "$temp_transcript_data"
import sys
import json
import os

transcript_path = os.environ.get('TRANSCRIPT_PATH', '')
if not transcript_path or not os.path.exists(transcript_path):
    print(json.dumps({'messages': [], 'last_response': '', 'tool_calls': [], 'message_count': 0}))
    sys.exit(0)

messages = []
last_assistant_response = ""
tool_calls = []

try:
    with open(transcript_path, 'r') as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                entry = json.loads(line)
                messages.append(entry)

                # Track assistant responses
                if entry.get('type') == 'assistant' or entry.get('role') == 'assistant':
                    content = entry.get('content', entry.get('message', ''))
                    if isinstance(content, str):
                        last_assistant_response = content
                    elif isinstance(content, list):
                        # Handle array content (text blocks)
                        text_parts = [c.get('text', '') for c in content if c.get('type') == 'text']
                        last_assistant_response = '\n'.join(text_parts)

                # Track tool calls
                if entry.get('type') == 'tool_use' or 'tool' in entry:
                    tool_calls.append({
                        'tool': entry.get('name', entry.get('tool', 'unknown')),
                        'input': entry.get('input', entry.get('arguments', {}))
                    })

            except json.JSONDecodeError:
                continue

    result = {
        'messages': messages,
        'last_response': last_assistant_response,
        'tool_calls': tool_calls,
        'message_count': len(messages)
    }
    print(json.dumps(result))

except Exception as e:
    print(json.dumps({'error': str(e), 'messages': [], 'last_response': '', 'tool_calls': []}))
PYTHON_SCRIPT

# Now build the final payload, reading from the temp file
export SESSION_ID="$session_id"
export CWD="$cwd"
export TTY="$tty"
export TERMINAL_ID="$TERMINAL_ID"
export TAB_ID="$TAB_ID"
export TEMP_TRANSCRIPT_DATA="$temp_transcript_data"

payload=$(/usr/bin/python3 << 'PYTHON_PAYLOAD'
import json
import sys
import os
from datetime import datetime

session_id = os.environ.get('SESSION_ID', 'unknown')
cwd = os.environ.get('CWD', '')
tty = os.environ.get('TTY', '')
terminal_id = os.environ.get('TERMINAL_ID', '')
tab_id = os.environ.get('TAB_ID', '')
temp_file = os.environ.get('TEMP_TRANSCRIPT_DATA', '')

# Read transcript data from temp file
try:
    with open(temp_file, 'r') as f:
        parsed_transcript = json.load(f)
except Exception as e:
    print(f"ERROR: Failed to read transcript data: {e}", file=sys.stderr)
    parsed_transcript = {"messages": [], "last_response": "", "tool_calls": [], "message_count": 0}

# Validate and sanitize TTY value
valid_tty = None
if tty and tty.strip() and tty != "not a tty" and tty != "??":
    valid_tty = tty

payload = {
    "session_id": session_id,
    "cwd": cwd,
    "tty": valid_tty,
    "terminal_id": terminal_id if terminal_id else None,
    "tab_id": tab_id if tab_id else None,
    "timestamp": datetime.utcnow().isoformat() + "Z",
    "messages": parsed_transcript.get("messages", []),
    "last_response": parsed_transcript.get("last_response", ""),
    "tool_calls": parsed_transcript.get("tool_calls", []),
    "message_count": parsed_transcript.get("message_count", 0),
    "stop_reason": "completed"
}

print(json.dumps(payload))
PYTHON_PAYLOAD
)

# Send to Ollama UI webhook server
response=$(curl -s -w "\n%{http_code}" -X POST "http://${OLLAMA_UI_HOST}:${OLLAMA_UI_PORT}${ENDPOINT}" \
  -H "Content-Type: application/json" \
  -H "X-Claude-Session-ID: ${session_id}" \
  -d "$payload" \
  2>/dev/null)

# Extract HTTP status code (last line)
http_code=$(echo "$response" | tail -n1)
body=$(echo "$response" | sed '$d')

# Log result
if [ "$http_code" = "200" ]; then
    echo "Context sent successfully to Ollama UI" >&2
else
    echo "Failed to send context (HTTP $http_code): $body" >&2
fi

# Always exit 0 so we don't block Claude Code
exit 0
