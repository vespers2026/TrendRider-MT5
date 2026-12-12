//+------------------------------------------------------------------+
//|                                                  TrendRider.mq5  |
//|  Version 3 — built on the "Gold scalping strategies for MT5"     |
//|  research: session & news filters, adaptive spread/cost control, |
//|  volatility-regime gates, fill-based stops, risk-capped stacking,|
//|  cost-aware breakeven, once-per-bar ATR trailing, an Asian-range |
//|  breakout strategy, a random-entry baseline and trade logging.   |
//+------------------------------------------------------------------+
#property copyright   "Trend Rider"
#property version     "3.00"
#property description "Gold scalping / breakout EA with session, news, spread and volatility filters,"
#property description "risk-capped stacking, cost-aware breakeven and ATR trailing. Test on DEMO first."

#include <Trade/Trade.mqh>

//--- enums ----------------------------------------------------------
enum ENUM_TR_STRATEGY
  {
   STRATEGY_TREND    = 0, // Trend following (EMA cross + RSI trigger)
   STRATEGY_BREAKOUT = 1, // Channel breakout (Donchian)
   STRATEGY_MEANREV  = 2, // Mean reversion (Bollinger + RSI)
   STRATEGY_SCALP    = 3, // Scalping (EMA pullback)
   STRATEGY_ASIAN    = 4  // Asian range breakout (London)
  };

enum ENUM_TR_DIRECTION
  {
   DIR_LONG_ONLY  = 0, // Long (buy) only
   DIR_SHORT_ONLY = 1, // Short (sell) only
   DIR_BOTH       = 2  // Long and short
  };

//--- inputs ---------------------------------------------------------
input group "Strategy"
input ENUM_TIMEFRAMES   InpTimeframe    = PERIOD_M5;       // Signal timeframe (Current = chart's)
input ENUM_TR_STRATEGY  InpStrategy     = STRATEGY_SCALP;  // Strategy
input ENUM_TR_DIRECTION InpDirection    = DIR_BOTH;        // Trade direction
input int               InpTrendEMA     = 200;             // Trend filter EMA (0 = off)

input group "Scalping"
input int    InpScalpFastEMA     = 9;    // Scalp fast EMA (pullback line)
input int    InpScalpSlowEMA     = 21;   // Scalp slow EMA (short-term trend)
input int    InpScalpRSI         = 7;    // Scalp RSI period
input double InpScalpStopATR     = 1.5;  // Scalp stop-loss (x ATR)
input double InpScalpTPR         = 1.5;  // Take profit on the first entry position (R, 0 = off)
input double InpScalpTrailATR    = 1.0;  // Scalp trailing distance (x ATR, 0 = off)
input int    InpScalpMaxBars     = 18;   // Close scalps not yet at breakeven after this many bars (0 = off)
input ENUM_TIMEFRAMES InpHTF     = PERIOD_H1; // Higher-timeframe trend filter timeframe
input int    InpHTFEMA           = 50;   // HTF EMA (0 = off): buy only above & rising, sell only below & falling

input group "Asian range breakout"
input string InpAsiaRange        = "03:00-08:00"; // Asian range (server time)
input int    InpAsiaCloseHour    = 21;   // Close any open breakout trade at this hour (server time)
input double InpAsiaTPR          = 2.5;  // Take profit on the first entry position (R)
input double InpAsiaBER          = 1.5;  // Breakeven at this profit (R)
input double InpAsiaMinRangePct  = 0.30; // Skip day if range is smaller than this % of price
input double InpAsiaMaxRangePct  = 1.60; // Skip day if range is larger than this % of price
input double InpAsiaMaxStopPct   = 0.60; // Cap the stop at this % of price

input group "Trend / breakout / mean reversion"
input int    InpFastEMA    = 12;  // Trend: fast EMA
input int    InpSlowEMA    = 34;  // Trend: slow EMA
input int    InpRSIPeriod  = 14;  // RSI period (trend & mean reversion)
input double InpRSIEntry   = 50;  // Trend: RSI entry trigger (shorts use 100 - value)
input double InpRSIMax     = 75;  // RSI max: don't buy above / sell below 100 - value
input int    InpChannelLen = 20;  // Breakout: channel length (exit channel = half)
input int    InpBBPeriod   = 20;  // Mean reversion: Bollinger period
input double InpBBDev      = 2.0; // Mean reversion: Bollinger deviations
input double InpMRRsi      = 35;  // Mean reversion: buy below this RSI (sell above 100 - value)
input double InpStopATR    = 2.0; // Non-scalp stop-loss (x ATR)
input double InpTakeProfitR= 0.0; // Non-scalp take profit on first position (R, 0 = off)
input double InpTrailATR   = 3.0; // Non-scalp trailing distance (x ATR, 0 = off)

input group "Sessions & news (times in GMT, DST handled automatically)"
input bool   InpUseSessions      = true;                       // Scalp only in these GMT windows
input string InpSessions         = "07:00-10:00,12:30-16:30";  // London open, London–New York overlap
input string InpRolloverBlock    = "20:30-23:30";              // No new trades around the daily rollover (GMT)
input string InpFridayCutoff     = "18:00";                    // No new trades after this time on Friday (GMT)
input int    InpMondaySkipMin    = 90;   // No new trades in the first minutes of Monday (server time)
input bool   InpUseNewsFilter    = true; // Block trading around high-impact USD news (MT5 calendar)
input int    InpNewsMajorBefore  = 30;   // NFP / CPI / FOMC: minutes blocked before
input int    InpNewsMajorAfter   = 45;   // NFP / CPI / FOMC: minutes blocked after
input int    InpNewsOtherBefore  = 10;   // Other high-impact USD news: minutes before
input int    InpNewsOtherAfter   = 15;   // Other high-impact USD news: minutes after
input int    InpTesterGMTOffset  = 2;    // Strategy Tester only: broker server GMT offset (hours)

input group "Cost control"
input double InpSpreadVsMedian   = 1.5;  // Block if spread > this x its recent median (0 = off)
input double InpMaxCostPctOfStop = 12;   // Block if spread + commission > this % of the stop (0 = off)
input double InpCommissionPrice  = 0.07; // Round-turn commission + typical slippage, in price units
input double InpMinStopSpreads   = 8;    // Stop is at least this many median spreads
input int    InpMaxSpreadPoints  = 0;    // Hard spread cap in points (0 = off)

input group "Volatility regime"
input bool   InpUseVolFilter     = true; // Only trade when ATR is in a normal band
input int    InpATRPctLookback   = 500;  // Bars for the ATR percentile
input double InpATRPctMin        = 20;   // Skip when ATR is below this percentile (dead market)
input double InpATRPctMax        = 90;   // Skip when ATR is above this percentile (chaos)
input int    InpADXPeriod        = 14;   // ADX period (trend quality)
input double InpADXMin           = 20;   // Need ADX at least this for trend/scalp entries (0 = off)

input group "Position stacking (risk-capped)"
input int    InpEntryPositions   = 2;    // Positions opened on each signal (risk split between them)
input int    InpMaxAdds          = 2;    // Max adds on top of the entry (2 entry + 3 adds = 5 positions)
input double InpAdd1RiskPct      = 50;   // 1st add risk, % of the signal risk
input double InpAdd2RiskPct      = 25;   // 2nd add risk, % of the signal risk
input double InpAdd3RiskPct      = 25;   // 3rd add risk, % of the signal risk
input double InpAddEveryR        = 1.0;  // Add each time price moves this many R beyond the newest entry
input double InpBasketTPPct      = 0.0;  // Close ALL when combined profit reaches this % of balance (0 = off)

