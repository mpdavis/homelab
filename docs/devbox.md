# devbox — the always-on development host

`devbox` is an LXC container on pve1 (`10.0.1.54`, vmid 204) that exists to be
the machine your code lives on. Coding agents run there rather than on a laptop,
and [herdr](https://herdr.dev) attaches to it over SSH — from a laptop, a phone,
or anything else that can hold a terminal. Close the lid and the agents keep
working; reattach later and the panes are where you left them.

The rationale for running it as its own host is in
[design.md](design.md#development-host). This file is the runbook.

## Provisioning

The playbook prompts for these secrets and writes nothing back to this repo.
Keep them in Bitwarden Secrets Manager alongside the other hosts'.

| Prompt | What it is |
|---|---|
| Tailscale auth key | Reusable, tagged `tag:devbox`, from the Tailscale admin console |
| GitHub PAT | Classic `repo` scope, or fine-grained with Contents + Pull requests RW on every repo in the clone list |
| Claude OAuth token | Output of `claude setup-token` (~1 year expiry) |
| Grafana token | `tofu output -raw devbox_grafana_token` in `tofu/grafana` |
| Proxmox token | `tofu output -raw devbox_proxmox_token` in `tofu/proxmox` |

A blank answer to any of the last three keeps what the box already has; on a
new box it leaves that credential out.

Then:

```bash
mise tofu apply proxmox grafana
cd ansible
ansible-playbook playbooks/devbox.yml
```

The Tofu run creates the guest and the two read-only tokens; the playbook
generates the key the Docker hosts will accept. See [Homelab
access](#homelab-access) for the step that authorizes that key on the hosts.

Tofu passes `/dev/net/tun` through (`tun = true` on the container, which sets
`dev0` in `/etc/pve/lxc/204.conf`), so tailscaled has its device from first boot.

## Tailnet ACL

Two separate things are needed in the tailnet policy file, and the first one
bites before the second ever matters.

**1. `tag:devbox` must be owned.** A tagged auth key is rejected outright if
nothing owns the tag, so the playbook fails at `tailscale up` — long before any
SSH rule is consulted:

```json
{
  "tagOwners": {
    "tag:devbox": ["autogroup:admin"]
  }
}
```

**2. Tailscale SSH denies every connection until an `ssh` rule allows it.** This
is its own top-level section — not a grant, and not covered by `grants`/`acls`:

```json
{
  "ssh": [
    {
      "action": "accept",
      "src": ["autogroup:member"],
      "dst": ["tag:devbox"],
      "users": ["michael", "autogroup:nonroot"]
    }
  ]
}
```

Use `"action": "accept"`, not `"check"`. Check mode forces a browser
re-authentication per connection, which is meaningful friction from a phone.

This is what lets a phone connect with no key material at all — authorisation is
the tailnet identity, not a private key the phone has to store. Ordinary
key-based sshd still listens on the LAN and tailnet IPs; that is the path
Ansible and herdr's own `machine add` use, and it keeps working if you never
touch the ACL.

## Connecting

Once the box is on the tailnet it answers to its MagicDNS name:

```bash
ssh michael@devbox
```

Register it with herdr from your laptop, in an interactive terminal — herdr asks
before it installs anything on the remote:

```bash
herdr machine add devbox --label "homelab devbox"
```

herdr needs its own binary on the remote and installs it on first connect; the
Ansible role also installs it to `~/.local/bin/herdr`, so the box is usable
directly over plain SSH before herdr has ever seen it.

## Agent CLIs

Claude Code is installed with its **native installer** (`https://claude.ai/install.sh`)
as the devbox user, not as a global npm package. The npm install the role used to
do was root-owned, so the CLI's background auto-update could not write its own
package directory — the box silently sat on whatever version the last playbook run
pinned. The native install puts the launcher at `~/.local/bin/claude`, which is on
PATH ahead of `/usr/bin`, and updates itself on the `latest` channel —
`/etc/profile.d/devbox.sh` no longer exports `DISABLE_AUTOUPDATER=1`, which was
there only to stop the self-updater fighting the pinned npm install. There is no
version to pin here, and the playbook only installs when that launcher is missing,
so re-running it never drags the CLI backwards.

The playbook also removes the old npm package once, after the native install
succeeds. That deletes the binary a running Claude Code session is executing,
which crashes it with a `Bus error` — so run the playbook from a plain shell the
first time, not from an agent session on the box.

opencode is still a pinned global npm package, bumped by Renovate from
`ansible/roles/devbox/defaults/main.yml`. That is also why Node is installed
system-wide rather than under mise.

## Homelab access

Agents here can investigate the homelab: read logs, check services, and look
at the hosts and the hypervisor. They cannot reach its secrets.

Bitwarden sets the limit. Every secret lives in the one `homelab` project, and each Docker
host keeps a token that reads all of it: `/etc/homelab/bws-access-token`, for
doco-cd. Root on a Docker host reaches that file. So does the `docker` group,
which amounts to root. `docker exec` or an unfiltered `docker inspect` shows the
secrets doco-cd injects as environment variables. Root on a Proxmox node reaches the VMs'
disks and so the same file. The devbox gets none of those. Instead it has:

| System | What it can see | How |
|---|---|---|
| Docker hosts | `ps`, `logs`, `inspect` (environment removed), `df`, `journal` | `ssh apps <verb>`, `ssh infra <verb>` |
| Grafana Cloud | every container's logs (Loki), host and container metrics, alert rules and state | the `grafana` MCP server |
| Proxmox | node, guest, storage and task state | the API, with `$PROXMOX_TOKEN` |
| Gatus | every check's current and recent results | its API, which needs no credential |
| GitHub | repos, PRs, CI runs | `gh`, with the PAT above |

Anything that changes state stays on the laptop: restarting a container,
`docker compose up`, `tofu apply`. So do reading files on a host and `bws`.
From here, a fix is a pull request.

### Docker hosts

Each Docker host has a `devbox` account whose key, `~/.ssh/homelab_agent`, may
run only `agent-action`. That is the forced command Hob's account runs
([sre-agent.md](sre-agent.md#host-access)), so the two agents see the same
verbs. `~/.ssh/config` maps `apps` and `infra`, and their IPs, to that account,
so the remote command is the verb:

```bash
ssh apps ps                          # every container and its status
ssh apps logs media-emby-1 30m 500   # container [since] [tail, up to 2000]
ssh apps inspect proxy-caddy-public-1
ssh infra df
ssh infra journal docker 2h          # unit [since]
```

`ssh root@<host>`, the form the laptop uses, is refused from here.

Verbs live in `ansible/roles/agent_access/templates/agent-action.sh.j2`;
`ansible-playbook playbooks/agent-access.yml` installs a change. A verb added
there reaches Hob's account as well.

The private key never leaves the box, so a new or rebuilt devbox has a new one.
Put `~/.ssh/homelab_agent.pub` in the `devbox` entry of `agent_access_users`
(`ansible/roles/agent_access/defaults/main.yml`), merge, and run
`agent-access.yml`. That run is also what creates the account on the hosts in
the first place.

### Grafana

`mcp-grafana --disable-write` is registered with Claude Code at user scope, so
every project on the box has it. It signs in as the `Homelab | Devbox` service
account, a Viewer (`tofu/grafana/access.tf`). The token is in
`~/.config/devbox/env`, and the server inherits it from Claude Code's
environment rather than keeping a copy in `~/.claude.json`.

### Proxmox

`devbox@pve!investigate` holds `PVEAuditor` on `/` (`tofu/proxmox/access.tf`).
It can read everything and can change, start, or open a console on nothing.
Its guest-agent privilege is `VM.GuestAgent.Audit` alone. It lacks
`VM.GuestAgent.FileRead`, which would read files inside the VMs.

```bash
pve() { curl -sk -H "Authorization: PVEAPIToken=$PROXMOX_TOKEN" "$PROXMOX_URL/$1"; }
pve cluster/resources | jq '.data[] | {id, status, cpu, mem, maxmem}'
pve nodes/pve1/storage/local-lvm/status | jq .data   # the thin pool; see Disk pressure
pve cluster/tasks | jq '.data[:10]'
```

`PROXMOX_URL` is pve1's API, which serves the whole cluster; while pve1 is down,
use pve2's. `-k` is there because the nodes serve Proxmox's self-signed
certificate, and Tofu connects to them the same way.

### Gatus

```bash
curl -s http://10.0.1.58:8081/api/v1/endpoints/statuses | jq -r \
  '.[] | select(.results[-1].success == false) | "\(.group)/\(.name)"'
```

That is the infra host directly, as Hob does it. `status.mpdavis.com` serves
the same API but routes through the compose host.

### What this does not cover

The devbox is a privileged LXC on pve1, and `michael` has passwordless sudo.
Root in a privileged container is close to root on the node, and pve1 runs
the infra VM. The access above keeps an agent that uses its tools away from
Bitwarden. It does not stop one that sets out to break out of its container.
Closing that gap would mean making the devbox an unprivileged container.

## Shell

zsh with oh-my-zsh and the spaceship prompt, installed by the role and
configured from templates — `~/.zshrc` and `~/.aliases` are managed files and
local edits are overwritten.

This is a deliberate subset of the laptop's config rather than a copy of it.
Most of that `.zshrc` is the stock oh-my-zsh comment block, and the parts that
do something are macOS-specific: Homebrew paths (`/opt/homebrew/...`, including
where spaceship lives), a `Library/Python` PATH entry, and `brew shellenv` in
`.zprofile`. Sourcing the Homebrew spaceship path on Linux errors on every
prompt, so spaceship is installed here the oh-my-zsh way instead — cloned into
`custom/themes` and symlinked where oh-my-zsh looks for it.

The laptop's `~/.zshenv` is deliberately **not** replicated: it exports a
Bitwarden Secrets Manager access token, which would give anything running here
read access to every secret backing the homelab.

### Where environment belongs

`~/.zshrc` is read only by *interactive* shells. PATH, the mise shims and the
agent credentials therefore live in `/etc/profile.d/devbox.sh`, sourced from
`/etc/zsh/zshenv` for every zsh invocation — including the non-interactive ones
agents spawn. Putting any of that in `.zshrc` would make it invisible to exactly
the shells that need it most.

### The skip-permissions alias

`devbox_claude_skip_permissions` (default `false`) controls whether `~/.aliases`
defines:

```bash
alias claude="claude --dangerously-skip-permissions"
```

It is off on purpose. The flag bypasses the permission system, which is the
thing moshi-hook forwards to the phone as approvals — with it on, those prompts
never fire. On a host that holds push access to this repo, that is worth
turning on deliberately rather than inheriting from a copied dotfile.

## Working from a phone

Two independent paths, and they stack.

**herdr over SSH.** herdr's release binaries do not support Android/Termux, so
the phone is a client that SSHes in rather than a host that runs herdr locally.
Connect over Tailscale with any SSH app and run `herdr` on the box.

**Moshi.** The [Moshi](https://getmoshi.app) app connects over Mosh (with SSH
fallback) and drives tmux or herdr sessions directly. `mosh` is installed for
this: it survives the phone roaming between cellular and Wi-Fi, which plain SSH
does not. Mosh's UDP ports need no firewall work here because the traffic rides
the tailnet.

`moshi-hook` is the companion daemon. It installs agent hook config, serves a
local Unix socket, and holds a WebSocket back to Moshi so approvals and status
reach the phone. The playbook installs it, enables lingering, installs the
Claude hooks and starts the daemon; the only manual step is the pairing token
from the app under **Settings → Hooks**, which the playbook prompts for.

Useful commands on the box:

```bash
moshi-hook status          # pairing state, hook freshness, multiplexers seen
moshi-hook probe           # is the daemon up and is the gateway connected
moshi-hook logs -f         # tail the daemon log
moshi-hook host setup      # Easy Pair, if you'd rather not configure by hand
moshi .                    # open/attach a tmux session for this directory
```

Hook config is merged into `~/.claude/settings.json` rather than overwriting it,
so unrelated settings there survive. `moshi-hook uninstall` removes just the
hook entries.

Two things about the daemon worth knowing, because both are silent when wrong:

- It runs as a **systemd user service**, so it needs
  `loginctl enable-linger michael` or it dies with your last SSH session and
  never starts at boot. The playbook enables this; `moshi-hook service install`
  on its own does not.
- Upgrades are manual (`moshi-hook update`). There is no public source repo for
  Renovate to track, so nothing bumps it for you.

## Adding a repo

The clone list is `devbox_repos` in
`ansible/roles/devbox/defaults/main.yml`. Add the HTTPS URL and re-run
the playbook; the clone step never touches a repo that already exists, so it
will not move HEAD or discard uncommitted work on a box you have been using.

Some directories in `~/git` on the laptop cannot be cloned from anywhere and are
deliberately absent from the list:

- `ai-scripts`, `homelab-sentinel`, `homelab-starr` — remotes point at
  `git.mpdavis.com` / `git.home.mpdavis.com`, which no longer resolves.
- `homelab-buildarr`, `coloring-pages`, `hubspot`, `hubspot-interview` — no
  remote configured.

Push them to GitHub and add them to the list, or `rsync` them up as one-off
local directories.

## Rotating credentials

Re-run the playbook and supply the new value at the prompt.

- **GitHub PAT** — the playbook only authenticates `gh` when `gh auth status`
  fails, so to force a rotation run `gh auth logout --hostname github.com` on
  the box first.
- **Claude, Grafana and Proxmox tokens** — a new value at the prompt replaces
  the old one; a blank keeps it. Mint a new Grafana or Proxmox token with
  `tofu apply -replace=grafana_service_account_token.devbox` or
  `-replace=proxmox_user_token.devbox`, then read it from `tofu output`.
- **Host-access key** — delete `~/.ssh/homelab_agent*` on the box, re-run the
  playbook to generate a new one, then authorize it as in
  [Docker hosts](#docker-hosts).
- **Tailscale** — `tailscale up` is not safely re-runnable once authenticated.
  Change hostname, tags, routes or SSH with `tailscale set` on the box instead.

## Disk pressure

pve1's LVM thin pool is the constraint, not the container's 40 GB. Check it on
pve1:

```bash
lvs pve/data
```

The container's disk is thin-provisioned, so only written blocks are charged,
but a pool that actually fills can wedge every guest on pve1 — including the infra
host. If `Data%` climbs past ~90%, reclaim space in this order:

1. `docker system prune -a` — build caches are usually the biggest and the
   cheapest to lose.
2. Point `docker_data_root` (in `roles/docker/defaults/main.yml`) at an
   NFS-backed path. Slower and it loses hardlink semantics, so do this second.
3. Move model weights and `~/.cache` to the `homelab` NFS share.

## Troubleshooting

**`tailscale up` fails or the box never appears on the tailnet.** Check TUN
passthrough: `ls -l /dev/net/tun` in the container, and `grep dev0
/etc/pve/lxc/204.conf` on pve1. If `dev0` is missing, `tofu apply` and reboot
the container.

**Docker will not start.** Nesting must be on (`nesting = true` in the Tofu
container definition) and `/` must be rshared — the `lxc` role's `rc.local`
handles the latter on boot.

**SSH works but Tailscale SSH is refused.** That is the ACL, not the box. The
`ssh` block above has to name `tag:devbox` as a destination.

**`ssh apps ps` is denied.** The host has no `devbox` account yet, or it
authorizes an older key. Check that the `devbox` entry in `agent_access_users`
matches `~/.ssh/homelab_agent.pub`, then run `agent-access.yml`. If ssh
instead reports a changed host key after a VM was rebuilt, remove the old one
with `ssh-keygen -R <ip>`.

**The `grafana` MCP server will not connect.** It reads `GRAFANA_URL` and
`GRAFANA_SERVICE_ACCOUNT_TOKEN` from the environment Claude Code started in.
Both come from `/etc/profile.d/devbox.sh` and `~/.config/devbox/env`; check
with `echo $GRAFANA_URL ${GRAFANA_SERVICE_ACCOUNT_TOKEN:+token set}`.

**Agents cannot push.** `gh auth status` on the box, as the `michael` user. If
the token expired, rotate it as above.

**A shell is missing `$CLAUDE_CODE_OAUTH_TOKEN`, `herdr` or `mise`.** All three
come from `/etc/profile.d/devbox.sh`. Ubuntu's `/etc/zsh/zprofile` does *not*
source `/etc/profile`, so zsh picks it up only via the managed block in
`/etc/zsh/zshenv`. Check that block still exists; `zsh -l -c 'echo $PATH'`
should show `~/.local/share/mise/shims` first.
