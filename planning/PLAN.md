# FinAlly — AI Trading Workstation

## Project Specification

## 1. Vision

FinAlly (Finance Ally) is a secure, fast, scalable and visually stunning AI-powered trading workstation that streams live market data, lets users trade a simulated portfolio, and integrates an LLM chat assistant that can analyze positions and execute trades on the user's behalf. It looks and feels like a modern Bloomberg terminal with an AI copilot.

This is the capstone project for an agentic AI coding course. It is built entirely by Coding Agents demonstrating how orchestrated AI agents can produce a production-quality full-stack application. Agents interact through files in `planning/` (see Section 13).

## 2. User Experience

### First Launch

The user runs a single Docker command (or a provided start script). A browser opens to `http://localhost:8000`. No login, no signup. They immediately see:

- A watchlist of 10 default tickers with live-updating prices in a grid
- $10,000 in virtual cash
- A dark, data-rich trading terminal aesthetic
- An AI chat panel ready to assist

### What the User Can Do

- **Watch prices stream** — prices flash green (uptick) or red (downtick) with subtle CSS animations that fade
- **View sparkline mini-charts** — price action beside each ticker in the watchlist, accumulated on the frontend from the SSE stream since page load (sparklines fill in progressively)
- **Click a ticker** to see a larger detailed chart in the main chart area
- **Buy and sell shares** — market orders only, instant fill at current price, no fees, no confirmation dialog
- **Monitor their portfolio** — a heatmap (treemap) showing positions sized by weight and colored by P&L, plus a P&L chart tracking total portfolio value over time
- **View a positions table** — ticker, quantity, average cost, current price, unrealized P&L, % change
- **Chat with the AI assistant** — ask about their portfolio, get analysis, and have the AI execute trades and manage the watchlist through natural language
- **Manage the watchlist** — add/remove tickers manually or via the AI chat

### Visual Design

- **Dark theme**: backgrounds around `#0d1117` or `#1a1a2e`, muted gray borders, no pure black
- **Price flash animations**: brief green/red background highlight on price change, fading over ~500ms via CSS transitions
- **Connection status indicator**: a small colored dot (green = connected, yellow = reconnecting, red = disconnected) visible in the header
- **Professional, data-dense layout**: inspired by Bloomberg/trading terminals — every pixel earns its place
- **Responsive but desktop-first**: optimized for wide screens, functional on tablet

### Color Scheme
- Accent Yellow: `#ecad0a`
- Blue Primary: `#209dd7`
- Purple Secondary: `#753991` (submit buttons)

## 3. Architecture Overview

### Single Container, Single Port

```
┌─────────────────────────────────────────────────┐
│  Docker Container (port 8000)                   │
│                                                 │
│  FastAPI (Python/uv)                            │
│  ├── /api/*          REST endpoints             │
│  ├── /api/stream/*   SSE streaming              │
│  └── /*              Static file serving         │
│                      (Next.js export)            │
│                                                 │
│  SQLite database (volume-mounted)               │
│  Background task: market data polling/sim        │
└─────────────────────────────────────────────────┘
```

- **Frontend**: Next.js with TypeScript, built as a static export (`output: 'export'`), served by FastAPI as static files
- **Backend**: FastAPI (Python), managed as a `uv` project
- **Database**: SQLite, a single file at `DB_PATH` (Section 5), kept in a Docker volume for persistence
- **Real-time data**: Server-Sent Events (SSE) — simpler than WebSockets, one-way server→client push, works everywhere
- **AI integration**: LiteLLM → OpenRouter (Cerebras for fast inference), with structured outputs for trade execution
- **Market data**: Environment-variable driven — simulator by default, real data via Massive API if key provided

### Why These Choices

| Decision | Rationale |
|---|---|
| SSE over WebSockets | One-way push is all we need; simpler, no bidirectional complexity, universal browser support |
| Static Next.js export | Single origin, no CORS issues, one port, one container, simple deployment |
| SQLite over Postgres | No auth = no multi-user = no need for a database server; self-contained, zero config |
| Single Docker container | Students run one command; no docker-compose for production, no service orchestration |
| uv for Python | Fast, modern Python project management; reproducible lockfile; what students should learn |
| Market orders only | Eliminates order book, limit order logic, partial fills — dramatically simpler portfolio math |

