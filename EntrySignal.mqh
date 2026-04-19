//+------------------------------------------------------------------+
//|                                                  EntrySignal.mqh |
//|  Post-spike drift buy entry signal evaluation                    |
//+------------------------------------------------------------------+
#ifndef __ENTRY_SIGNAL_MQH__
#define __ENTRY_SIGNAL_MQH__

#include "RegimeDetector.mqh"

class CEntrySignal
  {
private:
   double            m_spike_threshold;
   int               m_max_bars_after_spike;

public:
                     CEntrySignal(void)
     : m_spike_threshold(2.0),
       m_max_bars_after_spike(1) {}

   void              Configure(double spike_threshold, int max_bars_after_spike)
     {
      m_spike_threshold      = spike_threshold;
      m_max_bars_after_spike = MathMax(1, max_bars_after_spike);
     }

   // Evaluate the bar-close entry signal.
   //   regime            — current regime AFTER applying bar-close update
   //   bars_since_spike  — 0 if just-closed bar IS a spike; 1 if closed bar is first after a spike, etc.
   //   current_bar       — the just-closed bar (must be non-spike bull candle)
   bool              IsEntrySignal(const ENUM_REGIME regime,
                                   const int bars_since_spike,
                                   const MqlRates &current_bar) const
     {
      if(regime != REGIME_RECOVERY)
         return(false);

      // We want to enter within N bars after a spike (minimum 1, i.e. the
      // candle immediately following the spike). bars_since_spike == 0 would
      // mean the current bar IS the spike — never enter on that bar.
      if(bars_since_spike < 1 || bars_since_spike > m_max_bars_after_spike)
         return(false);

      // Current bar must be bullish AND not itself a spike.
      double drop = current_bar.open - current_bar.low;
      if(drop >= m_spike_threshold)
         return(false);

      if(current_bar.close <= current_bar.open)
         return(false);

      return(true);
     }
  };

#endif // __ENTRY_SIGNAL_MQH__
