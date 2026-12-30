# Trading host stacks

Same conventions as `../apps/CLAUDE.md`, deployed by the trading host. Its deploy
config is here, `.doco-cd.trading.yaml`, rather than in `docker/doco-cd/`.

What belongs here: kalshi-trader and what it needs, nothing else. `kalshi-live` places real
orders, and on the compose host it competed for CPU with media and downloads.

| Stack | Holds |
|---|---|
| `trading` | kalshi-trader: the Kalshi LIP recorder, live engine, combo RFQ watcher and control plane, and the Polymarket US recorder and pilot |
| `proxy` | the Caddy that serves the control plane, `kalshi.mpdavis.com` |
| `monitoring` | the host's Grafana Cloud agent |

**Never let two hosts run the trading stack**: two live engines would trade the same account.
kalshi-trader's build workflow pins each new image in `trading/compose.yaml`, by path.
