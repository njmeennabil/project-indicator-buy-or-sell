//+------------------------------------------------------------------+
//|                                             PositionAdvisor.mq5  |
//|  Dashboard scalping:                                             |
//|   1. Bila nak BUY / SELL (signal + Entry, SL, TP, lot ikut risk) |
//|   2. Position mana patut CLOSE, ALIH SL (trailing), atau HOLD     |
//|  Default: NASIHAT SAHAJA. Tiada trade automatik kecuali anda     |
//|  hidupkan InpAutoTrade / InpAutoClose / InpAutoMoveSL.           |
//+------------------------------------------------------------------+
#property copyright   "Project Indicator Buy or Sell"
#property version     "1.10"
#property description "Dashboard: bila BUY/SELL dan position mana patut CLOSE."
#property description "Default nasihat sahaja. Uji di akaun DEMO dahulu."

#include <Trade/Trade.mqh>
#include <ScalpSignal/SignalCore.mqh>

input group "=== Signal ==="
input ENUM_TIMEFRAMES InpTimeframe   = PERIOD_CURRENT; // Timeframe signal (M15 disyorkan)
input ENUM_ENTRY_MODE InpEntryMode   = ENTRY_PULLBACK; // Jenis entry
input int    InpFastEMA        = 9;      // EMA cepat
input int    InpSlowEMA        = 21;     // EMA perlahan
input int    InpTrendEMA       = 200;    // EMA trend
input int    InpRSIPeriod      = 14;     // Tempoh RSI
input double InpRSIBuyMin      = 50.0;   // RSI min untuk BUY (mod cross)
input double InpRSIBuyMax      = 70.0;   // RSI max untuk BUY (mod cross)
input double InpRSISellMin     = 30.0;   // RSI min untuk SELL (mod cross)
input double InpRSISellMax     = 50.0;   // RSI max untuk SELL (mod cross)
input int    InpATRPeriod      = 14;     // Tempoh ATR
input double InpMinATRPoints   = 0.0;    // ATR minimum (points), 0 = tiada
input int    InpSignalValidBars= 3;      // Signal masih valid selama N bar
input int    InpLookback       = 100;    // Imbas N bar untuk signal terakhir

input group "=== Sesi ==="
input bool   InpUseSession     = true;   // Signal dalam sesi London/NY sahaja
input int    InpSessionStartUTC= 7;      // Sesi mula (jam UTC)
input int    InpSessionEndUTC  = 17;     // Sesi tamat (jam UTC)
input int    InpServerGMTOffset= 99;     // Offset jam server dari UTC (99 = auto)

input group "=== Risiko & Sasaran ==="
input double InpSLATRMult      = 2.0;    // SL = ATR x nilai ini
input double InpTP1R           = 1.0;    // 1R: trailing/breakeven mula
input double InpTP2R           = 3.0;    // TP (R): sasaran akhir
input double InpRiskPercent    = 1.0;    // Risiko setiap trade (% equity)
input double InpMaxCostPct     = 10.0;   // Jangan entry jika spread > N% jarak SL (0 = tiada)
input int    InpMaxSpreadPoints= 0;      // Spread max untuk entry (points), 0 = tiada
input double InpMaxChaseATR    = 1.0;    // Jangan kejar jika harga lari > N x ATR dari signal

input group "=== Peraturan keluar ==="
input double InpTrailATR       = 1.5;    // Trailing SL = N x ATR dari harga terbaik (0 = tiada)
input double InpBETriggerR     = 0.0;    // Alih SL ke breakeven pada N R (0 = tiada)
input int    InpBEBufferPoints = 10;     // SL breakeven + N points (tutup kos spread)
input bool   InpExitOpposite   = true;   // CLOSE bila signal bertentangan
input bool   InpExitMomentum   = false;  // CLOSE bila momentum patah (ujian: memotong untung)
input bool   InpExitRSI        = false;  // CLOSE bila RSI melampau semasa untung
input double InpRSIExitBuy     = 75.0;   // BUY untung: close bila RSI >=
input double InpRSIExitSell    = 25.0;   // SELL untung: close bila RSI <=

input group "=== Position ==="
input bool   InpOnlyChartSymbol= false;  // Nilai position simbol chart sahaja
input long   InpMagicFilter    = -1;     // Tapis magic number (-1 = semua, 0 = manual)
input ulong  InpMagic          = 20261216; // Magic untuk order dari EA ini

input group "=== Automatik (berhati-hati) ==="
input bool   InpAutoTrade      = false;  // Buka trade automatik bila signal (untuk backtest/demo)
input int    InpMaxAutoTrades  = 1;      // Max position automatik serentak
input bool   InpAutoClose      = false;  // Close automatik bila cadangan CLOSE
input bool   InpAutoMoveSL     = false;  // Alih SL (trailing/BE) automatik
input bool   InpConfirmClicks  = true;   // Minta pengesahan bila tekan butang

input group "=== Alert ==="
input bool   InpAlertPopup     = true;   // Popup alert
input bool   InpAlertPush      = false;  // Push notification ke telefon

input group "=== Paparan ==="
input int    InpX              = 10;     // Kedudukan X panel
input int    InpY              = 25;     // Kedudukan Y panel
input int    InpFontSize       = 9;      // Saiz font
input int    InpMaxRows        = 12;     // Max baris position

#define PFX "PA_"

