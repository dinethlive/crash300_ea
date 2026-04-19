//+------------------------------------------------------------------+
//|                                                  Crash300EA.mq5  |
//|          Crash 300 Index Jump-Diffusion EA  (C300_JDM_v1)        |
//|                                                                  |
//|   Strategy:                                                       |
//|     * Wait for a confirmed crash spike on M1.                     |
//|     * Enter LONG on the first non-spike bull candle after it.     |
//|     * Size with fractional Kelly (or fixed risk).                 |
//|     * Exit on TP, SL, time limit, or next spike.                  |
//|   Designed for broker symbol: "Crash 300 Index" (Deriv synthetic).|
//+------------------------------------------------------------------+
#property copyright "Crash300 EA"
#property version   "1.00"
#property strict
#property description "Crash 300 jump-diffusion EA — post-spike drift buy with Kelly sizing"

#include "RegimeDetector.mqh"
#include "EntrySignal.mqh"
#include "ExitManager.mqh"
#include "PositionSizer.mqh"
#include "MartingaleManager.mqh"
#include "TimeFilter.mqh"
#include "RiskGuard.mqh"
#include "Calibrator.mqh"
#include "Dashboard.mqh"

//==================================================================
// INPUT PARAMETERS  (mirrors requirements doc section 12)
//==================================================================

// ── SPIKE DETECTION ────────────────────────────────────────────────
input group                       "=== Spike Detection ==="
input double SPIKE_THRESHOLD      = 2.0;    // Min price drop (units) to classify spike
input int    CLUSTER_GAP          = 3;      // Bars within which spikes = cluster

// ── ENTRY ──────────────────────────────────────────────────────────
input group                       "=== Entry ==="
input bool   USE_TIME_FILTER      = true;
input bool   TIER1_ONLY           = false;
input bool   BLOCK_WORST_HOURS    = true;
input int    MAX_OPEN_TRADES      = 1;
input int    ENTRY_MAX_BARS_AFTER_SPIKE = 3;   // Enter on first bull non-spike within N bars of a spike (1 = strictest)

// ── EXIT ───────────────────────────────────────────────────────────
input group                       "=== Exit ==="
input int    TP_DISTANCE_POINTS   = 15000;  // 15.0 price units
input int    SL_DISTANCE_POINTS   = 3000;   // 3.0 price units
input int    MAX_HOLD_BARS        = 15;
input bool   SPIKE_EXIT_MODE      = true;
input bool   USE_TRAILING         = false;
input int    TRAIL_START_POINTS   = 5000;
input int    TRAIL_DISTANCE_POINTS= 2000;

// ── POSITION SIZING ────────────────────────────────────────────────
input group                       "=== Position Sizing ==="
input ENUM_SIZING_MODE SIZING_MODE = SIZING_AUTO;  // AUTO picks MIN_LOT on tiny accounts, Kelly when affordable
input double FIXED_LOT_SIZE        = 0.50;         // Used only when SIZING_MODE = SIZING_FIXED
input bool   USE_FIXED_RISK        = false;
input double FIXED_RISK_PCT        = 1.0;
input double KELLY_FRACTION        = 0.10;   // 10% of full Kelly
input double MARGIN_SAFETY         = 0.50;   // Max fraction of free margin per trade
input bool   ADAPTIVE_WINRATE      = true;
input int    ADAPTIVE_WINDOW       = 50;
input int    MIN_TRADES_ADAPTIVE   = 20;
input double CALIBRATED_WINRATE    = 0.945;

// ── MARTINGALE RECOVERY ────────────────────────────────────────────
input group                       "=== Martingale (loss recovery) ==="
input bool   USE_MARTINGALE        = true;
input double MARTINGALE_MULTIPLIER = 1.5;    // 1.5 is safer than 2.0 and survives low-margin symbols
input int    MARTINGALE_MAX_STEPS  = 4;      // cap escalation; with 97% wins, P(5 losses) ~ 1 in 25M
input bool   MARTINGALE_RESET_WIN  = true;

// ── RISK MANAGEMENT ────────────────────────────────────────────────
input group                       "=== Risk Management ==="
input bool   USE_DAILY_LOSS_LIMIT = false;   // OFF by default — on small accounts, one trade can exceed the %
input double DAILY_LOSS_LIMIT_PCT = 30.0;    // Raised from 5% — set to 5.0 and USE_DAILY_LOSS_LIMIT=true for a conservative account
input bool   USE_MAX_DD_HALT      = false;   // OFF by default — prevents mid-trade halts on volatile symbols
input double MAX_DD_PCT           = 50.0;    // Raised from 15% — with margin-heavy positions, equity swings are normal
input int    MAX_SPREAD_POINTS    = 2500;   // 2.5 price units — post-spike spread widens; 800 is too tight on Deriv
input double EQUITY_FLOOR_USD     = 0.0;    // Hard halt below this absolute equity (0 disables). Set e.g. 30 for a 100 USD account.