input group "Breakeven & trailing"
input double InpBreakevenR       = 1.0;  // Breakeven at this profit (R, 0 = off)
input double InpBEBufferR        = 0.05; // Breakeven = entry + costs + this many R
input double InpBEStepR          = 0.5;  // Then lock another step per step of profit (R, 0 = off)
input double InpTrailStartATR    = 1.0;  // Start trailing once profit is this many ATR (updated once per bar)

input group "Risk management"
input int    InpATRPeriod       = 14;   // ATR period
input double InpRiskPercent     = 1.0;  // Risk per signal (% of equity) — also the cap on total open risk
input double InpMaxDrawdownPct  = 25.0; // Kill switch: max drawdown from peak (%, 0 = off)
input int    InpCooldownBars    = 12;   // After a losing trade, bars before re-entering the same direction
input int    InpMaxLossesPerDay = 3;    // Stop for the day after this many losing trades (0 = off)
input int    InpMaxTradesPerDay = 30;   // Max positions opened per day, adds included (0 = no limit)

input group "Validation & logging"
input bool   InpRandomEntries    = false; // TEST ONLY: random entries with the same exits (baseline)
input double InpRandomProb       = 5;     // Random entry chance per bar (%)
input bool   InpLogTrades        = true;  // Write every fill to MQL5\Files\TrendRider_trades.csv

input group "Safety & identity"
input bool   InpDemoOnly         = true;        // Only trade on DEMO accounts
input bool   InpResetKillSwitch  = false;       // Reset kill switch & equity peak on start
input ulong  InpMagic            = 20261203;    // Magic number
input string InpComment          = "TrendRider";// Order comment

//--- globals --------------------------------------------------------
CTrade   trade;
ENUM_TIMEFRAMES g_tf = PERIOD_CURRENT;
int      hFast = INVALID_HANDLE, hSlow = INVALID_HANDLE, hTrend = INVALID_HANDLE;
int      hRSI  = INVALID_HANDLE, hATR  = INVALID_HANDLE, hBB    = INVALID_HANDLE;
int      hSFast = INVALID_HANDLE, hSSlow = INVALID_HANDLE, hHTF = INVALID_HANDLE, hADX = INVALID_HANDLE;
datetime g_lastBar = 0;
bool     g_halted  = false;
bool     g_hedging = true;
string   g_gvPeak, g_gvHalt, g_gvRisk, g_gvAsiaDay;
string   g_lastAction = "waiting for the next closed bar";
string   g_filterState = "";
string   g_signalState = "";
int      g_lossesToday = 0, g_lastLossSide = 0;
datetime g_lastLossTime = 0;

int      g_sessFrom[], g_sessTo[];
int      g_rollFrom = -1, g_rollTo = -1, g_fridayCut = -1, g_asiaFrom = 0, g_asiaTo = 0;

struct NewsWindow { datetime from, to; string name; };
NewsWindow g_news[];
datetime g_newsLoaded = 0;
bool     g_newsWarned = false;

double   g_spreads[];
int      g_spreadCount = 0, g_spreadPos = 0;
datetime g_lastSpreadSample = 0;

ulong    g_ourPositions[];

//+------------------------------------------------------------------+
//| Small helpers                                                    |
//+------------------------------------------------------------------+
double Buf(const int handle, const int buffer, const int shift)
  {
   double v[1];
   if(handle == INVALID_HANDLE || CopyBuffer(handle, buffer, shift, 1, v) != 1)
      return EMPTY_VALUE;
   return v[0];
  }

double NormalizePrice(const double price)
  {
   double tick = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tick <= 0) return NormalizeDouble(price, _Digits);
   return NormalizeDouble(MathRound(price / tick) * tick, _Digits);
  }

double MinStopDistance()
  {
   long lvl = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   long spr = SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
   return (double)(lvl + spr + 1) * _Point;
  }

bool IsScalp() { return InpStrategy == STRATEGY_SCALP; }
bool IsAsian() { return InpStrategy == STRATEGY_ASIAN; }
double StopMult()  { return IsScalp() ? InpScalpStopATR : InpStopATR; }
double TrailMult() { return IsScalp() ? InpScalpTrailATR : IsAsian() ? 0.0 : InpTrailATR; }
double FirstTPR()  { return IsScalp() ? InpScalpTPR : IsAsian() ? InpAsiaTPR : InpTakeProfitR; }
double BreakevenR(){ return IsAsian() ? InpAsiaBER : InpBreakevenR; }
int EntryCount()   { return g_hedging ? MathMax(1, InpEntryPositions) : 1; }
bool AllowLong()   { return InpDirection != DIR_SHORT_ONLY; }
bool AllowShort()  { return InpDirection != DIR_LONG_ONLY;  }

int MinuteOfDay(const datetime t) { MqlDateTime m; TimeToStruct(t, m); return m.hour * 60 + m.min; }
int DayOfWeek(const datetime t)   { MqlDateTime m; TimeToStruct(t, m); return m.day_of_week; }

datetime DayStart(const datetime t)
  {
   MqlDateTime m;
   TimeToStruct(t, m);
   m.hour = 0; m.min = 0; m.sec = 0;
   return StructToTime(m);
  }

bool InWindow(const int minute, const int from, const int to)
  {
   if(from < 0 || to < 0 || from == to) return false;
   return from < to ? (minute >= from && minute < to) : (minute >= from || minute < to);
  }

int ParseHHMM(string s)
  {
   StringTrimLeft(s); StringTrimRight(s);
   string p[];
   if(StringSplit(s, ':', p) != 2) return -1;
   int h = (int)StringToInteger(p[0]), m = (int)StringToInteger(p[1]);
   if(h < 0 || h > 23 || m < 0 || m > 59) return -1;
   return h * 60 + m;
  }

bool ParseRange(const string s, int &from, int &to)
  {
   string p[];
   if(StringSplit(s, '-', p) != 2) return false;
   from = ParseHHMM(p[0]); to = ParseHHMM(p[1]);
   return from >= 0 && to >= 0;
  }

// GMT "now", correct in live trading (DST-aware) and approximated in the tester.
datetime NowGMT()
  {
   if(MQLInfoInteger(MQL_TESTER)) return TimeCurrent() - InpTesterGMTOffset * 3600;
   return TimeGMT();
  }

bool IsNewBar()
  {
   datetime t = iTime(_Symbol, g_tf, 0);
   if(t == 0) return false;
   if(g_lastBar == 0) { g_lastBar = t; return MQLInfoInteger(MQL_TESTER) != 0; }
   if(t == g_lastBar) return false;
   g_lastBar = t;
   return true;
  }

//+------------------------------------------------------------------+
//| Spread tracking (rolling median)                                 |
//+------------------------------------------------------------------+
void SampleSpread()
  {
   datetime now = TimeCurrent();
   if(now - g_lastSpreadSample < 15) return;
   g_lastSpreadSample = now;
   int size = ArraySize(g_spreads);
   g_spreads[g_spreadPos] = (double)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
   g_spreadPos = (g_spreadPos + 1) % size;
   if(g_spreadCount < size) g_spreadCount++;
  }

