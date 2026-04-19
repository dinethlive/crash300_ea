# Crash 300 EA (C300_JDM_v1)

A MetaTrader 5 expert advisor for the Deriv "Crash 300 Index" synthetic, modelling the symbol as a jump-diffusion process and trading the post-spike drift.

## Symbol Model

Crash 300 is a synthetic index that drifts upward continuously and jumps downward at random intervals (mean one spike per 300 ticks). This gives it two distinct regimes:

- **Cluster regime**: a spike just fired, more spikes may follow within a short window.
- **Recovery regime**: drift phase, the price grinds upward until the next spike.

The EA treats spikes as the only meaningful event and ignores everything that looks like noise around them.

## Strategy

1. Detect a confirmed spike on M1 (open-to-low drop above threshold).
2. Wait for the cluster window to expire, then enter LONG on the first non-spike bull candle within N bars.
3. Exit on TP, SL, time limit, or the next spike (whichever comes first).
4. Size with fractional Kelly using a calibrated win-rate, capped by free margin.
5. On a loss, escalate the next lot via a bounded martingale to recover the drawdown.

The thesis is simple: after a spike, the probability of another spike in the next few bars is low and the drift is the dominant force. Long entries during that window have a high base rate of small wins, occasionally interrupted by a fresh spike that hits the SL. Position sizing and martingale recovery are tuned around that asymmetric distribution.

## Module Layout

| File | Responsibility |
|------|----------------|
| `Crash300EA.mq5` | Entry point, OnTick orchestration, input parameters |
| `RegimeDetector.mqh` | Spike classification, cluster vs recovery state machine |
| `EntrySignal.mqh` | Post-spike bull-candle entry rule |
| `ExitManager.mqh` | TP/SL placement, trailing, time exit, spike exit |
| `PositionSizer.mqh` | Fractional Kelly, fixed-risk, AUTO sizing with margin cap |
| `MartingaleManager.mqh` | Loss-streak multiplier with accumulated-loss tracking |
| `TimeFilter.mqh` | UTC-hour session filter (Tier 1, Tier 2, blocked hours) |
| `RiskGuard.mqh` | Daily loss limit, max DD halt, spread filter, equity floor |
| `Calibrator.mqh` | Offline calibration mode and live drift monitoring |
| `Dashboard.mqh` | On-chart status panel |

## Design Decisions

**Why fractional Kelly, not fixed risk.** The strategy has a high win-rate (around 94 to 95 percent calibrated) and an asymmetric R of roughly 5 to 1. Full Kelly on those numbers would size aggressively enough to blow up on the first 3-loss streak. Fractional Kelly at 10 percent keeps growth meaningful while leaving headroom for variance.

**Why martingale at 1.5x, not 2.0x.** Classic 2.0x martingale doubles capital exposure each step and is fragile on small accounts where margin runs out before the streak ends. 1.5x with a 4-step cap gives enough recovery aggression to claw back losses on the next win while surviving low-margin conditions. With a 95 percent win-rate, the probability of 5 consecutive losses is roughly 1 in 25 million, so the cap is rarely hit.

**Why AUTO sizing mode.** On a 30 USD account, Kelly-derived lots round to zero. AUTO falls back to the symbol minimum lot in that case so the EA still trades, then graduates to Kelly sizing as the account grows.

**Why a UTC time filter.** A 4-day calibration showed bull-candle quality varies sharply by UTC hour. Hours 07 to 09 and 12 produce noticeably worse outcomes (likely overlap with low-liquidity regimes on the broker's synthetic feed). The default config blocks those and allows everything else, with an optional Tier 1 only mode for the highest-quality windows.

**Why M1 only.** The spike rate (one per 300 ticks) is fast enough that higher timeframes lose the signal entirely. M1 is the slowest frame that still resolves spikes as discrete events.

**Why spike-exit mode.** Holding through a fresh spike turns a winning trade into a losing one in a single bar. Closing on the bar that prints a spike captures most of the drift and sidesteps the worst path.

**Why liberal default risk limits.** Daily loss limit and max DD halt are OFF by default because on small accounts a single martingale step can legitimately exceed a 5 percent daily threshold without the strategy being broken. Equity floor (`EQUITY_FLOOR_USD`) is the recommended hard stop instead, set as an absolute USD value below which trading halts.

## Inputs (Highlights)

- `SPIKE_THRESHOLD` (2.0): minimum open-to-low drop in price units to classify a bar as a spike.
- `ENTRY_MAX_BARS_AFTER_SPIKE` (3): how many bars after a spike are still eligible for entry.
- `TP_DISTANCE_POINTS` / `SL_DISTANCE_POINTS` (15000 / 3000): take-profit and stop-loss in points.
- `KELLY_FRACTION` (0.10): fraction of full Kelly to risk.
- `MARTINGALE_MULTIPLIER` / `MARTINGALE_MAX_STEPS` (1.5 / 4): loss-recovery escalation.
- `MAX_SPREAD_POINTS` (2500): skip entries when spread is wider than this.
- `EQUITY_FLOOR_USD` (0): hard halt floor, set to e.g. 30 on a 100 USD account.

Full input list with grouping is in `Crash300EA.mq5`.

## Installation

1. Copy this folder into `MQL5/Experts/` of your MetaTrader 5 data folder.
2. Open `Crash300EA.mq5` in MetaEditor and compile.
3. Attach to a "Crash 300 Index" M1 chart on Deriv.
4. Verify the dashboard shows live spread under the configured maximum and trading is enabled.

## Calibration

Set `CALIBRATION_MODE = true` and run on historical data to print spike statistics, hour-of-day bull scores, and the calibrated win-rate. Use the output to tune `SPIKE_THRESHOLD`, `CALIBRATED_WINRATE`, and time-filter tiers, then disable the flag for live trading.

## Disclaimer

This is a research project on a synthetic instrument with idealised statistics. Real broker conditions (slippage, requote, weekend gaps, spread blowout during news on the underlying feed) can deviate from calibration assumptions. Use a demo account first and size accordingly.
