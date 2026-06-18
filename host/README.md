# host/ — office display host plumbing (pve2)

The pve2-side of the office display: the systemd units + scripts that run the
screen's browser and serve a live frame. Deployed to pve2 by a self-hosted
gitops loop that pulls **this** repo. (Moved here from `homeassistant-config`;
it's a generic display host, no longer HA-specific. `surface` — the workstation
CLI in this repo's `bin/` — drives `display-tab`/`display-show` here over SSH.)

## The browser model

The display runs **one persistent, full-UI browser** (`browser` mode in
`dashboard-display.sh`), under an openbox WM, with a DevTools endpoint bound to
`127.0.0.1:9222`. It is *not* a locked kiosk: it has tabs and an address bar, so
the screen can be driven by hand. The household dashboard is just the first
("home") tab.

The browser is **Google Chrome** (`google-chrome-stable`), not distro Chromium:
distro Chromium lost Google Sign-in / Sync API access in 2021, so account Sync
(bookmarks/history) only works on real Chrome. `dashboard-display.sh` resolves the
binary at launch — Chrome preferred, Chromium as fallback — so the engine, flags,
and CDP plumbing are identical either way. **Chrome is installed out-of-band via
apt (Google's repo); it is NOT gitops-managed** (like `openbox`/`xdotool`).

Chrome launches with **`--password-store=basic`**. This minimal xinit session has
no Secret Service (no gnome-keyring/kwallet, no session DBus), so Chrome's default
attempt to use the freedesktop secret portal fails to initialize — which hangs the
browser sign-in dialog after OAuth and leaves cookie encryption unstable (logins
don't persist). `basic` stores the os_crypt key in the profile instead: no DBus
round-trip, stable key, so Sync tokens and site logins survive restarts. The
tradeoff is weak crypto (known key), acceptable on a single-user box.

- **`display-tab`** drives tabs in that running instance over the Chrome DevTools
  Protocol — `open URL` (new focused tab), `home` (refocus the dashboard tab),
  `list`, `close`, `refresh-home`. It **never restarts the browser**, so tabs the
  user opened survive. This is what `surface page/url/show/home/stop` call.
- **`display-show`** is the heavier lever: it writes the boot/home state file and
  *restarts* the browser. Use it only to set the home tab or hard-reset
  (`--dashboard`), or to drop into the legacy fullscreen `--kiosk` mode (no tabs,
  no debug port — an explicit escape hatch).
- **`dashboard-refresh.timer`** fires `display-tab refresh-home` every 6h to reload
  *only* the dashboard tab (a websocket `Page.reload`, invisible, no focus/order
  change). It replaces the old whole-process `RuntimeMaxSec=21600` recycle, which
  in a persistent browser would have wiped the user's open tabs. It still keeps
  the dashboard tab under the ~7h point where its V8 heap OOMs (#308).

## File map (on pve2)

| Repo path | Deployed to | Managed by |
|---|---|---|
| `dashboard-display.sh` | `/usr/local/bin/dashboard-display.sh` | gitops loop |
| `dashboard-display.service` | `/etc/systemd/system/dashboard-display.service` | gitops loop |
| `display-show` | `/usr/local/bin/display-show` | gitops loop |
| `display-tab` | `/usr/local/bin/display-tab` | gitops loop |
| `dashboard-refresh.service` | `/etc/systemd/system/dashboard-refresh.service` | gitops loop |
| `dashboard-refresh.timer` | `/etc/systemd/system/dashboard-refresh.timer` | gitops loop |
| `snapshot-server` | `/usr/local/bin/snapshot-server` | gitops loop |
| `snapshot-server.service` | `/etc/systemd/system/snapshot-server.service` | gitops loop |
| `wiki-site.service` | `/etc/systemd/system/wiki-site.service` | gitops loop |
| `gitops-pull.sh` | run in place from `/opt/office-presence/host/` | bootstrap only |
| `gitops-pull.service` | `/etc/systemd/system/dashboard-display-gitops.service` | bootstrap only |
| `gitops-pull.timer` | `/etc/systemd/system/dashboard-display-gitops.timer` | bootstrap only |

Runtime state — `/etc/default/dashboard-display` (written by `display-show`), the
browser profile dir `/var/lib/dashboard-display/profile` (created by
`dashboard-display.sh`), the ephemeral served page dir (`/opt/claude-display`,
pushed by `surface page`), and the durable published-site dir
(`/opt/claude-kiosk-wiki`, pushed by `surface push-site`) — is NOT gitops-managed;
only the unit that serves the latter is.

**`wiki-site.service` vs. the ephemeral page server.** `surface page` runs a
*transient* `claude-display-www` (`systemd-run`, :8088) over `/opt/claude-display`,
wiped by `surface stop` and gone on reboot — right for one-off pages.
`wiki-site.service` is its durable sibling: a persistent, enabled unit
(`Restart=always`, `:80`, bound to **0.0.0.0**) over
`/opt/claude-kiosk-wiki`, so a *published* site survives reboots and `surface
stop`. It's a publish target (the professional-endeavors wiki's path #2), pushed
by `surface push-site`; the content dir persists on disk, so the unit just keeps
an `http.server` pointed at it. **LAN-exposed** as `http://web.lan/` (a Firewalla
DNS A record points `web.lan` → pve2/192.168.139.7), so pve2 doubles as the
household's local webserver — this reverses the old localhost-only gate by
deliberate choice (2026-06-18). Everything served here is therefore readable by
any device on the LAN; don't push genuinely secret material into the content dir,
and front it with a reverse proxy if per-site auth is ever needed. The push
itself still goes over SSH, not the port.

## Gitops model

`dashboard-display-gitops.timer` fires every 5 min → `gitops-pull.sh`: `git
fetch`/`reset --hard origin/main` on `/opt/office-presence`, validates with
`bash -n` / `py_compile` / `systemd-analyze verify`, and reinstalls + restarts
only the artifacts that drifted (`cmp -s`). No-op polls touch nothing.

Adding the three new artifacts (`display-tab`, `dashboard-refresh.{service,timer}`)
converges over **two polls**: the first poll runs the *old* `gitops-pull.sh` (it
doesn't know the new files), the second runs the updated one that installs and
arms them. Force it with two back-to-back `systemctl start
dashboard-display-gitops.service` runs.

## Cutover to the persistent browser

The default *mode* changed (`kiosk` → `browser`), but the live state file
`/etc/default/dashboard-display` is runtime state, **not** gitops-managed — if it
still says `KIOSK_MODE=kiosk` from before, the screen keeps coming up locked even
after the code deploys. Flip it once, as root on pve2:

```bash
# Optional: preserve existing Chromium sessions (e.g. a Grafana login) by
# seeding the new dedicated profile from the old default profile.
[ -d /var/lib/dashboard-display/profile ] || \
  cp -a /root/.config/chromium /var/lib/dashboard-display/profile 2>/dev/null || true

display-show --dashboard      # writes KIOSK_MODE=browser + restarts into the browser
```

After that, `dashboard-display.sh`'s own default is `browser` too, so reboots come
up interactive. Roll back with `display-show --kiosk <url>` for a one-off fullscreen
view, or revert the repo to restore the old kiosk default.

## Bootstrap / cutover on pve2

This repo is **private**, so pve2 needs a read-only **deploy key** to pull it.
Run as root on pve2 (the gitops units are deliberately bootstrap-only — a bad
update can't lock pve2 out of fixing itself).

```bash
# 1. Generate a deploy key — the private half never leaves pve2.
ssh-keygen -t ed25519 -f /root/.ssh/office-presence_deploy -N "" \
  -C "pve2 office-presence deploy"
cat /root/.ssh/office-presence_deploy.pub
#   → add that line as a READ-ONLY Deploy Key on the office-presence repo
#     (GitHub → Settings → Deploy keys → Add, "Allow write access" OFF;
#      or hand the .pub to a workstation: gh repo deploy-key add)

# 2. Point git at the key via an SSH host alias.
cat >> /root/.ssh/config <<'EOF'

Host github-office-presence
  HostName github.com
  User git
  IdentityFile /root/.ssh/office-presence_deploy
  IdentitiesOnly yes
EOF

# 3. Clone into /opt.
git clone git@github-office-presence:PitziLabs/office-presence.git /opt/office-presence

# 4. Install + start the gitops loop (the first run deploys everything else).
install -m 0644 /opt/office-presence/host/gitops-pull.service /etc/systemd/system/dashboard-display-gitops.service
install -m 0644 /opt/office-presence/host/gitops-pull.timer   /etc/systemd/system/dashboard-display-gitops.timer
systemctl daemon-reload
systemctl enable --now dashboard-display-gitops.timer
systemctl start dashboard-display-gitops.service

# 5. Verify (the gitops run enables the display unit for boot; confirm it).
systemctl is-active dashboard-display.service snapshot-server.service
systemctl is-enabled dashboard-display.service
tail -n 5 /var/log/dashboard-display-gitops.log
```

**Migrating from the old `homeassistant-config` clone:** the unit names are
unchanged, so step 4 overwrites the existing `dashboard-display-gitops.*` units
(which pointed at `/opt/homeassistant-config/kiosk-host`). Once verified, the
old clone is orphaned and can be removed: `rm -rf /opt/homeassistant-config`.

**Rollback:** while the old files still exist in `homeassistant-config`,
re-install its `kiosk-host/gitops-pull.{service,timer}` and let its loop pull —
it re-asserts the artifacts from `/opt/homeassistant-config/kiosk-host`.
