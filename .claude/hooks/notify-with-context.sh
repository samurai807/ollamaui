#!/bin/bash
#
# Claude Code Fast Context Hook for Ollama UI
#
# Optimized: reads only last 50 lines, single-pass parsing, async HTTP
#

# Read hook input and pass to optimized Python
HOOK_INPUT=$(cat)
export HOOK_INPUT

# Capture TTY using parent process (most accurate method)
# First try: Get TTY from parent process (the shell running Claude Code)
CURRENT_TTY=$(ps -p $PPID -o tty= 2>/dev/null | tr -d ' ')
# Fallback: Try tty command if ps failed
if [ -z "$CURRENT_TTY" ] || [ "$CURRENT_TTY" = "??" ]; then
    CURRENT_TTY=$(tty 2>/dev/null || echo "not a tty")
fi
export CURRENT_TTY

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
    # Get TTY from environment (captured before backgrounding) or from hook data
    tty = data.get("tty", os.environ.get("CURRENT_TTY", "not a tty"))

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

    # Single-pass parsing - filter out progress messages, keep only user/assistant
    messages = []
    assistant_text_parts = []
    last_user_content = ""

    for line in lines:
        if not line.strip():
            continue
        try:
            entry = json.loads(line)

            # Skip progress messages (bash_progress, hook_progress, etc.)
            entry_type = entry.get("type", "")
            if entry_type == "progress":
                continue

            msg = entry.get("message", {})
            role = msg.get("role", "")

            # Only keep actual user/assistant messages with content
            if role == "user":
                content = msg.get("content", [])
                user_text = ""
                if isinstance(content, str):
                    user_text = content.strip()
                elif isinstance(content, list):
                    # Extract text from tool_result blocks or text blocks
                    for c in content:
                        if isinstance(c, dict):
                            if c.get("type") == "tool_result":
                                result_content = c.get("content", "")
                                if isinstance(result_content, str):
                                    user_text = result_content[:500]  # Truncate tool results
                            elif c.get("type") == "text":
                                user_text = c.get("text", "").strip()

                if user_text:
                    last_user_content = user_text
                    assistant_text_parts = []  # Reset on new user message
                    # Store minimal message structure
                    messages.append({
                        "type": "user",
                        "message": {"role": "user", "content": user_text},
                        "timestamp": entry.get("timestamp", "")
                    })

            elif role == "assistant":
                content = msg.get("content", [])
                assistant_text = ""
                cleaned_content = []
                if isinstance(content, str):
                    assistant_text = content.strip()
                    cleaned_content = content
                elif isinstance(content, list):
                    # Extract text blocks, clean thinking blocks (remove signature)
                    text_parts = []
                    for c in content:
                        if isinstance(c, dict):
                            if c.get("type") == "text":
                                text = c.get("text", "").strip()
                                if text:
                                    text_parts.append(text)
                                cleaned_content.append(c)
                            elif c.get("type") == "thinking":
                                # Keep thinking but remove signature field
                                cleaned = {"type": "thinking", "thinking": c.get("thinking", "")}
                                cleaned_content.append(cleaned)
                            elif c.get("type") == "tool_use":
                                # Keep tool_use blocks for context
                                cleaned_content.append(c)
                    assistant_text = "\n".join(text_parts)

                if assistant_text or cleaned_content:
                    if assistant_text:
                        assistant_text_parts.append(assistant_text)
                    # Store message with cleaned content
                    messages.append({
                        "type": "assistant",
                        "message": {"role": "assistant", "content": cleaned_content if cleaned_content else assistant_text},
                        "timestamp": entry.get("timestamp", "")
                    })
        except:
            continue

    # Keep only last 10 actual messages (not progress)
    messages = messages[-10:]
    last_response = "\n".join(assistant_text_parts[-3:]) if assistant_text_parts else ""  # Last 3 assistant responses

    payload = {
        "session_id": session_id,
        "cwd": cwd,
        "tty": tty,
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