struct PosRow
  {
   ulong             ticket;
   string            sym;
   bool              isBuy;
   double            lots;
   double            profit;
   double            r;
   double            newSL;
   ENUM_ADVICE       adv;
   string            reason;
   long              magic;
  };

CTrade          g_trade;
SignalParams    g_p;
CSignalEngine  *g_engines[];
ENUM_TIMEFRAMES g_tf;
int             g_gmtOffset=0;
datetime        g_lastBar=0;
bool            g_firstRun=true;
ulong           g_advTickets[];
int             g_advValues[];
ulong           g_rowTicket[];
double          g_rowNewSL[];
int             g_rows=12;
//--- geometri panel
int             g_lh=18;
int             g_col2=360;
int             g_w=880;
int             g_rowsY=0;

//+------------------------------------------------------------------+
//| Utiliti                                                          |
//+------------------------------------------------------------------+
string TfName(const ENUM_TIMEFRAMES tf)
  {
   return StringSubstr(EnumToString(tf),7);
  }

string Trunc(const string s)
  {
   if(StringLen(s)<=62)
      return s;
   return StringSubstr(s,0,60)+"..";
  }

int VolumeDigits(const double step)
  {
   if(step>=1.0)
      return 0;
   return (int)MathCeil(-MathLog10(step)-1e-9);
  }

bool IsTester(void)
  {
   return (MQLInfoInteger(MQL_TESTER)!=0);
  }

void Notify(const string msg)
  {
   if(InpAlertPopup && !IsTester())
      Alert(msg);
   else
      Print(msg);
   if(InpAlertPush && !IsTester())
      SendNotification(msg);
  }

bool Confirm(const string msg)
  {
   if(!InpConfirmClicks || IsTester())
      return true;
   return (MessageBox(msg,"Position Advisor",MB_YESNO|MB_ICONQUESTION)==IDYES);
  }

bool InSession(void)
  {
   return InSessionUTC(UtcHour(TimeCurrent(),g_gmtOffset),g_p);
  }

//--- kos spread sebagai % daripada jarak SL (pembunuh utama scalping)
double CostPct(const MarketState &m)
  {
   double risk=m.atr*g_p.slAtrMult;
   if(risk<=0.0)
      return 0.0;
   double spread=SymbolInfoDouble(_Symbol,SYMBOL_ASK)-SymbolInfoDouble(_Symbol,SYMBOL_BID);
   return 100.0*spread/risk;
  }

//+------------------------------------------------------------------+
//| Enjin per simbol                                                 |
//+------------------------------------------------------------------+
CSignalEngine *GetEngine(const string sym)
  {
   for(int i=0; i<ArraySize(g_engines); i++)
      if(g_engines[i].GetSymbol()==sym)
         return g_engines[i];
   CSignalEngine *e=new CSignalEngine();
   if(!e.Init(sym,g_tf,g_p,g_gmtOffset))
     {
      delete e;
      return NULL;
     }
   int n=ArraySize(g_engines);
   ArrayResize(g_engines,n+1);
   g_engines[n]=e;
   return e;
  }

bool ReadState(const string sym,MarketState &m)
  {
   ResetState(m);
   CSignalEngine *e=GetEngine(sym);
   if(e==NULL)
      return false;
   return e.Read(InpLookback,m);
  }

//+------------------------------------------------------------------+
//| Kira lot ikut % risiko                                           |
//+------------------------------------------------------------------+
double CalcLot(const string sym,const bool isBuy,const double entry,const double sl)
  {
   double pnl=0.0;
   ENUM_ORDER_TYPE type=isBuy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   if(!OrderCalcProfit(type,sym,1.0,entry,sl,pnl))
      return 0.0;
   double lossPerLot=MathAbs(pnl);
   if(lossPerLot<=0.0)
      return 0.0;
   double riskMoney=AccountInfoDouble(ACCOUNT_EQUITY)*InpRiskPercent/100.0;
   double step=SymbolInfoDouble(sym,SYMBOL_VOLUME_STEP);
   double vmin=SymbolInfoDouble(sym,SYMBOL_VOLUME_MIN);
   double vmax=SymbolInfoDouble(sym,SYMBOL_VOLUME_MAX);
   if(step<=0.0)
      step=0.01;
   double lots=MathFloor((riskMoney/lossPerLot)/step)*step;
   if(lots<vmin)
      lots=vmin;
   if(lots>vmax)
      lots=vmax;
   return NormalizeDouble(lots,VolumeDigits(step));
  }

//+------------------------------------------------------------------+
//| Pelan entry pada harga semasa                                    |
//+------------------------------------------------------------------+
struct EntryPlan
  {
   bool              valid;
   bool              isBuy;
   double            price;
   double            sl;
   double            tp1;
   double            tp2;
   double            lots;
  };