double MedianSpreadPoints()
  {
   if(g_spreadCount < 20) return (double)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
   double tmp[];
   ArrayResize(tmp, g_spreadCount);
   for(int i = 0; i < g_spreadCount; i++) tmp[i] = g_spreads[i];
   ArraySort(tmp);
   return tmp[g_spreadCount / 2];
  }

//+------------------------------------------------------------------+
//| News filter (MT5 economic calendar; not available in tester)     |
//+------------------------------------------------------------------+
bool IsMajorEvent(const string name)
  {
   string n = name;
   StringToLower(n);
   return StringFind(n, "nonfarm") >= 0 || StringFind(n, "non-farm") >= 0 ||
          StringFind(n, "cpi") >= 0 || StringFind(n, "consumer price") >= 0 ||
          StringFind(n, "fomc") >= 0 || StringFind(n, "fed interest rate") >= 0 ||
          StringFind(n, "federal funds") >= 0;
  }

void LoadNews()
  {
   if(!InpUseNewsFilter) return;
   if(MQLInfoInteger(MQL_TESTER))
     {
      if(!g_newsWarned) { Print("TrendRider: economic calendar is not available in the Strategy Tester — news filter off in this test."); g_newsWarned = true; }
      return;
     }
   datetime now = TimeTradeServer();
   if(g_newsLoaded != 0 && now - g_newsLoaded < 3600) return;
   g_newsLoaded = now;
   ArrayResize(g_news, 0);
   MqlCalendarValue vals[];
   int n = CalendarValueHistory(vals, now - 3 * 3600, now + 36 * 3600, NULL, "USD");
   for(int i = 0; i < n; i++)
     {
      MqlCalendarEvent ev;
      if(!CalendarEventById(vals[i].event_id, ev) || ev.importance != CALENDAR_IMPORTANCE_HIGH) continue;
      bool major = IsMajorEvent(ev.name);
      int k = ArraySize(g_news);
      ArrayResize(g_news, k + 1);
      g_news[k].from = vals[i].time - (major ? InpNewsMajorBefore : InpNewsOtherBefore) * 60;
      g_news[k].to   = vals[i].time + (major ? InpNewsMajorAfter : InpNewsOtherAfter) * 60;
      g_news[k].name = ev.name;
     }
  }

bool InNewsBlackout(string &name)
  {
   if(!InpUseNewsFilter || MQLInfoInteger(MQL_TESTER)) return false;
   LoadNews();
   datetime now = TimeTradeServer();
   for(int i = 0; i < ArraySize(g_news); i++)
      if(now >= g_news[i].from && now <= g_news[i].to) { name = g_news[i].name; return true; }
   return false;
  }

//+------------------------------------------------------------------+
//| Our open positions                                               |
//+------------------------------------------------------------------+
struct PosInfo
  {
   ulong    ticket;
   int      side;
   double   open, sl, tp, volume, profit;
   datetime time;
   bool     isAdd;
  };

int GetMyPositions(PosInfo &list[])
  {
   ArrayResize(list, 0);
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol || (ulong)PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      int n = ArraySize(list);
      ArrayResize(list, n + 1);
      list[n].ticket = ticket;
      list[n].side   = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1;
      list[n].open   = PositionGetDouble(POSITION_PRICE_OPEN);
      list[n].sl     = PositionGetDouble(POSITION_SL);
      list[n].tp     = PositionGetDouble(POSITION_TP);
      list[n].volume = PositionGetDouble(POSITION_VOLUME);
      list[n].profit = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      list[n].time   = (datetime)PositionGetInteger(POSITION_TIME);
      list[n].isAdd  = StringFind(PositionGetString(POSITION_COMMENT), "add") >= 0;
     }
   return ArraySize(list);
  }

bool IsLocked(const PosInfo &p) { return p.sl > 0 && p.side * (p.sl - p.open) >= 0; }

double RiskDist(const double atr)
  {
   if(GlobalVariableCheck(g_gvRisk))
     {
      double r = GlobalVariableGet(g_gvRisk);
      if(r > 0) return r;
     }
   return MathMax(atr * StopMult(), MinStopDistance());
  }

// Money lost on `lots` if price goes from `from` to `to` (positive = loss).
double LossMoney(const int side, const double lots, const double from, const double to)
  {
   double p = 0;
   ENUM_ORDER_TYPE type = side > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   if(OrderCalcProfit(type, _Symbol, lots, from, to, p)) return -p;
   double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE), tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   if(tickSize <= 0) return 0;
   return side * (from - to) / tickSize * tickValue * lots;
  }

// Money at risk across all open positions if every stop is hit.
double OpenRiskMoney(PosInfo &list[])
  {
   double total = 0;
   for(int i = 0; i < ArraySize(list); i++)
     {
      if(list[i].sl <= 0) return DBL_MAX;   // a position without a stop = unlimited risk
      total += MathMax(0.0, LossMoney(list[i].side, list[i].volume, list[i].open, list[i].sl));
     }
   return total;
  }

void RememberPosition(const ulong id)
  {
   int n = ArraySize(g_ourPositions);
   if(n > 500) { ArrayRemove(g_ourPositions, 0, 100); n = ArraySize(g_ourPositions); }
   ArrayResize(g_ourPositions, n + 1);
   g_ourPositions[n] = id;
  }

bool IsOurPosition(const ulong id)
  {
   for(int i = ArraySize(g_ourPositions) - 1; i >= 0; i--) if(g_ourPositions[i] == id) return true;
   return false;
  }

//+------------------------------------------------------------------+
//| Daily statistics                                                 |
//+------------------------------------------------------------------+
int TradesToday()
  {
   if(!HistorySelect(DayStart(TimeCurrent()), TimeCurrent() + 60)) return 0;
   int n = 0;
   for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
     {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0) continue;
      if(HistoryDealGetString(d, DEAL_SYMBOL) == _Symbol && (ulong)HistoryDealGetInteger(d, DEAL_MAGIC) == InpMagic &&
         HistoryDealGetInteger(d, DEAL_ENTRY) == DEAL_ENTRY_IN)
         n++;
     }
   return n;
  }

// Today's losing trades (stacked exits within 60s count once) and the latest losing side/time.
void UpdateLossStats()
  {
   g_lossesToday = 0; g_lastLossSide = 0; g_lastLossTime = 0;
   datetime dayStart = DayStart(TimeCurrent());
   if(!HistorySelect(dayStart - 7 * 86400, TimeCurrent() + 60)) return;
   ulong ours[];
   int total = HistoryDealsTotal();
   for(int i = 0; i < total; i++)
     {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0) continue;
      if(HistoryDealGetString(d, DEAL_SYMBOL) == _Symbol && (ulong)HistoryDealGetInteger(d, DEAL_MAGIC) == InpMagic &&
         HistoryDealGetInteger(d, DEAL_ENTRY) == DEAL_ENTRY_IN)
        {
         int n = ArraySize(ours);
         ArrayResize(ours, n + 1);
         ours[n] = (ulong)HistoryDealGetInteger(d, DEAL_POSITION_ID);
        }
     }
   datetime lastCounted = 0;
   for(int i = 0; i < total; i++)
     {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0 || HistoryDealGetInteger(d, DEAL_ENTRY) != DEAL_ENTRY_OUT) continue;
      datetime dt = (datetime)HistoryDealGetInteger(d, DEAL_TIME);
      if(dt < dayStart) continue;
      ulong pid = (ulong)HistoryDealGetInteger(d, DEAL_POSITION_ID);
      bool mine = false;
      for(int k = 0; k < ArraySize(ours) && !mine; k++) mine = ours[k] == pid;
      if(!mine) continue;
      double pl = HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_SWAP) + HistoryDealGetDouble(d, DEAL_COMMISSION);
      if(pl >= 0) continue;
      if(dt - lastCounted > 60) g_lossesToday++;
      lastCounted = dt;
      if(dt >= g_lastLossTime)
        {
         g_lastLossTime = dt;
         g_lastLossSide = HistoryDealGetInteger(d, DEAL_TYPE) == DEAL_TYPE_BUY ? -1 : 1;
        }
     }
  }