// ── CALIBRATION & MONITORING ───────────────────────────────────────
input group                       "=== Calibration & Monitoring ==="
input bool   CALIBRATION_MODE     = false;
input int    CALIBRATION_BARS     = 5000;
input bool   PARAMETER_MONITOR    = true;
input int    MONITOR_WINDOW_BARS  = 500;
input double SPIKE_RATE_ALERT_THRESH = 0.20;

// ── GENERAL ────────────────────────────────────────────────────────
input group                       "=== General ==="
input int    MAGIC_NUMBER         = 300001;
input string EA_COMMENT           = "C300_JDM_v1";
input bool   RESTART_AFTER_HALT   = false;   // Set true once, after manual inspection, to clear halt

//==================================================================
// GLOBAL STATE
//==================================================================
CRegimeDetector    g_regime;
CEntrySignal       g_entry;
CExitManager       g_exit;
CPositionSizer     g_sizer;
CMartingaleManager g_mart;
CTimeFilter        g_timefilter;
CRiskGuard         g_risk;
CCalibrator        g_cal;
CDashboard         g_dash;
SignalStats        g_stats = {0,0,0,0,0,0,0,0};

// Bar-close detection
datetime         g_last_bar_time = 0;

// Session P&L tracking (from EA start)
double           g_session_start_equity = 0.0;

// Tracks whether the most recent closed M1 bar was itself a spike
// (so ManageOpenPosition can trigger SPIKE_EXIT exactly once)
bool             g_fresh_spike_this_close = false;

// For adaptive win-rate updates: last seen position ticket while open.
ulong            g_open_ticket_tracked = 0;
double           g_open_entry_price    = 0.0;
datetime         g_open_entry_time     = 0;

// Dashboard refresh throttling
datetime         g_last_dash_time = 0;

// Drift monitor throttling
datetime         g_last_monitor_time = 0;

//==================================================================
// HELPER: record last closed trade into position sizer for Kelly.
// Walks recent deals for this magic; records any that haven't been
// accounted for yet.
//==================================================================
datetime g_last_processed_deal_time = 0;

void RecordClosedTradesForAdaptive()
  {
   // Pull deal history from last processed time forward.
   datetime from = (g_last_processed_deal_time > 0) ? g_last_processed_deal_time : TimeCurrent() - 7*24*3600;
   datetime to   = TimeCurrent() + 1;
   if(!HistorySelect(from, to))
      return;

   int total = HistoryDealsTotal();
   if(total <= 0)
      return;

   double running_profit_by_ticket = 0.0;
   ulong  last_ticket              = 0;

   // Iterate deals in order; whenever we see an OUT deal that closes a position
   // (DEAL_ENTRY_OUT), compute position pnl and record win/loss.
   for(int i = 0; i < total; ++i)
     {
      ulong deal_ticket = HistoryDealGetTicket(i);
      if(deal_ticket == 0) continue;

      long magic = (long)HistoryDealGetInteger(deal_ticket, DEAL_MAGIC);
      if(magic != MAGIC_NUMBER) continue;

      string sym = HistoryDealGetString(deal_ticket, DEAL_SYMBOL);
      if(sym != _Symbol) continue;

      datetime dtime = (datetime)HistoryDealGetInteger(deal_ticket, DEAL_TIME);
      if(dtime <= g_last_processed_deal_time) continue;

      long entry_type = HistoryDealGetInteger(deal_ticket, DEAL_ENTRY);
      if(entry_type == DEAL_ENTRY_OUT || entry_type == DEAL_ENTRY_OUT_BY)
        {
         double profit = HistoryDealGetDouble(deal_ticket, DEAL_PROFIT)
                       + HistoryDealGetDouble(deal_ticket, DEAL_SWAP)
                       + HistoryDealGetDouble(deal_ticket, DEAL_COMMISSION);
         bool is_win = (profit > 0.0);
         g_sizer.RecordTradeResult(is_win);
         g_mart.RecordResult(profit);
         PrintFormat("[DEAL]   pnl=%+.2f  mart_step=%d  accum_loss=%.2f  recovered=%.2f",
                     profit, g_mart.CurrentStep(),
                     g_mart.AccumulatedLoss(), g_mart.SessionRecovered());
         g_last_processed_deal_time = dtime;
        }
      else
        {
         // IN or IN/OUT: just advance the watermark to avoid re-walking forever.
         if(dtime > g_last_processed_deal_time)
            g_last_processed_deal_time = dtime;
        }
     }
  }