---

## 4. Directory Structure

```
finally/
├── frontend/                 # Next.js TypeScript project (static export)
├── backend/                  # FastAPI uv project (Python)
│   ├── app/                  # Application code
│   │   └── market/           # Market data subsystem (complete)
│   ├── tests/                # pytest unit tests
│   └── db/                   # Schema definitions, seed data, migration logic
├── planning/                 # Project-wide documentation for agents
│   ├── PLAN.md               # This document
│   └── ...                   # Additional agent reference docs
├── scripts/
│   ├── start_mac.sh          # Launch Docker container (macOS/Linux)
│   ├── stop_mac.sh           # Stop Docker container (macOS/Linux)
│   ├── start_windows.ps1     # Launch Docker container (Windows PowerShell)
│   └── stop_windows.ps1      # Stop Docker container (Windows PowerShell)
├── test/                     # Playwright E2E tests + docker-compose.test.yml
├── db/                       # SQLite location for local dev (Docker uses a named volume, Section 11)
│   └── .gitkeep              # Directory exists in repo; finally.db is gitignored
├── Dockerfile                # Multi-stage build (Node → Python)
├── docker-compose.yml        # Optional convenience wrapper
├── .env                      # Environment variables (gitignored, .env.example committed)
└── .gitignore
```

### Key Boundaries

- **`frontend/`** is a self-contained Next.js project. It knows nothing about Python. It talks to the backend via `/api/*` endpoints and `/api/stream/*` SSE endpoints. Internal structure is up to the Frontend Engineer agent.
- **`backend/`** is a self-contained uv project with its own `pyproject.toml`. It owns all server logic including database initialization, schema, seed data, API routes, SSE streaming, market data, and LLM integration. Internal structure is up to the Backend/Market Data agents.
- **`backend/db/`** contains schema SQL definitions and seed logic. The backend initializes the database at startup (Section 7) — creating tables and seeding default data if the SQLite file doesn't exist or is empty.
- **`db/`** at the top level is where the SQLite file (`db/finally.db`) lives when the backend runs locally, outside Docker. In Docker the file lives in a named volume mounted at `/app/db` (Section 11).
- **`planning/`** contains project-wide documentation, including this plan. All agents reference files here as the shared contract.
- **`test/`** contains Playwright E2E tests and supporting infrastructure (e.g., `docker-compose.test.yml`). Unit tests live within `frontend/` and `backend/` respectively, following each framework's conventions.
- **`scripts/`** contains start/stop scripts that wrap Docker commands.

---

## 5. Environment Variables

```bash
# Required: OpenRouter API key for LLM chat functionality
OPENROUTER_API_KEY=your-openrouter-api-key-here

# Optional: Massive (Polygon.io) API key for real market data
# If not set, the built-in market simulator is used (recommended for most users)
MASSIVE_API_KEY=

# Optional: Set to "true" for deterministic mock LLM responses (testing)
LLM_MOCK=false

# Optional: runtime paths (the Dockerfile sets both; defaults suit local dev)
DB_PATH=
STATIC_DIR=
```

### Behavior

- If `MASSIVE_API_KEY` is set and non-empty → backend uses Massive REST API for market data
- If `MASSIVE_API_KEY` is absent or empty → backend uses the built-in market simulator
- If `LLM_MOCK=true` → backend returns deterministic mock LLM responses (for E2E tests)
- `DB_PATH` is the SQLite file. Default: `db/finally.db` under the repo root, resolved from the backend's own location, not the working directory. The Dockerfile sets `DB_PATH=/app/db/finally.db`
- `STATIC_DIR` is the frontend build served at `/`. The Dockerfile sets `STATIC_DIR=/app/static`. If it is unset or the directory doesn't exist (local dev), the backend serves the API only
- The backend reads `.env` from the project root (mounted into the container or read via docker `--env-file`)

---

## 6. Market Data

**Status: complete.** Built in `backend/app/market/` and summarized in `planning/MARKET_DATA_SUMMARY.md`. Downstream agents use it as is; this section describes how it behaves.

### Two Implementations, One Interface

Both the simulator and the Massive client implement the same abstract interface. The backend selects which to use based on the environment variable. All downstream code (SSE streaming, price cache, frontend) is agnostic to the source.