bool BuildPlan(const bool isBuy,const MarketState &m,EntryPlan &pl)
  {
   pl.valid=false;
   pl.isBuy=isBuy;
   pl.price=isBuy ? SymbolInfoDouble(_Symbol,SYMBOL_ASK) : SymbolInfoDouble(_Symbol,SYMBOL_BID);
   pl.sl=0.0;
   pl.tp1=0.0;
   pl.tp2=0.0;
   pl.lots=0.0;
   if(!m.ready || m.atr<=0.0 || pl.price<=0.0)
      return false;
   double risk=m.atr*g_p.slAtrMult;
   double minDist=(SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL)+SymbolInfoInteger(_Symbol,SYMBOL_SPREAD))*_Point;
   if(risk<minDist)
      risk=minDist;
   double dir=isBuy ? 1.0 : -1.0;
   pl.sl =NormalizeDouble(pl.price-dir*risk,_Digits);
   pl.tp1=NormalizeDouble(pl.price+dir*risk*g_p.tp1R,_Digits);
   pl.tp2=NormalizeDouble(pl.price+dir*risk*g_p.tp2R,_Digits);
   pl.lots=CalcLot(_Symbol,isBuy,pl.price,pl.sl);
   pl.valid=(pl.lots>0.0);
   return pl.valid;
  }

//+------------------------------------------------------------------+
//| Adakah sekarang masa untuk entry? Pulangkan SIG_BUY/SELL/NONE.   |
//+------------------------------------------------------------------+
int EntryState(const MarketState &m,string &why)
  {
   if(!m.ready)
     {
      why="Data sedang dimuat...";
      return SIG_NONE;
     }
   if(m.lastSignal==SIG_NONE || m.lastSignalAgo<0 || m.lastSignalAgo>=InpSignalValidBars)
     {
      why="Tiada signal baru - TUNGGU setup";
      return SIG_NONE;
     }
   int s=m.lastSignal;
   if(s==SIG_BUY && !(m.fast>m.slow && m.close>m.trend))
     {
      why="Signal BUY dah tak valid (momentum hilang)";
      return SIG_NONE;
     }
   if(s==SIG_SELL && !(m.fast<m.slow && m.close<m.trend))
     {
      why="Signal SELL dah tak valid (momentum hilang)";
      return SIG_NONE;
     }
   double cur=(s==SIG_BUY) ? SymbolInfoDouble(_Symbol,SYMBOL_ASK) : SymbolInfoDouble(_Symbol,SYMBOL_BID);
   if(InpMaxChaseATR>0.0 && m.atr>0.0 && MathAbs(cur-m.lastSignalPrice)>InpMaxChaseATR*m.atr)
     {
      why="Harga dah lari jauh dari signal - jangan kejar";
      return SIG_NONE;
     }
   long spread=SymbolInfoInteger(_Symbol,SYMBOL_SPREAD);
   if(InpMaxSpreadPoints>0 && spread>InpMaxSpreadPoints)
     {
      why=StringFormat("Spread %d pts terlalu tinggi - tunggu",(int)spread);
      return SIG_NONE;
     }
   if(!InSession())
     {
      why="Luar waktu sesi - tunggu";
      return SIG_NONE;
     }
   double cost=CostPct(m);
   if(InpMaxCostPct>0.0 && cost>InpMaxCostPct)
     {
      why=StringFormat("Spread = %.0f%% dari SL - terlalu mahal, guna TF besar",cost);
      return SIG_NONE;
     }
   if(m.lastSignalAgo==0)
      why="Signal BARU pada bar yang baru tutup!";
   else
      why=StringFormat("Signal %d bar lalu, masih valid",m.lastSignalAgo);
   return s;
  }

//+------------------------------------------------------------------+
//| Objek panel                                                      |
//+------------------------------------------------------------------+
void MakeLabel(const string name,const int x,const int y,const int size)
  {
   string n=PFX+name;
   if(ObjectFind(0,n)<0)
      ObjectCreate(0,n,OBJ_LABEL,0,0,0);
   ObjectSetInteger(0,n,OBJPROP_CORNER,CORNER_LEFT_UPPER);
   ObjectSetInteger(0,n,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,n,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,n,OBJPROP_FONTSIZE,size);
   ObjectSetString(0,n,OBJPROP_FONT,"Consolas");
   ObjectSetInteger(0,n,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,n,OBJPROP_HIDDEN,true);
   ObjectSetInteger(0,n,OBJPROP_ZORDER,10);
   ObjectSetString(0,n,OBJPROP_TEXT," ");
   ObjectSetInteger(0,n,OBJPROP_COLOR,clrWhite);
  }

void SetText(const string name,const string text,const color clr)
  {
   string n=PFX+name;
   string t=(text=="") ? " " : Trunc(text);
   ObjectSetString(0,n,OBJPROP_TEXT,t);
   ObjectSetInteger(0,n,OBJPROP_COLOR,clr);
  }

void MakeButton(const string name,const int x,const int y,const int w,const int h,
                const string text,const color bg)
  {
   string n=PFX+name;
   if(ObjectFind(0,n)<0)
      ObjectCreate(0,n,OBJ_BUTTON,0,0,0);
   ObjectSetInteger(0,n,OBJPROP_CORNER,CORNER_LEFT_UPPER);
   ObjectSetInteger(0,n,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,n,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,n,OBJPROP_XSIZE,w);
   ObjectSetInteger(0,n,OBJPROP_YSIZE,h);
   ObjectSetString(0,n,OBJPROP_TEXT,text);
   ObjectSetString(0,n,OBJPROP_FONT,"Arial Bold");
   ObjectSetInteger(0,n,OBJPROP_FONTSIZE,InpFontSize);
   ObjectSetInteger(0,n,OBJPROP_COLOR,clrWhite);
   ObjectSetInteger(0,n,OBJPROP_BGCOLOR,bg);
   ObjectSetInteger(0,n,OBJPROP_BORDER_COLOR,clrDimGray);
   ObjectSetInteger(0,n,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,n,OBJPROP_HIDDEN,true);
   ObjectSetInteger(0,n,OBJPROP_STATE,false);
   ObjectSetInteger(0,n,OBJPROP_ZORDER,20);
  }