//==================================================================
// OnInit
//==================================================================
int OnInit()
  {
   // --- Sanity checks on inputs.
   long stops_level = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   if(SL_DISTANCE_POINTS < stops_level + 100)
     {
      PrintFormat("[INIT] SL_DISTANCE_POINTS=%d is too tight vs stops level=%d. Need >= %d.",
                  SL_DISTANCE_POINTS, (int)stops_level, (int)stops_level + 100);
      Alert("SL_DISTANCE_POINTS too tight — adjust and restart.");
      return(INIT_PARAMETERS_INCORRECT);
     }
   if(TP_DISTANCE_POINTS < stops_level + 100)
     {
      PrintFormat("[INIT] TP_DISTANCE_POINTS=%d is too tight vs stops level=%d. Need >= %d.",
                  TP_DISTANCE_POINTS, (int)stops_level, (int)stops_level + 100);
      return(INIT_PARAMETERS_INCORRECT);
     }
   if(KELLY_FRACTION <= 0.0 || KELLY_FRACTION > 1.0)
     {
      Print("[INIT] KELLY_FRACTION must be in (0, 1].");
      return(INIT_PARAMETERS_INCORRECT);
     }

   // --- Configure modules.
   g_regime.Configure(SPIKE_THRESHOLD, CLUSTER_GAP);
   g_entry.Configure(SPIKE_THRESHOLD, ENTRY_MAX_BARS_AFTER_SPIKE);

   g_exit.Configure(_Symbol, MAGIC_NUMBER,
                    TP_DISTANCE_POINTS, SL_DISTANCE_POINTS, MAX_HOLD_BARS,
                    SPIKE_EXIT_MODE, USE_TRAILING,
                    TRAIL_START_POINTS, TRAIL_DISTANCE_POINTS);

   g_sizer.Configure(_Symbol, SIZING_MODE, FIXED_LOT_SIZE,
                     USE_FIXED_RISK, FIXED_RISK_PCT, KELLY_FRACTION,
                     ADAPTIVE_WINRATE, ADAPTIVE_WINDOW, MIN_TRADES_ADAPTIVE,
                     CALIBRATED_WINRATE);

   g_mart.Configure(USE_MARTINGALE, MARTINGALE_MULTIPLIER,
                    MARTINGALE_MAX_STEPS, MARTINGALE_RESET_WIN);

   g_timefilter.Configure(USE_TIME_FILTER, TIER1_ONLY, BLOCK_WORST_HOURS);

   g_risk.Configure(_Symbol, MAGIC_NUMBER,
                    USE_DAILY_LOSS_LIMIT, DAILY_LOSS_LIMIT_PCT,
                    USE_MAX_DD_HALT, MAX_DD_PCT,
                    MAX_SPREAD_POINTS, EQUITY_FLOOR_USD);

   g_cal.Configure(_Symbol, SPIKE_THRESHOLD, CLUSTER_GAP,
                   MONITOR_WINDOW_BARS, SPIKE_RATE_ALERT_THRESH);

   g_dash.Configure("Crash 300 EA", "v1.0");

   g_session_start_equity = AccountInfoDouble(ACCOUNT_EQUITY);

   // Manual restart after halt: clear halt explicitly.
   if(RESTART_AFTER_HALT)
     {
      g_risk.ClearHalt();
      Print("[INIT] RESTART_AFTER_HALT set — halt flag cleared.");
     }

   // Seed regime from last two completed bars so we don't enter blind.
   MqlRates seed[];
   ArraySetAsSeries(seed, true);
   if(CopyRates(_Symbol, PERIOD_M1, 1, CLUSTER_GAP + 5, seed) > 0)
     {
      // Feed oldest -> newest
      int n = ArraySize(seed);
      for(int i = n - 1; i >= 0; --i)
         g_regime.OnBarClose(seed[i]);
      g_last_bar_time = seed[0].time;
     }

   if(CALIBRATION_MODE)
     {
      Print("[INIT] CALIBRATION_MODE enabled — running analysis, no trades will be placed.");
      g_cal.RunCalibration(CALIBRATION_BARS);
     }
   else
     {
      long live_spread = 0;
      SymbolInfoInteger(_Symbol, SYMBOL_SPREAD, live_spread);
      double vol_min = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
      double vol_max = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
      double pt      = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
      PrintFormat("[INIT] Crash300 EA on %s  magic=%d  stops_level=%d pts  live_spread=%d pts  point=%.5f  vol=[%.2f..%.2f]",
                  _Symbol, MAGIC_NUMBER, (int)stops_level,
                  (int)live_spread, pt, vol_min, vol_max);
      PrintFormat("[INIT] Entry window: up to %d bars after spike. SL=%d pts TP=%d pts MAX_SPREAD=%d pts",
                  ENTRY_MAX_BARS_AFTER_SPIKE, SL_DISTANCE_POINTS, TP_DISTANCE_POINTS, MAX_SPREAD_POINTS);
      if((int)live_spread > MAX_SPREAD_POINTS)
         PrintFormat("[WARN] Baseline spread (%d) already exceeds MAX_SPREAD_POINTS (%d). Raise the input or no trades will fire.",
                     (int)live_spread, MAX_SPREAD_POINTS);
     }

   // Replay recent history into the Kelly sizer so adaptive mode has context.
   RecordClosedTradesForAdaptive();

   return(INIT_SUCCEEDED);
  }

