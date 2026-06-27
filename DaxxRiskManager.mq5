//+------------------------------------------------------------------+
//|                                      DaxxRiskManager.mq5        |
//|                              Daxx Risk Manager v1                |
//|           Drawdown | Daily | Weekly | ConsLoss | Telegram        |
//+------------------------------------------------------------------+
#property copyright   "Daxx Risk Manager"
#property link        ""
#property version     "1.00"
#property description "Daxx Risk Manager v1 — Professional Risk Control for MT5"
#property strict

#include <Trade\Trade.mqh>
#include <Trade\PositionInfo.mqh>
#include <Trade\OrderInfo.mqh>

CTrade         Trade;
CPositionInfo  PosInfo;
COrderInfo     OrdInfo;

//+------------------------------------------------------------------+
//| INPUT PARAMETERS                                                  |
//+------------------------------------------------------------------+
input group "════ DRAWDOWN PROTECTION ════"
input double   MaxDrawdownPercent       = 10.0;  // Max Drawdown % dari Peak Balance
input bool     EnableMaxDrawdown        = true;
input bool     AutoResetDrawdown        = false; // Auto Reset DD setiap hari baru

input group "════ DAILY LOSS PROTECTION ════"
input double   DailyMaxLossPercent      = 3.0;   // Daily Max Loss %
input bool     EnableDailyLoss          = true;
input bool     AutoResetDailyNextDay    = true;  // Auto Reset Daily tiap hari baru

input group "════ WEEKLY LOSS PROTECTION ════"
input double   WeeklyMaxLossPercent     = 7.0;   // Weekly Max Loss %
input bool     EnableWeeklyLoss         = true;
input bool     AutoResetWeeklyNextWeek  = true;  // Auto Reset Weekly tiap Senin

input group "════ CONSECUTIVE LOSS PROTECTION ════"
input int      MaxConsecutiveLoss       = 5;     // Max Consecutive Loss (trades)
input bool     EnableConsecutiveLoss    = true;
input bool     AutoResetConsNextDay     = true;  // Auto Reset ConsLoss tiap hari baru

input group "════ RISK ACTIONS ════"
input bool     CloseAllOnBreach         = true;  // Close semua posisi saat Breach
input bool     DeletePendingOnBreach    = true;  // Hapus pending saat Breach
input bool     AutoDeleteNewPending     = true;  // Auto hapus pending BARU saat diblokir

input group "════ BREAKEVEN & TRAILING STOP ════"
input bool     EnableBreakEven          = true;   // Aktifkan fitur Breakeven
input double   BE_TriggerPips           = 10.0;   // Profit pips untuk aktifkan BE
input double   BE_OffsetPips            = 1.0;    // Offset SL dari entry saat BE (pips, 0=tepat entry)
input bool     TelegramOnBE             = true;   // Notif Telegram saat BE aktif
input bool     EnableTrailingStop       = true;   // Aktifkan fitur Trailing Stop
input double   TS_TriggerPips           = 15.0;   // Profit pips untuk mulai Trailing
input double   TS_StepPips              = 8.0;    // Jarak SL dari harga saat trailing (pips)
input bool     TelegramOnTS             = false;  // Notif Telegram setiap update TS
input bool     RequireManualSL          = true;   // Wajib ada SL manual → jika posisi tanpa SL, BE & TS tidak jalan

input group "════ TELEGRAM SETTINGS ════"
input bool     EnableTelegram           = false;
input string   TelegramBotToken         = "123456:ABC-TOKEN";  // Token dari @BotFather
input string   TelegramChatID           = "-100123456789";     // Chat ID / Group ID
input string   AccountAlias             = "Akun-1";            // Alias akun (multi-MT5)
input string   AccountEmoji             = "🔵";                // Emoji identitas akun (🔵🟢🔴🟡🟠🟣)
input bool     TelegramOnBreach         = true;
input bool     TelegramOnReset          = true;
input bool     TelegramOnClosedTrade    = true;  // Laporan setiap close trade
input bool     TelegramOnlyLossTrade    = false; // Hanya kirim notif trade RUGI
input bool     TelegramDailySummary     = true;
input bool     TelegramWeeklySummary    = true;
input bool     TelegramOnManualToggle   = true;
input int      TelegramTimeoutMs        = 5000;

input group "════ PANEL SETTINGS ════"
input int      PanelX                   = 15;
input int      PanelY                   = 30;
input color    PanelBgColor             = C'12,12,25';
input color    PanelBorderColor         = C'0,170,255';
input color    TextNormal               = clrWhite;
input color    TextOK                   = clrLimeGreen;
input color    TextWarning              = clrOrange;
input color    TextDanger               = clrRed;
input color    TextTitle                = C'0,210,255';

input group "════ SYSTEM ════"
input bool     EnableResetButton        = true;
input bool     ShowInfoPanel            = true;
input int      MagicNumber              = 999001;
input bool     FilterByMagic            = false;

//+------------------------------------------------------------------+
//| GLOBAL VARIABLES                                                  |
//+------------------------------------------------------------------+
double   g_InitialBalance      = 0;
double   g_DayStartBalance     = 0;
double   g_WeekStartBalance    = 0;
double   g_PeakBalance         = 0;
double   g_DayStartEquity      = 0;
double   g_WeekStartEquity     = 0;

int      g_DayTotalTrades      = 0;
int      g_DayWins             = 0;
int      g_DayLosses           = 0;
double   g_DayTotalPL          = 0;
int      g_WeekTotalTrades     = 0;
double   g_WeekTotalPL         = 0;
ulong    g_LastCheckedDeal     = 0;

int      g_ConsecutiveLoss     = 0;
datetime g_ConsResetTime       = 0;

int      g_LastDayOfWeek       = -1;
int      g_LastDay             = -1;
int      g_LastMonth           = -1;

bool     g_DailyBreached       = false;
bool     g_WeeklyBreached      = false;
bool     g_ConsLossBreached    = false;
bool     g_DrawdownBreached    = false;

bool     g_TradingDisabled     = false;
bool     g_EntryDisabled       = false;
bool     g_PendingDisabled     = false;
bool     g_AlgoDisabled        = false;

string   g_BreachReason        = "";
datetime g_BreachTime          = 0;
string   g_NextResetInfo       = "";

double   g_DailyLossPercent    = 0;
double   g_WeeklyLossPercent   = 0;
double   g_DrawdownPercent     = 0;

string   g_AccountHeader       = "";
string   g_AccountID           = "";   // Singkat: emoji + alias
string   PANEL_PREFIX          = "DRM_";

// BE & TS tracking — catat posisi yang sudah di-BE agar tidak diproses ulang
ulong    g_BEApplied[];    // Ticket posisi yang sudah BE
int      g_BECount         = 0;
int      g_ActiveBE        = 0;  // Jumlah posisi yang sedang BE aktif (untuk panel)
int      g_ActiveTS        = 0;  // Jumlah posisi yang sedang di-trailing (untuk panel)

//+------------------------------------------------------------------+
//| BUILD ACCOUNT IDENTIFIERS                                         |
//+------------------------------------------------------------------+
void BuildAccountInfo()
{
   g_AccountID = AccountEmoji + " " + AccountAlias;

   g_AccountHeader = AccountEmoji + " " + AccountAlias
                   + " | #" + IntegerToString((int)AccountInfoInteger(ACCOUNT_LOGIN))
                   + " | " + AccountInfoString(ACCOUNT_NAME)
                   + " | " + AccountInfoString(ACCOUNT_SERVER);
}

//+------------------------------------------------------------------+
//| EXPERT INITIALIZATION                                             |
//+------------------------------------------------------------------+
int OnInit()
{
   g_InitialBalance   = AccountInfoDouble(ACCOUNT_BALANCE);
   g_DayStartBalance  = g_InitialBalance;
   g_WeekStartBalance = g_InitialBalance;
   g_PeakBalance      = g_InitialBalance;
   g_DayStartEquity   = AccountInfoDouble(ACCOUNT_EQUITY);
   g_WeekStartEquity  = g_DayStartEquity;
   g_ConsResetTime    = 0;

   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   g_LastDay        = dt.day;
   g_LastMonth      = dt.mon;
   g_LastDayOfWeek  = dt.day_of_week;

   Trade.SetExpertMagicNumber(MagicNumber);
   BuildAccountInfo();

   // Cari deal ENTRY_OUT terakhir sebagai baseline
   if(HistorySelect(0, TimeCurrent()))
   {
      int total = HistoryDealsTotal();
      for(int i = total - 1; i >= 0; i--)
      {
         ulong tk = HistoryDealGetTicket(i);
         if(tk == 0) continue;
         if((long)HistoryDealGetInteger(tk, DEAL_ENTRY) == DEAL_ENTRY_OUT)
         { g_LastCheckedDeal = tk; break; }
      }
   }

   if(ShowInfoPanel) CreatePanel();

   Print("=== Daxx Risk Manager v1 Initialized ===");
   PrintFormat("[%s] Balance: %.2f | DD: %.1f%% | Daily: %.1f%% | Weekly: %.1f%% | ConsLoss: %d",
               AccountAlias, g_InitialBalance, MaxDrawdownPercent,
               DailyMaxLossPercent, WeeklyMaxLossPercent, MaxConsecutiveLoss);

   RecalcConsecutiveLoss();
   UpdateNextResetInfo();

   if(EnableTelegram)
      SendTelegram(BuildStartupMsg());

   EventSetTimer(1);
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| EXPERT DEINITIALIZATION                                           |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   EventKillTimer();
   DeletePanel();
}

