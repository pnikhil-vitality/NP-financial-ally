# Massive API Reference (formerly Polygon.io)

How to get real-time and end-of-day stock prices for many tickers from Massive, and what FinAlly uses. Researched 2026-12-16 against the Massive docs and the `massive` Python client (GitHub `master`, PyPI 2.14.0). Items marked **verify** should be checked with a live call before relying on them.

## Overview

| Item | Value |
|---|---|
| Base URL | `https://api.massive.com` (the old `https://api.polygon.io` still works) |
| Python package | `massive` (`uv add massive`); import name `massive`. Latest 2.14.0 needs Python ≥3.10. FinAlly's lockfile pins 2.2.0 |
| Auth (REST) | Header `Authorization: Bearer <KEY>` (what the client sends) or query param `?apiKey=<KEY>` |
| Env var | `MASSIVE_API_KEY`. `RESTClient()` reads it as a default argument at **import time**, so pass `api_key=` explicitly (FinAlly does) |
| Timestamps | Aggregate bars: Unix **ms**. Snapshot trade/quote times and `updated`: Unix **ns** (19 digits in the samples). The getting-started page says "seconds"; the payloads disagree. **Verify** |

## Plans: what each tier can call

Free (Basic) does **not** include snapshots. This decides how FinAlly can use a free key (see "How FinAlly uses the API").

| Plan | Price/month | Data | API calls | Snapshots | WebSocket |
|---|---|---|---|---|---|
| Basic | $0 | End-of-day only | 5 per minute | No | No |
| Starter | $29 | 15-min delayed | Unlimited | Yes | Yes (delayed) |
| Developer | $79 | 15-min delayed | Unlimited | Yes | Yes (delayed) |
| Advanced | $199 | Real-time | Unlimited | Yes | Yes |
| Business | $2,499 | Real-time + FMV | Unlimited | Yes | Yes |

Basic can call the aggregate endpoints: grouped daily, previous day bar, daily open/close and custom bars. "Unlimited" on paid plans has no stated fair-use cap; stay under ~100 requests/second.

## Client setup

```python
from massive import RESTClient

client = RESTClient(api_key=api_key)          # explicit key; don't rely on the import-time default
# Options: retries=3, connect_timeout=10.0, read_timeout=10.0, pagination=True, maxsize=10
```

The client is **synchronous** (urllib3). In async code, call it with `asyncio.to_thread(...)`.

## Getting the latest price for many tickers (paid plans)

### 1. Full market snapshot (what FinAlly uses)

One call returns every ticker you ask for.

- **REST:** `GET /v2/snapshot/locale/us/markets/stocks/tickers?tickers=AAPL,MSFT,NVDA`
- `tickers` is case-sensitive and comma-separated; leave it out to get the whole market. No per-call maximum is documented. `include_otc` defaults to false.

```python
from massive.rest.models import SnapshotMarketType

snaps = client.get_snapshot_all(
    market_type=SnapshotMarketType.STOCKS,      # or "stocks"
    tickers=["AAPL", "MSFT", "NVDA"],           # a list is joined with commas
)
for s in snaps:                                  # list[TickerSnapshot]
    price = s.last_trade.price                   # JSON lastTrade.p
    ts_ns = s.last_trade.sip_timestamp           # JSON lastTrade.t (ns). There is NO .timestamp
    prev_close = s.prev_day.close                # JSON prevDay.c
    day_change_pct = s.todays_change_percent     # JSON todaysChangePerc (not todays_change_perc)
    print(s.ticker, price, prev_close, day_change_pct)
```

Raw JSON for one ticker (abbreviated keys):

```json
{
  "ticker": "AAPL",
  "todaysChange": -4.54, "todaysChangePerc": -3.5, "updated": 1765794600123456789,
  "day":     {"o": 129.61, "h": 130.15, "l": 125.07, "c": 125.07, "v": 111237700, "vw": 127.35},
  "prevDay": {"o": 128.0,  "h": 130.0,  "l": 127.5,  "c": 129.61, "v": 98000000,  "vw": 128.9},
  "min":     {"o": 125.1,  "h": 125.2,  "l": 125.0,  "c": 125.07, "v": 21000, "av": 111237700, "t": 1765794540000, "n": 140},
  "lastTrade": {"p": 125.07, "s": 100, "x": 4, "t": 1765794599000000000, "c": [14, 41]},
  "lastQuote": {"p": 125.06, "s": 5, "P": 125.08, "S": 10, "t": 1765794599500000000}
}
```

