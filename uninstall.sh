#!/bin/zsh
# Stops the app and removes it and its login item.
LABEL=local.claude-glance
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/$LABEL.plist"
rm -rf "$HOME/Applications/ClaudeGlance.app"
defaults delete "$LABEL" 2>/dev/null || true
echo "removed"
