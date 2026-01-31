#!/bin/bash
# Setup Claude Code hooks for Ollama UI integration

echo "🔧 Setting up Claude Code hooks..."

# 1. Create Claude config directory
mkdir -p ~/.config/claude
echo "✅ Created ~/.config/claude/"

# 2. Install hook in this project
mkdir -p .claude/hooks
cp "Ollama UI/Resources/ClaudeHooks/notify-with-context.sh" .claude/hooks/
chmod +x .claude/hooks/notify-with-context.sh
echo "✅ Installed hook in .claude/hooks/"

# 3. Create settings.json if it doesn't exist
if [ ! -f ~/.config/claude/settings.json ]; then
    cat > ~/.config/claude/settings.json << 'SETTINGS'
{
  "hooks": {
    "Stop": [
      {
        "matcher": {},
        "hooks": [
          {
            "type": "command",
            "command": "\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/notify-with-context.sh"
          }
        ]
      }
    ]
  }
}
SETTINGS
    echo "✅ Created ~/.config/claude/settings.json"
else
    echo "ℹ️  ~/.config/claude/settings.json already exists, skipping..."
    echo "   Add this to your settings.json hooks.Stop array:"
    echo '   {
     "type": "command",
     "command": "\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/notify-with-context.sh"
   }'
fi

# 4. Verify webhook server
if lsof -i :8080 | grep -q LISTEN; then
    echo "✅ Webhook server is running on port 8080"
else
    echo "⚠️  Webhook server not detected on port 8080"
    echo "   Make sure Ollama UI is running"
fi

echo ""
echo "🎉 Setup complete!"
echo ""
echo "Test it:"
echo "  1. cd to this project: cd /Users/benlin/projects/OllamaUI"
echo "  2. Run Claude Code: claude"
echo "  3. Send a message, wait for response"
echo "  4. Check Ollama UI - conversation should appear!"
echo ""
echo "Debug:"
echo "  - Check logs in Claude Code terminal"
echo "  - Look for '🤖 Claude Code CONTEXT received' in Ollama UI Xcode console"