//+------------------------------------------------------------------+
//| ON TIMER                                                          |
//+------------------------------------------------------------------+
void OnTimer()
{
   CheckNewDay();
   CheckNewWeek();
   CheckRiskLimits();
   ProcessNewDeals();
   ManageBEandTS();         // Breakeven & Trailing Stop
   EnforcePendingBlock();   // Auto hapus pending saat diblokir
   if(ShowInfoPanel) UpdatePanel();
}

//+------------------------------------------------------------------+
//| ON TICK                                                           |
//+------------------------------------------------------------------+
void OnTick()
{
   CheckRiskLimits();
   ManageBEandTS();   // Breakeven & Trailing Stop
   EnforcePendingBlock();
}

//+------------------------------------------------------------------+
//| ON TRADE — dipanggil setiap kali ada perubahan order/posisi      |
//+------------------------------------------------------------------+
void OnTrade()
{
   // Prioritas: langsung paksa hapus pending sebelum apapun
   EnforcePendingBlock();

   RecalcConsecutiveLoss();
   CheckRiskLimits();
   ProcessNewDeals();

   if(ShowInfoPanel) UpdatePanel();
}

//+------------------------------------------------------------------+
//| ON CHART EVENT                                                    |
//+------------------------------------------------------------------+
void OnChartEvent(const int id, const long& lparam, const double& dparam, const string& sparam)
{
   if(id != CHARTEVENT_OBJECT_CLICK) return;

   if(sparam == PANEL_PREFIX + "BtnReset")
   {
      ResetSystem(); ChartRedraw();
   }
   else if(sparam == PANEL_PREFIX + "BtnToggleEntry")
   {
      g_EntryDisabled = !g_EntryDisabled;
      string act = g_EntryDisabled ? "DISABLED" : "ENABLED";
      Print("[Daxx RM] Entry: ", act);
      if(EnableTelegram && TelegramOnManualToggle)
         SendTelegram(BuildManualToggleMsg("Entry Order", act, g_EntryDisabled));
      ChartRedraw();
   }
   else if(sparam == PANEL_PREFIX + "BtnTogglePending")
   {
      g_PendingDisabled = !g_PendingDisabled;
      string act = g_PendingDisabled ? "DISABLED" : "ENABLED";
      Print("[Daxx RM] Pending: ", act);
      if(g_PendingDisabled) EnforcePendingBlock();
      if(EnableTelegram && TelegramOnManualToggle)
         SendTelegram(BuildManualToggleMsg("Pending Order", act, g_PendingDisabled));
      ChartRedraw();
   }
   else if(sparam == PANEL_PREFIX + "BtnToggleAlgo")
   {
      g_AlgoDisabled    = !g_AlgoDisabled;
      g_TradingDisabled = g_AlgoDisabled;
      if(g_AlgoDisabled) { TurnOffAlgoTrade(); EnforcePendingBlock(); }
      string act = g_AlgoDisabled ? "OFF" : "ON";
      Print("[Daxx RM] AlgoTrade: ", act);
      if(EnableTelegram && TelegramOnManualToggle)
         SendTelegram(BuildManualToggleMsg("AlgoTrade", act, g_AlgoDisabled));
      ChartRedraw();
   }
}

//+=================================================================+
//|   BREAKEVEN & TRAILING STOP ENGINE                               |
//|                                                                  |
//|  Logika aktivasi:                                                |
//|  - RequireManualSL = true  → posisi WAJIB punya SL manual       |
//|    (SL != 0). Jika tidak ada SL → BE & TS tidak jalan.          |
//|  - RequireManualSL = false → BE & TS jalan di semua posisi       |
//|                                                                  |
//|  BE: saat profit >= BE_TriggerPips, geser SL ke entry +/-offset |
//|  TS: saat profit >= TS_TriggerPips, ikuti harga dgn jarak TS    |
//|      TS hanya menggeser SL ke arah profit, tidak pernah mundur  |
//+=================================================================+

//--- Cek apakah ticket sudah ada di array g_BEApplied
bool IsBEApplied(ulong ticket)
{
   for(int i = 0; i < g_BECount; i++)
      if(g_BEApplied[i] == ticket) return true;
   return false;
}

//--- Tandai ticket sebagai sudah di-BE
void MarkBEApplied(ulong ticket)
{
   ArrayResize(g_BEApplied, g_BECount + 1);
   g_BEApplied[g_BECount++] = ticket;
}

//--- Bersihkan ticket yang sudah tidak ada (posisi ditutup)
void CleanBETracking()
{
   ulong live[];
   int   liveCount = 0;
   int   total     = PositionsTotal();

   for(int i = 0; i < g_BECount; i++)
   {
      bool found = false;
      for(int j = 0; j < total; j++)
      {
         if(!PosInfo.SelectByIndex(j)) continue;
         if(PosInfo.Ticket() == g_BEApplied[i]) { found = true; break; }
      }
      if(found)
      {
         ArrayResize(live, liveCount + 1);
         live[liveCount++] = g_BEApplied[i];
      }
   }
   ArrayResize(g_BEApplied, liveCount);
   ArrayCopy(g_BEApplied, live);
   g_BECount = liveCount;
}

//--- Hitung pip size untuk simbol tertentu
double GetPipSize(string symbol)
{
   double point  = SymbolInfoDouble(symbol, SYMBOL_POINT);
   int    digits = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
   return (digits == 3 || digits == 5) ? point * 10.0 : point;
}

//--- Hitung profit posisi dalam pips
double GetPositionPips(string symbol, ENUM_POSITION_TYPE ptype, double openPrice, double currentPrice)
{
   double pip = GetPipSize(symbol);
   if(pip <= 0) return 0;
   return (ptype == POSITION_TYPE_BUY)
          ? (currentPrice - openPrice) / pip
          : (openPrice - currentPrice) / pip;
}

//--- Main function: dipanggil tiap timer/tick
void ManageBEandTS()
{
   if(!EnableBreakEven && !EnableTrailingStop) return;

   CleanBETracking();

   int total  = PositionsTotal();
   int cntBE  = 0;
   int cntTS  = 0;

   for(int i = 0; i < total; i++)
   {
      if(!PosInfo.SelectByIndex(i)) continue;
      if(FilterByMagic && PosInfo.Magic() != MagicNumber) continue;

      ulong  ticket    = PosInfo.Ticket();
      string symbol    = PosInfo.Symbol();
      double openPrice = PosInfo.PriceOpen();
      double curSL     = PosInfo.StopLoss();
      double curTP     = PosInfo.TakeProfit();
      ENUM_POSITION_TYPE ptype = PosInfo.PositionType();

      // Harga bid/ask terkini
      double bid = SymbolInfoDouble(symbol, SYMBOL_BID);
      double ask = SymbolInfoDouble(symbol, SYMBOL_ASK);
      double curPrice = (ptype == POSITION_TYPE_BUY) ? bid : ask;

      double pip    = GetPipSize(symbol);
      double profit = GetPositionPips(symbol, ptype, openPrice, curPrice);

      // ── Syarat RequireManualSL ──────────────────────────────────
      // Jika RequireManualSL=true dan posisi tidak punya SL → skip
      if(RequireManualSL && curSL == 0.0) continue;

      // ── BREAKEVEN ──────────────────────────────────────────────
      if(EnableBreakEven && !IsBEApplied(ticket))
      {
         if(profit >= BE_TriggerPips)
         {
            // Target SL = entry + offset (BUY) atau entry - offset (SELL)
            double beSL = 0;
            if(ptype == POSITION_TYPE_BUY)
               beSL = NormalizeDouble(openPrice + BE_OffsetPips * pip,
                                      (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS));
            else
               beSL = NormalizeDouble(openPrice - BE_OffsetPips * pip,
                                      (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS));

            // Hanya geser jika beSL lebih baik dari SL sekarang
            bool shouldMove = false;
            if(ptype == POSITION_TYPE_BUY  && (curSL == 0 || beSL > curSL)) shouldMove = true;
            if(ptype == POSITION_TYPE_SELL && (curSL == 0 || beSL < curSL)) shouldMove = true;

            if(shouldMove)
            {
               if(Trade.PositionModify(ticket, beSL, curTP))
               {
                  MarkBEApplied(ticket);
                  PrintFormat("[Daxx RM] BE Applied: #%d %s %.5f→SL %.5f (profit %.1f pips)",
                              ticket, symbol, openPrice, beSL, profit);

                  if(EnableTelegram && TelegramOnBE)
                     SendTelegram(BuildBEMsg(ticket, symbol, ptype, openPrice, beSL, profit));
               }
               else
                  PrintFormat("[Daxx RM] BE Failed #%d: %s", ticket, Trade.ResultComment());
            }
            else
               MarkBEApplied(ticket); // SL sudah lebih baik, tandai saja
         }
      }

      if(IsBEApplied(ticket)) cntBE++;

      // ── TRAILING STOP ──────────────────────────────────────────
      if(EnableTrailingStop && profit >= TS_TriggerPips)
      {
         // SL target = jarak TS_StepPips dari harga saat ini
         double tsSL = 0;
         if(ptype == POSITION_TYPE_BUY)
            tsSL = NormalizeDouble(curPrice - TS_StepPips * pip,
                                   (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS));
         else
            tsSL = NormalizeDouble(curPrice + TS_StepPips * pip,
                                   (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS));

         // Hanya geser jika tsSL lebih baik dari SL sekarang (tidak pernah mundur)
         bool shouldTrail = false;
         if(ptype == POSITION_TYPE_BUY  && (curSL == 0 || tsSL > curSL)) shouldTrail = true;
         if(ptype == POSITION_TYPE_SELL && (curSL == 0 || tsSL < curSL)) shouldTrail = true;

         if(shouldTrail)
         {
            // Pastikan tsSL masih di zona profit (tidak di bawah entry untuk BUY)
            // Note: TS boleh berjalan di zona loss, tergantung setting user
            if(Trade.PositionModify(ticket, tsSL, curTP))
            {
               PrintFormat("[Daxx RM] TS Updated: #%d %s SL→%.5f (profit %.1f pips, trail %.1f pips)",
                           ticket, symbol, tsSL, profit, TS_StepPips);

               if(EnableTelegram && TelegramOnTS)
                  SendTelegram(BuildTSMsg(ticket, symbol, ptype, tsSL, profit));
            }
         }
         cntTS++;
      }
   }

   g_ActiveBE = cntBE;
   g_ActiveTS = cntTS;
}

