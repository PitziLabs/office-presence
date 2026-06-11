# host/ — office display host plumbing (pve2)

The pve2-side of the office display: the systemd units + scripts that point the
HDMI screen at a URL and serve a live frame. Deployed to pve2 by a self-hosted
gitops loop that pulls **this** repo. (Moved here from `homeassistant-config`;
it's a generic display host, no longer HA-specific. `surface` — the workstation
CLI in this repo's `bin/` — drives `kiosk-show` here over SSH.)

## File map (on pve2)

| Repo path | Deployed to | Managed by |
|---|---|---|
| `dashboard-kiosk.sh` | `/usr/local/bin/dashboard-kiosk.sh` | gitops loop |
| `dashboard-kiosk.service` | `/etc/systemd/system/dashboard-kiosk.service` | gitops loop |
| `kiosk-show` | `/usr/local/bin/kiosk-show` | gitops loop |
| `snapshot-server` | `/usr/local/bin/snapshot-server` | gitops loop |
| `snapshot-server.service` | `/etc/systemd/system/snapshot-server.service` | gitops loop |
| `gitops-pull.sh` | run in place from `/opt/office-presence/host/` | bootstrap only |
| `gitops-pull.service` | `/etc/systemd/system/dashboard-kiosk-gitops.service` | bootstrap only |
| `gitops-pull.timer` | `/etc/systemd/system/dashboard-kiosk-gitops.timer` | bootstrap only |

Runtime state (`/etc/default/dashboard-kiosk`, written by `kiosk-show`) and the
served page dir (`/opt/claude-kiosk`, pushed by `surface page`) are NOT gitops
-managed. The unit/state-file names keep the `dashboard-kiosk`/`kiosk-show`
prefix for continuity; only the *source* moved repos.

## Gitops model

`dashboard-kiosk-gitops.timer` fires every 5 min → `gitops-pull.sh`: `git
fetch`/`reset --hard origin/main` on `/opt/office-presence`, validates with
`bash -n` / `py_compile` / `systemd-analyze verify`, and reinstalls + restarts
only the artifacts that drifted (`cmp -s`). No-op polls touch nothing.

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
install -m 0644 /opt/office-presence/host/gitops-pull.service /etc/systemd/system/dashboard-kiosk-gitops.service
install -m 0644 /opt/office-presence/host/gitops-pull.timer   /etc/systemd/system/dashboard-kiosk-gitops.timer
systemctl daemon-reload
systemctl enable --now dashboard-kiosk-gitops.timer
systemctl start dashboard-kiosk-gitops.service

# 5. Verify.
systemctl is-active dashboard-kiosk.service snapshot-server.service
tail -n 5 /var/log/dashboard-kiosk-gitops.log
```

**Migrating from the old `homeassistant-config` clone:** the unit names are
unchanged, so step 4 overwrites the existing `dashboard-kiosk-gitops.*` units
(which pointed at `/opt/homeassistant-config/kiosk-host`). Once verified, the
old clone is orphaned and can be removed: `rm -rf /opt/homeassistant-config`.

**Rollback:** while the old files still exist in `homeassistant-config`,
re-install its `kiosk-host/gitops-pull.{service,timer}` and let its loop pull —
it re-asserts the artifacts from `/opt/homeassistant-config/kiosk-host`.