void ShowObject(const string name,const bool show)
  {
   ObjectSetInteger(0,PFX+name,OBJPROP_TIMEFRAMES,show ? OBJ_ALL_PERIODS : OBJ_NO_PERIODS);
  }

void CreateDashboard(void)
  {
   double k=InpFontSize/9.0;
   g_lh=(int)MathRound(18*k);
   g_col2=(int)MathRound(360*k);
   g_w=(int)MathRound(880*k);
   int x=InpX, y=InpY, pad=8;

   string bg=PFX+"BG";
   if(ObjectFind(0,bg)<0)
      ObjectCreate(0,bg,OBJ_RECTANGLE_LABEL,0,0,0);
   ObjectSetInteger(0,bg,OBJPROP_CORNER,CORNER_LEFT_UPPER);
   ObjectSetInteger(0,bg,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,bg,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,bg,OBJPROP_XSIZE,g_w);
   ObjectSetInteger(0,bg,OBJPROP_YSIZE,300);
   ObjectSetInteger(0,bg,OBJPROP_BGCOLOR,C'18,22,30');
   ObjectSetInteger(0,bg,OBJPROP_BORDER_TYPE,BORDER_FLAT);
   ObjectSetInteger(0,bg,OBJPROP_COLOR,clrDimGray);
   ObjectSetInteger(0,bg,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,bg,OBJPROP_HIDDEN,true);
   ObjectSetInteger(0,bg,OBJPROP_ZORDER,0);

   int cx=x+pad, cy=y+pad;
   MakeLabel("TITLE",cx,cy,InpFontSize+1);
   cy+=g_lh+4;
   MakeLabel("SIG",cx,cy-2,InpFontSize+3);
   MakeLabel("SIGR",cx+g_col2,cy,InpFontSize);
   cy+=g_lh+2;
   MakeLabel("MKT1",cx,cy,InpFontSize);
   MakeLabel("MKT2",cx+g_col2,cy,InpFontSize);
   cy+=g_lh;
   MakeLabel("PLAN1",cx,cy,InpFontSize);
   MakeLabel("PLAN2",cx+g_col2,cy,InpFontSize);
   cy+=g_lh;
   MakeLabel("LAST",cx,cy,InpFontSize);
   cy+=g_lh+4;

   int bh=g_lh+4;
   int bw=(int)MathRound(110*k);
   MakeButton("BTN_BUY",cx,cy,bw,bh,"BUY",clrSeaGreen);
   MakeButton("BTN_SELL",cx+bw+6,cy,bw,bh,"SELL",clrFireBrick);
   MakeButton("BTN_CLOSEADV",cx+2*(bw+6),cy,(int)(bw*1.6),bh,"CLOSE yg dicadang",clrDarkOrange);
   MakeButton("BTN_CLOSEPROFIT",cx+2*(bw+6)+(int)(bw*1.6)+6,cy,(int)(bw*1.4),bh,"Close semua untung",clrSteelBlue);
   MakeButton("BTN_CLOSELOSS",cx+2*(bw+6)+(int)(bw*1.6)+(int)(bw*1.4)+12,cy,(int)(bw*1.4),bh,"Close semua rugi",clrIndianRed);
   cy+=bh+8;

   MakeLabel("PHDR",cx,cy,InpFontSize);
   cy+=g_lh;
   MakeLabel("COLH1",cx,cy,InpFontSize);
   MakeLabel("COLH2",cx+g_col2,cy,InpFontSize);
   cy+=g_lh;
   g_rowsY=cy;

   for(int i=0; i<g_rows; i++)
     {
      int ry=g_rowsY+i*g_lh;
      MakeLabel("R"+IntegerToString(i)+"A",cx,ry,InpFontSize);
      MakeLabel("R"+IntegerToString(i)+"B",cx+g_col2,ry,InpFontSize);
      MakeButton("RB"+IntegerToString(i),x+g_w-70,ry,60,g_lh-2,"CLOSE",clrMaroon);
      MakeButton("RS"+IntegerToString(i),x+g_w-130,ry,56,g_lh-2,"ALIH SL",clrDarkGoldenrod);
      ShowObject("RS"+IntegerToString(i),false);
      ShowObject("RB"+IntegerToString(i),false);
     }
  }