//--- Telegram: BE Applied
string BuildBEMsg(ulong ticket, string symbol, ENUM_POSITION_TYPE ptype,
                  double openPrice, double newSL, double profitPips)
{
   string dir = (ptype == POSITION_TYPE_BUY) ? "BUY" : "SELL";
   return MsgHeader("🔐", "BREAKEVEN AKTIF") + "\n"
        + "🎫 Ticket  : #" + IntegerToString((int)ticket) + "\n"
        + "📌 Symbol  : " + symbol + "  " + dir + "\n"
        + StringFormat("🔓 Entry   : %.5f\n", openPrice)
        + StringFormat("🛡  SL baru : %.5f\n", newSL)
        + StringFormat("📐 Profit  : +%.1f pips\n", profitPips)
        + "──────────────────────────\n"
        + AccountStatusLine();
}

//--- Telegram: TS Update
string BuildTSMsg(ulong ticket, string symbol, ENUM_POSITION_TYPE ptype,
                  double newSL, double profitPips)
{
   string dir = (ptype == POSITION_TYPE_BUY) ? "BUY" : "SELL";
   return MsgHeader("📡", "TRAILING STOP UPDATE") + "\n"
        + "🎫 Ticket  : #" + IntegerToString((int)ticket) + "\n"
        + "📌 Symbol  : " + symbol + "  " + dir + "\n"
        + StringFormat("🛡  SL baru : %.5f\n", newSL)
        + StringFormat("📐 Profit  : +%.1f pips\n", profitPips)
        + StringFormat("📏 Trail   : %.1f pips\n", TS_StepPips);
}

//+=================================================================+
//|   ENFORCE PENDING BLOCK                                          |
//|   Dipanggil di setiap OnTrade/OnTick/OnTimer                    |
//|   Langsung hapus SEMUA pending jika trading/pending diblokir    |
//+=================================================================+
void EnforcePendingBlock()
{
   if(!AutoDeleteNewPending) return;
   if(!g_TradingDisabled && !g_PendingDisabled) return;
   if(OrdersTotal() == 0) return;

   int deleted = 0;
   int total   = OrdersTotal();

   for(int i = total - 1; i >= 0; i--)
   {
      if(!OrdInfo.SelectByIndex(i)) continue;
      if(FilterByMagic && OrdInfo.Magic() != MagicNumber) continue;

      ulong  ticket   = OrdInfo.Ticket();
      string sym      = OrdInfo.Symbol();
      double vol      = OrdInfo.VolumeCurrent();
      double opPrice  = OrdInfo.PriceOpen();
      string ordType  = OrderTypeToStr((ENUM_ORDER_TYPE)OrdInfo.OrderType());

      if(Trade.OrderDelete(ticket))
      {
         deleted++;
         PrintFormat("[Daxx RM] Auto-deleted pending #%d %s %s %.2f @ %.5f",
                     ticket, sym, ordType, vol, opPrice);

         if(EnableTelegram)
            SendTelegram(BuildAutoDeletePendingMsg(ticket, sym, ordType, vol, opPrice));
      }
      else
         PrintFormat("[Daxx RM] Gagal hapus pending #%d: %s", ticket, Trade.ResultComment());

      Sleep(100);
   }

   if(deleted > 0)
      PrintFormat("[Daxx RM] EnforcePendingBlock: %d pending dihapus.", deleted);
}

//+------------------------------------------------------------------+
//| ORDER TYPE TO STRING                                              |
//+------------------------------------------------------------------+
string OrderTypeToStr(ENUM_ORDER_TYPE otype)
{
   switch(otype)
   {
      case ORDER_TYPE_BUY_LIMIT:   return "BUY LIMIT";
      case ORDER_TYPE_SELL_LIMIT:  return "SELL LIMIT";
      case ORDER_TYPE_BUY_STOP:    return "BUY STOP";
      case ORDER_TYPE_SELL_STOP:   return "SELL STOP";
      case ORDER_TYPE_BUY_STOP_LIMIT:  return "BUY STOP LIMIT";
      case ORDER_TYPE_SELL_STOP_LIMIT: return "SELL STOP LIMIT";
      default: return "PENDING";
   }
}

//+=================================================================+
//|   PROCESS NEW DEALS — Laporan close trade                        |
//+=================================================================+
void ProcessNewDeals()
{
   if(!HistorySelect(0, TimeCurrent())) return;
   int total = HistoryDealsTotal();

   ulong newDeals[];
   int   newCount = 0;

   for(int i = 0; i < total; i++)
   {
      ulong tk = HistoryDealGetTicket(i);
      if(tk == 0 || tk <= g_LastCheckedDeal) continue;
      if((long)HistoryDealGetInteger(tk, DEAL_ENTRY) != DEAL_ENTRY_OUT) continue;
      long dtype = (long)HistoryDealGetInteger(tk, DEAL_TYPE);
      if(dtype != DEAL_TYPE_BUY && dtype != DEAL_TYPE_SELL) continue;
      if(FilterByMagic && (long)HistoryDealGetInteger(tk, DEAL_MAGIC) != MagicNumber) continue;
      ArrayResize(newDeals, newCount + 1);
      newDeals[newCount++] = tk;
   }

   for(int i = 0; i < newCount; i++)
   {
      ulong tk = newDeals[i];

      double profit     = HistoryDealGetDouble(tk,  DEAL_PROFIT);
      double swap       = HistoryDealGetDouble(tk,  DEAL_SWAP);
      double commission = HistoryDealGetDouble(tk,  DEAL_COMMISSION);
      double totalPL    = profit + swap + commission;
      double volume     = HistoryDealGetDouble(tk,  DEAL_VOLUME);
      double closePrice = HistoryDealGetDouble(tk,  DEAL_PRICE);
      string symbol     = HistoryDealGetString(tk,  DEAL_SYMBOL);
      long   dtype      = (long)HistoryDealGetInteger(tk, DEAL_TYPE);
      long   magic      = (long)HistoryDealGetInteger(tk, DEAL_MAGIC);
      datetime closeTime= (datetime)HistoryDealGetInteger(tk, DEAL_TIME);
      ulong   posId     = (ulong)HistoryDealGetInteger(tk, DEAL_POSITION_ID);

      double openPrice  = 0;
      datetime openTime = 0;
      GetPositionOpenInfo(posId, openPrice, openTime);

      string duration = FormatDuration((int)(closeTime - openTime));

      g_DayTotalTrades++;
      g_WeekTotalTrades++;
      g_DayTotalPL  += totalPL;
      g_WeekTotalPL += totalPL;
      if(totalPL >= 0) g_DayWins++;
      else             g_DayLosses++;

      if(EnableTelegram && TelegramOnClosedTrade)
      {
         bool isLoss = (totalPL < 0);
         if(!TelegramOnlyLossTrade || isLoss)
            SendTelegram(BuildCloseTradeMsg(tk, symbol, dtype, volume,
                         openPrice, closePrice, openTime, closeTime,
                         duration, profit, swap, commission, totalPL, magic));
      }

      if(tk > g_LastCheckedDeal) g_LastCheckedDeal = tk;
   }
}

