//+------------------------------------------------------------------+
//|                                                PositionSizer.mqh |
//|  Kelly-criterion and fixed-risk position sizing                  |
//+------------------------------------------------------------------+
#ifndef __POSITION_SIZER_MQH__
#define __POSITION_SIZER_MQH__

enum ENUM_SIZING_MODE
  {
   SIZING_AUTO      = 0,  // Pick MIN_LOT if account can't afford Kelly, else Kelly
   SIZING_KELLY     = 1,  // Full Kelly sizing with margin cap
   SIZING_MIN_LOT   = 2,  // Always the symbol minimum lot (martingale on top)
   SIZING_FIXED     = 3   // Use FIXED_LOT_SIZE as base
  };

class CPositionSizer
  {
private:
   // Calibration constants (from 4-day sample).
   // Adaptive logic updates m_live_winrate; average win/loss (and thus R) stay fixed.
   double            m_avg_win;          // 2.71 units
   double            m_avg_loss;         // 0.52 units

   // Configuration from inputs
   bool              m_use_fixed_risk;
   double            m_fixed_risk_pct;
   double            m_kelly_fraction;
   bool              m_adaptive;
   int               m_adaptive_window;
   int               m_min_trades_adaptive;
   double            m_calibrated_winrate;
   ENUM_SIZING_MODE  m_mode;
   double            m_fixed_lot;

   // Rolling win history (1 = win, 0 = loss)
   int               m_history[1024];
   int               m_history_count;    // total trades recorded
   int               m_history_head;     // next write index

   // Symbol state
   string            m_symbol;
   double            m_tick_value;
   double            m_tick_size;
   double            m_point;
   double            m_volume_min;
   double            m_volume_max;
   double            m_volume_step;

public:
                     CPositionSizer(void)
     {
      m_avg_win              = 2.71;
      m_avg_loss             = 0.52;
      m_use_fixed_risk       = false;
      m_fixed_risk_pct       = 1.0;
      m_kelly_fraction       = 0.25;
      m_adaptive             = true;
      m_adaptive_window      = 50;
      m_min_trades_adaptive  = 20;
      m_calibrated_winrate   = 0.945;
      m_history_count        = 0;
      m_history_head         = 0;
      m_mode                 = SIZING_AUTO;
      m_fixed_lot            = 0.50;
      ArrayInitialize(m_history, 0);
     }

   void              Configure(const string symbol,
                               ENUM_SIZING_MODE mode,
                               double fixed_lot,
                               bool use_fixed_risk,
                               double fixed_risk_pct,
                               double kelly_fraction,
                               bool adaptive,
                               int adaptive_window,
                               int min_trades_adaptive,
                               double calibrated_winrate)
     {
      m_symbol               = symbol;
      m_mode                 = mode;
      m_fixed_lot            = fixed_lot;
      m_use_fixed_risk       = use_fixed_risk;
      m_fixed_risk_pct       = fixed_risk_pct;
      m_kelly_fraction       = kelly_fraction;
      m_adaptive             = adaptive;
      m_adaptive_window      = MathMin(1024, adaptive_window);
      m_min_trades_adaptive  = min_trades_adaptive;
      m_calibrated_winrate   = calibrated_winrate;

      m_tick_value   = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_VALUE);
      m_tick_size    = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_SIZE);
      m_point        = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
      m_volume_min   = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);
      m_volume_max   = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MAX);
      m_volume_step  = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_STEP);
     }

   void              RecordTradeResult(bool is_win)
     {
      m_history[m_history_head] = (is_win ? 1 : 0);
      m_history_head = (m_history_head + 1) % 1024;
      if(m_history_count < 1024)
         m_history_count++;
     }

   int               LiveTradeCount(void) const { return m_history_count; }

   double            LiveWinRate(void) const
     {
      int window = MathMin(m_history_count, m_adaptive_window);
      if(window <= 0)
         return(0.0);
      int wins = 0;
      // Walk backwards from head across `window` slots.
      for(int i = 1; i <= window; i++)
        {
         int idx = (m_history_head - i + 1024) % 1024;
         if(m_history[idx] == 1)
            wins++;
        }
      return((double)wins / (double)window);
     }

   double            EffectiveWinRate(void) const
     {
      if(m_adaptive && m_history_count >= m_min_trades_adaptive)
         return(LiveWinRate());
      return(m_calibrated_winrate);
     }

   double            FullKellyFraction(void) const
     {
      double W = EffectiveWinRate();
      double L = 1.0 - W;
      double R = (m_avg_loss > 0.0 ? m_avg_win / m_avg_loss : 0.0);
      if(R <= 0.0)
         return(0.0);
      double k = (W * R - L) / R;
      if(k < 0.0)
         k = 0.0;
      return(k);
     }

   // Compute the BASE lot (before martingale) per the configured sizing mode.
   double            BaseLot(double account_equity, int sl_distance_points) const
     {
      switch(m_mode)
        {
         case SIZING_MIN_LOT:
            return(m_volume_min);

         case SIZING_FIXED:
           {
            double f = m_fixed_lot;
            if(f < m_volume_min) f = m_volume_min;
            if(f > m_volume_max) f = m_volume_max;
            return(f);
           }

         case SIZING_KELLY:
         case SIZING_AUTO:
         default:
           {
            double risk_amount = (m_use_fixed_risk
                                  ? account_equity * (m_fixed_risk_pct / 100.0)
                                  : account_equity * (m_kelly_fraction * FullKellyFraction()));
            if(risk_amount <= 0.0)
               return(m_volume_min);

            double risk_per_lot = (m_tick_size > 0.0
                                   ? (double)sl_distance_points * m_point / m_tick_size * m_tick_value
                                   : 0.0);
            if(risk_per_lot <= 0.0)
               return(m_volume_min);

            double lot = risk_amount / risk_per_lot;

            // In AUTO mode: if Kelly produces <= min lot on tiny accounts, use min lot.
            if(m_mode == SIZING_AUTO && lot < m_volume_min)
               return(m_volume_min);

            return(lot);
           }
        }
     }

   // Final lot: base * martingale_multiplier, capped by symbol + margin.
   // Returns 0 if even the minimum lot is unaffordable.
   double            CalculateLot(double account_equity,
                                  int    sl_distance_points,
                                  double margin_safety,
                                  double martingale_multiplier)
     {
      if(account_equity <= 0.0 || sl_distance_points <= 0)
         return(0.0);

      double base_lot = BaseLot(account_equity, sl_distance_points);
      double raw_lot  = base_lot * MathMax(1.0, martingale_multiplier);

      // --- Margin-affordable ceiling.
      if(margin_safety <= 0.0 || margin_safety > 1.0) margin_safety = 0.50;
      double lot_cap_by_margin = m_volume_max;
      double ask = SymbolInfoDouble(m_symbol, SYMBOL_ASK);
      if(ask <= 0.0)
         ask = SymbolInfoDouble(m_symbol, SYMBOL_BID);
      if(ask > 0.0)
        {
         double margin_per_lot = 0.0;
         if(OrderCalcMargin(ORDER_TYPE_BUY, m_symbol, 1.0, ask, margin_per_lot)
            && margin_per_lot > 0.0)
           {
            double free_margin = AccountInfoDouble(ACCOUNT_MARGIN_FREE);
            double affordable  = (free_margin * margin_safety) / margin_per_lot;
            if(affordable > 0.0)
               lot_cap_by_margin = affordable;
           }
        }

      double lot = MathMin(raw_lot, lot_cap_by_margin);

      // Apply symbol limits + step rounding.
      lot = MathMax(m_volume_min, lot);
      lot = MathMin(m_volume_max, lot);
      if(m_volume_step > 0.0)
         lot = MathFloor(lot / m_volume_step) * m_volume_step;
      lot = NormalizeDouble(lot, 2);
      if(lot < m_volume_min)
         lot = m_volume_min;

      // Final affordability check.
      // NOTE: if we've already floored to the symbol minimum, the user can't
      // go smaller — so we only reject when the min lot literally won't fit
      // at all (95% of free margin). This lets small accounts still trade
      // even when the nominal margin-safety would otherwise block them.
      if(ask > 0.0)
        {
         double margin_required = 0.0;
         if(OrderCalcMargin(ORDER_TYPE_BUY, m_symbol, lot, ask, margin_required))
           {
            double free_margin = AccountInfoDouble(ACCOUNT_MARGIN_FREE);
            bool at_min = (lot <= m_volume_min + 1e-9);
            double threshold = at_min ? free_margin * 0.95 : free_margin * margin_safety;
            if(margin_required > threshold)
               return(0.0);
           }
        }

      return(lot);
     }

   // Diagnostic helper — returns a short description of the most recent sizing.
   string            SizingDiagnostic(double account_equity, int sl_distance_points,
                                      double martingale_multiplier) const
     {
      double base_lot = BaseLot(account_equity, sl_distance_points);
      return(StringFormat("mode=%d base=%.2f mart=%.2f W=%.3f fullK=%.3f",
                          (int)m_mode, base_lot, martingale_multiplier,
                          EffectiveWinRate(), FullKellyFraction()));
     }

   double            VolumeMin(void)  const { return m_volume_min; }
   double            VolumeMax(void)  const { return m_volume_max; }
   double            VolumeStep(void) const { return m_volume_step; }
  };

#endif // __POSITION_SIZER_MQH__
