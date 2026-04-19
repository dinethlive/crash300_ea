//+------------------------------------------------------------------+
//|                                                  ExitManager.mqh |
//|  SL/TP, trailing stop, time-based exit, and spike-exit logic     |
//+------------------------------------------------------------------+
#ifndef __EXIT_MANAGER_MQH__
#define __EXIT_MANAGER_MQH__

#include <Trade/Trade.mqh>
#include <Trade/PositionInfo.mqh>

class CExitManager
  {
private:
   string            m_symbol;
   int               m_magic;

   int               m_tp_points;
   int               m_sl_points;
   int               m_max_hold_bars;
   bool              m_spike_exit;
   bool              m_use_trailing;
   int               m_trail_start_points;
   int               m_trail_distance_points;

   CTrade            m_trade;
   CPositionInfo     m_pos;

   double            m_point;
   long              m_stops_level_points;

public:
                     CExitManager(void)
     {
      m_tp_points              = 15000;
      m_sl_points              = 3000;
      m_max_hold_bars          = 15;
      m_spike_exit             = true;
      m_use_trailing           = false;
      m_trail_start_points     = 5000;
      m_trail_distance_points  = 2000;
      m_point                  = 0.0;
      m_stops_level_points     = 0;
     }

   void              Configure(const string symbol,
                               int magic,
                               int tp_points, int sl_points, int max_hold_bars,
                               bool spike_exit, bool use_trailing,
                               int trail_start_points, int trail_distance_points)
     {
      m_symbol                 = symbol;
      m_magic                  = magic;
      m_tp_points              = tp_points;
      m_sl_points              = sl_points;
      m_max_hold_bars          = max_hold_bars;
      m_spike_exit             = spike_exit;
      m_use_trailing           = use_trailing;
      m_trail_start_points     = trail_start_points;
      m_trail_distance_points  = trail_distance_points;

      m_trade.SetExpertMagicNumber(m_magic);
      m_trade.SetTypeFillingBySymbol(m_symbol);
      m_trade.SetMarginMode();
      m_trade.SetDeviationInPoints(20);

      m_point              = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
      m_stops_level_points = SymbolInfoInteger(m_symbol, SYMBOL_TRADE_STOPS_LEVEL);
     }

   int               StopsLevelPoints(void) const { return (int)m_stops_level_points; }
   double            Point(void)            const { return m_point; }

   // Minimum allowed SL distance in points with a small safety buffer.
   int               MinSafeStopsPoints(void) const
     {
      return((int)m_stops_level_points + 100);
     }

   // Helper: do we have an open position in this symbol matching the magic?
   bool              HasOpenPosition(void)
     {
      for(int i = PositionsTotal() - 1; i >= 0; --i)
        {
         if(!m_pos.SelectByIndex(i))
            continue;
         if(m_pos.Symbol() == m_symbol && m_pos.Magic() == m_magic)
            return(true);
        }
      return(false);
     }

   ulong             OpenPositionTicket(void)
     {
      for(int i = PositionsTotal() - 1; i >= 0; --i)
        {
         if(!m_pos.SelectByIndex(i))
            continue;
         if(m_pos.Symbol() == m_symbol && m_pos.Magic() == m_magic)
            return(m_pos.Ticket());
        }
      return(0);
     }

   datetime          OpenPositionTime(void)
     {
      for(int i = PositionsTotal() - 1; i >= 0; --i)
        {
         if(!m_pos.SelectByIndex(i))
            continue;
         if(m_pos.Symbol() == m_symbol && m_pos.Magic() == m_magic)
            return((datetime)m_pos.Time());
        }
      return(0);
     }

   // Place a BUY order with SL/TP respecting the stops level.
   bool              OpenBuy(double lots, const string comment)
     {
      if(lots <= 0.0)
         return(false);

      double ask = SymbolInfoDouble(m_symbol, SYMBOL_ASK);
      double bid = SymbolInfoDouble(m_symbol, SYMBOL_BID);
      if(ask <= 0.0 || bid <= 0.0)
         return(false);

      int min_stops = MinSafeStopsPoints();
      int sl_use    = MathMax(m_sl_points, min_stops);
      int tp_use    = MathMax(m_tp_points, min_stops);

      int digits = (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS);
      double sl_price = NormalizeDouble(ask - sl_use * m_point, digits);
      double tp_price = NormalizeDouble(ask + tp_use * m_point, digits);

      bool ok = m_trade.Buy(lots, m_symbol, 0.0, sl_price, tp_price, comment);
      if(!ok)
        {
         PrintFormat("[ENTRY-FAIL] Buy failed: retcode=%d (%s) lots=%.2f ask=%.3f sl=%.3f tp=%.3f",
                     m_trade.ResultRetcode(), m_trade.ResultRetcodeDescription(),
                     lots, ask, sl_price, tp_price);
         return(false);
        }
      PrintFormat("[ENTRY]  BUY %.2f lots @ %.3f | SL %.3f | TP %.3f | %s",
                  lots, ask, sl_price, tp_price, comment);
      return(true);
     }

   bool              CloseOpenPosition(const string reason)
     {
      ulong ticket = OpenPositionTicket();
      if(ticket == 0)
         return(false);

      if(!m_pos.SelectByTicket(ticket))
         return(false);

      double open_price  = m_pos.PriceOpen();
      double close_price = (m_pos.PositionType() == POSITION_TYPE_BUY)
                           ? SymbolInfoDouble(m_symbol, SYMBOL_BID)
                           : SymbolInfoDouble(m_symbol, SYMBOL_ASK);
      double profit      = m_pos.Profit();
      int    hold_bars   = (int)((TimeCurrent() - (datetime)m_pos.Time()) / 60);

      bool ok = m_trade.PositionClose(ticket);
      if(!ok)
        {
         PrintFormat("[EXIT-FAIL] Close failed: retcode=%d (%s)",
                     m_trade.ResultRetcode(), m_trade.ResultRetcodeDescription());
         return(false);
        }
      PrintFormat("[EXIT]   CLOSE @ %.3f | PnL: %+.2f USD | Reason: %s | Hold: %d bars",
                  close_price, profit, reason, hold_bars);
      return(true);
     }

   // Manage the one live position (called on tick).
   //   current_bar_is_spike — set true by caller on the tick where a new M1 bar closed AS a spike.
   //                          This is how SPIKE_EXIT fires the moment the new spike is confirmed.
   void              ManageOpenPosition(bool current_bar_is_spike)
     {
      if(!HasOpenPosition())
         return;

      // --- Spike exit: a new spike was confirmed on the most recent bar close.
      if(m_spike_exit && current_bar_is_spike)
        {
         CloseOpenPosition("SPIKE_EXIT");
         return;
        }

      // Re-select position for subsequent checks.
      ulong ticket = OpenPositionTicket();
      if(ticket == 0 || !m_pos.SelectByTicket(ticket))
         return;

      // --- Time-based exit.
      datetime opened = (datetime)m_pos.Time();
      int bars_held = (int)((TimeCurrent() - opened) / 60);
      if(bars_held >= m_max_hold_bars)
        {
         CloseOpenPosition("TIME_EXIT");
         return;
        }

      // --- Trailing stop.
      if(m_use_trailing && m_pos.PositionType() == POSITION_TYPE_BUY)
        {
         double bid = SymbolInfoDouble(m_symbol, SYMBOL_BID);
         double entry = m_pos.PriceOpen();
         double profit_points = (bid - entry) / m_point;
         if(profit_points >= (double)m_trail_start_points)
           {
            int digits = (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS);
            double new_sl = NormalizeDouble(bid - m_trail_distance_points * m_point, digits);

            // Enforce stops-level distance from current bid.
            double min_distance = MinSafeStopsPoints() * m_point;
            if(bid - new_sl < min_distance)
               new_sl = NormalizeDouble(bid - min_distance, digits);

            // Only move SL forward.
            double cur_sl = m_pos.StopLoss();
            if(new_sl > cur_sl + m_point) // meaningful move
              {
               double tp = m_pos.TakeProfit();
               if(!m_trade.PositionModify(ticket, new_sl, tp))
                 {
                  PrintFormat("[TRAIL-FAIL] Modify failed: retcode=%d (%s)",
                              m_trade.ResultRetcode(), m_trade.ResultRetcodeDescription());
                 }
               else
                 {
                  PrintFormat("[TRAIL]  SL -> %.3f @ bid %.3f", new_sl, bid);
                 }
              }
           }
        }
     }
  };

#endif // __EXIT_MANAGER_MQH__
