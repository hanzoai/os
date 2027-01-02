#!/usr/bin/env bash
# The browser class's program: Firefox (WebDriver BiDi, default) or Chromium (CDP),
# maximized with its own toolbar, on the display the desktop already started.
# Run as `sandbox-desktop browser`, so the X server, the window manager and the
# VNC/stream pair are that script's business and this one only draws into them.
#
# A BROWSER IS A WINDOW, the way a phone is (avd.sh). The person watches it
# through the screen the fleet serves (or hanzo-browser StreamServer /
# <BrowserViewport />), and an agent drives it through hanzo-browser on loopback:
# Firefox WebDriver BiDi or Chromium CDP on 127.0.0.1:${PORT}. Both look at ONE
# browser, so what the agent does is what the person sees.
#
# LOOPBACK ONLY. A remote debugging port controls every page the browser holds,
# cookies included, so it is bound to 127.0.0.1 and reached only inside the
# sandbox or through hanzod ZAP (local UDS / *.zt :9999), never through the pod network.
#
# THE PERSON SEES A BROWSER AND CAN TAKE IT OVER. It runs as an ordinary window,
# maximized, with its tabs and address bar so a person watching an agent can
# click into it to handle logins, 2FA, or CAPTCHAs.
#
# IT COMES BACK. A browser that crashes or is closed is started again on the same
# profile, so the pane and the agent never face a display with nothing on it.
set -euo pipefail

ENGINE="${SANDBOX_BROWSER_ENGINE:-${HANZO_BROWSER_ENGINE:-firefox}}"
export HANZO_BROWSER_IDLE_TIMEOUT_MS="${HANZO_BROWSER_IDLE_TIMEOUT_MS:-0}"
PORT="${SANDBOX_CDP_PORT:-9222}"
PROFILE="${SANDBOX_BROWSER_PROFILE:-${HOME}/.browser}"
START="${SANDBOX_BROWSER_START:-about:blank}"
SCREEN="${SANDBOX_SCREEN:-1280x800x24}"
WIDTH="${SCREEN%%x*}"
REST="${SCREEN#*x}"
HEIGHT="${REST%%x*}"

log() { printf '[browser] %s\n' "$*" >&2; }

# Pick requested engine if installed, falling back cleanly if an image only
# carries one browser binary.
if [ "${ENGINE}" = "firefox" ] && ! command -v firefox >/dev/null 2>&1; then
  if command -v chromium >/dev/null 2>&1; then
    log "firefox not installed; falling back to chromium"
    ENGINE="chrome"
  fi
elif [ "${ENGINE}" != "firefox" ] && ! command -v chromium >/dev/null 2>&1; then
  if command -v firefox >/dev/null 2>&1; then
    log "chromium not installed; falling back to firefox"
    ENGINE="firefox"
  fi
fi

mkdir -p "${PROFILE}"

if [ "${ENGINE}" = "firefox" ]; then
  rm -f "${PROFILE}/lock" "${PROFILE}/.parentlock"
  while :; do
    log "firefox on ${DISPLAY} at ${WIDTH}x${HEIGHT}, BiDi on 127.0.0.1:${PORT}"
    firefox \
      --no-remote \
      --profile "${PROFILE}" \
      --remote-debugging-port "${PORT}" \
      --width "${WIDTH}" \
      --height "${HEIGHT}" \
      "${START}" || true
    log "firefox exited; starting it again"
    rm -f "${PROFILE}/lock" "${PROFILE}/.parentlock"
    sleep 1
  done
else
  # A profile left by Chromium that did not exit cleanly holds a lock naming a
  # process that is gone, and Chromium then refuses to start on it.
  rm -f "${PROFILE}/SingletonLock" "${PROFILE}/SingletonSocket" "${PROFILE}/SingletonCookie"
  while :; do
    log "chromium on ${DISPLAY} at ${WIDTH}x${HEIGHT}, CDP on 127.0.0.1:${PORT}"
    chromium \
      --no-first-run \
      --no-default-browser-check \
      --disable-dev-shm-usage \
      --password-store=basic \
      --noerrdialogs \
      --hide-crash-restore-bubble \
      --disable-features=Translate \
      --start-maximized \
      --window-position=0,0 \
      --window-size="${WIDTH},${HEIGHT}" \
      --remote-debugging-address=127.0.0.1 \
      --remote-debugging-port="${PORT}" \
      --user-data-dir="${PROFILE}" \
      "${START}" || true
    log "chromium exited; starting it again"
    rm -f "${PROFILE}/SingletonLock" "${PROFILE}/SingletonSocket" "${PROFILE}/SingletonCookie"
    sleep 1
  done
fi
