//+------------------------------------------------------------------+
//|                                              RegimeDetector.mqh  |
//|  Spike detection & cluster regime state machine for Crash 300    |
//+------------------------------------------------------------------+
#ifndef __REGIME_DETECTOR_MQH__
#define __REGIME_DETECTOR_MQH__

enum ENUM_REGIME
  {
   REGIME_CLUSTER  = 0,   // spike just fired — wait
   REGIME_RECOVERY = 1    // drift phase — entries allowed
  };

class CRegimeDetector
  {
private:
   double            m_spike_threshold;
   int               m_cluster_gap;
   ENUM_REGIME       m_regime;
   datetime          m_last_spike_time;
   int               m_bars_since_spike;
   int               m_confirmation_count;
   bool              m_prev_was_spike;
   bool              m_current_bar_is_spike;
   double            m_last_spike_drop;

public:
                     CRegimeDetector(void) { Reset(); }

   void              Configure(double spike_threshold, int cluster_gap)
     {
      m_spike_threshold = spike_threshold;
      m_cluster_gap     = cluster_gap;
     }

   void              Reset(void)
     {
      m_regime              = REGIME_RECOVERY;
      m_last_spike_time     = 0;
      m_bars_since_spike    = 9999;
      m_confirmation_count  = 0;
      m_prev_was_spike      = false;
      m_current_bar_is_spike= false;
      m_last_spike_drop     = 0.0;
     }

   bool              IsSpike(const MqlRates &rate) const
     {
      double drop = rate.open - rate.low;
      return(drop >= m_spike_threshold);
     }

   // Called once per confirmed M1 bar close, with the CLOSED bar's rate.
   void              OnBarClose(const MqlRates &closed_bar)
     {
      m_prev_was_spike       = m_current_bar_is_spike;
      m_current_bar_is_spike = IsSpike(closed_bar);

      if(m_current_bar_is_spike)
        {
         m_last_spike_time    = closed_bar.time;
         m_last_spike_drop    = closed_bar.open - closed_bar.low;
         m_bars_since_spike   = 0;
         m_confirmation_count = 0;
         m_regime             = REGIME_CLUSTER;
         return;
        }

      m_bars_since_spike++;

      if(m_regime == REGIME_CLUSTER)
        {
         m_confirmation_count++;
         if(m_confirmation_count >= 1)
            m_regime = REGIME_RECOVERY;
        }
     }

   ENUM_REGIME       Regime(void)             const { return m_regime; }
   int               BarsSinceSpike(void)     const { return m_bars_since_spike; }
   datetime          LastSpikeTime(void)      const { return m_last_spike_time; }
   double            LastSpikeDrop(void)      const { return m_last_spike_drop; }
   bool              PreviousBarWasSpike(void)const { return m_prev_was_spike; }
   bool              CurrentBarIsSpike(void)  const { return m_current_bar_is_spike; }

   string            RegimeString(void) const
     {
      return(m_regime == REGIME_RECOVERY ? "RECOVERY" : "CLUSTER");
     }
  };

#endif // __REGIME_DETECTOR_MQH__