//+------------------------------------------------------------------+
//| GET POSITION OPEN INFO                                            |
//+------------------------------------------------------------------+
void GetPositionOpenInfo(ulong posId, double &openPrice, datetime &openTime)
{
   openPrice = 0; openTime = 0;
   int total = HistoryDealsTotal();
   for(int i = 0; i < total; i++)
   {
      ulong tk = HistoryDealGetTicket(i);
      if(tk == 0) continue;
      if((ulong)HistoryDealGetInteger(tk, DEAL_POSITION_ID) != posId) continue;
      if((long)HistoryDealGetInteger(tk, DEAL_ENTRY) == DEAL_ENTRY_IN)
      {
         openPrice = HistoryDealGetDouble(tk,  DEAL_PRICE);
         openTime  = (datetime)HistoryDealGetInteger(tk, DEAL_TIME);
         return;
      }
   }
}

//+------------------------------------------------------------------+
//| FORMAT DURASI                                                     |
//+------------------------------------------------------------------+
string FormatDuration(int seconds)
{
   if(seconds <= 0) return "< 1s";
   int d = seconds / 86400, h = (seconds % 86400) / 3600;
   int m = (seconds % 3600) / 60, s = seconds % 60;
   string r = "";
   if(d > 0) r += IntegerToString(d) + "d ";
   if(h > 0) r += IntegerToString(h) + "h ";
   if(m > 0) r += IntegerToString(m) + "m ";
   if(s > 0 && d == 0) r += IntegerToString(s) + "s";
   return StringTrimRight(r);
}

//+=================================================================+
//|             CONSECUTIVE LOSS (DEAL_ENTRY_OUT only)              |
//+=================================================================+
void RecalcConsecutiveLoss()
{
   if(!EnableConsecutiveLoss) return;
   if(!HistorySelect(0, TimeCurrent())) return;

   int total = HistoryDealsTotal();
   int cons  = 0;

   for(int i = total - 1; i >= 0; i--)
   {
      ulong tk = HistoryDealGetTicket(i);
      if(tk == 0) continue;
      if((long)HistoryDealGetInteger(tk, DEAL_ENTRY) != DEAL_ENTRY_OUT) continue;
      long dtype = (long)HistoryDealGetInteger(tk, DEAL_TYPE);
      if(dtype != DEAL_TYPE_BUY && dtype != DEAL_TYPE_SELL) continue;
      if(FilterByMagic && (long)HistoryDealGetInteger(tk, DEAL_MAGIC) != MagicNumber) continue;
      datetime dt = (datetime)HistoryDealGetInteger(tk, DEAL_TIME);
      if(g_ConsResetTime > 0 && dt <= g_ConsResetTime) break;

      double pl = HistoryDealGetDouble(tk, DEAL_PROFIT)
                + HistoryDealGetDouble(tk, DEAL_SWAP)
                + HistoryDealGetDouble(tk, DEAL_COMMISSION);

      if(pl < 0) cons++;
      else       break;
   }

   g_ConsecutiveLoss = cons;

   if(!g_TradingDisabled && g_ConsecutiveLoss >= MaxConsecutiveLoss)
   {
      g_ConsLossBreached = true;
      TriggerBreach(StringFormat("CONSECUTIVE LOSS: %d >= %d", g_ConsecutiveLoss, MaxConsecutiveLoss));
   }
}

//+=================================================================+
//|              AUTO RESET SYSTEM                                   |
//+=================================================================+
void CheckNewDay()
{
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   if(dt.day == g_LastDay) return;

   Print("[Daxx RM] === NEW DAY: ", TimeToString(TimeCurrent(), TIME_DATE), " ===");

   double prevBal = g_DayStartBalance;
   double currBal = AccountInfoDouble(ACCOUNT_BALANCE);
   double currEq  = AccountInfoDouble(ACCOUNT_EQUITY);

   if(EnableTelegram && TelegramDailySummary)
      SendTelegram(BuildDailySummaryMsg(prevBal));

   if(AutoResetDailyNextDay)
   {
      g_DailyLossPercent = 0;
      if(g_DailyBreached) { g_DailyBreached = false; TryAutoRestore("Daily Loss"); }
   }
   if(AutoResetConsNextDay)
   {
      g_ConsecutiveLoss = 0;
      g_ConsResetTime   = TimeCurrent();
      if(g_ConsLossBreached) { g_ConsLossBreached = false; TryAutoRestore("Consecutive Loss"); }
   }
   if(AutoResetDrawdown && g_DrawdownBreached)
   {
      g_DrawdownBreached = false;
      g_PeakBalance      = currBal;
      g_DrawdownPercent  = 0;
      TryAutoRestore("Drawdown");
   }

   g_DayStartBalance = currBal;
   g_DayStartEquity  = currEq;
   g_DayTotalTrades  = 0;
   g_DayWins         = 0;
   g_DayLosses       = 0;
   g_DayTotalPL      = 0;
   g_LastDay         = dt.day;
   g_LastMonth       = dt.mon;

   if(EnableTelegram)
      SendTelegram(BuildNewDayMsg());

   UpdateNextResetInfo();
}

void CheckNewWeek()
{
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   if(!(dt.day_of_week == 1 && g_LastDayOfWeek != 1))
   { g_LastDayOfWeek = dt.day_of_week; return; }

   Print("[Daxx RM] === NEW WEEK: ", TimeToString(TimeCurrent(), TIME_DATE), " ===");

   double prevBal = g_WeekStartBalance;
   double currBal = AccountInfoDouble(ACCOUNT_BALANCE);

   if(EnableTelegram && TelegramWeeklySummary)
      SendTelegram(BuildWeeklySummaryMsg(prevBal));

   if(AutoResetWeeklyNextWeek)
   {
      g_WeeklyLossPercent = 0;
      if(g_WeeklyBreached) { g_WeeklyBreached = false; TryAutoRestore("Weekly Loss"); }
   }

   g_WeekStartBalance = currBal;
   g_WeekStartEquity  = AccountInfoDouble(ACCOUNT_EQUITY);
   g_WeekTotalTrades  = 0;
   g_WeekTotalPL      = 0;
   g_LastDayOfWeek    = dt.day_of_week;

   if(EnableTelegram)
      SendTelegram(BuildNewWeekMsg());

   UpdateNextResetInfo();
}

void TryAutoRestore(string src)
{
   bool other = g_DailyBreached || g_WeeklyBreached || g_ConsLossBreached || g_DrawdownBreached;
   if(other || !g_TradingDisabled) return;

   g_TradingDisabled = false;
   g_EntryDisabled   = false;
   g_PendingDisabled = false;
   g_AlgoDisabled    = false;
   g_BreachReason    = "";
   g_BreachTime      = 0;

   ChartSetString(0, CHART_COMMENT, "[Daxx RM] AUTO RESET: Aktif — " + src);
   Print("[Daxx RM] AUTO-RESTORE: ", src);

   if(EnableTelegram && TelegramOnReset)
      SendTelegram(BuildResetMsg("AUTO ─ " + src));
}

void UpdateNextResetInfo()
{
   string r = "";
   if(AutoResetDailyNextDay)   r += "Daily ";
   if(AutoResetConsNextDay)    r += "Cons ";
   if(AutoResetWeeklyNextWeek) r += "Weekly";
   g_NextResetInfo = (r == "") ? "Tidak ada" : r;
}

//+=================================================================+
//|              RISK LIMIT CHECKS                                   |
//+=================================================================+
void CheckRiskLimits()
{
   if(g_TradingDisabled) return;

   double balance = AccountInfoDouble(ACCOUNT_BALANCE);
   double equity  = AccountInfoDouble(ACCOUNT_EQUITY);

   if(balance > g_PeakBalance) g_PeakBalance = balance;

   if(EnableMaxDrawdown)
   {
      g_DrawdownPercent = (g_PeakBalance > 0) ? ((g_PeakBalance - equity) / g_PeakBalance * 100.0) : 0;
      if(g_DrawdownPercent >= MaxDrawdownPercent)
      { g_DrawdownBreached = true; TriggerBreach(StringFormat("MAX DRAWDOWN %.2f%% >= %.1f%%", g_DrawdownPercent, MaxDrawdownPercent)); return; }
   }
   if(EnableDailyLoss && g_DayStartBalance > 0)
   {
      g_DailyLossPercent = (g_DayStartBalance - equity) / g_DayStartBalance * 100.0;
      if(g_DailyLossPercent >= DailyMaxLossPercent)
      { g_DailyBreached = true; TriggerBreach(StringFormat("DAILY LOSS %.2f%% >= %.1f%%", g_DailyLossPercent, DailyMaxLossPercent)); return; }
   }
   if(EnableWeeklyLoss && g_WeekStartBalance > 0)
   {
      g_WeeklyLossPercent = (g_WeekStartBalance - equity) / g_WeekStartBalance * 100.0;
      if(g_WeeklyLossPercent >= WeeklyMaxLossPercent)
      { g_WeeklyBreached = true; TriggerBreach(StringFormat("WEEKLY LOSS %.2f%% >= %.1f%%", g_WeeklyLossPercent, WeeklyMaxLossPercent)); return; }
   }
}

