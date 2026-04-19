//+------------------------------------------------------------------+
//|                                                   TimeFilter.mqh |
//|  UTC-hour session filter based on 4-day composite bull score     |
//+------------------------------------------------------------------+
#ifndef __TIME_FILTER_MQH__
#define __TIME_FILTER_MQH__

class CTimeFilter
  {
private:
   bool              m_use_filter;
   bool              m_tier1_only;
   bool              m_block_worst;

   // Tier 1 — highest quality windows (UTC hour ranges, half-open [from, to))
   static bool       IsTier1Hour(int h)
     {
      // 20:00–21:00, 11:00–12:00, 03:00–04:00
      return(h == 20 || h == 11 || h == 3);
     }
   static bool       IsTier2Hour(int h)
     {
      // 06:00–07:00, 15:00–16:00, 04:00–05:00
      return(h == 6 || h == 15 || h == 4);
     }
   static bool       IsWorstHour(int h)
     {
      // 07:00–09:00  (worst — 07:00–08:00 + 08:00–09:00)
      // 12:00–13:00
      return(h == 7 || h == 8 || h == 12);
     }

public:
                     CTimeFilter(void) : m_use_filter(true),
                                         m_tier1_only(false),
                                         m_block_worst(true) {}

   void              Configure(bool use_filter, bool tier1_only, bool block_worst)
     {
      m_use_filter  = use_filter;
      m_tier1_only  = tier1_only;
      m_block_worst = block_worst;
     }

   bool              IsAllowed(datetime t_server) const
     {
      if(!m_use_filter)
         return(true);

      // Convert server time → UTC using TimeGMT() offset reference is caller's.
      // Caller is expected to pass TimeGMT() directly.
      MqlDateTime mdt;
      TimeToStruct(t_server, mdt);
      int h = mdt.hour;

      if(m_block_worst && IsWorstHour(h))
         return(false);

      if(m_tier1_only)
         return(IsTier1Hour(h));

      // Default policy: allow all hours not explicitly blocked.
      return(true);
     }

   string            Describe(datetime t_utc) const
     {
      MqlDateTime mdt;
      TimeToStruct(t_utc, mdt);
      int h = mdt.hour;

      if(!m_use_filter)
         return("OFF");
      if(m_block_worst && IsWorstHour(h))
         return("BLOCKED");
      if(IsTier1Hour(h))
         return("ALLOWED(T1)");
      if(IsTier2Hour(h))
         return("ALLOWED(T2)");
      if(m_tier1_only)
         return("BLOCKED(T1only)");
      return("ALLOWED");
     }
  };

#endif // __TIME_FILTER_MQH__
