#!/bin/bash
# Office display runner. Two modes, selected by KIOSK_MODE in
# /etc/default/dashboard-display (parsed below if present):
#
#   browser  — the DEFAULT. One long-lived, full-UI Chromium (tabs + address
#              bar) under an openbox WM, with a DevTools endpoint bound to
#              127.0.0.1:9222. `surface`/`display-tab` open and focus tabs in
#              THIS instance over CDP without ever restarting it, so tabs the
#              user opens by hand survive. DISPLAY_URL is just the first ("home")
#              tab — the household dashboard.
#
#   kiosk    — fullscreen Chromium, no chrome, no WM, no DevTools port. The old
#              locked single-page mode, kept as an explicit escape hatch for a
#              clean fullscreen view (`display-show --kiosk URL`). Switching to it
#              restarts the browser and drops any open tabs — that's inherent to
#              a single-page kiosk, so it's opt-in, not the default.
#
# The state file is NOT managed by the gitops loop — it's mutable runtime state
# owned by display-show. Defaults below apply when the file is absent.
set -eu

KIOSK_MODE="browser"
DISPLAY_URL="http://homeassistant.local:8123/dashboard-home/home"

# Dedicated profile dir. A NON-default --user-data-dir is required for the
# DevTools port to attach (Chromium refuses remote debugging against the
# default profile dir) and is what makes the `chromium URL` single-instance
# fallback in display-tab land a new tab in THIS browser. Keep in sync with
# display-tab's PROFILE_DIR.
PROFILE_DIR="/var/lib/dashboard-display/profile"
# DevTools endpoint — keep in sync with display-tab's CDP_PORT. Loopback-only,
# so --remote-allow-origins=* is not a LAN exposure (only local pve2 processes
# can reach :9222).
DEBUG_PORT="9222"
# Prefer Google Chrome over Chromium: distro Chromium lost Google Sign-in / Sync
# API access in 2021, so account sync (bookmarks/history) only works on real
# Chrome. Fall back to Chromium if Chrome isn't installed (the engine, flags,
# and CDP plumbing are identical either way). google-chrome-stable is installed
# on pve2 out-of-band (apt, Google's repo) — it is NOT gitops-managed.
BROWSER="$(command -v google-chrome-stable || command -v google-chrome || command -v chromium || command -v chromium-browser || true)"
if [ -z "${BROWSER}" ]; then
  echo "dashboard-display: no google-chrome/chromium binary found on PATH" >&2
  exit 1
fi

if [ -r /etc/default/dashboard-display ]; then
  # Parse the state file literally — do NOT source it. Sourcing runs it as
  # shell, so a DISPLAY_URL with '&' query separators (any real dashboard link)
  # is split into backgrounded var-assignments in subshells: the value never
  # lands in this shell and we silently fall back to the default URL. sed
  # pulls the raw value, '&' and all. display-show writes these unquoted.
  _mode=$(sed -n 's/^KIOSK_MODE=//p' /etc/default/dashboard-display | tail -n1)
  _url=$(sed -n 's/^DISPLAY_URL=//p' /etc/default/dashboard-display | tail -n1)
  if [ -n "$_mode" ]; then KIOSK_MODE="$_mode"; fi
  if [ -n "$_url" ]; then DISPLAY_URL="$_url"; fi
fi

xrandr --output HDMI-2 --mode 2560x1440 --rate 60
xset s off
xset -dpms
xset s noblank

case "${KIOSK_MODE}" in
  kiosk)
    # Locked fullscreen single page — no WM, cursor hidden.
    unclutter -idle 3 -root &
    exec "${BROWSER}" \
      --no-sandbox \
      --kiosk \
      --noerrdialogs \
      --disable-infobars \
      --no-first-run \
      --disable-session-crashed-bubble \
      --disable-features=TranslateUI \
      --check-for-update-interval=31536000 \
      --force-device-scale-factor=1 \
      --password-store=basic \
      --window-size=2560,1440 \
      --window-position=0,0 \
      "${DISPLAY_URL}"
    ;;
  browser|*)
    # Persistent, interactive browser. openbox gives a movable/resizable window
    # and real tab UI; the DevTools port lets display-tab add/focus tabs without a
    # restart. No unclutter here — the cursor stays visible so the screen can be
    # driven by hand. DISPLAY_URL is the initial (home) tab.
    mkdir -p "${PROFILE_DIR}"
    openbox &
    # --password-store=basic: this minimal xinit session has no Secret Service
    # (no gnome-keyring/kwallet, no session DBus), so Chrome's default attempt to
    # use the freedesktop secret portal fails to initialize — which hangs the
    # browser sign-in dialog after OAuth and leaves cookie encryption unstable
    # (sessions don't persist). `basic` encrypts secrets with a profile-local key
    # instead: no DBus round-trip, and a stable key so logins + Sync tokens stick
    # across restarts. Weak crypto (known key), acceptable on a single-user box.
    exec "${BROWSER}" \
      --no-sandbox \
      --no-first-run \
      --no-default-browser-check \
      --disable-session-crashed-bubble \
      --disable-features=TranslateUI \
      --check-for-update-interval=31536000 \
      --force-device-scale-factor=1 \
      --password-store=basic \
      --user-data-dir="${PROFILE_DIR}" \
      --remote-debugging-address=127.0.0.1 \
      --remote-debugging-port="${DEBUG_PORT}" \
      --remote-allow-origins=* \
      --start-maximized \
      "${DISPLAY_URL}"
    ;;
esac
