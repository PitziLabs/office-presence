# office-presence

Claude's physical presence in the office. The control surface + content
libraries for the devices Claude uses to show and (soon) tell things in the
room — starting with the **office wall monitor**, with an audio/announce
channel planned.

The office screen is permanent infrastructure, so this repo is installed onto
`PATH` and referenced from `~/CLAUDE.md` — local Claude reaches it instantly,
by name, every session.

> **Private repo on purpose.** The library pages embed internal LAN topology
> and RFC1918 IPs. Keep this private.

## The two halves

| Half | Where | What |
|---|---|---|
| **Control surface** (this repo) | workstation, on `PATH` | the `kiosk` CLI + the page library (`pages/`) + the URL library (`urls.json`) |
| **Display host plumbing** | pve2, deployed by [`homeassistant-config`](https://github.com/PitziLabs/homeassistant-config) gitops | `kiosk-show` (point the HDMI at a URL), `snapshot-server` (`:9999` live frame), `dashboard-kiosk.service` (the household-dashboard runner) |

`kiosk` is the workstation half only — it drives the pve2-resident `kiosk-show`
over SSH, **directly** to `pve2` (it's on the LAN and keyed for this
workstation; see the `Host pve2` stanza in `~/.ssh/config`), with connection
multiplexing so the ~6 calls per command share one connection. Set
`KIOSK_SSH_HOST` to override the target from a box that needs the cluster jump
host (put any `ProxyJump` in `~/.ssh/config`). The pve2 plumbing stays in
`homeassistant-config` because it also renders the household dashboard and is
gitops-deployed there; this repo depends on it being present.

## Install

```bash
./install.sh        # symlinks bin/* into ~/.local/bin (already on PATH)
```

Symlinks, so `git pull` updates the installed tools in place.

## Use

```bash
kiosk list                 # everything available (pages + URL favorites)

kiosk page arch            # serve a library page — offline Mermaid, snapshot back
kiosk page network --open  # ...and open the captured frame locally
kiosk url nullschool       # show a saved favorite URL, fullscreen
kiosk show https://…       # show any http(s) URL, fullscreen
kiosk save-url up https://grafana/d/…  "Uplink 12h"   # file for fast recall

kiosk snap --open          # grab the current frame → ./kiosk-<UTC>.png
kiosk verify --open        # frame + intended-vs-loaded URL — Read the PNG to confirm it's right
kiosk state                # what's on screen + web-server status
kiosk home                 # snap back to the household HA dashboard
kiosk stop                 # ...and stop the page web server
```

`kiosk verify` is the **on-demand vision check**: it prints what the display
*should* show (the intended URL, resolved to a library/favorite name) vs what
Chromium actually loaded, and captures a frame. A Claude session then Reads the
PNG and confirms it's roughly right — catching a stale Grafana login, a blank
or error page, or a wrong URL that systemd's `Restart=always` can't see (it
only knows the process is alive, not what's on screen).

Options on `page`/`url`/`show`: `--open`, `--no-snap`, `--settle SECS` (bump for
heavy WebGL), `--port N`.

If the kiosk is already on the target URL, re-serving a page refreshes with
`F5` (no Chromium relaunch / flicker) instead of a full restart.

## Libraries

### Pages (`pages/`, keyed by `pages/library.json`)

Reusable wall views. Each page links the shared `assets/kiosk.css` +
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

Named external favorites for `kiosk url <name>` — `kiosk save-url NAME URL
[TITLE]` adds/updates an entry (preserving any `aliases`); commit to keep it.
This is the "file it for fast recall" step: a Grafana deeplink, a Firewalla
view, anything Claude showed once becomes one word next time.

## Roadmap

- **Audio / announce channel** — Sonos in the office (`media_player.office`) +
  HA Cloud TTS, so Claude can speak as well as show. This is the next device
  to land here.
- **Live-data pages** — pages generated from live cluster/inventory state, with
  a scheduled refresh (modeled on the `homeassistant-config` gitops +
  context-dump loops) once enough pages encode state that goes stale.