### Simulator (Default)

- Generates prices using geometric Brownian motion (GBM) with configurable drift and volatility per ticker
- Updates at ~500ms intervals
- Correlated moves across tickers (e.g., tech stocks move together)
- Occasional random "events" — sudden 2-5% moves on a ticker for drama
- Starts from realistic seed prices (e.g., AAPL ~$190, GOOGL ~$175, etc.)
- Runs as an in-process background task — no external dependencies

### Massive API (Optional)

- REST API polling (not WebSocket) — simpler, works on all tiers
- Polls for the union of all watched tickers on a configurable interval
- Free tier (5 calls/min): poll every 15 seconds
- Paid tiers: poll every 2-15 seconds depending on tier
- Parses REST response into the same format as the simulator

### Shared Price Cache

- A single background task (simulator or Massive poller) writes to an in-memory price cache
- The cache holds the latest price, previous price, and timestamp for each ticker
- SSE streams read from this cache and push updates to connected clients
- This architecture supports future multi-user scenarios without changes to the data layer

### Tracked Tickers

- The market data source tracks the union of the watchlist and all tickers with an open position
- Removing a ticker from the watchlist stops tracking it only if there is no open position in it; selling a position to zero stops tracking it only if it is not on the watchlist
- This keeps a live price for every position, so valuation and selling always work

### Open Price (for change %)

- The backend records each ticker's first price since server start as its **open price** (for simulator tickers, the seed price)
- The watchlist "change %" is measured against the open price: `(price - open_price) / open_price * 100`
- The open price is in memory only and resets when the server restarts
- Backend API records it, since the completed `PriceCache` has no open-price field: a small tracker stores a ticker's price the first time it appears in the cache. When a ticker stops being tracked, its open price is cleared, so a re-added ticker gets a fresh one

### SSE Streaming

- Endpoint: `GET /api/stream/prices`
- Long-lived SSE connection; client uses native `EventSource` API
- The server checks the cache every ~500ms and sends an event only when prices have changed
- Each event carries every tracked ticker in one JSON object, keyed by ticker (format in Section 8)
- `change`, `change_percent` and `direction` in an event compare against the previous tick, not the open price; they drive the price flash
- Client handles reconnection automatically (the server sends `retry: 1000`, and EventSource retries on its own)

---

## 7. Database

### SQLite with Automatic Initialization

The backend initializes the SQLite database at startup, in the FastAPI lifespan, before it starts the market data source (which needs the watchlist and position tickers from the database). If the file doesn't exist or tables are missing, it creates the schema and seeds default data. This means:

- No separate migration step
- No manual database setup
- Fresh Docker volumes start with a clean, seeded database automatically

### Schema

All tables include a `user_id` column defaulting to `"default"`. This is hardcoded for now (single-user) but enables future multi-user support without schema migration.

**users_profile** — User state (cash balance)
- `id` TEXT PRIMARY KEY (default: `"default"`)
- `cash_balance` REAL (default: `10000.0`)
- `created_at` TEXT (ISO timestamp)

**watchlist** — Tickers the user is watching
- `id` TEXT PRIMARY KEY (UUID)
- `user_id` TEXT (default: `"default"`)
- `ticker` TEXT
- `added_at` TEXT (ISO timestamp)
- UNIQUE constraint on `(user_id, ticker)`

**positions** — Current holdings (one row per ticker per user)
- `id` TEXT PRIMARY KEY (UUID)
- `user_id` TEXT (default: `"default"`)
- `ticker` TEXT
- `quantity` REAL (fractional shares supported)
- `avg_cost` REAL
- `updated_at` TEXT (ISO timestamp)
- UNIQUE constraint on `(user_id, ticker)`

**trades** — Trade history (append-only log)
- `id` TEXT PRIMARY KEY (UUID)
- `user_id` TEXT (default: `"default"`)
- `ticker` TEXT
- `side` TEXT (`"buy"` or `"sell"`)
- `quantity` REAL (fractional shares supported)
- `price` REAL
- `executed_at` TEXT (ISO timestamp)