bool SideCoolingDown(const int side)
  {
   if(InpCooldownBars <= 0 || g_lastLossSide != side || g_lastLossTime == 0) return false;
   if(iBarShift(_Symbol, g_tf, g_lastLossTime) < InpCooldownBars)
     {
      g_lastAction = StringFormat("%s signal skipped: cooling down after a loss", side > 0 ? "buy" : "sell");
      return true;
     }
   return false;
  }

//+------------------------------------------------------------------+
//| Filters                                                          |
//+------------------------------------------------------------------+
// Time and news rules shared by entries and adds. Returns "" when trading is allowed.
string TimeBlockReason(const bool forEntry)
  {
   datetime gmt = NowGMT();
   int gm = MinuteOfDay(gmt);
   string news = "";
   if(InNewsBlackout(news)) return "news blackout: " + news;
   if(InWindow(gm, g_rollFrom, g_rollTo)) return "rollover hours";
   if(DayOfWeek(gmt) == 5 && g_fridayCut >= 0 && gm >= g_fridayCut) return "Friday cutoff";
   datetime srv = TimeCurrent();
   if(DayOfWeek(srv) == 1 && MinuteOfDay(srv) < InpMondaySkipMin) return "Monday open";
   if(forEntry && IsScalp() && InpUseSessions && ArraySize(g_sessFrom) > 0)
     {
      bool inside = false;
      for(int i = 0; i < ArraySize(g_sessFrom) && !inside; i++) inside = InWindow(gm, g_sessFrom[i], g_sessTo[i]);
      if(!inside) return "outside trading sessions";
     }
   return "";
  }

// ATR percentile band and ADX trend-quality gate. Returns "" when the regime is tradable.
string RegimeBlockReason()
  {
   if(IsAsian()) return "";
   if(InpUseVolFilter && InpATRPctLookback >= 50)
     {
      double a[];
      int got = CopyBuffer(hATR, 0, 1, InpATRPctLookback, a);
      if(got >= 50)
        {
         double cur = a[got - 1];
         int below = 0;
         for(int i = 0; i < got; i++) if(a[i] < cur) below++;
         double pct = 100.0 * below / got;
         if(pct < InpATRPctMin) return StringFormat("market too quiet (ATR pct %.0f)", pct);
         if(pct > InpATRPctMax) return StringFormat("market too wild (ATR pct %.0f)", pct);
        }
     }
   if(InpADXMin > 0 && InpStrategy != STRATEGY_MEANREV)
     {
      double adx = Buf(hADX, 0, 1);
      if(adx != EMPTY_VALUE && adx < InpADXMin) return StringFormat("no clear trend (ADX %.0f)", adx);
     }
   return "";
  }

// Spread vs median, hard cap and cost-vs-stop check. Returns "" when costs are acceptable.
string CostBlockReason(const double stopDist)
  {
   double spr = (double)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
   double med = MedianSpreadPoints();
   if(InpMaxSpreadPoints > 0 && spr > InpMaxSpreadPoints) return StringFormat("spread %.0f above cap", spr);
   if(InpSpreadVsMedian > 0 && med > 0 && spr > med * InpSpreadVsMedian)
      return StringFormat("spread %.0f > %.1fx median %.0f", spr, InpSpreadVsMedian, med);
   if(InpMaxCostPctOfStop > 0 && stopDist > 0)
     {
      double cost = spr * _Point + InpCommissionPrice;
      if(cost > stopDist * InpMaxCostPctOfStop / 100.0)
         return StringFormat("costs %.0f%% of stop", 100.0 * cost / stopDist);
     }
   return "";
  }

bool EntryAllowed()
  {
   UpdateLossStats();
   if(InpMaxLossesPerDay > 0 && g_lossesToday >= InpMaxLossesPerDay)
     { g_filterState = StringFormat("daily loss limit (%d)", g_lossesToday); return false; }
   if(InpMaxTradesPerDay > 0 && TradesToday() >= InpMaxTradesPerDay)
     { g_filterState = "daily trade limit"; return false; }
   string r = TimeBlockReason(true);
   if(r == "") r = RegimeBlockReason();
   g_filterState = r == "" ? "ready" : r;
   return r == "";
  }

//+------------------------------------------------------------------+
//| Signals, evaluated on the last closed bar (shift 1)              |
//+------------------------------------------------------------------+
struct Signals
  {
   bool   ok;
   bool   enterLong, enterShort, exitLong, exitShort;
   double atr;
   double stopLong, stopShort;   // custom stop distances (0 = use ATR)
  };