void TriggerBreach(string reason)
{
   if(g_TradingDisabled) return;

   g_TradingDisabled = true;
   g_EntryDisabled   = true;
   g_PendingDisabled = true;
   g_AlgoDisabled    = true;
   g_BreachReason    = reason;
   g_BreachTime      = TimeCurrent();

   PrintFormat("[Daxx RM] !!! BREACH: %s !!!", reason);

   if(CloseAllOnBreach)      CloseAllPositions();
   if(DeletePendingOnBreach) DeleteAllPendingOrders();
   TurnOffAlgoTrade();

   Alert("[Daxx RM] RISK BREACH!\n" + reason);

   if(EnableTelegram && TelegramOnBreach)
      SendTelegram(BuildBreachMsg(reason));

   UpdateNextResetInfo();
}

void CloseAllPositions()
{
   int total = PositionsTotal();
   for(int i = total - 1; i >= 0; i--)
   {
      if(!PosInfo.SelectByIndex(i)) continue;
      if(FilterByMagic && PosInfo.Magic() != MagicNumber) continue;
      ulong ticket = PosInfo.Ticket();
      if(Trade.PositionClose(ticket, 50))
         PrintFormat("[Daxx RM] Closed #%d %s %.2f", ticket, PosInfo.Symbol(), PosInfo.Volume());
      Sleep(200);
   }
}

void DeleteAllPendingOrders()
{
   int total = OrdersTotal();
   for(int i = total - 1; i >= 0; i--)
   {
      if(!OrdInfo.SelectByIndex(i)) continue;
      if(FilterByMagic && OrdInfo.Magic() != MagicNumber) continue;
      ulong ticket = OrdInfo.Ticket();
      if(Trade.OrderDelete(ticket))
         PrintFormat("[Daxx RM] Deleted pending #%d %s", ticket, OrdInfo.Symbol());
      Sleep(100);
   }
}

void TurnOffAlgoTrade()
{
   g_AlgoDisabled    = true;
   g_TradingDisabled = true;
   ChartSetString(0, CHART_COMMENT, "[Daxx RM] STOPPED: " + g_BreachReason);
}

void ResetSystem()
{
   g_TradingDisabled   = false;
   g_EntryDisabled     = false;
   g_PendingDisabled   = false;
   g_AlgoDisabled      = false;
   g_DailyBreached     = false;
   g_WeeklyBreached    = false;
   g_ConsLossBreached  = false;
   g_DrawdownBreached  = false;
   g_BreachReason      = "";
   g_BreachTime        = 0;
   g_ConsecutiveLoss   = 0;
   g_ConsResetTime     = TimeCurrent();
   g_DailyLossPercent  = 0;
   g_WeeklyLossPercent = 0;
   g_DrawdownPercent   = 0;

   double b = AccountInfoDouble(ACCOUNT_BALANCE);
   g_InitialBalance   = b;
   g_DayStartBalance  = b;
   g_WeekStartBalance = b;
   g_PeakBalance      = b;
   g_DayStartEquity   = AccountInfoDouble(ACCOUNT_EQUITY);

   ChartSetString(0, CHART_COMMENT, "[Daxx RM] RESET — Trading Active");
   Print("[Daxx RM] === MANUAL RESET ===");
   Alert("[Daxx RM] RESET! Trading aktif kembali.");

   if(EnableTelegram && TelegramOnReset)
      SendTelegram(BuildResetMsg("MANUAL"));

   UpdateNextResetInfo();
}

//+=================================================================+

//+=================================================================+
//   TELEGRAM — PLAIN TEXT (tidak ada parse_mode, 100% aman)        |
//   Format rapi dengan emoji + separator Unicode                    |
//   Tidak ada risiko "can't parse entities" apapun                 |
//+=================================================================+

//--- URL Encode: konversi ke UTF-8 bytes lalu percent-encode setiap byte
//    Handles emoji, Unicode (━─), karakter spesial, newline, dll
string UrlEncode(string text)
{
   uchar bytes[];
   int byteLen = StringToCharArray(text, bytes, 0, WHOLE_ARRAY, CP_UTF8);
   if(byteLen <= 1) return "";

   string result = "";
   for(int i = 0; i < byteLen - 1; i++)
   {
      uchar b = bytes[i];
      if((b >= 'A' && b <= 'Z') || (b >= 'a' && b <= 'z') ||
         (b >= '0' && b <= '9') ||
         b == '-' || b == '_' || b == '.' || b == '~')
         result += CharToString(b);
      else
         result += "%" + StringFormat("%02X", (int)b);
   }
   return result;
}

//--- Kirim pesan Telegram — plain text, URL-encoded POST
//    Tidak pakai parse_mode sama sekali → tidak ada risiko parse error
bool SendTelegram(string msg)
{
   if(!EnableTelegram) return false;
   if(TelegramBotToken == "" || TelegramChatID == "") return false;

   string trimmed = msg;
   StringTrimLeft(trimmed);
   StringTrimRight(trimmed);
   if(StringLen(trimmed) == 0)
   {
      Print("[Daxx RM] SendTelegram: pesan kosong, skip.");
      return false;
   }

   string url  = "https://api.telegram.org/bot" + TelegramBotToken + "/sendMessage";
   // Tidak ada parse_mode — plain text murni
   string body = "chat_id=" + UrlEncode(TelegramChatID)
               + "&text="   + UrlEncode(msg);

   char   postData[], result[];
   string respHeaders;
   string reqHeaders = "Content-Type: application/x-www-form-urlencoded\r\n";

   StringToCharArray(body, postData, 0, StringLen(body), CP_UTF8);
   ArrayResize(postData, ArraySize(postData) - 1);

   int res = WebRequest("POST", url, reqHeaders, TelegramTimeoutMs, postData, result, respHeaders);

   if(res == -1)
   {
      int err = GetLastError();
      if(err == 4060 || err == 5203)
         Print("[Daxx RM] Telegram: Izinkan URL di Tools > Options > Expert Advisors > Allow WebRequest > https://api.telegram.org");
      else
         PrintFormat("[Daxx RM] Telegram WebRequest error: %d", err);
      return false;
   }

   string response = CharArrayToString(result);
   if(StringFind(response, "\"ok\":true") >= 0)
   {
      Print("[Daxx RM] Telegram: OK");
      return true;
   }

   PrintFormat("[Daxx RM] Telegram Error (HTTP %d): %s", res, StringSubstr(response, 0, 250));
   return false;
}

//--- Baris balance/equity (plain text)
string AccountStatusLine()
{
   return StringFormat("💰 Balance : %.2f %s  |  Equity : %.2f",
          AccountInfoDouble(ACCOUNT_BALANCE),
          AccountInfoString(ACCOUNT_CURRENCY),
          AccountInfoDouble(ACCOUNT_EQUITY));
}

//--- Header identitas akun — unik per akun, tampil di setiap pesan
//    Gunakan AccountEmoji berbeda tiap MT5 agar mudah dibedakan di grup
string MsgHeader(string iconTitle, string title)
{
   return "┌──────────────────────────┐\n"
        + AccountEmoji + " " + AccountAlias
        + "  |  #" + IntegerToString((int)AccountInfoInteger(ACCOUNT_LOGIN))
        + "  " + AccountInfoString(ACCOUNT_SERVER) + "\n"
        + "├──────────────────────────┤\n"
        + iconTitle + "  " + title + "\n"
        + "└──────────────────────────┘";
}

//+------------------------------------------------------------------+
//| STARTUP MESSAGE                                                  |
//+------------------------------------------------------------------+
string BuildStartupMsg()
{
   return MsgHeader("🚀", "DAXX RISK MANAGER v1 AKTIF") + "\n"
        + "🏦 Broker  : " + AccountInfoString(ACCOUNT_COMPANY) + "\n"
        + "👤 Nama    : " + AccountInfoString(ACCOUNT_NAME) + "\n"
        + "🕐 Waktu   : " + TimeToString(TimeCurrent(), TIME_DATE|TIME_MINUTES) + "\n"
        + "━━━━━━━━━━━━━━━━━━━━━━━━━━\n"
        + "  KONFIGURASI RISK\n"
        + "━━━━━━━━━━━━━━━━━━━━━━━━━━\n"
        + StringFormat("📉 Max Drawdown  : %.1f%%\n", MaxDrawdownPercent)
        + StringFormat("📆 Daily Loss    : %.1f%%\n", DailyMaxLossPercent)
        + StringFormat("📅 Weekly Loss   : %.1f%%\n", WeeklyMaxLossPercent)
        + StringFormat("🔴 Cons. Loss    : %d trades\n", MaxConsecutiveLoss)
        + "━━━━━━━━━━━━━━━━━━━━━━━━━━\n"
        + "🔄 Auto Reset : "
        + (AutoResetDailyNextDay   ? "Daily[ON] " : "Daily[OFF] ")
        + (AutoResetConsNextDay    ? "Cons[ON] "  : "Cons[OFF] ")
        + (AutoResetWeeklyNextWeek ? "Weekly[ON]" : "Weekly[OFF]") + "\n"
        + "🗑  Auto Del Pending : " + (AutoDeleteNewPending ? "AKTIF" : "OFF") + "\n"
        + "━━━━━━━━━━━━━━━━━━━━━━━━━━\n"
        + AccountStatusLine();
}