**portfolio_snapshots** — Portfolio value over time (for P&L chart). Recorded every 30 seconds by a background task, and immediately after each trade execution. A snapshot is skipped while any held ticker has no price in the cache, so the P&L chart never records a false drop.
- `id` TEXT PRIMARY KEY (UUID)
- `user_id` TEXT (default: `"default"`)
- `total_value` REAL
- `recorded_at` TEXT (ISO timestamp)

**chat_messages** — Conversation history with LLM
- `id` TEXT PRIMARY KEY (UUID)
- `user_id` TEXT (default: `"default"`)
- `role` TEXT (`"user"` or `"assistant"`)
- `content` TEXT
- `actions` TEXT (JSON — trades executed, watchlist changes made; null for user messages)
- `created_at` TEXT (ISO timestamp)

### Default Seed Data

- One user profile: `id="default"`, `cash_balance=10000.0`
- Ten watchlist entries: AAPL, GOOGL, MSFT, AMZN, TSLA, NVDA, META, JPM, V, NFLX

### Trading Rules

These apply to manual trades and AI trades alike.

- **Tickers**: stored uppercase. A valid ticker is 1-5 letters, optionally followed by `.` and 1-2 letters (e.g. `BRK.B`). Anything else is rejected
- **Price**: a trade fills at the ticker's current price in the cache. If the cache has no price for the ticker, the trade is rejected ("No price available for X; add it to the watchlist first")
- **Not on the watchlist**: a ticker with no price can't be traded, so the user (or the AI) adds it to the watchlist first. The simulator prices a newly added ticker immediately; Massive prices it on its next poll
- **Unknown tickers**: the simulator gives any valid-format ticker a random starting price between $50 and $300. Massive never returns a price for a symbol that doesn't exist, so it shows no price and can't be traded
- **Quantity**: must be greater than 0; fractional shares allowed
- **Buy**: rejected if `quantity * price` exceeds cash. Average cost becomes the weighted average of the old position and the new shares
- **Sell**: rejected if quantity exceeds shares held. Average cost is unchanged. If the remaining quantity is below `0.000001`, the position row is deleted
- **Recording**: every executed trade appends a row to `trades`, updates `positions` and `users_profile.cash_balance` in one transaction, then records a portfolio snapshot

### Timestamps

All timestamps stored in the database and returned by REST endpoints are ISO 8601 strings in UTC (e.g. `2026-12-15T10:30:00Z`). The SSE stream is the one exception: it sends Unix seconds as a number, as the market data component was built.

---

## 8. API Endpoints

### Market Data
| Method | Path | Description |
|--------|------|-------------|
| GET | `/api/stream/prices` | SSE stream of live price updates |

### Portfolio
| Method | Path | Description |
|--------|------|-------------|
| GET | `/api/portfolio` | Current positions, cash balance, total value, unrealized P&L |
| POST | `/api/portfolio/trade` | Execute a trade: `{ticker, quantity, side}` |
| GET | `/api/portfolio/history` | Portfolio value snapshots over time (for P&L chart) |

### Watchlist
| Method | Path | Description |
|--------|------|-------------|
| GET | `/api/watchlist` | Current watchlist tickers with latest prices |
| POST | `/api/watchlist` | Add a ticker: `{ticker}` |
| DELETE | `/api/watchlist/{ticker}` | Remove a ticker |

### Chat
| Method | Path | Description |
|--------|------|-------------|
| POST | `/api/chat` | Send a message, receive complete JSON response (message + executed actions) |
| GET | `/api/chat/history` | Recent conversation, so the chat panel survives a page reload |

### System
| Method | Path | Description |
|--------|------|-------------|
| GET | `/api/health` | Health check (for Docker/deployment) |

### Request and Response Shapes

These shapes are the contract between the backend and frontend agents. Neither side changes them without updating this section first (see Section 13). Example values are illustrative.

**Errors**: a string `detail`, e.g. `{"detail": "Insufficient cash: need $1905.00, have $500.00"}`, except `422`, where `detail` is FastAPI's list of validation errors. Status codes:
- `400`: a rejected trade or an invalid value (quantity ≤ 0, `side` not `buy`/`sell`, bad ticker format)
- `404`: a ticker not on the watchlist
- `409`: a duplicate watchlist add
- `422`: only a body that isn't valid JSON, is missing a field, or has a wrong type. Pydantic request models check types only; value rules are checked in code and return `400`, so the frontend can show `detail` as text
- `502`: the AI assistant failed (Section 9, Failures)