//==================================================================
// OnDeinit
//==================================================================
void OnDeinit(const int reason)
  {
   g_dash.Clear();
   PrintFormat("[DEINIT] reason=%d", reason);
  }

//==================================================================
// Bar-close handler — runs logic that only needs to fire once per M1 close.
//==================================================================
void HandleBarClose()
  {
   // Pull the just-closed bar (shift 1).
   MqlRates r[];
   ArraySetAsSeries(r, true);
   if(CopyRates(_Symbol, PERIOD_M1, 1, 2, r) < 1)
      return;

   MqlRates closed = r[0];

   // Only act when this is a bar we haven't seen yet.
   if(closed.time <= g_last_bar_time)
      return;
   g_last_bar_time = closed.time;

   // Run regime update.
   g_regime.OnBarClose(closed);
   g_fresh_spike_this_close = g_regime.CurrentBarIsSpike();

   // Drift monitor at a low cadence.
   if(PARAMETER_MONITOR && (TimeCurrent() - g_last_monitor_time >= 300))
     {
      g_cal.MonitorDrift();
      g_last_monitor_time = TimeCurrent();
     }

   // --- Entry evaluation (only when not in calibration mode).
   if(CALIBRATION_MODE) return;

   // Signal check — widened window: any bull non-spike within N bars of a spike.
   if(!g_entry.IsEntrySignal(g_regime.Regime(), g_regime.BarsSinceSpike(), closed))
      return;

   g_stats.signals_fired++;

   if(!g_risk.EntriesAllowed())
     {
      g_stats.blocked_risk++;
      PrintFormat("[SKIP] Entry signal but entries disabled (halt=%s daily=%s).",
                  g_risk.IsHalted() ? "Y" : "N",
                  g_risk.IsDailyBlocked() ? "Y" : "N");
      return;
     }

   // Max open-trades rule.
   if(MAX_OPEN_TRADES <= 0 || g_exit.HasOpenPosition())
     {
      g_stats.blocked_open_pos++;
      return;
     }

   // Time filter (UTC hour).
   if(!g_timefilter.IsAllowed(TimeGMT()))
     {
      g_stats.blocked_time++;
      Print("[SKIP] Entry signal but time filter blocks this hour.");
      return;
     }

   // Spread filter.
   if(!g_risk.IsSpreadOk())
     {
      g_stats.blocked_spread++;
      PrintFormat("[SKIP] Entry signal but spread %d pts > max %d.",
                  g_risk.CurrentSpreadPoints(), MAX_SPREAD_POINTS);
      return;
     }

   // SL/TP sanity vs stops level (already checked at init, re-check in case of broker change).
   if(SL_DISTANCE_POINTS < g_exit.MinSafeStopsPoints() ||
      TP_DISTANCE_POINTS < g_exit.MinSafeStopsPoints())
     {
      g_stats.blocked_stops++;
      Print("[SKIP] SL/TP too tight vs stops level.");
      return;
     }

   double equity   = AccountInfoDouble(ACCOUNT_EQUITY);
   double mart_mul = g_mart.NextLotMultiplier();
   double lots     = g_sizer.CalculateLot(equity, SL_DISTANCE_POINTS, MARGIN_SAFETY, mart_mul);

   if(lots <= 0.0)
     {
      g_stats.blocked_other++;
      PrintFormat("[SKIP] Sizer refused — insufficient free margin. equity=%.2f free=%.2f  %s",
                  equity, AccountInfoDouble(ACCOUNT_MARGIN_FREE),
                  g_sizer.SizingDiagnostic(equity, SL_DISTANCE_POINTS, mart_mul));
      return;
     }

   string comment = StringFormat("%s|r=%s|bss=%d|m=%d(x%.2f)",
                                 EA_COMMENT,
                                 g_regime.RegimeString(),
                                 g_regime.BarsSinceSpike(),
                                 g_mart.CurrentStep(), mart_mul);
   PrintFormat("[SIZE]  lot=%.2f  %s  free=%.2f  accum_loss=%.2f",
               lots,
               g_sizer.SizingDiagnostic(equity, SL_DISTANCE_POINTS, mart_mul),
               AccountInfoDouble(ACCOUNT_MARGIN_FREE),
               g_mart.AccumulatedLoss());
   if(g_exit.OpenBuy(lots, comment))
      g_stats.entries_taken++;
   else
      g_stats.blocked_other++;
  }