//+------------------------------------------------------------------+
//| Kumpul semua position yang ditapis + cadangan                    |
//+------------------------------------------------------------------+
int CollectRows(PosRow &rows[])
  {
   ArrayResize(rows,0);
   int n=0;
   int total=PositionsTotal();
   for(int i=0; i<total; i++)
     {
      ulong t=PositionGetTicket(i);
      if(t==0)
         continue;
      string sym=PositionGetString(POSITION_SYMBOL);
      long mg=PositionGetInteger(POSITION_MAGIC);
      if(InpOnlyChartSymbol && sym!=_Symbol)
         continue;
      if(InpMagicFilter>=0 && mg!=InpMagicFilter)
         continue;
      PosRow row;
      row.ticket=t;
      row.sym=sym;
      row.magic=mg;
      row.isBuy=(PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY);
      row.lots=PositionGetDouble(POSITION_VOLUME);
      row.profit=PositionGetDouble(POSITION_PROFIT)+PositionGetDouble(POSITION_SWAP);
      double open=PositionGetDouble(POSITION_PRICE_OPEN);
      double sl=PositionGetDouble(POSITION_SL);
      double cur=row.isBuy ? SymbolInfoDouble(sym,SYMBOL_BID) : SymbolInfoDouble(sym,SYMBOL_ASK);
      MarketState m;
      row.newSL=0.0;
      if(ReadState(sym,m))
         row.adv=AdvisePosition(row.isBuy,open,cur,sl,SymbolInfoDouble(sym,SYMBOL_POINT),
                                (int)SymbolInfoInteger(sym,SYMBOL_DIGITS),m,g_p,row.r,row.newSL,row.reason);
      else
        {
         row.adv=ADVICE_HOLD;
         row.r=0.0;
         row.reason="Data sedang dimuat...";
        }
      ArrayResize(rows,n+1);
      rows[n]=row;
      n++;
     }
//--- susun: CLOSE dahulu, kemudian ALIH SL, kemudian HOLD; dalam kumpulan, R terendah dahulu
   for(int a=0; a<n-1; a++)
      for(int b=0; b<n-1-a; b++)
        {
         bool swap=(rows[b].adv<rows[b+1].adv) ||
                   (rows[b].adv==rows[b+1].adv && rows[b].r>rows[b+1].r);
         if(swap)
           {
            PosRow tmp=rows[b];
            rows[b]=rows[b+1];
            rows[b+1]=tmp;
           }
        }
   return n;
  }

//+------------------------------------------------------------------+
//| Tindakan dagangan                                                |
//+------------------------------------------------------------------+
bool ClosePos(const ulong ticket)
  {
   if(!PositionSelectByTicket(ticket))
      return false;
   string sym=PositionGetString(POSITION_SYMBOL);
   g_trade.SetTypeFillingBySymbol(sym);
   if(!g_trade.PositionClose(ticket))
     {
      PrintFormat("Gagal close #%s: %s",IntegerToString((long)ticket),g_trade.ResultRetcodeDescription());
      return false;
     }
   PrintFormat("Position #%s di-close",IntegerToString((long)ticket));
   return true;
  }

bool MoveSL(const ulong ticket,const double targetSL)
  {
   if(!PositionSelectByTicket(ticket) || targetSL<=0.0)
      return false;
   string sym=PositionGetString(POSITION_SYMBOL);
   bool isBuy=(PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY);
   double sl=PositionGetDouble(POSITION_SL);
   double tp=PositionGetDouble(POSITION_TP);
   double point=SymbolInfoDouble(sym,SYMBOL_POINT);
   int digits=(int)SymbolInfoInteger(sym,SYMBOL_DIGITS);
   double stops=SymbolInfoInteger(sym,SYMBOL_TRADE_STOPS_LEVEL)*point;
   double newSL=NormalizeDouble(targetSL,digits);
   if(isBuy)
     {
      if(sl>=newSL)
         return true;
      if(newSL>SymbolInfoDouble(sym,SYMBOL_BID)-stops)
         return false;
     }
   else
     {
      if(sl>0.0 && sl<=newSL)
         return true;
      if(newSL<SymbolInfoDouble(sym,SYMBOL_ASK)+stops)
         return false;
     }
   if(!g_trade.PositionModify(ticket,newSL,tp))
     {
      PrintFormat("Gagal alih SL #%s: %s",IntegerToString((long)ticket),g_trade.ResultRetcodeDescription());
      return false;
     }
   PrintFormat("SL #%s dialih ke %s",IntegerToString((long)ticket),DoubleToString(newSL,digits));
   return true;
  }

bool OpenTrade(const bool isBuy,const bool manual)
  {
   MarketState m;
   if(!ReadState(_Symbol,m))
     {
      Notify("Data belum sedia, cuba lagi sebentar.");
      return false;
     }
   EntryPlan pl;
   if(!BuildPlan(isBuy,m,pl))
     {
      Notify("Tak dapat kira lot/SL. Semak simbol & akaun.");
      return false;
     }
   if(manual)
     {
      string why;
      int st=EntryState(m,why);
      string warn="";
      if(st==SIG_NONE)
         warn="AMARAN: tiada signal aktif sekarang.\n";
      else
         if((st==SIG_BUY)!=isBuy)
            warn="AMARAN: anda melawan signal semasa ("+SignalText(st)+").\n";
      string msg=StringFormat("%s%s %s lot %s\nEntry ~%s\nSL %s | TP %s (%.1fR)\nRisiko %.1f%% equity\n\nTeruskan?",
                              warn,isBuy ? "BUY" : "SELL",_Symbol,DoubleToString(pl.lots,2),
                              DoubleToString(pl.price,_Digits),DoubleToString(pl.sl,_Digits),
                              DoubleToString(pl.tp2,_Digits),g_p.tp2R,InpRiskPercent);
      if(!Confirm(msg))
         return false;
     }
   g_trade.SetTypeFillingBySymbol(_Symbol);
   bool ok=isBuy ? g_trade.Buy(pl.lots,_Symbol,0.0,pl.sl,pl.tp2,"PositionAdvisor")
                 : g_trade.Sell(pl.lots,_Symbol,0.0,pl.sl,pl.tp2,"PositionAdvisor");
   if(!ok)
      Notify("Order gagal: "+g_trade.ResultRetcodeDescription());
   return ok;
  }