**`GET /api/stream/prices`** — one event per change, all tracked tickers together:

```
retry: 1000

data: {"AAPL": {"ticker": "AAPL", "price": 190.52, "previous_price": 190.48, "timestamp": 1765794600.123, "change": 0.04, "change_percent": 0.021, "direction": "up"}, "GOOGL": {...}}
```

**`GET /api/portfolio`** → `200`

```json
{
  "cash_balance": 8095.0,
  "positions_value": 1905.2,
  "total_value": 10000.2,
  "unrealized_pnl": 0.2,
  "positions": [
    {"ticker": "AAPL", "quantity": 10, "avg_cost": 190.5, "current_price": 190.52, "market_value": 1905.2, "unrealized_pnl": 0.2, "pnl_percent": 0.0105, "weight": 1.0}
  ]
}
```

`weight` is the position's share of `positions_value` (for the heatmap), and `0` when `positions_value` is `0`. `pnl_percent` is a percentage.

If a held ticker has no price in the cache (e.g. Massive before its first poll), it is valued at `avg_cost` and returned with `current_price: null`, `unrealized_pnl: 0` and `pnl_percent: 0`.

**`POST /api/portfolio/trade`** — request `{"ticker": "AAPL", "side": "buy", "quantity": 10}` → `200`

```json
{
  "trade": {"id": "uuid", "ticker": "AAPL", "side": "buy", "quantity": 10, "price": 190.5, "executed_at": "2026-12-15T10:30:00Z"},
  "portfolio": { "...same shape as GET /api/portfolio..." }
}
```

**`GET /api/portfolio/history`** → `200`

```json
{"snapshots": [{"total_value": 10000.0, "recorded_at": "2026-12-15T10:30:00Z"}]}
```

**`GET /api/watchlist`** → `200`. `price`, `open_price` and `change_percent` are `null` until the ticker has its first price.

```json
{"tickers": [{"ticker": "AAPL", "price": 190.52, "open_price": 190.0, "change_percent": 0.274, "added_at": "2026-12-15T10:00:00Z"}]}
```

**`POST /api/watchlist`** — request `{"ticker": "PYPL"}` → `201` with one item in the shape above. **`DELETE /api/watchlist/{ticker}`** → `204`.

**`POST /api/chat`** — request `{"message": "Buy 10 AAPL"}` → `200`. Each action carries its outcome:

```json
{
  "message": "Bought 10 AAPL at $190.50.",
  "trades": [{"ticker": "AAPL", "side": "buy", "quantity": 10, "status": "executed", "price": 190.5, "error": null}],
  "watchlist_changes": [{"ticker": "PYPL", "action": "add", "status": "failed", "error": "PYPL is already on the watchlist"}]
}
```

`side` is `"buy"` or `"sell"`; `action` is `"add"` or `"remove"`. `status` is `"executed"` or `"failed"`; `price` is `null` on a failed trade. A failed action's `error` is the same message the REST endpoint would return. The same `trades` and `watchlist_changes` are what get stored in `chat_messages.actions`.

**`GET /api/chat/history`** → `200`. The last 50 messages, oldest first. `trades` and `watchlist_changes` are `[]` for user messages.

```json
{"messages": [{"id": "uuid", "role": "assistant", "content": "Bought 10 AAPL at $190.50.", "trades": [{"ticker": "AAPL", "side": "buy", "quantity": 10, "status": "executed", "price": 190.5, "error": null}], "watchlist_changes": [], "created_at": "2026-12-15T10:30:00Z"}]}
```

**`GET /api/health`** → `200` `{"status": "ok"}`

---

## 9. LLM Integration

When writing code to make calls to LLMs, use cerebras-inference skill to use LiteLLM via OpenRouter to the `openrouter/openai/gpt-oss-120b` model with Cerebras as the inference provider. Structured Outputs should be used to interpret the results.

There is an OPENROUTER_API_KEY in the .env file in the project root.

The call must not block the server: use `litellm.acompletion` (or run `completion` with `asyncio.to_thread`), with a 30-second timeout. A synchronous call inside an async route freezes the price simulator and every SSE stream until the LLM replies.

