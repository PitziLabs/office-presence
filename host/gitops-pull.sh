#!/usr/bin/env bash
# Pull the host artifacts from origin/main and re-deploy them
# if the in-repo copy drifts from what's installed on this host.
#
# Mirrors the spirit of the HA-side scripts/gitops-sync.sh: timestamped
# leveled log with in-script rotation, flock against concurrent runs,
# branch guard, validation before install, and a no-op fast path so the
# display doesn't restart on every poll.
#
# Intended invocation: oneshot systemd service driven by a 5-min timer
# (see gitops-pull.service / gitops-pull.timer in this directory).

set -euo pipefail

readonly REPO_DIR="/opt/office-presence"
readonly REPO_SUBDIR="host"
readonly LOCK_FILE="/run/dashboard-display-gitops.lock"
readonly LOG_FILE="/var/log/dashboard-display-gitops.log"
readonly LOG_MAX_BYTES=1048576

readonly SCRIPT_SRC="${REPO_DIR}/${REPO_SUBDIR}/dashboard-display.sh"
readonly SCRIPT_DST="/usr/local/bin/dashboard-display.sh"
readonly UNIT_SRC="${REPO_DIR}/${REPO_SUBDIR}/dashboard-display.service"
readonly UNIT_DST="/etc/systemd/system/dashboard-display.service"
readonly HELPER_SRC="${REPO_DIR}/${REPO_SUBDIR}/display-show"
readonly HELPER_DST="/usr/local/bin/display-show"
readonly SNAP_SRC="${REPO_DIR}/${REPO_SUBDIR}/snapshot-server"
readonly SNAP_DST="/usr/local/bin/snapshot-server"
readonly SNAP_UNIT_SRC="${REPO_DIR}/${REPO_SUBDIR}/snapshot-server.service"
readonly SNAP_UNIT_DST="/etc/systemd/system/snapshot-server.service"
readonly WIKI_UNIT_SRC="${REPO_DIR}/${REPO_SUBDIR}/wiki-site.service"
readonly WIKI_UNIT_DST="/etc/systemd/system/wiki-site.service"
readonly TAB_SRC="${REPO_DIR}/${REPO_SUBDIR}/display-tab"
readonly TAB_DST="/usr/local/bin/display-tab"
readonly REFRESH_UNIT_SRC="${REPO_DIR}/${REPO_SUBDIR}/dashboard-refresh.service"
readonly REFRESH_UNIT_DST="/etc/systemd/system/dashboard-refresh.service"
readonly REFRESH_TIMER_SRC="${REPO_DIR}/${REPO_SUBDIR}/dashboard-refresh.timer"
readonly REFRESH_TIMER_DST="/etc/systemd/system/dashboard-refresh.timer"
readonly DISPLAY_UNIT="dashboard-display.service"
readonly SNAP_UNIT="snapshot-server.service"
readonly WIKI_UNIT="wiki-site.service"
readonly REFRESH_TIMER="dashboard-refresh.timer"

log() {
  local level="$1"
  shift
  local ts line
  ts=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
  line="[$ts] [$level] $*"
  printf '%s\n' "$line"
  printf '%s\n' "$line" >> "$LOG_FILE"
}

rotate_log() {
  if [[ -f "$LOG_FILE" ]]; then
    local size
    size=$(stat -c%s "$LOG_FILE")
    if (( size >= LOG_MAX_BYTES )); then
      mv "$LOG_FILE" "${LOG_FILE}.1"
    fi
  fi
}