//+------------------------------------------------------------------+
//| BREACH MESSAGE                                                   |
//+------------------------------------------------------------------+
string BuildBreachMsg(string reason)
{
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   double eq  = AccountInfoDouble(ACCOUNT_EQUITY);
   string cur = AccountInfoString(ACCOUNT_CURRENCY);

   string autoNote = "";
   if(g_DailyBreached    && AutoResetDailyNextDay)   autoNote += "\n  Auto-reset besok  : Daily Loss";
   if(g_ConsLossBreached && AutoResetConsNextDay)     autoNote += "\n  Auto-reset besok  : Cons. Loss";
   if(g_WeeklyBreached   && AutoResetWeeklyNextWeek) autoNote += "\n  Auto-reset Senin  : Weekly Loss";
   if(g_DrawdownBreached && AutoResetDrawdown)        autoNote += "\n  Auto-reset besok  : Drawdown";
   if(autoNote == "") autoNote = "\n  Reset manual diperlukan!";

   return MsgHeader("🚨", "RISK BREACH - TRADING DIHENTIKAN") + "\n"
        + "❌ Alasan   : " + reason + "\n"
        + "🕐 Waktu    : " + TimeToString(g_BreachTime, TIME_DATE|TIME_MINUTES) + "\n"
        + "━━━━━━━━━━━━━━━━━━━━━━━━━━\n"
        + StringFormat("💰 Balance     : %.2f %s\n", bal, cur)
        + StringFormat("📊 Equity      : %.2f %s\n", eq, cur)
        + StringFormat("📉 Drawdown    : %.2f%%\n", g_DrawdownPercent)
        + StringFormat("📆 Daily Loss  : %.2f%%\n", g_DailyLossPercent)
        + StringFormat("📅 Weekly Loss : %.2f%%\n", g_WeeklyLossPercent)
        + StringFormat("🔴 Cons. Loss  : %d\n", g_ConsecutiveLoss)
        + "━━━━━━━━━━━━━━━━━━━━━━━━━━"
        + autoNote;
}

//+------------------------------------------------------------------+
//| CLOSE TRADE REPORT                                               |
//+------------------------------------------------------------------+
string BuildCloseTradeMsg(ulong ticket, string symbol, long dtype,
                          double volume, double openPrice, double closePrice,
                          datetime openTime, datetime closeTime, string duration,
                          double profit, double swap, double commission,
                          double totalPL, long magic)
{
   string dir   = (dtype == DEAL_TYPE_BUY) ? "BUY" : "SELL";
   bool   isWin = (totalPL >= 0);
   string sign  = isWin ? "+" : "";
   string cur   = AccountInfoString(ACCOUNT_CURRENCY);

   double point   = SymbolInfoDouble(symbol, SYMBOL_POINT);
   int    digits  = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
   double pipSize = (digits == 3 || digits == 5) ? point * 10 : point;
   double pips    = (pipSize > 0) ? ((dtype == DEAL_TYPE_BUY)
                      ? (closePrice - openPrice) / pipSize
                      : (openPrice - closePrice) / pipSize) : 0;
   int    wr      = (g_DayTotalTrades > 0)
                  ? (int)MathRound((double)g_DayWins / g_DayTotalTrades * 100.0) : 0;

   string winIcon = isWin ? "🟢" : "🔴";
   string title   = isWin ? "TRADE CLOSED  WIN" : "TRADE CLOSED  LOSS";

   return MsgHeader(winIcon, title) + "\n"
        + "📌 Symbol  : " + symbol + "  " + dir + "\n"
        + StringFormat("📦 Volume  : %.2f lots\n", volume)
        + StringFormat("🔓 Open    : %.5f  %s\n", openPrice,  TimeToString(openTime,  TIME_DATE|TIME_MINUTES))
        + StringFormat("🔒 Close   : %.5f  %s\n", closePrice, TimeToString(closeTime, TIME_DATE|TIME_MINUTES))
        + "⏱  Durasi  : " + duration + "\n"
        + StringFormat("📐 Pips    : %s%.1f pips\n", sign, pips)
        + "━━━━━━━━━━━━━━━━━━━━━━━━━━\n"
        + StringFormat("💵 Profit  : %s%.2f %s\n", sign, profit, cur)
        + StringFormat("🔄 Swap    : %.2f   Komisi : %.2f\n", swap, commission)
        + StringFormat("💹 Total PL: %s%.2f %s\n", sign, totalPL, cur)
        + "━━━━━━━━━━━━━━━━━━━━━━━━━━\n"
        + StringFormat("📊 Hari ini: %d trades  W:%d  L:%d  WR:%d%%\n",
                       g_DayTotalTrades, g_DayWins, g_DayLosses, wr)
        + StringFormat("🔴 ConsLoss: %d / %d\n", g_ConsecutiveLoss, MaxConsecutiveLoss)
        + "──────────────────────────\n"
        + AccountStatusLine();
}

//+------------------------------------------------------------------+
//| AUTO DELETE PENDING MESSAGE                                      |
//+------------------------------------------------------------------+
string BuildAutoDeletePendingMsg(ulong ticket, string sym, string ordType, double vol, double price)
{
   return MsgHeader("🗑", "AUTO DELETE PENDING") + "\n"
        + "🎫 Ticket : #" + IntegerToString((int)ticket) + "\n"
        + "📌 Symbol : " + sym + "  " + ordType + "\n"
        + StringFormat("📦 Volume : %.2f lots\n", vol)
        + StringFormat("🎯 Price  : %.5f\n", price)
        + "🔒 Alasan : " + (g_BreachReason != "" ? g_BreachReason : "Manual block") + "\n"
        + "──────────────────────────\n"
        + AccountStatusLine();
}

//+------------------------------------------------------------------+
//| MANUAL TOGGLE MESSAGE                                            |
//+------------------------------------------------------------------+
string BuildManualToggleMsg(string feature, string action, bool isOff)
{
   string icon = isOff ? "⛔" : "✅";
   return MsgHeader(icon, "MANUAL TOGGLE") + "\n"
        + "⚙  Fitur  : " + feature + "\n"
        + "🔄 Status : " + action + "\n"
        + "🕐 Waktu  : " + TimeToString(TimeCurrent(), TIME_DATE|TIME_MINUTES) + "\n"
        + "──────────────────────────\n"
        + AccountStatusLine();
}

//+------------------------------------------------------------------+
//| DAILY SUMMARY MESSAGE                                            |
//+------------------------------------------------------------------+
string BuildDailySummaryMsg(double prevBal)
{
   double currBal = AccountInfoDouble(ACCOUNT_BALANCE);
   string cur     = AccountInfoString(ACCOUNT_CURRENCY);
   double pl      = currBal - prevBal;
   double pct     = (prevBal > 0) ? (pl / prevBal * 100.0) : 0;
   string sign    = (pl >= 0) ? "+" : "";
   int    wr      = (g_DayTotalTrades > 0)
                  ? (int)MathRound((double)g_DayWins / g_DayTotalTrades * 100.0) : 0;
   string plIcon  = (pl >= 0) ? "🟢" : "🔴";

   return MsgHeader("📊", "DAILY SUMMARY  " + TimeToString(TimeCurrent(), TIME_DATE)) + "\n"
        + plIcon + " P&L       : " + sign
          + StringFormat("%.2f %s (%.2f%%)\n", pl, cur, pct)
        + StringFormat("📈 Trades   : %d  W:%d  L:%d  WR:%d%%\n",
                       g_DayTotalTrades, g_DayWins, g_DayLosses, wr)
        + "━━━━━━━━━━━━━━━━━━━━━━━━━━\n"
        + StringFormat("💼 Bal Awal : %.2f %s\n", prevBal, cur)
        + StringFormat("💰 Bal Akhir: %.2f %s\n", currBal, cur)
        + StringFormat("📉 Daily Lmt: %.1f%%\n", DailyMaxLossPercent)
        + StringFormat("🔴 ConsLoss : %d / %d\n", g_ConsecutiveLoss, MaxConsecutiveLoss)
        + "━━━━━━━━━━━━━━━━━━━━━━━━━━\n"
        + (AutoResetDailyNextDay
           ? "🔄 Daily & ConsLoss di-reset besok"
           : "  Tidak ada auto-reset");
}

//+------------------------------------------------------------------+
//| WEEKLY SUMMARY MESSAGE                                           |
//+------------------------------------------------------------------+
string BuildWeeklySummaryMsg(double prevBal)
{
   double currBal = AccountInfoDouble(ACCOUNT_BALANCE);
   string cur     = AccountInfoString(ACCOUNT_CURRENCY);
   double pl      = currBal - prevBal;
   double pct     = (prevBal > 0) ? (pl / prevBal * 100.0) : 0;
   string sign    = (pl >= 0) ? "+" : "";
   string plIcon  = (pl >= 0) ? "🟢" : "🔴";

   return MsgHeader("📅", "WEEKLY SUMMARY  Minggu Lalu") + "\n"
        + plIcon + " P&L       : " + sign
          + StringFormat("%.2f %s (%.2f%%)\n", pl, cur, pct)
        + StringFormat("📈 Trades   : %d\n", g_WeekTotalTrades)
        + "━━━━━━━━━━━━━━━━━━━━━━━━━━\n"
        + StringFormat("💼 Bal Awal : %.2f %s\n", prevBal, cur)
        + StringFormat("💰 Bal Akhir: %.2f %s\n", currBal, cur)
        + StringFormat("📅 Weekly L : %.1f%%\n", WeeklyMaxLossPercent)
        + "━━━━━━━━━━━━━━━━━━━━━━━━━━\n"
        + (AutoResetWeeklyNextWeek
           ? "🔄 Weekly counter di-reset minggu ini"
           : "  Tidak ada auto-reset");
}

