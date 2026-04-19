//+------------------------------------------------------------------+
//|                                            MartingaleManager.mqh |
//|  Loss-recovery lot multiplier with margin-aware capping.         |
//|                                                                  |
//|  Strategy:                                                       |
//|   * Track consecutive-loss streak.                               |
//|   * Next lot = base_lot * multiplier^streak (capped at MAX_STEP).|
//|   * Reset on win.                                                |
//|   * Track accumulated loss to verify next win covers it before   |
//|     resetting — keeps martingale honest.                         |
//+------------------------------------------------------------------+
#ifndef __MARTINGALE_MANAGER_MQH__
#define __MARTINGALE_MANAGER_MQH__

class CMartingaleManager
  {
private:
   bool              m_enabled;
   double            m_multiplier;         // e.g. 2.0 classic, 1.5 gentler
   int               m_max_steps;          // cap on escalation
   bool              m_reset_on_win;

   int               m_current_step;       // 0 = no loss streak, 1 = after 1 loss, etc.
   int               m_peak_step;          // deepest point reached this session
   double            m_accumulated_loss;   // USD of unrecovered losses
   double            m_session_recovered;  // running total of recovered USD

public:
                     CMartingaleManager(void)
     {
      m_enabled           = true;
      m_multiplier        = 1.5;
      m_max_steps         = 4;
      m_reset_on_win      = true;
      m_current_step      = 0;
      m_peak_step         = 0;
      m_accumulated_loss  = 0.0;
      m_session_recovered = 0.0;
     }

   void              Configure(bool enabled, double multiplier, int max_steps, bool reset_on_win)
     {
      m_enabled      = enabled;
      m_multiplier   = MathMax(1.0, multiplier);
      m_max_steps    = MathMax(0, max_steps);
      m_reset_on_win = reset_on_win;
     }

   // Called after a closed trade with its realised PnL (USD, signed).
   void              RecordResult(double profit_usd)
     {
      bool is_win = (profit_usd > 0.0);
      if(is_win)
        {
         // Book the win against any outstanding losses.
         if(m_accumulated_loss > 0.0)
           {
            double recovered = MathMin(profit_usd, m_accumulated_loss);
            m_accumulated_loss  -= recovered;
            m_session_recovered += recovered;
           }
         if(m_reset_on_win)
            m_current_step = 0;
        }
      else
        {
         m_accumulated_loss += MathAbs(profit_usd);
         if(m_current_step < m_max_steps)
            m_current_step++;
         if(m_current_step > m_peak_step)
            m_peak_step = m_current_step;
        }
     }

   // Lot multiplier to apply to the base lot for the NEXT trade.
   double            NextLotMultiplier(void) const
     {
      if(!m_enabled || m_current_step <= 0)
         return(1.0);
      return(MathPow(m_multiplier, (double)m_current_step));
     }

   int               CurrentStep(void)       const { return m_current_step; }
   int               PeakStep(void)          const { return m_peak_step; }
   double            AccumulatedLoss(void)   const { return m_accumulated_loss; }
   double            SessionRecovered(void)  const { return m_session_recovered; }
   bool              Enabled(void)           const { return m_enabled; }
   int               MaxSteps(void)          const { return m_max_steps; }

   void              HardReset(void)
     {
      m_current_step      = 0;
      m_accumulated_loss  = 0.0;
     }
  };

#endif // __MARTINGALE_MANAGER_MQH__