int CountOwnPositions(void)
  {
   int c=0;
   for(int i=PositionsTotal()-1; i>=0; i--)
     {
      ulong t=PositionGetTicket(i);
      if(t==0)
         continue;
      if(PositionGetString(POSITION_SYMBOL)==_Symbol && (ulong)PositionGetInteger(POSITION_MAGIC)==InpMagic)
         c++;
     }
   return c;
  }

//+------------------------------------------------------------------+
//| Ingat cadangan lepas supaya alert CLOSE hanya sekali             |
//+------------------------------------------------------------------+
int PrevAdvice(const ulong ticket)
  {
   for(int i=0; i<ArraySize(g_advTickets); i++)
      if(g_advTickets[i]==ticket)
         return g_advValues[i];
   return -1;
  }

//+------------------------------------------------------------------+
//| Kemas kini bahagian signal                                       |
//+------------------------------------------------------------------+
void UpdateSignalSection(const MarketState &m)
  {
   SetText("TITLE",StringFormat("SCALP POSITION ADVISOR | %s %s | %s",_Symbol,TfName(g_tf),
                                TimeToString(TimeCurrent(),TIME_DATE|TIME_SECONDS)),clrGold);
   string why;
   int st=EntryState(m,why);
   color c=(st==SIG_BUY) ? clrLime : (st==SIG_SELL) ? clrTomato : clrSilver;
   string arrow=(st==SIG_BUY) ? " ^" : (st==SIG_SELL) ? " v" : "";
   SetText("SIG","SIGNAL: "+SignalText(st)+arrow,c);
   SetText("SIGR",(st!=SIG_NONE && m.lastSignalAgo==0) ? m.reason : why,c);

   if(!m.ready)
     {
      SetText("MKT1","",clrSilver);
      SetText("MKT2","",clrSilver);
      SetText("PLAN1","",clrSilver);
      SetText("PLAN2","",clrSilver);
      SetText("LAST","",clrSilver);
      return;
     }
   string trend=(m.close>m.trend && m.fast>m.slow) ? "NAIK" :
                (m.close<m.trend && m.fast<m.slow) ? "TURUN" : "BERCAMPUR";
   color tc=(trend=="NAIK") ? clrLime : (trend=="TURUN") ? clrTomato : clrSilver;
   SetText("MKT1",StringFormat("Trend: %s | RSI %.1f | ATR %s",trend,m.rsi,DoubleToString(m.atr,_Digits)),tc);
   double cost=CostPct(m);
   if(InpMaxCostPct>0.0 && cost>InpMaxCostPct)
      SetText("MKT2",StringFormat("Spread %.0f%% dari SL - MAHAL | Sesi: %s",cost,InSession() ? "OK" : "TUTUP"),clrOrange);
   else
      SetText("MKT2",StringFormat("Spread %.0f%% dari SL | Sesi: %s | Risiko %.1f%%",
                                  cost,InSession() ? "OK" : "TUTUP",InpRiskPercent),clrSilver);

   if(st!=SIG_NONE)
     {
      EntryPlan pl;
      BuildPlan(st==SIG_BUY,m,pl);
      SetText("PLAN1",StringFormat("Cadangan: %s @ %s | Lot %s",SignalText(st),
                                   DoubleToString(pl.price,_Digits),DoubleToString(pl.lots,2)),c);
      SetText("PLAN2",StringFormat("SL %s | 1R %s | TP %s",DoubleToString(pl.sl,_Digits),
                                   DoubleToString(pl.tp1,_Digits),DoubleToString(pl.tp2,_Digits)),c);
     }
   else
     {
      SetText("PLAN1","Cadangan: jangan masuk lagi",clrSilver);
      SetText("PLAN2","",clrSilver);
     }

   if(m.lastSignal!=SIG_NONE)
      SetText("LAST",StringFormat("Signal terakhir: %s %d bar lalu @ %s",SignalText(m.lastSignal),
                                  m.lastSignalAgo+1,DoubleToString(m.lastSignalPrice,_Digits)),clrSilver);
   else
      SetText("LAST",StringFormat("Tiada signal dalam %d bar terakhir",InpLookback),clrSilver);
  }