Signals GetSignals()
  {
   Signals s;
   s.ok = false; s.enterLong = s.enterShort = s.exitLong = s.exitShort = false;
   s.stopLong = s.stopShort = 0;
   s.atr = Buf(hATR, 0, 1);
   double c1 = iClose(_Symbol, g_tf, 1);
   double r1 = Buf(hRSI, 0, 1), r2 = Buf(hRSI, 0, 2);
   if(s.atr == EMPTY_VALUE || s.atr <= 0 || c1 <= 0 || r1 == EMPTY_VALUE || r2 == EMPTY_VALUE)
      return s;

   bool upTrend = true, dnTrend = true;
   if(InpTrendEMA > 0 && !IsAsian())
     {
      double tr = Buf(hTrend, 0, 1);
      if(tr == EMPTY_VALUE) return s;
      upTrend = c1 > tr;
      dnTrend = c1 < tr;
     }

   switch(InpStrategy)
     {
      case STRATEGY_TREND:
        {
         double f = Buf(hFast, 0, 1), sl = Buf(hSlow, 0, 1);
         if(f == EMPTY_VALUE || sl == EMPTY_VALUE) return s;
         s.enterLong  = f > sl && upTrend && r2 < InpRSIEntry && r1 >= InpRSIEntry && r1 < InpRSIMax;
         s.enterShort = f < sl && dnTrend && r2 > 100 - InpRSIEntry && r1 <= 100 - InpRSIEntry && r1 > 100 - InpRSIMax;
         s.exitLong   = f < sl;
         s.exitShort  = f > sl;
         break;
        }
      case STRATEGY_BREAKOUT:
        {
         int xLen = MathMax(2, InpChannelLen / 2);
         int iHi  = iHighest(_Symbol, g_tf, MODE_HIGH, InpChannelLen, 2);
         int iLo  = iLowest(_Symbol, g_tf, MODE_LOW, InpChannelLen, 2);
         int ixHi = iHighest(_Symbol, g_tf, MODE_HIGH, xLen, 2);
         int ixLo = iLowest(_Symbol, g_tf, MODE_LOW, xLen, 2);
         if(iHi < 0 || iLo < 0 || ixHi < 0 || ixLo < 0) return s;
         s.enterLong  = c1 > iHigh(_Symbol, g_tf, iHi) && upTrend;
         s.enterShort = c1 < iLow(_Symbol, g_tf, iLo) && dnTrend;
         s.exitLong   = c1 < iLow(_Symbol, g_tf, ixLo);
         s.exitShort  = c1 > iHigh(_Symbol, g_tf, ixHi);
         break;
        }
      case STRATEGY_MEANREV:
        {
         double mid = Buf(hBB, 0, 1), up = Buf(hBB, 1, 1), dn = Buf(hBB, 2, 1);
         if(mid == EMPTY_VALUE || up == EMPTY_VALUE || dn == EMPTY_VALUE) return s;
         s.enterLong  = c1 < dn && r1 < InpMRRsi && upTrend;
         s.enterShort = c1 > up && r1 > 100 - InpMRRsi && dnTrend;
         s.exitLong   = c1 >= mid;
         s.exitShort  = c1 <= mid;
         break;
        }
      case STRATEGY_SCALP:
        {
         double f = Buf(hSFast, 0, 1), sl = Buf(hSSlow, 0, 1);
         if(f == EMPTY_VALUE || sl == EMPTY_VALUE) return s;
         double o1 = iOpen(_Symbol, g_tf, 1), h1 = iHigh(_Symbol, g_tf, 1), l1 = iLow(_Symbol, g_tf, 1);
         bool htfUp = true, htfDn = true;
         if(InpHTFEMA > 0)
           {
            double e1 = Buf(hHTF, 0, 1), e2 = Buf(hHTF, 0, 2), hc = iClose(_Symbol, InpHTF, 1);
            if(e1 == EMPTY_VALUE || e2 == EMPTY_VALUE || hc <= 0) return s;
            htfUp = hc > e1 && e1 > e2;
            htfDn = hc < e1 && e1 < e2;
           }
         s.enterLong  = htfUp && f > sl && upTrend && l1 <= f && c1 > f && c1 > o1 && r1 > 50 && r1 < InpRSIMax;
         s.enterShort = htfDn && f < sl && dnTrend && h1 >= f && c1 < f && c1 < o1 && r1 < 50 && r1 > 100 - InpRSIMax;
         s.exitLong   = f < sl;
         s.exitShort  = f > sl;
         // Which conditions agree right now (shown on the chart panel).
         {
          string h  = htfUp ? "UP" : htfDn ? "DOWN" : "mixed";
          string m5 = f > sl ? "UP" : "DOWN";
          string e2 = upTrend && !dnTrend ? "above" : dnTrend && !upTrend ? "below" : "n/a";
          int dir   = (htfUp && f > sl && upTrend) ? 1 : (htfDn && f < sl && dnTrend) ? -1 : 0;
          string setup = dir == 0 ? "trends disagree — no trade" :
                         dir > 0 ? ((l1 <= f && c1 > f && c1 > o1) ? (r1 > 50 && r1 < InpRSIMax ? "BUY setup" : "pullback ok, RSI not") : "waiting for pullback to EMA9")
                                 : ((h1 >= f && c1 < f && c1 < o1) ? (r1 < 50 && r1 > 100 - InpRSIMax ? "SELL setup" : "pullback ok, RSI not") : "waiting for pullback to EMA9");
          g_signalState = StringFormat("H1 %s | M5 EMA9/21 %s | EMA200 %s | RSI %.0f | %s", h, m5, e2, r1, setup);
         }
         break;
        }
      case STRATEGY_ASIAN:
        {
         // One trade per day: first close beyond the Asian range after it ends, before the close hour.
         datetime barT = iTime(_Symbol, g_tf, 1);
         datetime day  = DayStart(barT);
         int m = MinuteOfDay(barT);
         if(m < g_asiaTo || m >= InpAsiaCloseHour * 60) break;
         if(GlobalVariableCheck(g_gvAsiaDay) && (datetime)GlobalVariableGet(g_gvAsiaDay) == day) break;
         int sh0 = iBarShift(_Symbol, g_tf, day + g_asiaFrom * 60);
         int sh1 = iBarShift(_Symbol, g_tf, day + g_asiaTo * 60 - 1);
         if(sh0 < 0 || sh1 < 0 || sh0 < sh1) break;
         int cnt = sh0 - sh1 + 1;
         int iHi = iHighest(_Symbol, g_tf, MODE_HIGH, cnt, sh1), iLo = iLowest(_Symbol, g_tf, MODE_LOW, cnt, sh1);
         if(iHi < 0 || iLo < 0) break;
         double hi = iHigh(_Symbol, g_tf, iHi), lo = iLow(_Symbol, g_tf, iLo);
         double rangePct = (hi - lo) / c1 * 100.0;
         if(rangePct < InpAsiaMinRangePct || rangePct > InpAsiaMaxRangePct) break;
         double cap = c1 * InpAsiaMaxStopPct / 100.0;
         s.enterLong  = c1 > hi;
         s.enterShort = c1 < lo;
         s.stopLong   = MathMin(c1 - lo, cap);
         s.stopShort  = MathMin(hi - c1, cap);
         break;
        }
     }

   if(InpRandomEntries)
     {
      // Baseline test: same exits and filters, random direction and timing.
      double u = MathRand() / 32767.0;
      s.enterLong  = u < InpRandomProb / 200.0;
      s.enterShort = !s.enterLong && u < InpRandomProb / 100.0;
     }
   s.ok = true;
   return s;
  }

//+------------------------------------------------------------------+
//| Sizing and orders                                                |
//+------------------------------------------------------------------+
double CalcLots(const double stopDist, const int side, const double price, const double riskPct)
  {
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double vMin = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double vMax = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   if(step <= 0 || stopDist <= 0) return 0;
   double lossPerLot = LossMoney(side, 1.0, price, price - side * stopDist);
   if(lossPerLot <= 0) return 0;
   double lots = AccountInfoDouble(ACCOUNT_EQUITY) * riskPct / 100.0 / lossPerLot;

   double marginPerLot = 0;
   if(OrderCalcMargin(side > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, 1.0, price, marginPerLot) && marginPerLot > 0)
      lots = MathMin(lots, AccountInfoDouble(ACCOUNT_MARGIN_FREE) * 0.9 / marginPerLot);

   lots = MathFloor(lots / step) * step;
   if(lots < vMin) return 0;
   lots = MathMin(lots, vMax);
   int digits = 0;
   for(double s = step; s < 1.0 && digits < 8; s *= 10) digits++;
   return NormalizeDouble(lots, digits);
  }

void LogRow(const string kind, const int side, const double lots, const double price, const double profit,
            const double slippage, const string note)
  {
   if(!InpLogTrades) return;
   int fh = FileOpen("TrendRider_trades.csv", FILE_READ | FILE_WRITE | FILE_CSV | FILE_ANSI | FILE_SHARE_READ, ',');
   if(fh == INVALID_HANDLE) return;
   if(FileSize(fh) == 0)
      FileWrite(fh, "time", "symbol", "kind", "side", "lots", "price", "profit", "spread_pts", "median_spread_pts", "slippage", "note");
   FileSeek(fh, 0, SEEK_END);
   FileWrite(fh, TimeToString(TimeCurrent(), TIME_DATE | TIME_SECONDS), _Symbol, kind, side > 0 ? "buy" : "sell",
             DoubleToString(lots, 2), DoubleToString(price, _Digits), DoubleToString(profit, 2),
             (string)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD), DoubleToString(MedianSpreadPoints(), 0),
             DoubleToString(slippage, _Digits), note);
   FileClose(fh);
  }

