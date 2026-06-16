---
name: surface
description: Put the right live view of X on the office wall display (pve2 HDMI) via the `surface` CLI. Use when the user says "surface <X>", "show me <X> on the display", or invokes /surface <X>. X is a natural request ("last 30 days of firewall blocks", "host throughput", "that gh actions run") — you pick the source and build the URL. LAN-only: needs a local (LAN-connected) session.
---

# Surface — drive the office wall display

Chris has a permanent, **interactive** office display (KVM-attached, on pve2
HDMI-2) driven by the **`surface`** command (on PATH; private repo at
`~/repos/office-presence`). `surface <X>` means: put the right **live** view of X
on that display. **You pick the source and build the URL.** This is additive —
still answer in chat / trigger other skills.

Plain text/code ("surface foo.py") stays in chat unless the user says "on the
display".

## Preconditions

- **LAN-only.** `surface` SSHes directly to pve2. A network-isolated cloud/cowork
  session **cannot** reach it — say so rather than pretending. Confirm reachability
  with `surface state` if unsure.
- Authed services (Grafana ✓ already logged in, Axiom, private HA) need the display
  logged in once at the KVM. Public GitHub / public-dashboard URLs just work.

## Workflow: identify → show → file

### 1. Identify the source + scope

Pick what fits X; compose multiple into panes if it spans sources.

| Source | Use for | How to build the URL |
|---|---|---|
| **Grafana Cloud** (`pitzilabs.grafana.net`, display logged in) | metrics & Loki logs: throughput, host/NAS stats, the Claude runner fleet | `grafana` MCP `search_dashboards` → find dashboard/panel → `…/d/<uid>/<slug>?viewPanel=<id>&from=now-30d&to=now&refresh=10s` |
| **Axiom** | Firewalla logs (ACL/blocks, Zeek) — event/log-shaped X | Axiom dataset/query URL (one-time KVM login) |
| **GitHub** (public PitziLabs repos render with no login) | repos, PRs, **Actions runs** | `github.com/<org>/<repo>/actions/runs/<id>` — find via `github` MCP / `gh` |
| **Home Assistant** | home/device state | a Lovelace view URL |
| **Firewalla** MCP | when X isn't in Grafana/Axiom (`get_alarms`, `search_flows`, `get_wan_usage`, `get_network_stats`, `get_top_talkers`) | use the data to decide which dashboard/view to surface |

`homelab-observability` maps what's measured where. **Prefer a real, navigable
link** over a constructed static page; build a page only for something with no URL
(a diagram) or to compose several sources into panes.

### 2. Show it

```bash
surface url   NAME          # a saved favorite (fastest — check `surface list` first)
surface show  URL [opts]    # any http(s) URL, fullscreen
surface page  NAME          # a built library page (offline Mermaid)
surface push-site DIR       # publish a static site dir to pve2 (durable, :8765)
surface home                # snap back to the household HA dashboard
```
Options: `--open` (xdg-open the snapshot), `--no-snap`, `--settle SECS`, `--port N`.
For anchor deep-links into a long page, add `--settle 4` so the scroll lands before
the snapshot.

### 3. Verify (always) — vision check

```bash
surface verify        # prints expected-vs-loaded URL + grabs a frame
```
Then **Read the PNG** it wrote (`./surface-<UTC>.png`) and confirm it shows the
expected content — **not** a login wall, blank, or error. `url check: MATCH` alone
is not proof it rendered. Use `surface snap` for an extra frame.

### 4. File it for fast recall

For anything worth seeing again:

```bash
surface save-url NAME URL "Title"     # writes urls.json
```
Then commit `office-presence` so it persists, and tell Chris the short name:

```bash
cd ~/repos/office-presence && git add urls.json && git commit -m "Add '<name>' URL favorite — <what>"
```
For multi-source composites, add a page under `pages/` + a `library.json` entry
instead. End commit messages with the `Co-Authored-By` trailer.

## State & recovery

```bash
surface state    # surface + web-server state (and a reachability check)
surface list     # library pages + URL favorites
surface stop     # stop the web server and snap back home
```
The URL persists on disk across pve2 reboots; systemd `Restart=always` recovers
crashes. The pve2 plumbing (`kiosk-show`, `snapshot-server` on :9999,
`dashboard-kiosk.service`) is deployed from `homeassistant-config` by the kiosk
gitops loop — if `surface` fails on the SSH/`kiosk-show` step, check that plumbing.

## Example

"surface the last 30 days of host throughput" → `grafana` MCP `search_dashboards`
for the throughput panel → `surface show '…/d/<uid>/…?viewPanel=<id>&from=now-30d&to=now&refresh=10s'`
→ `surface verify` + Read the PNG → `surface save-url host-throughput-30d <url> "Host throughput 30d"`
→ commit. Next time: `surface url host-throughput-30d`.
