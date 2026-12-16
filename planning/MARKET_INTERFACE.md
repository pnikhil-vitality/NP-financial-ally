# Market Data Interface

The single Python API that FinAlly code uses for stock prices. It reads from Massive when `MASSIVE_API_KEY` is set and from the built-in simulator otherwise. Callers can't tell which source is running.

**Status:** built in `backend/app/market/` (see MARKET_DATA_SUMMARY.md). This doc describes the code as it is (reviewed 2026-12-16). It also proposes two changes that the Massive research in MASSIVE_API.md showed are needed; they are marked **Proposed**.

## Shape

```
                 create_market_data_source(cache)     reads MASSIVE_API_KEY
                              │
            ┌─────────────────┴──────────────────┐
   SimulatorDataSource                    MassiveDataSource
   (GBM, every 0.5s)                      (REST poll, every 15s)
            └───────────── writes ───────────────┘
                              ▼
                     PriceCache (in memory, thread-safe)
                              │ reads
        ┌─────────────────────┼──────────────────────┬────────────────┐
   SSE /api/stream/prices   portfolio valuation   trade execution   open-price tracker
```

Sources **push** prices into the cache on their own schedule. Nothing asks a source for a price; everything reads the cache. That is why the rest of the app doesn't care which source runs.

## Public API

```python
from app.market import PriceCache, PriceUpdate, MarketDataSource, create_market_data_source, create_stream_router
```

### `PriceUpdate` (`models.py`)

An immutable snapshot of one ticker (`@dataclass(frozen=True, slots=True)`):

| Member | Meaning |
|---|---|
| `ticker: str`, `price: float`, `previous_price: float`, `timestamp: float` (Unix seconds) | Stored fields |
| `change`, `change_percent`, `direction` (`"up"`/`"down"`/`"flat"`) | Properties, measured against the **previous update** (this drives the price flash) |
| `to_dict()` | The SSE item shape in PLAN §8 |

Change measured against the **open price** (the watchlist "change %") isn't part of `PriceUpdate`. See "Open price" below.

### `PriceCache` (`cache.py`)

| Method | Returns | Notes |
|---|---|---|
| `update(ticker, price, timestamp=None)` | `PriceUpdate` | Rounds to 2 dp. The first update for a ticker has `previous_price == price`. Bumps `version` |
| `get(ticker)` | `PriceUpdate \| None` | |
| `get_price(ticker)` | `float \| None` | Use it for trade fills and valuation; `None` means "no price available" (PLAN §7) |
| `get_all()` | `dict[str, PriceUpdate]` | A shallow copy |
| `remove(ticker)` | `None` | |
| `version` | `int` | A counter that increases on every update. SSE sends only when it changes |

### `MarketDataSource` (`interface.py`)

```python
class MarketDataSource(ABC):
    async def start(self, tickers: list[str]) -> None: ...   # once; starts the background task and primes the cache
    async def stop(self) -> None: ...                         # safe to call more than once
    async def add_ticker(self, ticker: str) -> None: ...      # no-op if already tracked
    async def remove_ticker(self, ticker: str) -> None: ...   # also removes it from the cache
    def get_tickers(self) -> list[str]: ...
```

| | Simulator | Massive |
|---|---|---|
| First price for a new ticker | Straight away (`add_ticker` writes the seed price) | On the next poll, within 15s |
| Unknown symbol | Gets a random $50–$300 price | Never gets a price, so it can't be traded |
| Ticker case | Used as given | Uppercased |

### `create_market_data_source(cache)` (`factory.py`)

It returns an **unstarted** source: `MassiveDataSource` if `MASSIVE_API_KEY` is set and non-blank, `SimulatorDataSource` otherwise. The caller must `await source.start(tickers)`.

### `create_stream_router(cache)` (`stream.py`)

It returns the FastAPI router for `GET /api/stream/prices`. **Call it once**: it attaches the route to a router at module level, so a second call registers the route twice (PLAN §13).

## How the backend uses it

```python
# app/main.py: lifespan (Backend API owns this)
from contextlib import asynccontextmanager
from app.market import PriceCache, create_market_data_source, create_stream_router

price_cache = PriceCache()

@asynccontextmanager
async def lifespan(app):
    init_db()                                          # PLAN §7: the database comes first
    tracked = watchlist_tickers() | position_tickers() # union (PLAN §6)
    source = create_market_data_source(price_cache)
    await source.start(sorted(tracked))
    app.state.market = source
    yield
    await source.stop()

app = FastAPI(lifespan=lifespan)
app.include_router(create_stream_router(price_cache))  # once; before the static mount
```

**Tracked tickers.** The source should track exactly the union of the watchlist and open positions. Keep it in sync after every watchlist change and every trade:

```python
async def sync_tracked(source: MarketDataSource, wanted: set[str], tracker: "OpenPriceTracker") -> None:
    current = set(source.get_tickers())
    for t in wanted - current:
        await source.add_ticker(t)
    for t in current - wanted:
        await source.remove_ticker(t)      # also clears the cache
        tracker.forget(t)
```

Removing a ticker from the watchlist while a position is still open must **not** call `remove_ticker`. If it does, the position loses its price.

