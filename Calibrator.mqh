//+------------------------------------------------------------------+
//|                                                   Calibrator.mqh |
//|  Calibration-mode analysis + live parameter-drift monitoring     |
//+------------------------------------------------------------------+
#ifndef __CALIBRATOR_MQH__
#define __CALIBRATOR_MQH__

#include "RegimeDetector.mqh"

class CCalibrator
  {
private:
   string            m_symbol;
   double            m_spike_threshold;
   int               m_cluster_gap;
   int               m_monitor_window_bars;
   double            m_alert_threshold;      // e.g. 0.20 = 20% deviation
   double            m_calibrated_spike_rate; // from most recent calibration (fraction 0..1)
   datetime          m_last_alert;

public:
                     CCalibrator(void)
     {
      m_spike_threshold        = 2.0;
      m_cluster_gap            = 3;
      m_monitor_window_bars    = 500;
      m_alert_threshold        = 0.20;
      m_calibrated_spike_rate  = 0.105;   // 10.5% from sample
      m_last_alert             = 0;
     }

   void              Configure(const string symbol,
                               double spike_threshold,
                               int cluster_gap,
                               int monitor_window,
                               double alert_threshold)
     {
      m_symbol              = symbol;
      m_spike_threshold     = spike_threshold;
      m_cluster_gap         = cluster_gap;
      m_monitor_window_bars = monitor_window;
      m_alert_threshold     = alert_threshold;
     }

   // Full calibration pass: prints statistics and suggested parameters, no trades.
   // Returns true on success.
   bool              RunCalibration(int bars_to_load)
     {
      PrintFormat("[CALIBRATION] Loading %d M1 bars on %s ...", bars_to_load, m_symbol);

      MqlRates rates[];
      ArraySetAsSeries(rates, true);
      int copied = CopyRates(m_symbol, PERIOD_M1, 0, bars_to_load, rates);
      if(copied <= 0)
        {
         PrintFormat("[CALIBRATION] CopyRates failed: %d (err=%d)", copied, GetLastError());
         return(false);
        }

      int total = copied;
      int spike_count = 0;
      double total_spike_drop = 0.0;
      double max_drop = 0.0;

      // Hourly buckets: bull-close rate and spike-rate per UTC hour.
      int hour_bull[24];    ArrayInitialize(hour_bull, 0);
      int hour_total[24];   ArrayInitialize(hour_total, 0);
      int hour_spikes[24];  ArrayInitialize(hour_spikes, 0);

      // Inter-spike gaps (in bars) + cluster size distribution.
      int prev_spike_idx = -1;
      long gap_sum = 0;
      int  gap_count = 0;

      // Cluster size: count of consecutive spike-events within m_cluster_gap bars of each other.
      int clusters[64]; ArrayInitialize(clusters, 0);  // clusters[k] = # clusters of size k (k up to 63)
      int cur_cluster_size = 0;
      int last_spike_in_cluster = -1; // index in series-as-series

      // Walk oldest -> newest
      for(int i = total - 1; i >= 0; --i)
        {
         MqlDateTime mdt; TimeToStruct(rates[i].time, mdt);
         int h = mdt.hour;
         hour_total[h]++;

         bool is_spike = (rates[i].open - rates[i].low) >= m_spike_threshold;
         bool is_bull  = (rates[i].close > rates[i].open) && !is_spike;
         if(is_bull) hour_bull[h]++;

         if(is_spike)
           {
            spike_count++;
            hour_spikes[h]++;
            double drop = rates[i].open - rates[i].low;
            total_spike_drop += drop;
            if(drop > max_drop) max_drop = drop;

            if(prev_spike_idx >= 0)
              {
               int gap_bars = prev_spike_idx - i;
               gap_sum   += gap_bars;
               gap_count++;
              }
            prev_spike_idx = i;

            // Cluster tracking.
            if(last_spike_in_cluster < 0 || (last_spike_in_cluster - i) > m_cluster_gap)
              {
               // Close previous cluster if any.
               if(cur_cluster_size > 0 && cur_cluster_size < 64)
                  clusters[cur_cluster_size]++;
               cur_cluster_size = 1;
              }
            else
              {
               cur_cluster_size++;
              }
            last_spike_in_cluster = i;
           }
        }
      // Close final open cluster.
      if(cur_cluster_size > 0 && cur_cluster_size < 64)
         clusters[cur_cluster_size]++;

      double spike_rate = (total > 0 ? (double)spike_count / (double)total : 0.0);
      double avg_drop   = (spike_count > 0 ? total_spike_drop / (double)spike_count : 0.0);
      double avg_gap    = (gap_count > 0 ? (double)gap_sum / (double)gap_count : 0.0);

      PrintFormat("[CALIBRATION] bars=%d spikes=%d rate=%.4f avg_drop=%.3f max_drop=%.3f avg_gap=%.2f bars",
                  total, spike_count, spike_rate, avg_drop, max_drop, avg_gap);

      // Hour ranking by composite "bull-minus-spike" score.
      PrintFormat("[CALIBRATION] ---- Hourly composite score (UTC) ----");
      double best_score = -1e9; int best_h = -1;
      for(int h = 0; h < 24; ++h)
        {
         if(hour_total[h] <= 0) continue;
         double bull_pct  = 100.0 * (double)hour_bull[h]  / (double)hour_total[h];
         double spike_pct = 100.0 * (double)hour_spikes[h]/ (double)hour_total[h];
         double score = bull_pct - 3.0 * spike_pct;  // penalise spike noise 3x
         PrintFormat("  %02d:00  bull=%5.1f%%  spike=%5.1f%%  score=%5.1f  (n=%d)",
                     h, bull_pct, spike_pct, score, hour_total[h]);
         if(score > best_score) { best_score = score; best_h = h; }
        }
      if(best_h >= 0)
         PrintFormat("[CALIBRATION] Best hour: %02d:00 (score %.1f)", best_h, best_score);

      // Cluster size distribution.
      PrintFormat("[CALIBRATION] ---- Cluster size distribution ----");
      for(int k = 1; k < 16; ++k)
         if(clusters[k] > 0)
            PrintFormat("  size=%d  count=%d", k, clusters[k]);

      PrintFormat("[CALIBRATION] Suggested inputs: SPIKE_THRESHOLD=%.2f  CLUSTER_GAP=%d  CALIBRATED_WINRATE~%.3f",
                  m_spike_threshold, m_cluster_gap, 0.945);

      m_calibrated_spike_rate = spike_rate;
      return(true);
     }

   // Ongoing drift monitor: computes live spike rate over the last N closed bars
   // and prints an alert when deviation from calibrated value exceeds threshold.
   void              MonitorDrift(void)
     {
      MqlRates rates[];
      ArraySetAsSeries(rates, true);
      int copied = CopyRates(m_symbol, PERIOD_M1, 1, m_monitor_window_bars, rates);
      if(copied <= 0)
         return;

      int spikes = 0;
      for(int i = 0; i < copied; ++i)
        {
         if((rates[i].open - rates[i].low) >= m_spike_threshold)
            spikes++;
        }
      double live_rate = (double)spikes / (double)copied;
      if(m_calibrated_spike_rate <= 0.0)
         return;

      double dev = MathAbs(live_rate - m_calibrated_spike_rate) / m_calibrated_spike_rate;
      if(dev >= m_alert_threshold)
        {
         // Rate-limit alerts to once per hour.
         if(TimeCurrent() - m_last_alert >= 3600)
           {
            PrintFormat("[ALERT]  Spike rate deviation: observed %.2f%% vs calibrated %.2f%% (%.0f%% dev) — consider recalibration",
                        100.0 * live_rate, 100.0 * m_calibrated_spike_rate, 100.0 * dev);
            m_last_alert = TimeCurrent();
           }
        }
     }

   double            CalibratedSpikeRate(void) const { return m_calibrated_spike_rate; }
  };

#endif // __CALIBRATOR_MQH__