main() {
  rotate_log

  if [[ ! -d "${REPO_DIR}/.git" ]]; then
    log ERROR "Repo not found at ${REPO_DIR}. Bootstrap with: git clone git@github.com:PitziLabs/office-presence.git ${REPO_DIR}"
    exit 1
  fi

  cd "$REPO_DIR"

  local current_branch
  current_branch=$(git symbolic-ref --short HEAD 2>/dev/null || true)
  if [[ "$current_branch" != "main" ]]; then
    log ERROR "Expected branch 'main', got '${current_branch}'. Aborting to avoid deploying wrong branch."
    exit 1
  fi

  if ! git fetch --quiet origin main; then
    log ERROR "git fetch failed — check network or DNS"
    exit 1
  fi

  local rollback_sha remote_sha
  rollback_sha=$(git rev-parse HEAD)
  remote_sha=$(git rev-parse origin/main)

  if [[ "$rollback_sha" != "$remote_sha" ]]; then
    log INFO "Updating ${rollback_sha:0:7} → ${remote_sha:0:7}"
    git reset --hard --quiet origin/main
  fi

  # Validate before installing so a syntax-broken commit can't put the
  # display into a crash loop.
  if ! bash -n "$SCRIPT_SRC"; then
    log ERROR "dashboard-display.sh failed syntax check; refusing to install"
    exit 1
  fi
  if ! bash -n "$HELPER_SRC"; then
    log ERROR "display-show failed syntax check; refusing to install"
    exit 1
  fi
  if ! python3 -m py_compile "$SNAP_SRC" 2>/dev/null; then
    log ERROR "snapshot-server failed python syntax check; refusing to install"
    exit 1
  fi
  if ! python3 -m py_compile "$TAB_SRC" 2>/dev/null; then
    log ERROR "display-tab failed python syntax check; refusing to install"
    exit 1
  fi
  # systemd-analyze verify checks ExecStart's first word exists on disk.
  # When we're first-deploying a new unit+script pair, the script isn't
  # installed yet — verify will warn "Command X is not executable: No such
  # file or directory" and exit 1. That's a chicken-and-egg false positive
  # in our context because the install step right after places the binary.
  # Tolerate that specific warning; refuse on anything else.
  verify_unit() {
    local unit_src="$1" unit_name="$2"
    local verify_out
    if verify_out=$(systemd-analyze verify "$unit_src" 2>&1); then
      return 0
    fi
    local residual
    residual=$(printf '%s\n' "$verify_out" | grep -v 'is not executable: No such file or directory' || true)
    if [[ -z "$residual" ]]; then
      return 0
    fi
    log ERROR "${unit_name} failed systemd-analyze verify: ${residual}"
    return 1
  }
  if ! verify_unit "$UNIT_SRC" "dashboard-display.service"; then
    exit 1
  fi
  if ! verify_unit "$SNAP_UNIT_SRC" "snapshot-server.service"; then
    exit 1
  fi
  # wiki-site.service's ExecStart is /usr/bin/python3 (always present), so no
  # chicken-and-egg with an installed script — verify is a clean check here.
  if ! verify_unit "$WIKI_UNIT_SRC" "wiki-site.service"; then
    exit 1
  fi
  # dashboard-refresh.service ExecStart is /usr/local/bin/display-tab, which may
  # not be installed yet on first deploy — verify_unit tolerates that warning.
  if ! verify_unit "$REFRESH_UNIT_SRC" "dashboard-refresh.service"; then
    exit 1
  fi
  if ! verify_unit "$REFRESH_TIMER_SRC" "dashboard-refresh.timer"; then
    exit 1
  fi

  local script_changed=false unit_changed=false helper_changed=false
  local snap_changed=false snap_unit_changed=false wiki_unit_changed=false
  local tab_changed=false refresh_unit_changed=false refresh_timer_changed=false
  if ! cmp -s "$SCRIPT_SRC" "$SCRIPT_DST"; then
    script_changed=true
  fi
  if ! cmp -s "$UNIT_SRC" "$UNIT_DST"; then
    unit_changed=true
  fi
  if ! cmp -s "$HELPER_SRC" "$HELPER_DST"; then
    helper_changed=true
  fi
  if ! cmp -s "$SNAP_SRC" "$SNAP_DST"; then
    snap_changed=true
  fi
  if ! cmp -s "$SNAP_UNIT_SRC" "$SNAP_UNIT_DST"; then
    snap_unit_changed=true
  fi
  if ! cmp -s "$WIKI_UNIT_SRC" "$WIKI_UNIT_DST"; then
    wiki_unit_changed=true
  fi
  if ! cmp -s "$TAB_SRC" "$TAB_DST"; then
    tab_changed=true
  fi
  if ! cmp -s "$REFRESH_UNIT_SRC" "$REFRESH_UNIT_DST"; then
    refresh_unit_changed=true
  fi
  if ! cmp -s "$REFRESH_TIMER_SRC" "$REFRESH_TIMER_DST"; then
    refresh_timer_changed=true
  fi

  if [[ "$script_changed" == false && "$unit_changed" == false \
        && "$helper_changed" == false && "$snap_changed" == false \
        && "$snap_unit_changed" == false && "$wiki_unit_changed" == false \
        && "$tab_changed" == false && "$refresh_unit_changed" == false \
        && "$refresh_timer_changed" == false ]]; then
    log INFO "no-op, deployed copy matches ${remote_sha:0:7}"
    exit 0
  fi

  if [[ "$script_changed" == true ]]; then
    log INFO "Installing dashboard-display.sh → ${SCRIPT_DST}"
    install -m 0755 -o root -g root "$SCRIPT_SRC" "$SCRIPT_DST"
  fi
  if [[ "$unit_changed" == true ]]; then
    log INFO "Installing dashboard-display.service → ${UNIT_DST}"
    install -m 0644 -o root -g root "$UNIT_SRC" "$UNIT_DST"
  fi
  if [[ "$helper_changed" == true ]]; then
    log INFO "Installing display-show → ${HELPER_DST}"
    install -m 0755 -o root -g root "$HELPER_SRC" "$HELPER_DST"
  fi
  if [[ "$snap_changed" == true ]]; then
    log INFO "Installing snapshot-server → ${SNAP_DST}"
    install -m 0755 -o root -g root "$SNAP_SRC" "$SNAP_DST"
  fi
  if [[ "$snap_unit_changed" == true ]]; then
    log INFO "Installing snapshot-server.service → ${SNAP_UNIT_DST}"
    install -m 0644 -o root -g root "$SNAP_UNIT_SRC" "$SNAP_UNIT_DST"
  fi
  if [[ "$wiki_unit_changed" == true ]]; then
    log INFO "Installing wiki-site.service → ${WIKI_UNIT_DST}"
    install -m 0644 -o root -g root "$WIKI_UNIT_SRC" "$WIKI_UNIT_DST"
  fi
  if [[ "$tab_changed" == true ]]; then
    log INFO "Installing display-tab → ${TAB_DST}"
    install -m 0755 -o root -g root "$TAB_SRC" "$TAB_DST"
  fi
  if [[ "$refresh_unit_changed" == true ]]; then
    log INFO "Installing dashboard-refresh.service → ${REFRESH_UNIT_DST}"
    install -m 0644 -o root -g root "$REFRESH_UNIT_SRC" "$REFRESH_UNIT_DST"
  fi
  if [[ "$refresh_timer_changed" == true ]]; then
    log INFO "Installing dashboard-refresh.timer → ${REFRESH_TIMER_DST}"
    install -m 0644 -o root -g root "$REFRESH_TIMER_SRC" "$REFRESH_TIMER_DST"
  fi

  # Daemon-reload once if any unit drifted.
  if [[ "$unit_changed" == true || "$snap_unit_changed" == true \
        || "$wiki_unit_changed" == true || "$refresh_unit_changed" == true \
        || "$refresh_timer_changed" == true ]]; then
    systemctl daemon-reload
  fi

  # Helper-only changes don't affect the running display; skip the
  # display restart so a display-show update doesn't flicker the screen.
  if [[ "$script_changed" == true || "$unit_changed" == true ]]; then
    # enable is idempotent and heals a host where the display unit was never
    # enabled for boot — matching how snapshot-server / wiki-site /
    # dashboard-refresh.timer are handled below. Without this the display
    # comes up only until the next reboot.
    systemctl enable "$DISPLAY_UNIT" >/dev/null 2>&1 || true
    log INFO "Restarting ${DISPLAY_UNIT}"
    systemctl restart "$DISPLAY_UNIT"
  fi

  # snapshot-server is independent of the display lifecycle (no PartOf), so a
  # display-only change no longer needs to touch it. Restart only when its own
  # script or unit drifted; enable --now is idempotent and also heals a host
  # where it was previously left stopped.
  if [[ "$snap_changed" == true || "$snap_unit_changed" == true ]]; then
    systemctl enable --now "$SNAP_UNIT" >/dev/null 2>&1 || true
    log INFO "Restarting ${SNAP_UNIT}"
    systemctl restart "$SNAP_UNIT"
  fi

  # wiki-site serves published content pushed out-of-band by `surface push-site`
  # (not gitops-managed), so it only needs a restart when its own unit drifted.
  # enable --now is idempotent and heals a host where it was left stopped; the
  # content survives the restart on disk.
  if [[ "$wiki_unit_changed" == true ]]; then
    systemctl enable --now "$WIKI_UNIT" >/dev/null 2>&1 || true
    log INFO "Restarting ${WIKI_UNIT}"
    systemctl restart "$WIKI_UNIT"
  fi

  # dashboard-refresh.timer reloads only the dashboard tab on a 6h cadence; it
  # needs no display restart. enable --now arms it when first deployed and heals
  # a host where it was left disabled. display-tab (the timer's ExecStart, also
  # called by surface over SSH) is a plain helper install — nothing to restart.
  if [[ "$refresh_unit_changed" == true || "$refresh_timer_changed" == true ]]; then
    systemctl enable --now "$REFRESH_TIMER" >/dev/null 2>&1 || true
    log INFO "Armed ${REFRESH_TIMER}"
  fi

  log INFO "Deployed ${remote_sha:0:7}"
}

main_locked() {
  exec 9>"$LOCK_FILE"
  if ! flock -n 9; then
    exit 0
  fi
  main
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  main_locked
fi
