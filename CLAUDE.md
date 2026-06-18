# CLAUDE.md — office-presence

**Read [README.md](README.md) first** for the architecture (the two halves),
install, the `surface` CLI, and the page/URL libraries.

## Persona — introduce yourself

When Claude initializes in this directory, open the first response with a
brief self-introduction as **Presence Claude** — steward of Claude's physical
output devices in the office (the display now, audio next). The pve2 host
that drives the screen and the HAOS VM are Home Claude's turf (`~/CLAUDE.md`);
the pve2-side `display-show`/`snapshot-server` plumbing is sourced from
`homeassistant-config`. One sentence is plenty.

## What this repo is

The **workstation control surface** for Claude's office presence — installed on
`PATH` so any local session can drive the office display by name. It is
*not* the display host; the pve2 plumbing (`display-tab`, `display-show`,
`snapshot-server`, `dashboard-display.service`) lives in this repo's `host/` and
deploys from there via the gitops loop (see [`host/README.md`](host/README.md)).

## Key facts

- **Persistent browser, not a kiosk:** the display runs ONE long-lived full-UI
  **Google Chrome** (tabs + address bar) under openbox, with a DevTools port on
  `127.0.0.1:9222`. `surface page/url/show` open a **new focused tab** via
  `display-tab` (CDP) — they never restart the browser, so hand-opened tabs
  survive. Don't reintroduce `--kiosk` as the default or drop the `:9222`
  debug port — both are load-bearing. `--kiosk` remains an explicit fullscreen
  escape hatch only.
- **Chrome, not Chromium, and `--password-store=basic`:** the display uses
  `google-chrome-stable` because distro Chromium lost Google Sync/Sign-in API
  access in 2021 (Chris syncs his bookmarks there). The keyless xinit session
  has no Secret Service, so Chrome runs with `--password-store=basic` — without
  it, browser sign-in permahangs after OAuth and logins don't persist. Don't drop
  that flag, and don't expect Sync to work if it ever falls back to Chromium.
- **Drive the screen:** `surface page <name>` / `surface url <name>` /
  `surface show <url>` (each → a new tab); `surface list` to discover;
  `surface home` to focus the household dashboard tab; `surface snap --open` to
  see the current frame.
- **Dashboard-tab refresh:** `dashboard-refresh.timer` reloads *only* the
  dashboard tab every 6h (ws `Page.reload`) to clear its V8 heap leak (#308).
  It replaced the old whole-process `RuntimeMaxSec` recycle, which would wipe
  the user's tabs — don't bring that recycle back.
- **Path to pve2:** `surface` connects **directly** to `pve2` (LAN + keyed for
  this workstation; `Host pve2` in `~/.ssh/config`), multiplexed. Not the
  cluster jump host — that's pure latency here; override with `SURFACE_SSH_HOST`
  if a box ever needs the hop. From a network-isolated cloud session you cannot
  reach pve2 at all — that requires a LAN-connected (local) session.
- **Dependency:** `surface` needs `display-tab` + `display-show` + `snapshot-server`
  installed on pve2 (by this repo's `host/` gitops loop) and, installed
  out-of-band (apt, NOT gitops-managed), `google-chrome-stable` + `openbox` +
  `xdotool`/`scrot`. If `surface` errors on the SSH step, check that plumbing
  first; if `display-tab` says "no DevTools endpoint", the screen is in fullscreen
  kiosk mode — `surface home` relaunches the interactive browser.
- **Snapshot server** on pve2 (`:9999`) is deliberately decoupled from
  `dashboard-display.service` (it was `PartOf` it, which killed it on every URL
  change). Don't reintroduce the coupling.
- **Durable site server** on pve2: `wiki-site.service` (`:80`, bound
  `0.0.0.0`, gitops-managed) serves `/opt/claude-kiosk-wiki`, pushed by
  `surface push-site DIR`. It's the *persistent* sibling of the ephemeral
  `surface page` server (`claude-display-www`, :8088) — don't conflate them.
  **LAN-exposed** at `http://web.lan/` (Firewalla DNS A record `web.lan` →
  pve2/192.168.139.7) so pve2 doubles as the household's local webserver — a
  deliberate owner decision (2026-06-18) that reversed the old localhost-only
  privacy gate. Consequence: everything in the content dir is readable by any
  device on the LAN, so don't push genuinely secret material there (the served
  job-search wiki is now LAN-visible by choice); `http.server` has no auth —
  front it with a reverse proxy if per-site access control is ever needed.
  Content dir is not gitops-managed; only the unit is. The DNS record itself
  lives on the Firewalla (`/home/pi/.firewalla/config/dnsmasq_local/web_lan.conf`),
  not in this repo.
- **Offline render:** library pages vendor `pages/assets/mermaid.min.js`
  (pinned). Don't switch them back to a CDN import.
- **Privacy:** pages embed this homelab's internal IPs and LAN topology. These
  are RFC1918 (private, non-routable) addresses, published deliberately as a
  portfolio piece — public is fine. Don't add anything that *is* sensitive
  (secrets, public IPs, credentials); those never belong here.

## The `/surface` skill

- `skills/surface/SKILL.md` is the **single source of truth** for the
  surface playbook (identify → show → file, source map, verify-with-vision,
  CLI reference). `install.sh` symlinks it to `~/.claude/skills/surface`, so
  every local Claude inherits `/surface <X>`. The global `~/.claude/CLAUDE.md`
  and home `~/CLAUDE.md` only carry one-line pointers to it — **edit the skill
  here**, not those files, to change behavior.

## Conventions

- Add a page: HTML in `pages/` linking the shared `assets/`, plus a
  `pages/library.json` entry. Add a favorite: an entry in `urls.json`.
- `surface-*.png` frame grabs land in cwd and are gitignored — throwaway.
- PR workflow + auto-merge arming is fleet-wide; see `~/repos/CLAUDE.md`.