//+------------------------------------------------------------------+
//| Kemas kini senarai position + tindakan automatik + alert         |
//+------------------------------------------------------------------+
void UpdatePositions(void)
  {
   PosRow rows[];
   int n=CollectRows(rows);

   double totalPL=0.0;
   int nClose=0;
   for(int i=0; i<n; i++)
     {
      totalPL+=rows[i].profit;
      if(rows[i].adv==ADVICE_CLOSE)
         nClose++;
     }

//--- alert bila position BARU jadi CLOSE / ALIH SL
   ulong newT[];
   int   newV[];
   ArrayResize(newT,n);
   ArrayResize(newV,n);
   for(int i=0; i<n; i++)
     {
      int prev=PrevAdvice(rows[i].ticket);
      if(!g_firstRun && prev!=(int)rows[i].adv && rows[i].adv!=ADVICE_HOLD)
         Notify(StringFormat("%s #%s %s %s: %s",AdviceText(rows[i].adv),IntegerToString((long)rows[i].ticket),
                             rows[i].sym,rows[i].isBuy ? "BUY" : "SELL",rows[i].reason));
      newT[i]=rows[i].ticket;
      newV[i]=(int)rows[i].adv;
     }
   ArrayCopy(g_advTickets,newT);
   ArrayResize(g_advTickets,n);
   ArrayCopy(g_advValues,newV);
   ArrayResize(g_advValues,n);

//--- tindakan automatik (jika dihidupkan)
   if(InpAutoClose || InpAutoMoveSL)
      for(int i=0; i<n; i++)
        {
         if(InpAutoClose && rows[i].adv==ADVICE_CLOSE)
            ClosePos(rows[i].ticket);
         else
            if(InpAutoMoveSL && rows[i].adv==ADVICE_MOVE_SL)
               MoveSL(rows[i].ticket,rows[i].newSL);
        }

//--- paparan
   string more=(n>g_rows) ? StringFormat(" (+%d tidak dipapar)",n-g_rows) : "";
   SetText("PHDR",StringFormat("POSITION: %d | P/L %+.2f %s | CLOSE dicadang: %d%s",
                               n,totalPL,AccountInfoString(ACCOUNT_CURRENCY),nClose,more),
           nClose>0 ? clrOrange : clrWhite);
   SetText("COLH1",StringFormat("%-10s %-9s %-5s %5s %9s %5s","TICKET","SIMBOL","JENIS","LOT","P/L","R"),clrGray);
   SetText("COLH2",n>0 ? "CADANGAN & SEBAB" : "",clrGray);

   for(int k=0; k<g_rows; k++)
     {
      string a="R"+IntegerToString(k)+"A";
      string b="R"+IntegerToString(k)+"B";
      string btn="RB"+IntegerToString(k);
      if(k<n)
        {
         PosRow r=rows[k];
         color c=(r.adv==ADVICE_CLOSE) ? clrTomato : (r.adv==ADVICE_MOVE_SL) ? clrGold : clrLimeGreen;
         SetText(a,StringFormat("%-10s %-9s %-5s %5.2f %9.2f %+5.1f",
                                IntegerToString((long)r.ticket),r.sym,r.isBuy ? "BUY" : "SELL",
                                r.lots,r.profit,r.r),r.profit>=0 ? clrWhite : clrLightCoral);
         SetText(b,AdviceText(r.adv)+" - "+r.reason,c);
         ShowObject(btn,true);
         ShowObject("RS"+IntegerToString(k),r.adv==ADVICE_MOVE_SL);
         g_rowTicket[k]=r.ticket;
         g_rowNewSL[k]=(r.adv==ADVICE_MOVE_SL) ? r.newSL : 0.0;
        }
      else
        {
         SetText(a,"",clrWhite);
         SetText(b,"",clrWhite);
         ShowObject(btn,false);
         ShowObject("RS"+IntegerToString(k),false);
         g_rowTicket[k]=0;
         g_rowNewSL[k]=0.0;
        }
     }

   int shown=MathMin(n,g_rows);
   int h=(g_rowsY-InpY)+MathMax(shown,1)*g_lh+8;
   ObjectSetInteger(0,PFX+"BG",OBJPROP_YSIZE,h);
  }

//+------------------------------------------------------------------+
//| Kitaran utama                                                    |
//+------------------------------------------------------------------+
void Refresh(void)
  {
   MarketState m;
   ReadState(_Symbol,m);
   UpdateSignalSection(m);

//--- bar baru: alert signal & auto-trade
   datetime bt=iTime(_Symbol,g_tf,0);
   if(bt>0 && m.ready)
     {
      if(g_lastBar==0)
         g_lastBar=bt;
      else
         if(bt!=g_lastBar)
           {
            g_lastBar=bt;
            if(m.signal!=SIG_NONE)
              {
               string why;
               int st=EntryState(m,why);
               EntryPlan pl;
               BuildPlan(m.signal==SIG_BUY,m,pl);
               Notify(StringFormat("%s %s: signal %s @ %s | SL %s | 1R %s | TP %s | Lot %s%s",
                                   _Symbol,TfName(g_tf),SignalText(m.signal),
                                   DoubleToString(pl.price,_Digits),DoubleToString(pl.sl,_Digits),
                                   DoubleToString(pl.tp1,_Digits),DoubleToString(pl.tp2,_Digits),
                                   DoubleToString(pl.lots,2),st==SIG_NONE ? " ("+why+")" : ""));
               if(InpAutoTrade && st==m.signal && CountOwnPositions()<InpMaxAutoTrades)
                  OpenTrade(st==SIG_BUY,false);
              }
           }
     }

   UpdatePositions();
   g_firstRun=false;
   ChartRedraw();
  }

