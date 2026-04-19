//+------------------------------------------------------------------+
//|                                                    RiskGuard.mqh |
//|  Daily-loss, max-drawdown, spread, and swap-rollover guards      |
//+------------------------------------------------------------------+
#ifndef __RISK_GUARD_MQH__
#define __RISK_GUARD_MQH__

class CRiskGuard
  {
private:
   // Configuration
   bool              m_use_daily_loss_limit;
   double            m_daily_loss_limit_pct;
   bool              m_use_max_dd_halt;
   double            m_max_dd_pct;
   int               m_max_spread_points;
   double            m_equity_floor_usd;  // absolute halt line

   // Runtime state
   string            m_symbol;
   string            m_hwm_key;
   string            m_day_key;
   string            m_daystart_key;
   datetime          m_current_day;      // midnight-UTC of tracked day
   double            m_day_start_equity;
   double            m_high_water_mark;
   bool              m_halted;           // permanent EA-halt flag
   bool              m_daily_blocked;    // blocked for the rest of today

   static datetime   UtcMidnight(datetime t)
     {
      MqlDateTime mdt;
      TimeToStruct(t, mdt);
      mdt.hour = 0; mdt.min = 0; mdt.sec = 0;
      return(StructToTime(mdt));
     }

public:
                     CRiskGuard(void)
     {
      m_use_daily_loss_limit = true;
      m_daily_loss_limit_pct = 5.0;
      m_use_max_dd_halt      = true;
      m_max_dd_pct           = 15.0;
      m_max_spread_points    = 800;
      m_equity_floor_usd     = 0.0;
      m_day_start_equity     = 0.0;
      m_high_water_mark      = 0.0;
      m_current_day          = 0;
      m_halted               = false;
      m_daily_blocked        = false;
     }

   void              Configure(const string symbol,
                               int magic,
                               bool use_daily, double daily_pct,
                               bool use_dd, double dd_pct,
                               int max_spread_points,
                               double equity_floor_usd)
     {
      m_symbol               = symbol;
      m_use_daily_loss_limit = use_daily;
      m_daily_loss_limit_pct = daily_pct;
      m_use_max_dd_halt      = use_dd;
      m_max_dd_pct           = dd_pct;
      m_max_spread_points    = max_spread_points;
      m_equity_floor_usd     = equity_floor_usd;

      m_hwm_key      = StringFormat("C300EA_%d_HWM",      magic);
      m_day_key      = StringFormat("C300EA_%d_DAY",      magic);
      m_daystart_key = StringFormat("C300EA_%d_DAYSTART", magic);

      double current_equity = AccountInfoDouble(ACCOUNT_EQUITY);

      // Restore HWM from global var if available.
      if(GlobalVariableCheck(m_hwm_key))
         m_high_water_mark = GlobalVariableGet(m_hwm_key);
      else
         m_high_water_mark = current_equity;

      if(m_high_water_mark < current_equity)
         m_high_water_mark = current_equity;

      // Restore day state.
      datetime today = UtcMidnight(TimeGMT());
      datetime stored_day = (datetime)(GlobalVariableCheck(m_day_key) ? GlobalVariableGet(m_day_key) : 0);

      if(stored_day == today && GlobalVariableCheck(m_daystart_key))
        {
         m_current_day      = today;
         m_day_start_equity = GlobalVariableGet(m_daystart_key);
        }
      else
        {
         m_current_day      = today;
         m_day_start_equity = current_equity;
         GlobalVariableSet(m_day_key,      (double)today);
         GlobalVariableSet(m_daystart_key, m_day_start_equity);
        }

      GlobalVariableSet(m_hwm_key, m_high_water_mark);
     }

   // Called every tick. Updates HWM, rolls day boundaries, evaluates halts.
   // Halts use BALANCE (realized P&L only) — floating mark-to-market on an
   // open position no longer trips the guard on volatile symbols.
   void              Update(void)
     {
      if(m_halted)
         return;

      double eq = AccountInfoDouble(ACCOUNT_BALANCE);  // balance for halt math

      // Roll the day at UTC midnight.
      datetime today = UtcMidnight(TimeGMT());
      if(today != m_current_day)
        {
         m_current_day      = today;
         m_day_start_equity = eq;
         m_daily_blocked    = false;
         GlobalVariableSet(m_day_key,      (double)today);
         GlobalVariableSet(m_daystart_key, m_day_start_equity);
        }

      // Update HWM.
      if(eq > m_high_water_mark)
        {
         m_high_water_mark = eq;
         GlobalVariableSet(m_hwm_key, m_high_water_mark);
        }

      // Daily loss limit.
      if(m_use_daily_loss_limit && !m_daily_blocked && m_day_start_equity > 0.0)
        {
         double dd_pct = (m_day_start_equity - eq) / m_day_start_equity * 100.0;
         if(dd_pct >= m_daily_loss_limit_pct)
           {
            m_daily_blocked = true;
            PrintFormat("[RISK] Daily loss limit breached: %.2f%% >= %.2f%%. Entries blocked until UTC midnight.",
                        dd_pct, m_daily_loss_limit_pct);
           }
        }

      // Max drawdown halt.
      if(m_use_max_dd_halt && m_high_water_mark > 0.0)
        {
         double hwm_dd = (m_high_water_mark - eq) / m_high_water_mark * 100.0;
         if(hwm_dd >= m_max_dd_pct)
           {
            m_halted = true;
            PrintFormat("[HALT] Max drawdown %.2f%% >= %.2f%% of HWM %.2f. EA halted.",
                        hwm_dd, m_max_dd_pct, m_high_water_mark);
           }
        }

      // Absolute equity floor — more useful than % on small accounts.
      if(m_equity_floor_usd > 0.0 && eq <= m_equity_floor_usd)
        {
         m_halted = true;
         PrintFormat("[HALT] Equity %.2f <= floor %.2f USD. EA halted.",
                     eq, m_equity_floor_usd);
        }
     }

   bool              IsSpreadOk(void) const
     {
      long spr = 0;
      if(!SymbolInfoInteger(m_symbol, SYMBOL_SPREAD, spr))
         return(true); // if unknown, permit
      return((int)spr <= m_max_spread_points);
     }

   int               CurrentSpreadPoints(void) const
     {
      long spr = 0;
      SymbolInfoInteger(m_symbol, SYMBOL_SPREAD, spr);
      return((int)spr);
     }

   bool              EntriesAllowed(void) const
     {
      if(m_halted)         return(false);
      if(m_daily_blocked)  return(false);
      return(true);
     }

   bool              IsHalted(void)       const { return m_halted; }
   bool              IsDailyBlocked(void) const { return m_daily_blocked; }
   double            HighWaterMark(void)  const { return m_high_water_mark; }
   double            DayStartEquity(void) const { return m_day_start_equity; }

   double            DailyPnL(void) const
     {
      // Displayed P&L uses live equity so the dashboard reflects floating too.
      return(AccountInfoDouble(ACCOUNT_EQUITY) - m_day_start_equity);
     }

   // Manual reset for explicit restart after halt.
   void              ClearHalt(void) { m_halted = false; }
  };

#endif // __RISK_GUARD_MQH__
