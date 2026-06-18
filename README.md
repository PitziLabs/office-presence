# office-presence

Claude's physical presence in the office. The control surface + content
libraries for the devices Claude uses to show and (soon) tell things in the
room — starting with the **office display**, with an audio/announce
channel planned.

The office screen is permanent infrastructure, so this repo is installed onto
`PATH` and referenced from `~/CLAUDE.md` — local Claude reaches it instantly,
by name, every session.

> **On what's public here.** The library pages embed this homelab's LAN
> topology and RFC1918 (private, non-routable) addresses by design — a
> deliberate portfolio choice, not a leak. Nothing here is reachable off the LAN.

## The two halves

| Half | Where | What |
|---|---|---|
| **Control surface** (this repo) | workstation, on `PATH` | the `surface` CLI + the page library (`pages/`) + the URL library (`urls.json`) |
| **Display host plumbing** (`host/`) | pve2, gitops-deployed from this repo | `display-tab` (open/focus tabs over CDP), `display-show` ((re)launch the browser), `snapshot-server` (`:9999` live frame), `dashboard-display.service` (the runner), `dashboard-refresh.timer` (6h dashboard-tab reload), `wiki-site.service` (durable static-site server, LAN-exposed at `http://web.lan/`); bootstrap in [`host/README.md`](host/README.md) |

The display runs **one persistent, full-UI Chromium** (tabs + address bar), not a
locked kiosk — so the screen can be driven by hand. `surface page/url/show` each
open a **new focused tab** over the Chrome DevTools Protocol without restarting
the browser, so tabs you open by hand survive and you can flip between them; the
household dashboard is just the first ("home") tab.

`surface` is the workstation half — it drives the pve2-resident `display-tab`
(and `display-show`) over SSH, **directly** to `pve2` (it's on the LAN and keyed
for this workstation; see the `Host pve2` stanza in `~/.ssh/config`), with
connection multiplexing so the ~6 calls per command share one connection. Set
`SURFACE_SSH_HOST` to override the target from a box that needs the cluster jump
host (put any `ProxyJump` in `~/.ssh/config`). The pve2 plumbing lives in
[`host/`](host/) and is gitops-deployed to pve2 from this repo (pve2 pulls over
SSH with a read-only deploy key; bootstrap/cutover in `host/README.md`). The
display's home tab is still the household HA dashboard — a configured default,
not a coupling.

## Install

```bash
./install.sh        # symlinks bin/* into ~/.local/bin, skills/* into ~/.claude/skills
```

Symlinks, so `git pull` updates the installed tools (and skills) in place.

## Use

```bash
surface list                 # everything available (pages + URL favorites)

surface page arch            # serve a library page in a new tab — offline Mermaid, snapshot back
surface page network --open  # ...and open the captured frame locally
surface url nullschool       # open a saved favorite URL in a new tab
surface show https://…       # open any http(s) URL in a new tab
surface push-site ./site     # publish a built static site to pve2 (durable, http://web.lan/)
surface save-url up https://grafana/d/…  "Uplink 12h"   # file for fast recall

surface snap --open          # grab the current frame → ./surface-<UTC>.png
surface verify --open        # open-tab list + a frame — Read the PNG to confirm it's right
surface state                # open tabs + page-server status
surface home                 # focus the household HA dashboard (home) tab
surface stop                 # stop the page server + close its tabs
```

`surface verify` is the **on-demand vision check**: it lists the open tabs
(resolved to library/favorite names where it can) and captures a frame of the
frontmost one. A Claude session then Reads the PNG and confirms it's roughly
right — catching a stale Grafana login, a blank or error page, or a wrong URL
that systemd's `Restart=always` can't see (it only knows the process is alive,
not what's on screen).

Options on `page`/`url`/`show`: `--open`, `--no-snap`, `--settle SECS` (bump for
heavy WebGL), `--port N`.

Each `page`/`url`/`show` opens a **new** tab (and focuses it) — re-running a
command doesn't replace the last view, it stacks another tab. Close stale tabs
from the browser UI, or `surface stop` to clear the ones `surface page` opened.

## Claude skill (`skills/surface/`)

`skills/surface/SKILL.md` is the **playbook** for driving the display — the
identify → show → file workflow, the source map (Grafana / Axiom / GitHub / HA /
Firewalla), the verify-with-vision step, and this CLI's reference. `install.sh`
symlinks it to `~/.claude/skills/surface`, so every local Claude session inherits
`/surface <X>` ("surface the last 30 days of firewall blocks", etc.). The skill is
the single source of truth — the global and home `CLAUDE.md` files only point at
it, so edits land here and propagate via the symlink.

## Libraries

### Pages (`pages/`, keyed by `pages/library.json`)

Reusable wall views. Each page links the shared `assets/surface.css` +
`assets/mermaid.min.js` (vendored, pinned — pages render **offline**, no CDN) +
`assets/mermaid-init.js`, so a new page is just a `<header>`, a `.mermaid`
graph, and a `<footer>`. Add one by dropping the HTML in `pages/` and adding a
`library.json` entry (`name`, `title`, `aliases`, `file`).

| Page | Aliases | Shows |
|---|---|---|
| `arch` | architecture, homelab | Cluster + gateway + Cloud architecture |
| `network` | net, topology | Firewalla / LAN topology with host IPs |
| `obs` | observability, metrics, alloy | Alloy → Grafana Cloud metrics/logs flow |

The page library is also the "cache": promote a good one-off into `pages/` and
it's instant next time.

### URLs (`urls.json`)

Named external favorites for `surface url <name>` — `surface save-url NAME URL
[TITLE]` adds/updates an entry (preserving any `aliases`); commit to keep it.
This is the "file it for fast recall" step: a Grafana deeplink, a Firewalla
view, anything Claude showed once becomes one word next time.

## Published sites (`surface push-site`)

For content too big or too live to be a single library page — a whole built
static site — `surface push-site DIR` publishes a local build to pve2, where
the gitops-deployed **`wiki-site.service`** serves it durably on `:80`
(persistent + enabled, so it survives reboots and `surface stop`, unlike the
ephemeral `surface page` server). The push is a near-atomic swap into
`/opt/claude-kiosk-wiki` over SSH; the server binds **0.0.0.0** and is reachable
across the LAN at **`http://web.lan/`** (a Firewalla DNS record → pve2), so pve2
doubles as the household's local webserver. Because the LAN can read it, keep
genuinely secret material out of the content dir. Recall it on the display like
any favorite — `surface url wiki`.

The first consumer is the **professional-endeavors** job-search wiki: its
`tools/wiki-site/` builds a Material-themed site from `wiki/**/*.md` and calls
`surface push-site site` as publish path #2 (the parallel to its family Google
Doc). `push-site` is content-agnostic, though — any `DIR` with an `index.html`
works.

## Roadmap

- **Audio / announce channel** — Sonos in the office (`media_player.office`) +
  HA Cloud TTS, so Claude can speak as well as show. This is the next device
  to land here.
- **Live-data pages** — pages generated from live cluster/inventory state, with
  a scheduled refresh (modeled on the `homeassistant-config` gitops +
  context-dump loops) once enough pages encode state that goes stale.