### How It Works

When the user sends a chat message, the backend:

1. Loads the user's current portfolio context (cash, positions with P&L, watchlist with live prices, total portfolio value)
2. Loads the last 20 messages of conversation history from the `chat_messages` table
3. Constructs a prompt with a system message, portfolio context, conversation history, and the user's new message
4. Calls the LLM via LiteLLM → OpenRouter, requesting structured output, using the cerebras-inference skill
5. Parses the complete structured JSON response
6. Auto-executes any watchlist changes first, then any trades, in the order given (so the AI can add a ticker and buy it in one reply)
7. Stores the user message, and the assistant message with its executed actions, in `chat_messages`
8. Returns the complete JSON response to the frontend (no token-by-token streaming — Cerebras inference is fast enough that a loading indicator is sufficient)

### Structured Output Schema

The LLM is instructed to respond with JSON matching this schema:

```json
{
  "message": "Your conversational response to the user",
  "trades": [
    {"ticker": "AAPL", "side": "buy", "quantity": 10}
  ],
  "watchlist_changes": [
    {"ticker": "PYPL", "action": "add"}
  ]
}
```

- `message` (required): The conversational text shown to the user
- `trades` (optional): Array of trades to auto-execute. Each trade follows the Trading Rules in Section 7, exactly like a manual trade
- `watchlist_changes` (optional): Array of watchlist modifications
- Allowed values, lowercase: `side` is `"buy"` or `"sell"`; `action` is `"add"` or `"remove"`

### Failures

- If the LLM call errors or times out, `OPENROUTER_API_KEY` is missing while `LLM_MOCK=false`, or the reply fails schema validation twice (one retry), `POST /api/chat` returns `502` `{"detail": "AI assistant unavailable: <reason>"}`
- On failure the user message is still stored, no assistant message is stored, and no actions run

### Auto-Execution

Trades specified by the LLM execute automatically — no confirmation dialog. This is a deliberate design choice:
- It's a simulated environment with fake money, so the stakes are zero
- It creates an impressive, fluid demo experience
- It demonstrates agentic AI capabilities — the core theme of the course

If a trade fails validation (e.g., insufficient cash), the error is included in the chat response so the LLM can inform the user.

### System Prompt Guidance

The LLM should be prompted as "FinAlly, an AI trading assistant" with instructions to:
- Analyze portfolio composition, risk concentration, and P&L
- Suggest trades with reasoning
- Execute trades when the user asks or agrees
- Manage the watchlist proactively
- Be concise and data-driven in responses
- Always respond with valid structured JSON

### LLM Mock Mode

When `LLM_MOCK=true`, the backend returns deterministic mock responses instead of calling OpenRouter. This enables:
- Fast, free, reproducible E2E tests
- Development without an API key
- CI/CD pipelines

The mock picks its reply from the user's message (case-insensitive), checking in this order:

| Message contains | Mock reply |
|---|---|
| `buy` | `message`: "Buying 1 share of AAPL.", `trades`: `[{"ticker": "AAPL", "side": "buy", "quantity": 1}]` |
| `sell` | `message`: "Selling 1 share of AAPL.", `trades`: `[{"ticker": "AAPL", "side": "sell", "quantity": 1}]` |
| `watch` | `message`: "Adding PYPL to your watchlist.", `watchlist_changes`: `[{"ticker": "PYPL", "action": "add"}]` |
| anything else | `message`: "This is a mock response from FinAlly." |

The mock's actions are executed for real, through the same code path as live AI replies. E2E tests rely on this table.

---

## 10. Frontend Design

### Layout

The frontend is a single-page application with a dense, terminal-inspired layout. The specific component architecture and layout system is up to the Frontend Engineer, but the UI should include these elements:

