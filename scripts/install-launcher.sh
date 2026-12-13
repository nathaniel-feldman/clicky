#!/bin/bash
# Creates "Start Clicky" in ~/Applications: a small app you can open from
# Spotlight, Launchpad or the Dock that runs scripts/start-clicky.sh in the
# background (no Terminal window). Run this again if you move the repository.

set -euo pipefail

repositoryDirectory="$(cd "$(dirname "$0")/.." && pwd)"
startScriptPath="$repositoryDirectory/scripts/start-clicky.sh"
launcherAppPath="$HOME/Applications/Start Clicky.app"
logDirectory="$HOME/Library/Logs/Clicky"

mkdir -p "$HOME/Applications" "$logDirectory"
chmod +x "$startScriptPath" "$repositoryDirectory/tts/start.sh"

# The launcher hands the start script to the background and returns at once;
# the script itself waits for Clicky to quit and then stops the servers.
appleScriptSource="do shell script \"nohup \" & quoted form of \"$startScriptPath\" & \" > \" & quoted form of \"$logDirectory/launcher.log\" & \" 2>&1 &\""

rm -rf "$launcherAppPath"
osacompile -o "$launcherAppPath" -e "$appleScriptSource"

# Reuse Clicky's icon if a build exists, so the launcher is easy to spot.
newestClickyBuild=$(ls -dt "$HOME"/Library/Developer/Xcode/DerivedData/leanring-buddy-*/Build/Products/Debug/Clicky.app 2>/dev/null | head -1 || true)
if [ -n "$newestClickyBuild" ] && [ -f "$newestClickyBuild/Contents/Resources/AppIcon.icns" ]; then
  cp "$newestClickyBuild/Contents/Resources/AppIcon.icns" "$launcherAppPath/Contents/Resources/applet.icns"
  touch "$launcherAppPath"
fi

# Changing the icon invalidates the signature osacompile added, so sign it again.
codesign --force --sign - "$launcherAppPath" 2>/dev/null

echo "Created $launcherAppPath"