// Market order, then re-anchor stop and target to the real fill price.
bool SendOrder(const int side, const double lots, const double dist, const double tpR, const string tag)
  {
   double req = side > 0 ? SymbolInfoDouble(_Symbol, SYMBOL_ASK) : SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double sl  = NormalizePrice(req - side * dist);
   double tp  = tpR > 0 ? NormalizePrice(req + side * dist * tpR) : 0.0;
   bool ok = side > 0 ? trade.Buy(lots, _Symbol, req, sl, tp, InpComment + " " + tag)
                      : trade.Sell(lots, _Symbol, req, sl, tp, InpComment + " " + tag);
   ok = ok && (trade.ResultRetcode() == TRADE_RETCODE_DONE || trade.ResultRetcode() == TRADE_RETCODE_PLACED);
   if(!ok)
     {
      g_lastAction = StringFormat("order failed: %d %s", trade.ResultRetcode(), trade.ResultRetcodeDescription());
      Print("TrendRider: ", g_lastAction);
      return false;
     }
   ulong pos = trade.ResultOrder();
   RememberPosition(pos);
   double fill = req;
   if(PositionSelectByTicket(pos))
     {
      fill = PositionGetDouble(POSITION_PRICE_OPEN);
      double nsl = NormalizePrice(fill - side * dist);
      double ntp = tpR > 0 ? NormalizePrice(fill + side * dist * tpR) : 0.0;
      if(MathAbs(nsl - sl) >= _Point || MathAbs(ntp - tp) >= _Point)
         trade.PositionModify(pos, nsl, ntp);
     }
   LogRow("open " + tag, side, lots, fill, 0, side * (fill - req), "");
   return true;
  }

double StopDistance(const int side, const Signals &s)
  {
   double custom = side > 0 ? s.stopLong : s.stopShort;
   double dist = custom > 0 ? custom : s.atr * StopMult();
   return MathMax(dist, MathMax(InpMinStopSpreads * MedianSpreadPoints() * _Point, MinStopDistance()));
  }

void OpenEntry(const int side, const Signals &s)
  {
   double dist = StopDistance(side, s);
   string cost = CostBlockReason(dist);
   if(cost != "") { g_lastAction = "signal skipped: " + cost; return; }
   double price = side > 0 ? SymbolInfoDouble(_Symbol, SYMBOL_ASK) : SymbolInfoDouble(_Symbol, SYMBOL_BID);
   int    n     = EntryCount();
   double lots  = CalcLots(dist, side, price, InpRiskPercent / n);
   if(lots <= 0)
     {
      n = 1;
      lots = CalcLots(dist, side, price, InpRiskPercent);
      if(lots <= 0) { g_lastAction = "signal skipped: lot size too small for this balance"; return; }
     }
   GlobalVariableSet(g_gvRisk, dist);
   int opened = 0;
   for(int i = 0; i < n; i++)
      if(SendOrder(side, lots, dist, i == 0 ? FirstTPR() : 0.0, i == 0 ? "entry" : "runner")) opened++;
   if(opened > 0)
     {
      if(IsAsian()) GlobalVariableSet(g_gvAsiaDay, (double)DayStart(iTime(_Symbol, g_tf, 1)));
      g_lastAction = StringFormat("%s %d x %.2f lots @ %s, stop %s away", side > 0 ? "BUY" : "SELL", opened, lots,
                                  DoubleToString(price, _Digits), DoubleToString(dist, _Digits));
      Print("TrendRider: ", g_lastAction);
     }
  }

// Add to a winner only when every open position is locked at breakeven or better,
// price has moved another InpAddEveryR, and total open risk stays within InpRiskPercent.
void TryAdd(PosInfo &list[], const Signals &s)
  {
   int n = ArraySize(list);
   if(InpAddEveryR <= 0 || InpMaxAdds <= 0 || n == 0 || g_halted || !g_hedging) return;
   int side = list[0].side, adds = 0;
   double best = list[0].open;
   for(int i = 0; i < n; i++)
     {
      if(list[i].side != side || !IsLocked(list[i])) return;
      if(list[i].isAdd) adds++;
      if(side * (list[i].open - best) > 0) best = list[i].open;
     }
   if(adds >= MathMin(InpMaxAdds, 3)) return;
   double risk = RiskDist(s.atr);
   double cur  = side > 0 ? SymbolInfoDouble(_Symbol, SYMBOL_BID) : SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   if(side * (cur - best) < risk * InpAddEveryR) return;
   if(TimeBlockReason(false) != "") return;
   if(InpMaxTradesPerDay > 0 && TradesToday() >= InpMaxTradesPerDay) return;

   double dist = StopDistance(side, s);
   if(CostBlockReason(dist) != "") return;
   double pct = adds == 0 ? InpAdd1RiskPct : adds == 1 ? InpAdd2RiskPct : InpAdd3RiskPct;
   double riskPct = InpRiskPercent * pct / 100.0;
   double price = side > 0 ? SymbolInfoDouble(_Symbol, SYMBOL_ASK) : SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double lots = CalcLots(dist, side, price, riskPct);
   if(lots <= 0) return;
   double cap = AccountInfoDouble(ACCOUNT_EQUITY) * InpRiskPercent / 100.0;
   if(OpenRiskMoney(list) + LossMoney(side, lots, price, price - side * dist) > cap) return;
   if(SendOrder(side, lots, dist, 0.0, "add"))
     {
      g_lastAction = StringFormat("ADDED %s %.2f lots @ %s (add %d of %d)", side > 0 ? "buy" : "sell", lots,
                                  DoubleToString(price, _Digits), adds + 1, MathMin(InpMaxAdds, 3));
      Print("TrendRider: ", g_lastAction);
     }
  }

void CloseAll(const string reason)
  {
   PosInfo list[];
   int n = GetMyPositions(list);
   if(n == 0) return;
   int closed = 0;
   for(int i = 0; i < n; i++) if(trade.PositionClose(list[i].ticket)) closed++;
   g_lastAction = StringFormat("closed %d/%d positions: %s", closed, n, reason);
   Print("TrendRider: ", g_lastAction);
  }

//+------------------------------------------------------------------+
//| Stops: cost-aware trailing breakeven (every tick) and ATR trail  |
//| (once per bar), plus optional basket take-profit                 |
//+------------------------------------------------------------------+
void ManageStops(const bool newBar)
  {
   PosInfo list[];
   int n = GetMyPositions(list);
   if(n == 0) return;

   if(InpBasketTPPct > 0)
     {
      double total = 0;
      for(int i = 0; i < n; i++) total += list[i].profit;
      if(total >= AccountInfoDouble(ACCOUNT_BALANCE) * InpBasketTPPct / 100.0)
        { CloseAll(StringFormat("basket profit target hit (+%.2f)", total)); return; }
     }

   double atr = Buf(hATR, 0, 1);
   if(atr == EMPTY_VALUE || atr <= 0) return;
   double risk    = RiskDist(atr);
   double minDist = MinStopDistance();
   double costs   = SymbolInfoInteger(_Symbol, SYMBOL_SPREAD) * _Point + InpCommissionPrice;
   double minMove = MathMax(10 * _Point, risk * 0.05);
   double beR     = BreakevenR();

   for(int i = 0; i < n; i++)
     {
      int    side   = list[i].side;
      double cur    = side > 0 ? SymbolInfoDouble(_Symbol, SYMBOL_BID) : SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      double gain   = side * (cur - list[i].open);
      double target = list[i].sl;

      if(beR > 0 && gain >= risk * beR)
        {
         double lockR = 0;
         if(InpBEStepR > 0) lockR = MathFloor((gain / risk - beR) / InpBEStepR) * InpBEStepR;
         double lock = list[i].open + side * (costs + (InpBEBufferR + lockR) * risk);
         if(target == 0 || side * (lock - target) > 0) target = lock;
        }
      if(newBar && TrailMult() > 0 && gain >= atr * InpTrailStartATR)
        {
         double trail = cur - side * atr * TrailMult();
         if(target == 0 || side * (trail - target) > 0) target = trail;
        }

      target = NormalizePrice(target);
      bool improves = list[i].sl == 0 || side * (target - list[i].sl) >= minMove;
      bool valid    = side > 0 ? target < cur - minDist : target > cur + minDist;
      if(target > 0 && improves && valid && trade.PositionModify(list[i].ticket, target, list[i].tp))
         g_lastAction = StringFormat("stop on #%I64u moved to %s", list[i].ticket, DoubleToString(target, _Digits));
     }
  }