- **Watchlist panel** — grid/table of watched tickers with: ticker symbol, current price (flashing green/red on change), change % since the open price (Section 6), and a sparkline mini-chart (accumulated from SSE since page load)
- **Main chart area** — larger chart for the currently selected ticker, with at minimum price over time. Clicking a ticker in the watchlist selects it here.
- **Portfolio heatmap** — treemap visualization where each rectangle is a position, sized by portfolio weight, colored by P&L (green = profit, red = loss)
- **P&L chart** — line chart showing total portfolio value over time, using data from `portfolio_snapshots`
- **Positions table** — tabular view of all positions: ticker, quantity, avg cost, current price, unrealized P&L, % change
- **Trade bar** — simple input area: ticker field, quantity field, buy button, sell button. Market orders, instant fill.
- **AI chat panel** — docked/collapsible sidebar. Message input, scrolling conversation history (loaded from `GET /api/chat/history` on page load), loading indicator while waiting for LLM response. Trade executions and watchlist changes shown inline as confirmations.
- **Header** — portfolio total value (updating live), connection status indicator, cash balance

### Technical Notes

- Use `EventSource` for SSE connection to `/api/stream/prices`
- Lightweight Charts (canvas-based) preferred for the price and P&L charts, for performance
- Price flash effect: on receiving a new price, briefly apply a CSS class with background color transition, then remove it
- All API calls go to the same origin (`/api/*`) — no CORS configuration needed
- Tailwind CSS for styling with a custom dark theme

---

## 11. Docker & Deployment

### Multi-Stage Dockerfile

```
Stage 1: Node 24 slim
  - Copy frontend/
  - npm install && npm run build (produces static export)

Stage 2: Python 3.12 slim
  - Install uv
  - WORKDIR /app; copy backend/ into /app/backend
  - uv sync (install Python dependencies from lockfile)
  - Copy frontend build output into /app/static
  - Set DB_PATH=/app/db/finally.db and STATIC_DIR=/app/static
  - Expose port 8000
  - CMD: uvicorn serving FastAPI app
```

FastAPI serves the static frontend files and all API routes on port 8000. It registers every `/api/*` route before mounting the static files at `/`, so the static mount never shadows the API.

### Docker Volume

The SQLite database persists via a named Docker volume:

```bash
docker run -v finally-data:/app/db -p 127.0.0.1:8000:8000 --env-file .env finally
```

The port is bound to `127.0.0.1` so the app is reachable only from this machine. There is no login, so publishing it on all interfaces would let anyone on the network trade.

The named volume `finally-data` is mounted at `/app/db`, where the backend writes `finally.db` (`DB_PATH`). The repo's `db/` directory is not mounted; it is used only when the backend runs locally, outside Docker. The start scripts and `docker-compose.yml` use the same named volume.

### Start/Stop Scripts

**`scripts/start_mac.sh`** (macOS/Linux):
- Builds the Docker image if not already built (or if `--build` flag passed)
- Runs the container with the volume mount, port mapping (`127.0.0.1:8000:8000`), and `.env` file
- Prints the URL to access the app
- Optionally opens the browser

**`scripts/stop_mac.sh`** (macOS/Linux):
- Stops and removes the running container
- Does NOT remove the volume (data persists)

**`scripts/start_windows.ps1`** / **`scripts/stop_windows.ps1`**: PowerShell equivalents for Windows.

All scripts should be idempotent — safe to run multiple times.

### Optional Cloud Deployment

The container is designed to deploy to AWS App Runner, Render, or any container platform. A Terraform configuration for App Runner may be provided in a `deploy/` directory as a stretch goal, but is not part of the core build.

---

## 12. Testing Strategy

### Unit Tests (within `frontend/` and `backend/`)

**Backend (pytest)**:
- Market data: simulator generates valid prices, GBM math is correct, Massive API response parsing works, both implementations conform to the abstract interface
- Portfolio: trade execution logic, P&L calculations, edge cases (selling more than owned, buying with insufficient cash, selling at a loss)
- LLM: structured output parsing handles all valid schemas, graceful handling of malformed responses, trade validation within chat flow
- API routes: correct status codes, response shapes, error handling

**Frontend (React Testing Library or similar)**:
- Component rendering with mock data
- Price flash animation triggers correctly on price changes
- Watchlist CRUD operations
- Portfolio display calculations
- Chat message rendering and loading state

### E2E Tests (in `test/`)

**Infrastructure**: A separate `docker-compose.test.yml` in `test/` that spins up the app container plus a Playwright container. This keeps browser dependencies out of the production image.

**Environment**: Tests run with `LLM_MOCK=true` by default for speed and determinism.