//+------------------------------------------------------------------+
int OnInit()
  {
   if(InpFastEMA>=InpSlowEMA)
     {
      Print("EMA cepat mesti lebih kecil daripada EMA perlahan");
      return INIT_PARAMETERS_INCORRECT;
     }
   g_tf=(InpTimeframe==PERIOD_CURRENT) ? (ENUM_TIMEFRAMES)Period() : InpTimeframe;
   g_p.entryMode=InpEntryMode;
   g_p.fastPeriod=InpFastEMA;
   g_p.slowPeriod=InpSlowEMA;
   g_p.trendPeriod=InpTrendEMA;
   g_p.rsiPeriod=InpRSIPeriod;
   g_p.rsiBuyMin=InpRSIBuyMin;
   g_p.rsiBuyMax=InpRSIBuyMax;
   g_p.rsiSellMin=InpRSISellMin;
   g_p.rsiSellMax=InpRSISellMax;
   g_p.atrPeriod=InpATRPeriod;
   g_p.minAtrPoints=InpMinATRPoints;
   g_p.useSession=InpUseSession;
   g_p.sessionStartUTC=InpSessionStartUTC;
   g_p.sessionEndUTC=InpSessionEndUTC;
   g_p.slAtrMult=InpSLATRMult;
   g_p.tp1R=InpTP1R;
   g_p.tp2R=InpTP2R;
   g_p.rsiExitBuy=InpRSIExitBuy;
   g_p.rsiExitSell=InpRSIExitSell;
   g_p.useOppositeExit=InpExitOpposite;
   g_p.useMomentumExit=InpExitMomentum;
   g_p.useRsiExit=InpExitRSI;
   g_p.beTriggerR=InpBETriggerR;
   g_p.beBufferPoints=InpBEBufferPoints;
   g_p.trailAtr=InpTrailATR;
   g_p.trailStartR=InpTP1R;
   g_gmtOffset=ResolveGmtOffset(InpServerGMTOffset);

   g_trade.SetExpertMagicNumber(InpMagic);
   g_trade.SetDeviationInPoints(30);

   g_rows=MathMax(1,MathMin(InpMaxRows,30));
   ArrayResize(g_rowTicket,g_rows);
   ArrayInitialize(g_rowTicket,0);
   ArrayResize(g_rowNewSL,g_rows);
   ArrayInitialize(g_rowNewSL,0.0);

   if(GetEngine(_Symbol)==NULL)
     {
      Print("Gagal cipta indicator untuk ",_Symbol);
      return INIT_FAILED;
     }
   CreateDashboard();
   EventSetTimer(1);
   Refresh();
   return INIT_SUCCEEDED;
  }

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   EventKillTimer();
   ObjectsDeleteAll(0,PFX);
   for(int i=0; i<ArraySize(g_engines); i++)
      if(CheckPointer(g_engines[i])==POINTER_DYNAMIC)
         delete g_engines[i];
   ArrayResize(g_engines,0);
   ChartRedraw();
  }

//+------------------------------------------------------------------+
void OnTimer()
  {
   Refresh();
  }

//+------------------------------------------------------------------+
void OnTick()
  {
//--- dalam Strategy Tester timer kurang tepat; guna tick
   if(IsTester())
      Refresh();
  }

//+------------------------------------------------------------------+
void OnChartEvent(const int id,const long &lparam,const double &dparam,const string &sparam)
  {
   if(id!=CHARTEVENT_OBJECT_CLICK || StringFind(sparam,PFX)!=0)
      return;
   ObjectSetInteger(0,sparam,OBJPROP_STATE,false);
   string name=StringSubstr(sparam,StringLen(PFX));

   if(name=="BTN_BUY")
      OpenTrade(true,true);
   else
      if(name=="BTN_SELL")
         OpenTrade(false,true);
      else
         if(name=="BTN_CLOSEADV" || name=="BTN_CLOSEPROFIT" || name=="BTN_CLOSELOSS")
           {
            PosRow rows[];
            int n=CollectRows(rows);
            ulong pick[];
            int c=0;
            for(int i=0; i<n; i++)
              {
               bool take=(name=="BTN_CLOSEADV" && rows[i].adv==ADVICE_CLOSE) ||
                         (name=="BTN_CLOSEPROFIT" && rows[i].profit>0.0) ||
                         (name=="BTN_CLOSELOSS" && rows[i].profit<0.0);
               if(take)
                 {
                  ArrayResize(pick,c+1);
                  pick[c++]=rows[i].ticket;
                 }
              }
            if(c==0)
               Notify("Tiada position yang sepadan.");
            else
               if(Confirm(StringFormat("Close %d position?",c)))
                  for(int i=0; i<c; i++)
                     ClosePos(pick[i]);
           }
         else
            if(StringFind(name,"RB")==0)
              {
               int k=(int)StringToInteger(StringSubstr(name,2));
               if(k>=0 && k<g_rows && g_rowTicket[k]>0)
                 {
                  ulong t=g_rowTicket[k];
                  if(Confirm("Close position #"+IntegerToString((long)t)+"?"))
                     ClosePos(t);
                 }
              }
            else
               if(StringFind(name,"RS")==0)
                 {
                  int k=(int)StringToInteger(StringSubstr(name,2));
                  if(k>=0 && k<g_rows && g_rowTicket[k]>0 && g_rowNewSL[k]>0.0)
                    {
                     ulong t=g_rowTicket[k];
                     double nsl=g_rowNewSL[k];
                     int dg=_Digits;
                     if(PositionSelectByTicket(t))
                        dg=(int)SymbolInfoInteger(PositionGetString(POSITION_SYMBOL),SYMBOL_DIGITS);
                     if(Confirm("Alih SL position #"+IntegerToString((long)t)+" ke "+DoubleToString(nsl,dg)+"?"))
                        MoveSL(t,nsl);
                    }
                 }
   Refresh();
  }
//+------------------------------------------------------------------+