void ManageExits(const Signals &s, PosInfo &list[])
  {
   int n = ArraySize(list);
   if(n == 0) return;
   int side = list[0].side;
   if(IsAsian() && MinuteOfDay(TimeCurrent()) >= InpAsiaCloseHour * 60) { CloseAll("end of breakout day"); return; }
   if((side > 0 && s.exitLong) || (side < 0 && s.exitShort))
     {
      CloseAll(InpStrategy == STRATEGY_BREAKOUT ? "channel exit" : InpStrategy == STRATEGY_MEANREV ? "back to the mean" : "trend flip");
      return;
     }
   if(IsScalp() && InpScalpMaxBars > 0)
      for(int i = 0; i < n; i++)
         if(!IsLocked(list[i]) && iBarShift(_Symbol, g_tf, list[i].time) >= InpScalpMaxBars)
            if(trade.PositionClose(list[i].ticket))
               g_lastAction = StringFormat("closed #%I64u: time limit before breakeven", list[i].ticket);
  }

//+------------------------------------------------------------------+
//| Kill switch                                                      |
//+------------------------------------------------------------------+
void CheckKillSwitch()
  {
   if(InpMaxDrawdownPct <= 0) return;
   double eq   = AccountInfoDouble(ACCOUNT_EQUITY);
   double peak = GlobalVariableCheck(g_gvPeak) ? GlobalVariableGet(g_gvPeak) : eq;
   if(eq > peak) peak = eq;
   GlobalVariableSet(g_gvPeak, peak);
   if(!g_halted && eq < peak * (1.0 - InpMaxDrawdownPct / 100.0))
     {
      g_halted = true;
      GlobalVariableSet(g_gvHalt, 1);
      CloseAll("kill switch");
      g_lastAction = StringFormat("KILL SWITCH: equity fell %.1f%% from peak — trading halted", InpMaxDrawdownPct);
      Alert("TrendRider ", _Symbol, ": ", g_lastAction);
     }
  }

void UpdatePanel()
  {
   if(MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE)) return;
   string strat = InpStrategy == STRATEGY_TREND ? "Trend following" : InpStrategy == STRATEGY_BREAKOUT ? "Channel breakout" :
                  InpStrategy == STRATEGY_MEANREV ? "Mean reversion" : InpStrategy == STRATEGY_SCALP ? "Scalping" : "Asian range breakout";
   if(InpRandomEntries) strat += " [RANDOM-ENTRY TEST]";
   PosInfo list[];
   int n = GetMyPositions(list);
   string pos = "flat";
   if(n > 0)
     {
      double pl = 0, vol = 0; int locked = 0;
      for(int i = 0; i < n; i++) { pl += list[i].profit; vol += list[i].volume; if(IsLocked(list[i])) locked++; }
      pos = StringFormat("%s %d positions, %.2f lots, P/L %.2f, %d locked", list[0].side > 0 ? "LONG" : "SHORT", n, vol, pl, locked);
     }
   double peak = GlobalVariableCheck(g_gvPeak) ? GlobalVariableGet(g_gvPeak) : AccountInfoDouble(ACCOUNT_EQUITY);
   double dd   = peak > 0 ? (1 - AccountInfoDouble(ACCOUNT_EQUITY) / peak) * 100 : 0;
   Comment(StringFormat("TrendRider v3 — %s, %s %s\nRisk %.2f%%/signal | Losses today %d/%d | Drawdown %.1f%%%s\nSpread %d pts (median %.0f) | Filters: %s\nSignal: %s\nPosition: %s\nLast: %s",
                        strat, _Symbol, EnumToString(g_tf), InpRiskPercent, g_lossesToday, InpMaxLossesPerDay, dd,
                        g_halted ? "  [HALTED]" : "", (int)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD), MedianSpreadPoints(),
                        g_filterState, g_signalState == "" ? "checking at next candle" : g_signalState, pos, g_lastAction));
  }

