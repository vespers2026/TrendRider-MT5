# TrendRider v3 — MetaTrader 5 Expert Advisor (MQL5)

An automated trading bot (Expert Advisor) for MetaTrader 5, focused on gold (XAUUSD) scalping and breakout trading. Built and iterated by **Newton Bundi** (Nairobi, Kenya), using AI coding tools (Claude Code) for research, debugging, refactoring and documentation.

> ⚠️ **For education and demo testing only.** This is not financial advice. The bot ships with `InpDemoOnly = true` and refuses to trade live accounts unless you change that yourself.

## What it does

TrendRider combines five selectable entry strategies with a strong layer of **"when not to trade"** controls, based on a research review of gold scalping evidence (costs, sessions, news and volatility matter more than entry signals).

**Strategies** (`InpStrategy`)
- Trend following — EMA cross + RSI trigger
- Channel breakout — Donchian channel
- Mean reversion — Bollinger Bands + RSI
- Scalping — EMA 9/21 pullback with higher-timeframe (H1 EMA50) trend filter
- Asian range breakout — range built 03:00–08:00 server time, traded into London

**Filters and execution controls**
- Session windows in GMT with automatic DST handling (London open, London–New York overlap)
- Rollover block, Friday cut-off and Monday-open skip
- High-impact USD news blackout using the MT5 economic calendar
- Cost control: blocks a trade if spread + commission exceed a % of the stop distance
- Volatility-regime gates (ATR based)
- Stops measured from the actual fill price

**Risk management**
- Risk per signal as % of equity, also used as a cap on total open risk
- Risk-capped position stacking (limited adds only after price moves in favour)
- Cost-aware breakeven and once-per-bar ATR trailing stop
- Max drawdown kill switch, max losing trades per day, max trades per day

**Validation and logging**
- Random-entry baseline mode (same exits, random entries) to check whether a strategy beats chance
- Every fill written to `MQL5\Files\TrendRider_trades.csv` for analysis

## Files

| File | Purpose |
|---|---|
| `TrendRider.mq5` | Full EA source code |
| `presets/TR_trend.set` | Strategy Tester preset — trend following |
| `presets/TR_breakout.set` | Strategy Tester preset — channel breakout |
| `presets/TR_meanrev.set` | Strategy Tester preset — mean reversion |

## How to run it

1. Copy `TrendRider.mq5` into your MetaTrader 5 data folder under `MQL5\Experts\`.
2. Open it in **MetaEditor** and press **Compile** (F7).
3. In MetaTrader 5, open the **Strategy Tester**, pick `TrendRider`, symbol `XAUUSD`, timeframe M5.
4. Load a preset from `presets/` (Inputs tab → right-click → Load) and run the test using real ticks.
5. Only after testing, attach it to a **demo** account chart.

## Skills shown

MQL5 · MetaTrader 5 · algorithmic trading logic · risk management · backtesting and validation · CSV logging · AI-assisted development (Claude Code)

## Contact

Newton Bundi — bundinewton909@gmail.com
