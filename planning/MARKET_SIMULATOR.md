# Market Simulator

How FinAlly makes believable live stock prices when no `MASSIVE_API_KEY` is set. It is the default source.

**Status:** built in `backend/app/market/simulator.py` and `seed_prices.py`. This doc describes the code as it is (reviewed 2026-12-16) and ends with review findings.

## Approach

Each ticker follows **geometric Brownian motion (GBM)**, the standard textbook model of a stock price:

```
S(t+dt) = S(t) · exp((μ − σ²/2)·dt + σ·√dt·Z)
```

| Symbol | Meaning | FinAlly value |
|---|---|---|
| `S` | price | starts at the seed price |
| `μ` | annual drift | 0.03–0.08 |
| `σ` | annual volatility | 0.17 (V) to 0.50 (TSLA) |
| `dt` | one tick as a fraction of a trading year | `0.5 / (252 × 6.5 × 3600)` ≈ 8.48e-8 |
| `Z` | standard normal draw, **correlated** across tickers | see below |

Why GBM: moves are proportional to price, prices can't go negative (it's an `exp`), and the volatility for each ticker means something real. Because `dt` is real time, one simulated second equals one trading second.

What that looks like (1 standard deviation, from diffusion alone):

| Ticker (σ) | Per 0.5s tick | Per hour | Per 6.5h day |
|---|---|---|---|
| V (0.17) at $280 | ~1.4¢ | 0.42% | 1.07% |
| AAPL (0.22) at $190 | ~1.2¢ | 0.54% | 1.39% |
| TSLA (0.50) at $250 | ~3.6¢ | 1.24% | 3.15% |

### Correlated moves

Real stocks move together by sector. Each tick draws `n` independent normals and multiplies them by `L`, the Cholesky factor of a correlation matrix `C` (`C = L·Lᵀ`):

```python
z = L @ np.random.standard_normal(n)
```

| Pair | ρ |
|---|---|
| Two tech stocks (AAPL, GOOGL, MSFT, AMZN, META, NVDA, NFLX) | 0.6 |
| Two finance stocks (JPM, V) | 0.5 |
| TSLA with anything | 0.3 (it does its own thing; checked first) |
| Anything else: cross-sector, or a ticker added later | 0.3 |

The matrix is rebuilt whenever a ticker is added or removed. That costs O(n²) to build and O(n³) to factor, which is trivial for the fewer than 50 tickers we expect. Because the correlation inside each group (0.5–0.6) is at least the correlation between groups (0.3), and all values are ≥ 0, the matrix is always positive definite, so `np.linalg.cholesky` can't fail.

### Random events

For drama, each ticker has a 0.1% chance per tick of a sudden 2–5% jump, up or down:

```python
if random.random() < event_probability:          # 0.001
    price *= 1 + random.uniform(0.02, 0.05) * random.choice([-1, 1])
```

At 2 ticks a second, that's one event per ticker about every 500 s, and with 10 tickers one somewhere about every 50 s. Jumps are independent per ticker and permanent (no reversion).

### Seed prices and parameters (`seed_prices.py`)

| Ticker | Seed | σ | μ | | Ticker | Seed | σ | μ |
|---|---|---|---|---|---|---|---|---|
| AAPL | 190 | 0.22 | 0.05 | | NVDA | 800 | 0.40 | 0.08 |
| GOOGL | 175 | 0.25 | 0.05 | | META | 500 | 0.30 | 0.05 |
| MSFT | 420 | 0.20 | 0.05 | | JPM | 195 | 0.18 | 0.04 |
| AMZN | 185 | 0.28 | 0.05 | | V | 280 | 0.17 | 0.04 |
| TSLA | 250 | 0.50 | 0.03 | | NFLX | 600 | 0.35 | 0.05 |

Any other ticker starts at a random price between $50 and $300 with `DEFAULT_PARAMS = {σ: 0.25, μ: 0.05}` (PLAN §7: any valid-format ticker gets a price).

## Code structure