//+------------------------------------------------------------------+
//| Expert lifecycle                                                 |
//+------------------------------------------------------------------+
int OnInit()
  {
   g_tf = InpTimeframe == PERIOD_CURRENT ? (ENUM_TIMEFRAMES)_Period : InpTimeframe;

   if(InpStrategy == STRATEGY_TREND && InpFastEMA >= InpSlowEMA)
     { Print("TrendRider: Fast EMA must be shorter than Slow EMA."); return INIT_PARAMETERS_INCORRECT; }
   if(IsScalp() && InpScalpFastEMA >= InpScalpSlowEMA)
     { Print("TrendRider: Scalp fast EMA must be shorter than scalp slow EMA."); return INIT_PARAMETERS_INCORRECT; }
   if(InpRiskPercent <= 0 || InpRiskPercent > 10)
     { Print("TrendRider: Risk per signal must be between 0 and 10%."); return INIT_PARAMETERS_INCORRECT; }
   if(InpEntryPositions < 1 || InpEntryPositions > 5)
     { Print("TrendRider: Entry positions must be 1 to 5."); return INIT_PARAMETERS_INCORRECT; }

   // Parse time windows.
   ArrayResize(g_sessFrom, 0); ArrayResize(g_sessTo, 0);
   string parts[];
   int k = StringSplit(InpSessions, ',', parts);
   for(int i = 0; i < k; i++)
     {
      int f, t;
      if(!ParseRange(parts[i], f, t)) { Print("TrendRider: bad session '", parts[i], "' — use HH:MM-HH:MM."); return INIT_PARAMETERS_INCORRECT; }
      int n = ArraySize(g_sessFrom);
      ArrayResize(g_sessFrom, n + 1); ArrayResize(g_sessTo, n + 1);
      g_sessFrom[n] = f; g_sessTo[n] = t;
     }
   if(StringLen(InpRolloverBlock) > 0 && !ParseRange(InpRolloverBlock, g_rollFrom, g_rollTo))
     { Print("TrendRider: bad rollover window."); return INIT_PARAMETERS_INCORRECT; }
   g_fridayCut = StringLen(InpFridayCutoff) > 0 ? ParseHHMM(InpFridayCutoff) : -1;
   if(IsAsian() && !ParseRange(InpAsiaRange, g_asiaFrom, g_asiaTo))
     { Print("TrendRider: bad Asian range."); return INIT_PARAMETERS_INCORRECT; }

   bool tester = MQLInfoInteger(MQL_TESTER) != 0;
   if(InpDemoOnly && !tester && AccountInfoInteger(ACCOUNT_TRADE_MODE) != ACCOUNT_TRADE_MODE_DEMO)
     {
      Alert("TrendRider: this is not a demo account. Set 'Only trade on DEMO accounts' to false to trade it.");
      return INIT_FAILED;
     }
   g_hedging = AccountInfoInteger(ACCOUNT_MARGIN_MODE) == ACCOUNT_MARGIN_MODE_RETAIL_HEDGING;
   if(!g_hedging) Print("TrendRider: netting account — stacking off, one position per symbol.");

   hATR = iATR(_Symbol, g_tf, InpATRPeriod);
   hRSI = iRSI(_Symbol, g_tf, IsScalp() ? InpScalpRSI : InpRSIPeriod, PRICE_CLOSE);
   hADX = iADX(_Symbol, g_tf, InpADXPeriod);
   if(InpTrendEMA > 0) hTrend = iMA(_Symbol, g_tf, InpTrendEMA, 0, MODE_EMA, PRICE_CLOSE);
   if(InpStrategy == STRATEGY_TREND)
     {
      hFast = iMA(_Symbol, g_tf, InpFastEMA, 0, MODE_EMA, PRICE_CLOSE);
      hSlow = iMA(_Symbol, g_tf, InpSlowEMA, 0, MODE_EMA, PRICE_CLOSE);
     }
   if(InpStrategy == STRATEGY_MEANREV) hBB = iBands(_Symbol, g_tf, InpBBPeriod, 0, InpBBDev, PRICE_CLOSE);
   if(IsScalp())
     {
      hSFast = iMA(_Symbol, g_tf, InpScalpFastEMA, 0, MODE_EMA, PRICE_CLOSE);
      hSSlow = iMA(_Symbol, g_tf, InpScalpSlowEMA, 0, MODE_EMA, PRICE_CLOSE);
      if(InpHTFEMA > 0) hHTF = iMA(_Symbol, InpHTF, InpHTFEMA, 0, MODE_EMA, PRICE_CLOSE);
     }
   if(hATR == INVALID_HANDLE || hRSI == INVALID_HANDLE || hADX == INVALID_HANDLE ||
      (InpTrendEMA > 0 && hTrend == INVALID_HANDLE) ||
      (InpStrategy == STRATEGY_TREND && (hFast == INVALID_HANDLE || hSlow == INVALID_HANDLE)) ||
      (InpStrategy == STRATEGY_MEANREV && hBB == INVALID_HANDLE) ||
      (IsScalp() && (hSFast == INVALID_HANDLE || hSSlow == INVALID_HANDLE || (InpHTFEMA > 0 && hHTF == INVALID_HANDLE))))
     { Print("TrendRider: failed to create indicators."); return INIT_FAILED; }

   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(20);
   trade.SetTypeFillingBySymbol(_Symbol);

   ArrayResize(g_spreads, 240);
   g_spreadCount = 0; g_spreadPos = 0;
   MathSrand((uint)GetTickCount());

   g_gvPeak    = StringFormat("TR_%s_%I64u_peak", _Symbol, InpMagic);
   g_gvHalt    = StringFormat("TR_%s_%I64u_halt", _Symbol, InpMagic);
   g_gvRisk    = StringFormat("TR_%s_%I64u_risk", _Symbol, InpMagic);
   g_gvAsiaDay = StringFormat("TR_%s_%I64u_asia", _Symbol, InpMagic);
   if(InpResetKillSwitch || tester) { GlobalVariableDel(g_gvPeak); GlobalVariableDel(g_gvHalt); }
   if(tester) { GlobalVariableDel(g_gvRisk); GlobalVariableDel(g_gvAsiaDay); }
   g_halted = GlobalVariableCheck(g_gvHalt) && GlobalVariableGet(g_gvHalt) > 0;
   if(g_halted) g_lastAction = "kill switch active — set 'Reset kill switch' to true to resume";

   // Remember positions already open from before a restart.
   PosInfo list[];
   int n = GetMyPositions(list);
   for(int i = 0; i < n; i++) RememberPosition(list[i].ticket);

   UpdateLossStats();
   UpdatePanel();
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   IndicatorRelease(hFast);  IndicatorRelease(hSlow);  IndicatorRelease(hTrend);
   IndicatorRelease(hRSI);   IndicatorRelease(hATR);   IndicatorRelease(hBB);
   IndicatorRelease(hSFast); IndicatorRelease(hSSlow); IndicatorRelease(hHTF); IndicatorRelease(hADX);
   Comment("");
  }

void OnTick()
  {
   SampleSpread();
   CheckKillSwitch();
   bool newBar = IsNewBar();
   ManageStops(newBar);
   if(!newBar) return;

   Signals s = GetSignals();
   if(s.ok)
     {
      PosInfo list[];
      int n = GetMyPositions(list);
      if(n > 0)
        {
         ManageExits(s, list);
         n = GetMyPositions(list);
         if(n > 0) TryAdd(list, s);
        }
      if(n == 0 && !g_halted && EntryAllowed())
        {
         if(s.enterLong && AllowLong() && !SideCoolingDown(1))          OpenEntry(1, s);
         else if(s.enterShort && AllowShort() && !SideCoolingDown(-1)) OpenEntry(-1, s);
        }
     }
   UpdatePanel();
  }

// Log every exit of our positions (stop, target, trailing, manual) with its profit.
void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &request, const MqlTradeResult &result)
  {
   if(!InpLogTrades || trans.type != TRADE_TRANSACTION_DEAL_ADD) return;
   if(!HistoryDealSelect(trans.deal)) return;
   if(HistoryDealGetString(trans.deal, DEAL_SYMBOL) != _Symbol) return;
   if(HistoryDealGetInteger(trans.deal, DEAL_ENTRY) != DEAL_ENTRY_OUT) return;
   if(!IsOurPosition((ulong)HistoryDealGetInteger(trans.deal, DEAL_POSITION_ID))) return;
   double pl = HistoryDealGetDouble(trans.deal, DEAL_PROFIT) + HistoryDealGetDouble(trans.deal, DEAL_SWAP) + HistoryDealGetDouble(trans.deal, DEAL_COMMISSION);
   long reason = HistoryDealGetInteger(trans.deal, DEAL_REASON);
   string why = reason == DEAL_REASON_SL ? "stop" : reason == DEAL_REASON_TP ? "target" : reason == DEAL_REASON_EXPERT ? "ea" : "other";
   int side = HistoryDealGetInteger(trans.deal, DEAL_TYPE) == DEAL_TYPE_BUY ? -1 : 1;   // side of the closed position
   LogRow("close", side, HistoryDealGetDouble(trans.deal, DEAL_VOLUME), HistoryDealGetDouble(trans.deal, DEAL_PRICE), pl, 0, why);
  }

// Custom optimization criterion ("Custom max"): profit / max equity drawdown, min 30 trades.
double OnTester()
  {
   double trades = TesterStatistics(STAT_TRADES);
   double profit = TesterStatistics(STAT_PROFIT);
   double dd     = TesterStatistics(STAT_EQUITY_DD);
   if(trades < 30) return 0;
   return profit / MathMax(dd, 1.0);
  }
//+------------------------------------------------------------------+
