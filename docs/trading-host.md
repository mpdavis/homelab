# Trading host

`trading` (VM 207 on pve1, `10.0.1.59`, 6 cores / 6 GB / 40 GB) is for kalshi-trader alone. On
the compose host the stack shares 4 cores with media and downloads, which were often all busy on
2026-12-30: the RFQ watcher ran up to 69 s late, and kalshi-ui, which has the Stop trading
button, failed its health checks.

Not on `infra`: Gatus and ntfy have to keep working when the trader misbehaves.

The move is two steps, because doco-cd deploys a merge within about a minute. Merging the stack's
new location before its data is copied would start the live engine on an empty volume.

## 1. Bring up the host

Trading is not touched. From the primary checkout:

1. Check that pve1 has room: `lvs pve/data` (a 141 GB pool, shared with the devbox) and
   `free -g`. On `apps`, see how big the data is, and raise `disk_size` first if 40 GB is tight:

   ```bash
   docker run --rm -v trading_kalshi:/d:ro busybox du -sh /d
   ```

2. Check that nothing uses `10.0.1.59`, in the router's client list too, and add
   `trading: 10.0.1.59` under `hosts` in `network.yaml`.
3. `mise tofu plan proxmox`. It must only **add** the `trading` VM. If it changes or replaces
   `apps` or `infra`, stop. Then `mise tofu apply proxmox`.
4. From `ansible/`: `ansible-playbook playbooks/docker-host.yml --limit trading`, with a Bitwarden
   token at the prompt. This also gives the devbox and Hob their read-only access.
5. On the host, `docker ps` shows `doco-cd` and the `monitoring` stack. In Grafana,
   `up{host="trading"}` is 1.

## 2. Prepare the move

Open these as PRs, and merge neither yet.

**In this repo:**

- `git mv docker/apps/trading docker/trading/trading`. Keep the directory and `name: trading`, so
  the volume is still `trading_kalshi`.
- A `docker/trading/proxy` stack like `docker/infra/proxy`, on `10.0.1.59`, with the
  `kalshi.mpdavis.com` site moved from `docker/apps/proxy/Caddyfile.tailnet`. With its own Caddy,
  Stop trading doesn't depend on the compose host.
- `tofu/cloudflare`: a `trading_tailnet` target, and `kalshi` pointed at it.
- `docker/infra/gatus/compose.yaml`: `kalshi.mpdavis.com` in `extra_hosts` to `10.0.1.59`.
- `grafana-cloud/rules/docker-hosts.yml`: a `HostAgentAbsent` clause for `trading`. It is critical,
  so not before the host is up.
- The docs that say where the stack runs.

**In kalshi-trader:** `COMPOSE` in `.github/workflows/build.yml` names the stack's path, for the PR
that pins each new image. Point it at `docker/trading/trading/compose.yaml`.

## 3. Move

Expect no quotes for as long as the copy takes, plus about 5 minutes. Don't merge anything to
kalshi-trader's `main` meanwhile, and avoid the digest at 04:00 Central.

1. Press **Stop trading** in kalshi-ui. Check on Kalshi and on Polymarket US that no order rests.
   The halt is a file in the volume, so it moves with the data and the new engine starts halted.
2. On `apps`, stop doco-cd first, or it may start the stack again. Then stop the stack:

   ```bash
   docker compose -p doco-cd stop
   docker compose -p trading stop
   docker ps --filter label=com.docker.compose.project=trading   # must list nothing
   ```

3. From the laptop, copy the volume, then compare it. The two checksums must match:

   ```bash
   ssh root@10.0.1.59 'docker volume create trading_kalshi'
   ssh root@10.0.1.55 'docker run --rm -v trading_kalshi:/d:ro busybox tar -C /d -cf - .' |
     ssh root@10.0.1.59 'docker run --rm -i -v trading_kalshi:/d busybox tar -C /d -xpf -'

   sum='docker run --rm -v trading_kalshi:/d:ro busybox sh -c \
     "cd /d && find . -type f -exec sha256sum {} + | sort | sha256sum; ls -ln /d"'
   ssh root@10.0.1.55 "$sum"
   ssh root@10.0.1.59 "$sum"
   ```

   Owners in the two listings must match too: the containers don't run as root.
4. Merge the PR here. The trading host deploys the stack within a minute or two. Apply the DNS
   change: `mise tofu apply cloudflare`.
5. Check kalshi-ui at `https://kalshi.mpdavis.com`: it is served from `10.0.1.59`, history and
   settings are there, and kalshi-live is halted.
6. Press **Resume trading**. Watch it plan and quote.
7. On `apps`, `docker compose -p doco-cd start`. It sees the stack is gone from `docker/apps/` and
   removes the stopped containers. The old volume stays. Check that
   `docker ps -a --filter label=com.docker.compose.project=trading` ends up empty.
8. Merge the kalshi-trader PR.

Keep the old volume for a week or two, then delete it by hand.

### Going back

- **Before step 4:** on `apps`, `docker compose -p trading start`, then
  `docker compose -p doco-cd start`, then Resume trading.
- **After step 4:** the new volume has the newer data. Stop doco-cd and the stack on `trading`,
  copy the volume back the same way, revert the PR and the DNS change, then start doco-cd on
  `apps`.

**The two hosts must never both run the stack.** Two live engines would trade the same account.

## 4. Try the RFQ watcher again

Only once the live engine has run cleanly here for a day. Remove `scale: 0`, set `cpus: 3` and keep
`--quotes=paper`. It passes with 0–2 drops in 20 busy minutes and a `worst_lag` under 1 s. It has
come within 1% of its 1 GB memory limit, so raise that too.

If it still falls behind with idle cores, the cause is in kalshi-trader, not the host.
