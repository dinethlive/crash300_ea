//+------------------------------------------------------------------+
//|                                                    Dashboard.mqh |
//|  On-chart comment dashboard for Crash300 EA                      |
//+------------------------------------------------------------------+
#ifndef __DASHBOARD_MQH__
#define __DASHBOARD_MQH__

struct SignalStats
  {
   long   signals_fired;       // entry condition matched
   long   entries_taken;       // OpenBuy returned true
   long   blocked_spread;
   long   blocked_time;
   long   blocked_open_pos;
   long   blocked_risk;
   long   blocked_stops;
   long   blocked_other;
  };

class CDashboard
  {
private:
   string            m_ea_name;
   string            m_version;

public:
                     CDashboard(void) : m_ea_name("Crash 300 EA"), m_version("v1.0") {}

   void              Configure(const string ea_name, const string version)
     {
      m_ea_name = ea_name;
      m_version = version;
     }

   void              Render(const string regime_str,
                            int    bars_since_spike,
                            int    open_trades,
                            double day_pnl,
                            double session_pnl,
                            double live_winrate,
                            int    live_trade_count,
                            double kelly_lot,
                            int    spread_points,
                            int    max_spread_points,
                            const string time_filter_str,
                            bool   ea_active,
                            bool   halted,
                            bool   daily_blocked,
                            const SignalStats &stats,
                            int    mart_step,
                            int    mart_max_steps,
                            double mart_next_mult,
                            double mart_accum_loss,
                            double mart_recovered)
     {
      string spread_tag = (spread_points <= max_spread_points) ? "OK" : "WIDE";
      string status_tag = halted         ? "HALTED"
                        : daily_blocked  ? "BLOCKED(DAY)"
                        : ea_active      ? "ACTIVE"
                                         : "INACTIVE";

      string wr = (live_trade_count > 0)
                     ? StringFormat("%.1f%% (%d trades)", 100.0 * live_winrate, live_trade_count)
                     : "n/a";

      string txt = StringFormat(
         "%s — %s\n"
         "Regime: %s\n"
         "Last spike: %d bars ago\n"
         "Open trades: %d\n"
         "Today P&L: %+.2f USD\n"
         "Session P&L: %+.2f USD\n"
         "Win rate (live): %s\n"
         "Kelly lot: %.2f\n"
         "Spread: %d pts (%s / max %d)\n"
         "Time filter: %s\n"
         "Signals: fired=%d taken=%d\n"
         "Blocked: spread=%d time=%d open=%d risk=%d stops=%d other=%d\n"
         "Martingale: step %d/%d  next x%.2f  loss=%.2f  recovered=%.2f\n"
         "EA status: %s",
         m_ea_name, m_version,
         regime_str,
         bars_since_spike,
         open_trades,
         day_pnl,
         session_pnl,
         wr,
         kelly_lot,
         spread_points, spread_tag, max_spread_points,
         time_filter_str,
         (int)stats.signals_fired, (int)stats.entries_taken,
         (int)stats.blocked_spread, (int)stats.blocked_time,
         (int)stats.blocked_open_pos, (int)stats.blocked_risk,
         (int)stats.blocked_stops, (int)stats.blocked_other,
         mart_step, mart_max_steps, mart_next_mult, mart_accum_loss, mart_recovered,
         status_tag);

      Comment(txt);
     }

   void              Clear(void)
     {
      Comment("");
     }
  };

#endif // __DASHBOARD_MQH__
