#!/bin/bash
# One-step launcher for running Clicky locally.
#
# Starts the Kokoro voice server (tts/start.sh) and the local Worker proxy
# (wrangler dev) if they aren't already running, waits until both answer,
# opens the newest Clicky build from Xcode, and then stops the servers it
# started once you quit Clicky. Logs go to ~/Library/Logs/Clicky/.
#
# Run it directly, or use the "Start Clicky" app that
# scripts/install-launcher.sh creates in ~/Applications.

set -uo pipefail

repositoryDirectory="$(cd "$(dirname "$0")/.." && pwd)"
logDirectory="$HOME/Library/Logs/Clicky"
mkdir -p "$logDirectory"

# Apps launched from Finder or Spotlight get a minimal PATH, so add the
# places node, npx and uv are usually installed.
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
export WRANGLER_SEND_METRICS=false

kokoroServerURL="http://127.0.0.1:8880/docs"
workerProxyURL="http://localhost:8787"

showNotification() {
  osascript -e "display notification \"$1\" with title \"Clicky\"" >/dev/null 2>&1 || true
  echo "$1"
}

isKokoroServerRunning() {
  curl -s -o /dev/null --max-time 2 "$kokoroServerURL"
}

isWorkerProxyRunning() {
  # The Worker answers 404 for unknown paths, which proves it is up.
  local statusCode
  statusCode=$(curl -s -o /dev/null -w "%{http_code}" --max-time 2 -X POST "$workerProxyURL/health-check" || true)
  [ "$statusCode" = "404" ]
}

waitUntilReady() {
  local checkFunctionName="$1" serviceDisplayName="$2" timeoutSeconds="$3"
  local secondsWaited=0
  until "$checkFunctionName"; do
    if [ "$secondsWaited" -ge "$timeoutSeconds" ]; then
      showNotification "$serviceDisplayName didn't start. See ~/Library/Logs/Clicky."
      return 1
    fi
    sleep 1
    secondsWaited=$((secondsWaited + 1))
  done
}

# Only stop servers this script started, so a server you launched yourself
# in a Terminal window keeps running.
kokoroServerProcessID=""
workerProxyProcessID=""

stopServersStartedByThisScript() {
  if [ -n "$kokoroServerProcessID" ]; then
    pkill -P "$kokoroServerProcessID" 2>/dev/null
    kill "$kokoroServerProcessID" 2>/dev/null
  fi
  if [ -n "$workerProxyProcessID" ]; then
    # wrangler dev runs as npx -> node -> workerd, so stop the whole group.
    kill -- "-$workerProxyProcessID" 2>/dev/null || kill "$workerProxyProcessID" 2>/dev/null
  fi
}
trap stopServersStartedByThisScript EXIT

if isKokoroServerRunning; then
  echo "Kokoro voice server already running"
else
  echo "Starting Kokoro voice server..."
  "$repositoryDirectory/tts/start.sh" >"$logDirectory/kokoro.log" 2>&1 &
  kokoroServerProcessID=$!
fi

if isWorkerProxyRunning; then
  echo "Worker proxy already running"
else
  echo "Starting Worker proxy..."
  # set -m puts wrangler in its own process group so it can be stopped as a unit.
  set -m
  (cd "$repositoryDirectory/worker" && exec npx wrangler dev --port 8787) >"$logDirectory/worker.log" 2>&1 &
  workerProxyProcessID=$!
  set +m
fi

# The first run of tts/start.sh installs Python packages and downloads the
# model, so give the voice server much longer than the proxy.
waitUntilReady isWorkerProxyRunning "The Worker proxy" 60 || exit 1
waitUntilReady isKokoroServerRunning "The Kokoro voice server" 600 || exit 1

# Load the voice model now, so Clicky's first reply isn't delayed by it.
curl -s -o /dev/null --max-time 60 -X POST "$workerProxyURL/tts" \
  -H "content-type: application/json" -d '{"text":"ready"}' || true

newestClickyBuild=$(ls -dt "$HOME"/Library/Developer/Xcode/DerivedData/leanring-buddy-*/Build/Products/Debug/Clicky.app 2>/dev/null | head -1)
if [ -z "$newestClickyBuild" ]; then
  showNotification "No Clicky build found. Build it once in Xcode with Cmd+R."
  exit 1
fi

if ! pgrep -x Clicky >/dev/null; then
  open "$newestClickyBuild"
fi
showNotification "Clicky is ready. Hold Control + Option to talk."

# Give Clicky a moment to launch, then keep the servers up until it quits.
sleep 5
while pgrep -x Clicky >/dev/null; do
  sleep 5
done
echo "Clicky quit, stopping servers"
