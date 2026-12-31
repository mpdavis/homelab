# Trading host

`trading` (VM 207 on pve1, `10.0.1.59`, 6 cores / 6 GB / 60 GB) is for kalshi-trader alone. On
the compose host the stack shares 4 cores with media and downloads, which were often all busy on
2026-12-30: the RFQ watcher ran up to 69 s late, and kalshi-ui, which has the Stop trading
button, failed its health checks.

Not on `infra`: Gatus and ntfy have to keep working when the trader misbehaves.

The move is two steps, because doco-cd deploys a merge within about a minute. Merging the stack's
new location before its data is copied would start the live engine on an empty volume.

## 1. Bring up the host

Trading is not touched. From the primary checkout:

1. Check that pve1 has room: `lvs pve/data` (a 141 GB pool, shared with the devbox) and
   `free -g`. On `apps`, see how big the data is, and raise `disk_size` first if 60 GB is tight:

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

Two PRs, neither merged until step 3 says so: the one in this repo that moves the stack to
`docker/trading/trading/`, gives the host its own Caddy and repoints DNS, Gatus and the host alert;
and one in kalshi-trader that points its build workflow (`COMPOSE` in
`.github/workflows/build.yml`) at the stack's new path.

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
8. Merge the kalshi-trader PR. It builds an image and deploys it, so kalshi-live restarts once more,
   with no quotes for about 4 minutes.

Keep the old volume for a week or two, then delete it by hand.

### Going back

- **Before step 4:** on `apps`, `docker compose -p trading start`, then
  `docker compose -p doco-cd start`, then Resume trading.
- **After step 4:** the new volume has the newer data. Stop doco-cd and the stack on `trading`,
  copy the volume back the same way, revert the PR and the DNS change, then start doco-cd on
  `apps`.

**The two hosts must never both run the stack.** Two live engines would trade the same account.

## 4. The RFQ watcher

It runs all the time and sends **real quotes** (`--quotes=live`), which buy at most $20 in any 24
hours. Combos trade on Kalshi's exchange shard 1: with no cash there, Kalshi refuses every quote.
To go back to recording only, set `--quotes=paper`.

On 2026-12-31 (UTC) a 30-minute evening run on paper, on kalshi-trader 1.0.282, had no drops and a `worst_lag` of
0.05 s, on up to 1.7 cores and 270 MB. The whole host's disk use grew about 45 MB an hour.

Its memory rose steadily through that run, by about 0.5 MB a minute. If that never levels off it
reaches the 2 GB limit in 2 to 3 days, and Docker restarts it.

To turn it off, set `scale: 0`. If it falls behind with idle cores, the cause is in kalshi-trader,
not the host.