```
seed_prices.py   SEED_PRICES, TICKER_PARAMS, DEFAULT_PARAMS, CORRELATION_GROUPS,
                 INTRA_TECH_CORR, INTRA_FINANCE_CORR, CROSS_GROUP_CORR, TSLA_CORR
simulator.py     GBMSimulator          pure maths, synchronous, no I/O
                 SimulatorDataSource   MarketDataSource adapter: asyncio loop → PriceCache
```

### `GBMSimulator`: the maths

```python
sim = GBMSimulator(tickers=["AAPL", "TSLA"], dt=GBMSimulator.DEFAULT_DT, event_probability=0.001)
sim.step()                # → {"AAPL": 190.01, "TSLA": 249.97}  advances every ticker by one tick
sim.add_ticker("PYPL")    # seed or random price, then rebuild Cholesky (no-op if already present)
sim.remove_ticker("TSLA") # then rebuild Cholesky (no-op if absent)
sim.get_price("AAPL")     # unrounded current price, or None
sim.get_tickers()
```

State is kept in parallel structures: `_tickers` (order matches the Cholesky rows), `_prices`, `_params` and `_cholesky` (`None` when there are 0 or 1 tickers). `step()` is the hot path: one vectorised normal draw, one matrix-vector product and a loop over the tickers.

### `SimulatorDataSource`: the adapter

```python
source = SimulatorDataSource(price_cache, update_interval=0.5, event_probability=0.001)
await source.start(tickers)   # builds the GBMSimulator, writes seed prices to the cache, starts "simulator-loop"
await source.add_ticker("PYPL")     # adds it and writes its price to the cache at once (so it's tradable straight away)
await source.remove_ticker("PYPL")  # removes it from the simulator and the cache
await source.stop()                 # cancels the task
```

The loop runs `step()`, writes every price with `cache.update()`, then sleeps 0.5s. An exception in a step is logged and the loop keeps going. `step()` takes microseconds, so it doesn't block the event loop.

## Tests

`tests/market/test_simulator.py` (17) and `test_simulator_source.py` (10) cover: prices stay positive, rounding, add and remove (including no-ops), Cholesky rebuild, the correlation rules, random events, cache seeding on start and add, and stop/cancel.

## Review findings

| # | Severity | Finding | Suggested fix |
|---|---|---|---|
| 1 | Major | **Restarting resets prices to the seed values, while positions keep their cost.** In Docker the database survives restarts but simulator prices don't. A user who bought NVDA after it drifted to $900 sees it back at $800 after a restart, an instant −11% "loss". | On `start`, seed each held ticker from its last trade price (or its `avg_cost`) instead of `SEED_PRICES`. That needs a `seed_prices: dict[str, float]` argument passed in by the Backend API, and a PLAN §6 note ("Starts from realistic seed prices"). |
| 2 | Major | **Random events dominate the volatility.** About 7 jumps per ticker per hour, at ~3.6% RMS, add ~10% hourly standard deviation, against ~0.5% from GBM. Over a 1-hour demo, prices and the P&L chart swing far more than real stocks. | Lower `event_probability` to ~0.0001: one jump per ticker every ~83 min, with one somewhere every ~8 min across 10 tickers. Or keep the frequency and make jumps revert over a minute. This is a product call; PLAN §6 only says "occasional". |
| 3 | Minor | **No seedable RNG.** It uses the global `random` and `np.random`, so runs can't be reproduced and E2E screenshots differ. | Add `seed: int \| None = None` and use one `np.random.Generator` for both the normal draws and the events. |
| 4 | Minor | **`add_ticker` before `start` is silently ignored** (`_sim is None`). | Queue it, or raise `RuntimeError`. |
| 5 | Minor | **Ticker case isn't normalised** (the Massive source uppercases). | Uppercase in `SimulatorDataSource.add_ticker`/`start`, or rely on the Backend API (PLAN §7), which already must. |
| 6 | Minor | **Sub-cent ticks round to "flat".** The cache rounds to 2 dp, so low-volatility tickers often show `direction: "flat"` and don't flash. | Acceptable. If more flashes are wanted, keep 4 dp in the cache and round only for display. |

Findings 1 and 2 change behaviour the PLAN describes, so the user decides. The Market Data agent owns the fix.
