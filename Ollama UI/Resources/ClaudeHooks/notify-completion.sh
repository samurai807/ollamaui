#!/bin/bash
#
# Claude Code Completion Hook for Ollama UI
#
# This script is called by Claude Code's Stop hook when Claude finishes
# processing and is ready for the next instruction.
#
# Installation:
# 1. Copy this file to your project's .claude/hooks/ directory
# 2. Make it executable: chmod +x .claude/hooks/notify-completion.sh
# 3. Add to .claude/settings.json (see below)
#
# settings.json configuration:
# {
#   "hooks": {
#     "Stop": [{
#       "hooks": [{
#         "type": "command",
#         "command": "\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/notify-completion.sh"
#       }]
#     }]
#   }
# }

# Configuration
OLLAMA_UI_PORT="${OLLAMA_UI_WEBHOOK_PORT:-8080}"
OLLAMA_UI_HOST="${OLLAMA_UI_WEBHOOK_HOST:-localhost}"

# Read hook input from stdin (JSON)
input=$(cat)

# Parse JSON fields using Python (more portable than jq)
parse_json() {
    echo "$input" | /usr/bin/python3 -c "
import sys, json
try:
    d = json.load(sys.stdin)
    print(d.get('$1', '$2'))
except:
    print('$2')
" 2>/dev/null
}

# Extract fields from hook input
session_id=$(parse_json "session_id" "unknown")
transcript_path=$(parse_json "transcript_path" "")
cwd=$(parse_json "cwd" "$PWD")

# Build the payload
payload=$(cat <<EOF
{
  "session_id": "$session_id",
  "transcript_path": "$transcript_path",
  "cwd": "$cwd",
  "stop_reason": "completed",
  "timestamp": $(date +%s)
}
EOF
)

# Send notification to Ollama UI webhook server
curl -s -X POST "http://${OLLAMA_UI_HOST}:${OLLAMA_UI_PORT}/api/claude/stop" \
  -H "Content-Type: application/json" \
  -d "$payload" \
  2>/dev/null || true

# Always exit 0 so we don't block Claude Code
exit 0