**Tickers** are uppercased and format-checked by the Backend API before they reach a source (PLAN §7). The simulator doesn't uppercase, so the Backend API has to.

### Open price (Backend API; not yet built)

PLAN §6 asks for a small tracker outside `market/`, because `PriceCache` has no open price:

```python
class OpenPriceTracker:
    def __init__(self, cache: PriceCache):
        self._cache, self._open = cache, {}

    def open_price(self, ticker: str) -> float | None:
        if ticker not in self._open and (p := self._cache.get_price(ticker)) is not None:
            self._open[ticker] = p             # first price seen since server start
        return self._open.get(ticker)

    def forget(self, ticker: str) -> None:     # call when the ticker stops being tracked
        self._open.pop(ticker, None)
```

Call `open_price()` whenever the watchlist is read. For it to be accurate, also call it for each ticker in a background loop (for example the 30-second snapshot task), so that the "first price" is caught early.

## Proposed changes to `MassiveDataSource`

These come out of MASSIVE_API.md ("Problems found"). They belong to the Market Data agent's files, so they need the user's OK.

### 1. Read the right timestamp (blocker). Done 2026-12-16; tests pass

`snap.last_trade.timestamp` doesn't exist on the real client's `LastTrade`, so every snapshot is skipped today. Use `sip_timestamp` (nanoseconds), and accept any unit:

```python
def _to_seconds(t: int | float | None) -> float:
    """Massive mixes ns (trades/quotes), ms (bars) and s. Normalise to Unix seconds."""
    if not t:
        return time.time()
    if t > 1e17: return t / 1e9   # ns
    if t > 1e14: return t / 1e6   # µs
    if t > 1e11: return t / 1e3   # ms
    return float(t)

# in _poll_once
trade = snap.last_trade
price = trade.price if trade and trade.price else (snap.day.close if snap.day else None)
if price:
    self._cache.update(snap.ticker, price, _to_seconds(trade.sip_timestamp if trade else snap.updated))
```

Fix the tests too. `_make_snapshot` should build real `massive.rest.models` objects, for example `TickerSnapshot.from_dict({...})` from a sample payload, instead of a `MagicMock` that accepts any attribute.

### 2. Make a free key work (major)

The free (Basic) plan has no snapshot access, so a free key gets no prices at all today. Add an **end-of-day mode** that switches on automatically:

| Mode | When | Call | Poll interval |
|---|---|---|---|
| `snapshot` | The first snapshot call succeeds | `get_snapshot_all(STOCKS, tickers=...)`, one call | 15s (default) |
| `eod` | The first snapshot call returns 403/not authorized | `get_grouped_daily_aggs(last_trading_date)`, one call for the whole market | 1 hour |

```python
async def start(self, tickers):
    self._client = RESTClient(api_key=self._api_key)
    self._tickers = [t.upper() for t in tickers]
    try:
        await self._poll_snapshot()
        self._mode = "snapshot"
    except BadResponse as e:
        if not _is_not_authorized(e):        # 403 / NOT_AUTHORIZED
            raise
        logger.warning("Massive plan has no snapshot access; using end-of-day closes")
        self._mode = "eod"
        await self._poll_eod()
    self._task = asyncio.create_task(self._poll_loop(), name="massive-poller")

async def _poll_eod(self):
    for back in range(1, 6):                 # walk back past weekends and holidays
        day = (date.today() - timedelta(days=back)).isoformat()
        bars = await asyncio.to_thread(self._client.get_grouped_daily_aggs, day, adjusted=True)
        if bars:
            self._eod = {b.ticker: b for b in bars}   # keep it, so add_ticker can price straight away
            break
    for t in self._tickers:
        if (b := self._eod.get(t)):
            self._cache.update(t, b.close, _to_seconds(b.timestamp))
```

In `eod` mode, `add_ticker` writes the price from `self._eod` at once, so a free key can still add and trade a real symbol. Prices change only once a day, so the watchlist barely moves and the price flash rarely fires. That's acceptable for "real data on a free key", and the simulator stays the default.

**This changes PLAN §6,** which says "Free tier (5 calls/min): poll every 15 seconds". The user decides; the Market Data agent then implements it.

### 3. Smaller items

- **Error log spam:** after a 401 or 403, log one clear error and back off (for example to 5 minutes) instead of logging every 15 seconds.
- **Upgrade the client:** `massive` 2.2.0 is pinned; 2.14.0 is current. Re-run the tests after `uv add massive@latest`.
- **Staleness:** Starter and Developer data is 15 minutes delayed. Optionally expose `source.data_delay` (`"realtime"`, `"15min"` or `"eod"`) so the UI can label it.

## File layout

```
backend/app/market/
  __init__.py        public exports
  models.py          PriceUpdate
  cache.py           PriceCache
  interface.py       MarketDataSource (ABC)
  factory.py         create_market_data_source()
  simulator.py       GBMSimulator + SimulatorDataSource   (MARKET_SIMULATOR.md)
  seed_prices.py     seed prices, GBM parameters, correlation groups
  massive_client.py  MassiveDataSource                    (MASSIVE_API.md)
  stream.py          create_stream_router() → GET /api/stream/prices
```