Client attribute names:

| Object | Attributes (JSON key) |
|---|---|
| `TickerSnapshot` | `ticker`, `day`, `prev_day`, `min`, `last_trade`, `last_quote`, `todays_change`, `todays_change_percent`, `updated` |
| `Agg` (`day`, `prev_day`) | `open` (o), `high` (h), `low` (l), `close` (c), `volume` (v), `vwap` (vw), `timestamp` (t), `transactions` (n) |
| `LastTrade` | `price` (p), `size` (s), `exchange` (x), `sip_timestamp` (t), `participant_timestamp` (y), `conditions` (c) |
| `LastQuote` | `bid_price` (p), `bid_size` (s), `ask_price` (P), `ask_size` (S), `sip_timestamp` (t) |
| `MinuteSnapshot` (`min`) | `open`, `high`, `low`, `close`, `volume`, `vwap`, `accumulated_volume` (av), `timestamp` (t, ms) |

### 2. Single-ticker snapshot

- **REST:** `GET /v2/snapshot/locale/us/markets/stocks/tickers/{ticker}`
- Same fields as above, for one ticker.

```python
s = client.get_snapshot_ticker(SnapshotMarketType.STOCKS, "AAPL")
print(s.last_trade.price, s.last_quote.bid_price, s.last_quote.ask_price)
```

### 3. Unified snapshot (v3)

A newer endpoint with session-aware fields (pre-market, regular, after-hours and overnight).

- **REST:** `GET /v3/snapshot?ticker.any_of=AAPL,MSFT&type=stocks`
- `ticker.any_of` takes up to 250 tickers. `limit` defaults to 10 (max 250), so set it, or the client pages through `next_url`.
- An unknown ticker comes back as an item with `error: "NOT_FOUND"` instead of failing the whole call.

```python
for s in client.list_universal_snapshots(type="stocks", ticker_any_of=["AAPL", "MSFT"], limit=250):
    if s.error:
        print(s.ticker, s.error, s.message)
        continue
    print(s.ticker, s.market_status, s.session.price, s.session.change_percent, s.session.previous_close)
```

`market_status` is one of `overnight_trading`, `early_trading`, `open`, `late_trading` or `closed`. A ticker that hasn't traded yet this session has `volume: 0`, and its price and change fields are omitted.

## End-of-day prices (all plans, including free)

### 4. Grouped daily: every ticker for one date in one call

Best for a free key, because one call covers all tickers.

- **REST:** `GET /v2/aggs/grouped/locale/us/market/stocks/{YYYY-MM-DD}?adjusted=true`
- There's no ticker filter; it returns the whole market (~10k rows), so filter on your side.

```python
bars = client.get_grouped_daily_aggs("2026-12-15", adjusted=True)   # list[GroupedDailyAgg]
wanted = {"AAPL", "MSFT", "NVDA"}
closes = {b.ticker: b.close for b in bars if b.ticker in wanted}
```

`GroupedDailyAgg` fields: `ticker` (T), `open`, `high`, `low`, `close`, `volume`, `vwap`, `timestamp` (ms), `transactions`. Asking for a date with no session (a weekend or holiday) returns no results, so step back a day.

### 5. Previous day bar: one ticker

- **REST:** `GET /v2/aggs/ticker/{ticker}/prev`

```python
prev = client.get_previous_close_agg("AAPL")
bar = prev[0] if isinstance(prev, list) else prev   # the code returns a list despite its type hint: verify
print(bar.ticker, bar.close, bar.timestamp)
```

### 6. Daily open/close: one ticker, one date, with pre- and after-market

- **REST:** `GET /v1/open-close/{ticker}/{YYYY-MM-DD}`

```python
d = client.get_daily_open_close_agg("AAPL", "2026-12-15")
print(d.symbol, d.open, d.close, d.pre_market, d.after_hours, d.from_)
```

### 7. Custom bars (history, for charts)