**Key Scenarios**:
- Fresh start: default watchlist appears, $10k balance shown, prices are streaming
- Add and remove a ticker from the watchlist
- Buy shares: cash decreases, position appears, portfolio updates
- Sell shares: cash increases, position updates or disappears
- Portfolio visualization: heatmap renders with correct colors, P&L chart has data points
- AI chat (mocked): send a message, receive a response, trade execution appears inline
- SSE resilience: disconnect and verify reconnection

---

## 13. Multi-Agent Workflow

### Agents and Ownership

Each agent owns a set of files and changes only those. Where one agent needs a change in another's files, it asks (see Coordination below).

| Agent | Owns | Status |
|---|---|---|
| Market Data | `backend/app/market/`, `backend/tests/market/` | Complete |
| Backend API | `backend/app/` (except `market/` and `chat/`), `backend/db/`, the rest of `backend/tests/`, `backend/pyproject.toml`, `backend/uv.lock` | To do |
| LLM / Chat | `backend/app/chat/`, `backend/tests/chat/` | To do |
| Frontend | `frontend/` | To do |
| DevOps | `Dockerfile`, `docker-compose.yml`, `scripts/`, `.env.example`, `db/.gitkeep` | To do |
| QA | `test/` | To do |

Shared files:
- **The FastAPI app entry point** (`backend/app/main.py`) belongs to Backend API. Other backend agents may add only their own router registration and startup lines to it.
- **`backend/pyproject.toml` and `uv.lock`** belong to Backend API. Other backend agents may add their own dependencies with `uv add`, and change nothing else.
- **`planning/PLAN.md`** belongs to the user. Agents propose changes; they don't edit it.

### Build Order

1. **Market Data** — complete.
2. **Backend API** and **Frontend**, in parallel. The frontend builds against the shapes in Section 8 with mock data until the backend is ready.
3. **LLM / Chat**, once Backend API has built the service functions below.
4. **DevOps**, once the frontend produces a static build.
5. **QA**, last, against the full container.

### Backend Services for Chat

Backend API builds these, and its own REST routes use them too, so manual and AI actions share one code path and the same error messages. LLM / Chat calls them and writes no SQL itself.

- `app/services/portfolio.py`: `get_portfolio() -> dict`, in the shape of `GET /api/portfolio`
- `app/services/trading.py`: `execute_trade(ticker: str, side: str, quantity: float) -> dict`, returning the `trade` object from `POST /api/portfolio/trade`. Raises `TradeError(message)` for any rejection
- `app/services/watchlist.py`: `get_watchlist() -> list[dict]`, `add_ticker(ticker: str) -> dict`, `remove_ticker(ticker: str) -> None`. Raise `WatchlistError(message)` for a duplicate, a ticker not on the watchlist, or a bad ticker format
- `app/services/chat_store.py`: `save_message(role: str, content: str, actions: dict | None) -> None` and `recent_messages(limit: int) -> list[dict]`

Chat turns each `TradeError` or `WatchlistError` into `status: "failed"` with `error` set to the exception message. LLM / Chat owns both chat routes (`POST /api/chat` and `GET /api/chat/history`).

Known issue for the Backend API agent: `create_stream_router` in `backend/app/market/stream.py` registers its route on a module-level router, so calling it twice registers the route twice. Call it once at startup.

### Coordination

Agents coordinate only through files in `planning/`:

- **`planning/STATUS.md`** — one row per agent: status (to do, in progress, done) and a one-line note. Each agent updates its own row when it starts and finishes.
- **`planning/CHANGE_REQUESTS.md`** — where an agent proposes a change to this plan or to another agent's files: what, why, and who is affected. The user decides and updates `PLAN.md`.
- **`planning/<AGENT>_SUMMARY.md`** — written by each agent when it finishes, in the style of `MARKET_DATA_SUMMARY.md`: what was built, how to use it, tests, open issues. Detailed working notes move to `planning/archive/`.

### Definition of Done

An agent's part is done when:
- Its unit tests pass and its linter is clean
- Its endpoints or UI match Section 8 exactly
- Its summary doc is written and its row in `STATUS.md` says done
- Any change it needed from another agent is either made or recorded in `CHANGE_REQUESTS.md`