//+------------------------------------------------------------------+
//| NEW DAY MESSAGE                                                  |
//+------------------------------------------------------------------+
string BuildNewDayMsg()
{
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   string cur = AccountInfoString(ACCOUNT_CURRENCY);
   string r   = "";
   if(AutoResetDailyNextDay) r += "Daily ";
   if(AutoResetConsNextDay)  r += "ConsLoss ";
   if(AutoResetDrawdown)     r += "Drawdown";
   StringTrimRight(r);
   if(r == "") r = "Tidak ada";

   return MsgHeader("🌅", "HARI BARU  " + TimeToString(TimeCurrent(), TIME_DATE)) + "\n"
        + StringFormat("💰 Balance   : %.2f %s\n", bal, cur)
        + "🔄 Reset     : " + r + "\n"
        + StringFormat("🎯 Daily Lmt : %.1f%%", DailyMaxLossPercent);
}

//+------------------------------------------------------------------+
//| NEW WEEK MESSAGE                                                 |
//+------------------------------------------------------------------+
string BuildNewWeekMsg()
{
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   string cur = AccountInfoString(ACCOUNT_CURRENCY);
   return MsgHeader("📅", "MINGGU BARU DIMULAI") + "\n"
        + StringFormat("💰 Balance      : %.2f %s\n", bal, cur)
        + StringFormat("🎯 Weekly Limit : %.1f%%\n", WeeklyMaxLossPercent)
        + (AutoResetWeeklyNextWeek
           ? "🔄 Weekly counter di-reset"
           : "  Weekly tidak di-reset");
}

//+------------------------------------------------------------------+
//| RESET MESSAGE                                                    |
//+------------------------------------------------------------------+
string BuildResetMsg(string resetType)
{
   return MsgHeader("✅", "RISK MANAGER RESET") + "\n"
        + "🔁 Tipe  : " + resetType + "\n"
        + "🕐 Waktu : " + TimeToString(TimeCurrent(), TIME_DATE|TIME_MINUTES) + "\n"
        + "🔄 Semua counter direset ke 0\n"
        + "▶  Trading diaktifkan kembali\n"
        + "──────────────────────────\n"
        + AccountStatusLine();
}

void CreateRect(string name, int x, int y, int w, int h, color bg, color border, int bw=1)
{
   ObjectDelete(0, name);
   ObjectCreate(0, name, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_XSIZE, w);
   ObjectSetInteger(0, name, OBJPROP_YSIZE, h);
   ObjectSetInteger(0, name, OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, name, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, name, OBJPROP_COLOR, border);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, bw);
   ObjectSetInteger(0, name, OBJPROP_BACK, false);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_ZORDER, 0);
}

void CreateLabel(string name, int x, int y, string text, color clr, int fs=9, string font="Consolas")
{
   ObjectDelete(0, name);
   ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetString(0, name,  OBJPROP_TEXT, text);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, fs);
   ObjectSetString(0, name,  OBJPROP_FONT, font);
   ObjectSetInteger(0, name, OBJPROP_BACK, false);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_ZORDER, 5);
}

void CreateButton(string name, int x, int y, int w, int h, string text, color bg, color tc, int fs=8)
{
   ObjectDelete(0, name);
   ObjectCreate(0, name, OBJ_BUTTON, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_XSIZE, w);
   ObjectSetInteger(0, name, OBJPROP_YSIZE, h);
   ObjectSetString(0, name,  OBJPROP_TEXT, text);
   ObjectSetInteger(0, name, OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, name, OBJPROP_COLOR, tc);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, fs);
   ObjectSetInteger(0, name, OBJPROP_BORDER_COLOR, PanelBorderColor);
   ObjectSetInteger(0, name, OBJPROP_BACK, false);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_ZORDER, 10);
}

void SetLabel(string name, string text, color clr)
{
   if(ObjectFind(0, name) >= 0)
   {
      ObjectSetString(0,  name, OBJPROP_TEXT, text);
      ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   }
}

color ColorThr(double val, double maxVal)
{
   if(val < maxVal * 0.70) return TextOK;
   if(val < maxVal * 0.90) return TextWarning;
   return TextDanger;
}

void CreatePanel()
{
   int x = PanelX, y = PanelY;
   int W = 298, H = 502;
   int px = x + 10, row = y + 10, rH = 17;

   // Main BG
   CreateRect(PANEL_PREFIX+"BG",       x, y, W, H, PanelBgColor, PanelBorderColor, 2);

   // Title bar
   CreateRect(PANEL_PREFIX+"TitleBar", x, y, W, 22, C'0,35,75', PanelBorderColor, 1);
   CreateLabel(PANEL_PREFIX+"TitleL",  px, row, "DAXX RISK MANAGER  v1", TextTitle, 10, "Consolas Bold");
   row += 24;

   // Account identity bar
   CreateRect(PANEL_PREFIX+"AliasBar", x, row-1, W, rH+3, C'5,50,100', C'0,120,220', 1);
   CreateLabel(PANEL_PREFIX+"AliasLbl",px, row, "Loading...", C'180,225,255', 8, "Consolas");
   row += rH + 5;

   // ACCOUNT
   CreateLabel(PANEL_PREFIX+"SA", px, row, "-- ACCOUNT ----------------------------", C'45,45,85', 8); row += rH;
   CreateLabel(PANEL_PREFIX+"LBal",px, row, "Balance    :", TextNormal, 9);
   CreateLabel(PANEL_PREFIX+"VBal",px+112, row, "─", TextOK, 9);         row += rH;
   CreateLabel(PANEL_PREFIX+"LEq", px, row, "Equity     :", TextNormal, 9);
   CreateLabel(PANEL_PREFIX+"VEq", px+112, row, "─", TextOK, 9);         row += rH;
   CreateLabel(PANEL_PREFIX+"LPk", px, row, "Peak Bal   :", TextNormal, 9);
   CreateLabel(PANEL_PREFIX+"VPk", px+112, row, "─", TextNormal, 9);     row += rH + 3;

   // RISK METRICS
   CreateLabel(PANEL_PREFIX+"SR", px, row, "-- RISK METRICS -----------------------", C'45,45,85', 8); row += rH;
   CreateLabel(PANEL_PREFIX+"LDD",px, row, "DrawDown   :", TextNormal, 9);
   CreateLabel(PANEL_PREFIX+"VDD",px+112, row, "─", TextOK, 9);          row += rH;
   CreateLabel(PANEL_PREFIX+"LDL",px, row, "Daily Loss :", TextNormal, 9);
   CreateLabel(PANEL_PREFIX+"VDL",px+112, row, "─", TextOK, 9);          row += rH;
   CreateLabel(PANEL_PREFIX+"LWL",px, row, "Weekly Loss:", TextNormal, 9);
   CreateLabel(PANEL_PREFIX+"VWL",px+112, row, "─", TextOK, 9);          row += rH;
   CreateLabel(PANEL_PREFIX+"LCL",px, row, "Cons. Loss :", TextNormal, 9);
   CreateLabel(PANEL_PREFIX+"VCL",px+112, row, "─", TextOK, 9);          row += rH + 3;

   // STATUS
   CreateLabel(PANEL_PREFIX+"SS", px, row, "-- STATUS -----------------------------", C'45,45,85', 8); row += rH;
   CreateLabel(PANEL_PREFIX+"LTr",px, row, "Trading    :", TextNormal, 9);
   CreateLabel(PANEL_PREFIX+"VTr",px+112, row, "ACTIVE",   TextOK, 9);   row += rH;
   CreateLabel(PANEL_PREFIX+"LEn",px, row, "Entry      :", TextNormal, 9);
   CreateLabel(PANEL_PREFIX+"VEn",px+112, row, "ALLOWED",  TextOK, 9);   row += rH;
   CreateLabel(PANEL_PREFIX+"LPn",px, row, "Pending    :", TextNormal, 9);
   CreateLabel(PANEL_PREFIX+"VPn",px+112, row, "ALLOWED",  TextOK, 9);   row += rH;
   CreateLabel(PANEL_PREFIX+"LAl",px, row, "AlgoTrade  :", TextNormal, 9);
   CreateLabel(PANEL_PREFIX+"VAl",px+112, row, "ON",       TextOK, 9);   row += rH;
   CreateLabel(PANEL_PREFIX+"LTG",px, row, "Telegram   :", TextNormal, 9);
   CreateLabel(PANEL_PREFIX+"VTG",px+112, row, EnableTelegram ? "ON" : "OFF",
               EnableTelegram ? TextOK : C'60,60,60', 9);                row += rH + 3;

   // AUTO RESET
   CreateLabel(PANEL_PREFIX+"SAR",px, row, "-- AUTO RESET -------------------------", C'45,45,85', 8); row += rH;
   CreateLabel(PANEL_PREFIX+"VAR",px, row, "Loading...", C'100,145,210', 8);                           row += rH + 2;

   // BREACH INFO
   CreateLabel(PANEL_PREFIX+"VBR",px, row, "All limits within safe range", TextOK, 8);                 row += rH + 4;

   // BE & TRAILING STOP
   CreateLabel(PANEL_PREFIX+"SBT", px, row, "-- BREAKEVEN & TRAILING ---------------", C'45,45,85', 8); row += rH;
   CreateLabel(PANEL_PREFIX+"LBE", px, row, "Breakeven  :", TextNormal, 9);
   CreateLabel(PANEL_PREFIX+"VBE", px+112, row, "OFF", C'60,60,60', 9);   row += rH;
   CreateLabel(PANEL_PREFIX+"LTS", px, row, "Trailing   :", TextNormal, 9);
   CreateLabel(PANEL_PREFIX+"VTS", px+112, row, "OFF", C'60,60,60', 9);   row += rH;
   CreateLabel(PANEL_PREFIX+"LRS", px, row, "Req.SL     :", TextNormal, 9);
   CreateLabel(PANEL_PREFIX+"VRS", px+112, row, RequireManualSL ? "YES" : "NO",
               RequireManualSL ? C'100,160,255' : TextWarning, 9);        row += rH;
   CreateLabel(PANEL_PREFIX+"LBC", px, row, "BE Active  :", TextNormal, 9);
   CreateLabel(PANEL_PREFIX+"VBC", px+112, row, "0 pos", TextNormal, 9);  row += rH;
   CreateLabel(PANEL_PREFIX+"LTC", px, row, "TS Active  :", TextNormal, 9);
   CreateLabel(PANEL_PREFIX+"VTC", px+112, row, "0 pos", TextNormal, 9);  row += rH + 3;

   // BUTTONS
   int bY = y + H - 36;
   CreateButton(PANEL_PREFIX+"BtnReset",   x+5,        bY, 72, 22, "RESET",    C'0,100,45', clrWhite, 8);
   CreateButton(PANEL_PREFIX+"BtnEntry",   x+5+76,     bY, 62, 22, "ENT OFF",  C'90,50,0',  clrWhite, 8);
   CreateButton(PANEL_PREFIX+"BtnPending", x+5+76+66,  bY, 62, 22, "PND OFF",  C'65,0,75',  clrWhite, 8);
   CreateButton(PANEL_PREFIX+"BtnAlgo",    x+5+76+132, bY, 62, 22, "ALGO OFF", C'75,0,0',   clrWhite, 8);

   ChartRedraw();
}