- **REST:** `GET /v2/aggs/ticker/{ticker}/range/{multiplier}/{timespan}/{from}/{to}`
- `from`/`to` are inclusive (YYYY-MM-DD or ms). `limit` defaults to 5000 (max 50000).

```python
for a in client.list_aggs("AAPL", 1, "day", "2026-11-01", "2026-12-15", limit=50000):  # iterator, auto-paginates
    print(a.timestamp, a.open, a.high, a.low, a.close, a.volume)
# client.get_aggs(...) takes the same arguments and returns a list
```

Single-ticker endpoints (5–7) need one call per ticker. On a free key that's 5 tickers per minute at most. If you loop on a paid key, use a thread pool with `RESTClient(maxsize=20)`.

## Behaviour to know about

- **Session day changed on 2026-12-06.** A trading date now runs 9:00 PM ET the evening before to 8:00 PM ET. Snapshots are cleared daily at 9:00 PM ET and refill as trades are reported. The client's docstrings still describe the old midnight/4 AM reset. A daily bar's `t` is now 9:00 PM ET on the evening before its date.
- **Unknown symbols:** the v2 snapshot simply leaves them out of the results. FinAlly then has no price for them, so they can't be traded (PLAN §7).
- **Errors:** a non-200 response raises `BadResponse` (with the body). A missing key raises `AuthError`; a bad key returns 401, and an endpoint your plan doesn't include returns 403 (**verify** whether Massive returns 403 or `NOT_AUTHORIZED` in the body for snapshots on Basic).
- **Retries:** the client retries 413, 429, 499, 500, 502, 503 and 504 up to 3 times with a short backoff (0.2s, 0.4s). It ignores `Retry-After`.
- **Pagination:** `list_*` methods return iterators that follow `next_url`; `get_*` methods return a single page.
- **WebSocket** (`wss://socket.massive.com/stocks`, `from massive import WebSocketClient`, subscriptions like `"T.AAPL"`) is on Starter and up. FinAlly uses REST polling instead (PLAN §6).

## How FinAlly uses the API

`MassiveDataSource` (`backend/app/market/massive_client.py`) polls the full market snapshot (endpoint 1) for all tracked tickers in one call, every 15 seconds by default, through `asyncio.to_thread`. It writes `last_trade.price` into the `PriceCache`.

### Problems found in the current implementation

1. **Every snapshot was skipped (blocker). Fixed 2026-12-16; 75 market tests pass.** `_poll_once` reads `snap.last_trade.timestamp`. `LastTrade` has no such attribute, so it raises `AttributeError`, which the loop catches and logs as "Skipping snapshot". With a real key, the cache never gets a price. The unit tests pass only because their `MagicMock` snapshots set `.timestamp`. Fixed: the code now reads `snap.last_trade.sip_timestamp` (converted from ns by `_to_seconds`), falls back to `snap.updated` or the current time, and uses `day.close` when there's no trade. The tests now build real `TickerSnapshot` objects.
2. **A free key gets no prices (major).** Basic plans can't call snapshots. PLAN §6 ("Free tier (5 calls/min): poll every 15 seconds") assumes they can. A free key needs an end-of-day mode that uses grouped daily (endpoint 4), and its prices only change once a day. MARKET_INTERFACE.md proposes the design. PLAN §6 needs updating, which is the user's call.
3. **Paid non-Advanced plans are 15 minutes delayed.** Starter and Developer prices lag 15 minutes, which is fine for a demo. The UI could label them.
4. **Errors are only logged.** A 401/403 every 15 seconds just fills the log. It should log once clearly and back off.

## Sources

- https://massive.com/docs/rest/quickstart.md, https://massive.com/docs/stocks/getting-started
- https://massive.com/docs/rest/stocks/snapshots/full-market-snapshot, .../single-ticker-snapshot, .../unified-snapshot
- https://massive.com/docs/rest/stocks/aggregates/daily-market-summary, .../previous-day-bar, .../daily-ticker-summary, .../custom-bars
- https://massive.com/stocks (plans), https://massive.com/docs/websocket/stocks/overview.md
- https://github.com/massive-com/client-python: `massive/rest/{__init__,base,snapshot,aggs}.py`, `massive/rest/models/{snapshot,trades,quotes,aggs,common}.py`
- https://pypi.org/project/massive/
