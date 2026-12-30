# Trading host stacks

Same conventions as `../apps/CLAUDE.md`, deployed by the trading host. Its deploy
config is here, `.doco-cd.trading.yaml`, rather than in `docker/doco-cd/`.

What belongs here: kalshi-trader and what it needs, nothing else. `kalshi-live` places real
orders, and on the compose host it competed for CPU with media and downloads.

The trading stack still runs from `docker/apps/trading/` until the move in
`docs/trading-host.md` is done. **Never let both hosts run it**: two live engines would trade
the same account.
