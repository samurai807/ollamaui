#!/bin/bash
#
# Claude Code Fast Context Hook for Ollama UI
#
# Optimized: reads only last 50 lines, single-pass parsing, async HTTP
#

# Read hook input and pass to optimized Python
HOOK_INPUT=$(cat)
export HOOK_INPUT

# Run Python in background so we don't block Claude Code
/usr/bin/python3 -u << 'PYTHON_SCRIPT' &
import sys
import json
import os
import urllib.request
import subprocess
from datetime import datetime

try:
    hook_input = os.environ.get("HOOK_INPUT", "")
    if not hook_input:
        sys.exit(0)

    data = json.loads(hook_input)

    # Quick exit checks
    if data.get("stop_hook_active") in [True, "true", "True"]:
        sys.exit(0)

    session_id = data.get("session_id", "unknown")
    transcript_path = os.path.expanduser(data.get("transcript_path", ""))
    cwd = data.get("cwd", "")

    if not transcript_path or not os.path.exists(transcript_path):
        sys.exit(0)

    # OPTIMIZATION: Use tail to read only last 50 lines (vs reading entire 800+ line file)
    result = subprocess.run(
        ["tail", "-n", "50", transcript_path],
        capture_output=True,
        text=True,
        timeout=2
    )
    lines = result.stdout.strip().split('\n')

    # Single-pass parsing
    messages = []
    assistant_text_parts = []
    last_user_idx = -1

    for i, line in enumerate(lines):
        if not line.strip():
            continue
        try:
            entry = json.loads(line)
            messages.append(entry)

            msg = entry.get("message", {})
            role = msg.get("role", "") or entry.get("type", "")

            if role == "user":
                last_user_idx = len(messages) - 1
                assistant_text_parts = []  # Reset on new user message
            elif role == "assistant" and len(messages) - 1 > last_user_idx:
                content = msg.get("content", [])
                if isinstance(content, str) and content.strip():
                    assistant_text_parts.append(content)
                elif isinstance(content, list):
                    for c in content:
                        if isinstance(c, dict) and c.get("type") == "text":
                            text = c.get("text", "").strip()
                            if text:
                                assistant_text_parts.append(text)
        except:
            continue

    # Keep only last 15 messages
    messages = messages[-15:]
    last_response = "\n".join(assistant_text_parts)

    payload = {
        "session_id": session_id,
        "cwd": cwd,
        "timestamp": datetime.utcnow().isoformat() + "Z",
        "messages": messages,
        "last_response": last_response,
        "tool_calls": [],
        "message_count": len(messages),
        "stop_reason": "completed"
    }

    # Send HTTP request with short timeout
    req = urllib.request.Request(
        "http://localhost:8080/api/claude/context",
        data=json.dumps(payload).encode('utf-8'),
        headers={"Content-Type": "application/json", "X-Claude-Session-ID": session_id},
        method="POST"
    )

    urllib.request.urlopen(req, timeout=2)

except:
    pass  # Silent fail - don't slow down Claude Code

PYTHON_SCRIPT

exit 0