//==================================================================
// OnTick
//==================================================================
void OnTick()
  {
   // --- Risk guards (daily/HWM/halt) update every tick.
   g_risk.Update();

   if(g_risk.IsHalted() && !RESTART_AFTER_HALT)
     {
      // Keep dashboard updated so the user can see HALTED state.
      RenderDashboard();
      return;
     }

   // --- Detect new M1 bar close.
   datetime curr_bar_open = iTime(_Symbol, PERIOD_M1, 0);
   static datetime last_seen_bar0 = 0;
   bool new_bar = (curr_bar_open != 0 && curr_bar_open != last_seen_bar0);
   if(new_bar)
     {
      last_seen_bar0 = curr_bar_open;
      HandleBarClose();
     }

   // --- Manage open position (trailing / time / spike-exit on each tick).
   g_exit.ManageOpenPosition(g_fresh_spike_this_close);
   // Consume the spike-this-close flag once it's been handled.
   if(g_fresh_spike_this_close && !g_exit.HasOpenPosition())
      g_fresh_spike_this_close = false;

   // --- Sync closed trades into Kelly sizer when position count drops.
   static int last_position_count = 0;
   int cur_count = g_exit.HasOpenPosition() ? 1 : 0;
   if(cur_count < last_position_count)
      RecordClosedTradesForAdaptive();
   last_position_count = cur_count;

   // --- Dashboard (~1s cadence).
   if(TimeCurrent() - g_last_dash_time >= 1)
     {
      RenderDashboard();
      g_last_dash_time = TimeCurrent();
     }
  }

//==================================================================
// Dashboard render
//==================================================================
void RenderDashboard()
  {
   double equity = AccountInfoDouble(ACCOUNT_EQUITY);
   double session_pnl = equity - g_session_start_equity;
   double day_pnl     = g_risk.DailyPnL();

   long spr = 0;
   SymbolInfoInteger(_Symbol, SYMBOL_SPREAD, spr);

   double mart_mul  = g_mart.NextLotMultiplier();
   double kelly_lot = g_sizer.CalculateLot(equity, SL_DISTANCE_POINTS, MARGIN_SAFETY, mart_mul);

   bool has_open = g_exit.HasOpenPosition();

   g_dash.Render(g_regime.RegimeString(),
                 g_regime.BarsSinceSpike(),
                 has_open ? 1 : 0,
                 day_pnl,
                 session_pnl,
                 g_sizer.LiveWinRate(),
                 g_sizer.LiveTradeCount(),
                 kelly_lot,
                 (int)spr,
                 MAX_SPREAD_POINTS,
                 g_timefilter.Describe(TimeGMT()),
                 !CALIBRATION_MODE,
                 g_risk.IsHalted(),
                 g_risk.IsDailyBlocked(),
                 g_stats,
                 g_mart.CurrentStep(),
                 g_mart.MaxSteps(),
                 mart_mul,
                 g_mart.AccumulatedLoss(),
                 g_mart.SessionRecovered());
  }

//==================================================================
// OnTradeTransaction — keep adaptive win-rate in sync promptly.
//==================================================================
void OnTradeTransaction(const MqlTradeTransaction& trans,
                        const MqlTradeRequest&     request,
                        const MqlTradeResult&      result)
  {
   if(trans.type == TRADE_TRANSACTION_DEAL_ADD)
      RecordClosedTradesForAdaptive();
  }
//+------------------------------------------------------------------+