void UpdatePanel()
{
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   double eq  = AccountInfoDouble(ACCOUNT_EQUITY);
   string cur = AccountInfoString(ACCOUNT_CURRENCY);

   SetLabel(PANEL_PREFIX+"AliasLbl",
            AccountAlias + "  |  #" + IntegerToString((int)AccountInfoInteger(ACCOUNT_LOGIN))
            + "  |  " + AccountInfoString(ACCOUNT_SERVER),
            C'175,220,255');

   color eqC = (eq >= bal) ? TextOK : (eq < bal * 0.95 ? TextDanger : TextWarning);
   SetLabel(PANEL_PREFIX+"VBal", StringFormat("%.2f %s", bal, cur), TextNormal);
   SetLabel(PANEL_PREFIX+"VEq",  StringFormat("%.2f %s", eq,  cur), eqC);
   SetLabel(PANEL_PREFIX+"VPk",  StringFormat("%.2f %s", g_PeakBalance, cur), TextNormal);

   SetLabel(PANEL_PREFIX+"VDD",  StringFormat("%.2f%% / %.1f%%", g_DrawdownPercent,   MaxDrawdownPercent),  ColorThr(g_DrawdownPercent,  MaxDrawdownPercent));
   SetLabel(PANEL_PREFIX+"VDL",  StringFormat("%.2f%% / %.1f%%", g_DailyLossPercent,  DailyMaxLossPercent), ColorThr(g_DailyLossPercent, DailyMaxLossPercent));
   SetLabel(PANEL_PREFIX+"VWL",  StringFormat("%.2f%% / %.1f%%", g_WeeklyLossPercent, WeeklyMaxLossPercent),ColorThr(g_WeeklyLossPercent,WeeklyMaxLossPercent));

   color clC = (g_ConsecutiveLoss < MaxConsecutiveLoss-1) ? TextOK :
               (g_ConsecutiveLoss < MaxConsecutiveLoss)   ? TextWarning : TextDanger;
   SetLabel(PANEL_PREFIX+"VCL",  StringFormat("%d / %d", g_ConsecutiveLoss, MaxConsecutiveLoss), clC);

   SetLabel(PANEL_PREFIX+"VTr", g_TradingDisabled ? "STOPPED"  : "ACTIVE",  g_TradingDisabled ? TextDanger  : TextOK);
   SetLabel(PANEL_PREFIX+"VEn", g_EntryDisabled   ? "DISABLED" : "ALLOWED", g_EntryDisabled   ? TextWarning : TextOK);
   SetLabel(PANEL_PREFIX+"VPn", g_PendingDisabled ? "DISABLED" : "ALLOWED", g_PendingDisabled ? TextWarning : TextOK);
   SetLabel(PANEL_PREFIX+"VAl", g_AlgoDisabled    ? "OFF"      : "ON",      g_AlgoDisabled    ? TextDanger  : TextOK);

   SetLabel(PANEL_PREFIX+"VAR", "Reset: " + g_NextResetInfo, C'100,145,210');

   if(g_BreachReason != "")
   {
      string s = (StringLen(g_BreachReason) > 44) ? StringSubstr(g_BreachReason,0,44)+".." : g_BreachReason;
      SetLabel(PANEL_PREFIX+"VBR", "BREACH: " + s, TextDanger);
   }
   else
      SetLabel(PANEL_PREFIX+"VBR", "All limits within safe range", TextOK);

   if(ObjectFind(0,PANEL_PREFIX+"BtnEntry")   >= 0) ObjectSetString(0,PANEL_PREFIX+"BtnEntry",   OBJPROP_TEXT, g_EntryDisabled   ? "ENT ON"  : "ENT OFF");
   if(ObjectFind(0,PANEL_PREFIX+"BtnPending") >= 0) ObjectSetString(0,PANEL_PREFIX+"BtnPending", OBJPROP_TEXT, g_PendingDisabled ? "PND ON"  : "PND OFF");
   if(ObjectFind(0,PANEL_PREFIX+"BtnAlgo")    >= 0) ObjectSetString(0,PANEL_PREFIX+"BtnAlgo",    OBJPROP_TEXT, g_AlgoDisabled    ? "ALGO ON" : "ALGO OFF");

   // BE & TS status
   if(EnableBreakEven)
   {
      string bePips = StringFormat("ON  trig:%.0fpips  off:%.0fpips", BE_TriggerPips, BE_OffsetPips);
      SetLabel(PANEL_PREFIX+"VBE", bePips, TextOK);
   }
   else
      SetLabel(PANEL_PREFIX+"VBE", "OFF", C'60,60,60');

   if(EnableTrailingStop)
   {
      string tsPips = StringFormat("ON  trig:%.0fpips  step:%.0fpips", TS_TriggerPips, TS_StepPips);
      SetLabel(PANEL_PREFIX+"VTS", tsPips, TextOK);
   }
   else
      SetLabel(PANEL_PREFIX+"VTS", "OFF", C'60,60,60');

   SetLabel(PANEL_PREFIX+"VBC",
            StringFormat("%d pos", g_ActiveBE),
            g_ActiveBE > 0 ? TextOK : TextNormal);
   SetLabel(PANEL_PREFIX+"VTC",
            StringFormat("%d pos", g_ActiveTS),
            g_ActiveTS > 0 ? C'0,200,255' : TextNormal);

   ChartRedraw();
}

void DeletePanel()
{
   int total = ObjectsTotal(0, 0, -1);
   for(int i = total-1; i >= 0; i--)
   {
      string name = ObjectName(0, i, 0, -1);
      if(StringFind(name, PANEL_PREFIX) == 0) ObjectDelete(0, name);
   }
   ChartRedraw();
}

//+------------------------------------------------------------------+
//| EXTERNAL CHECK HELPERS                                            |
//+------------------------------------------------------------------+
bool IsEntryAllowed()   { return !g_TradingDisabled && !g_EntryDisabled; }
bool IsPendingAllowed() { return !g_TradingDisabled && !g_PendingDisabled; }
bool IsTradingBlocked() { return g_TradingDisabled; }

//+------------------------------------------------------------------+
//| END — Daxx Risk Manager v1                                        |
//+------------------------------------------------------------------+
