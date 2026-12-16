//+------------------------------------------------------------------+
//|                                                 ScalpSignal.mq5  |
//|  Anak panah BUY/SELL atas chart + garisan Entry/SL/TP1/TP2       |
//|  untuk signal terakhir. Signal hanya pada bar tertutup.          |
//+------------------------------------------------------------------+
#property copyright   "Project Indicator Buy or Sell"
#property version     "1.10"
#property description "Signal BUY/SELL: pullback ke EMA21 dalam trend EMA200 (atau EMA cross), sesi London/NY, SL/TP ikut ATR."
#property description "Signal dikira pada bar yang sudah tutup, jadi anak panah tidak repaint."

#property indicator_chart_window
#property indicator_buffers 7
#property indicator_plots   5

#property indicator_label1  "BUY"
#property indicator_type1   DRAW_ARROW
#property indicator_color1  clrLime
#property indicator_width1  2

#property indicator_label2  "SELL"
#property indicator_type2   DRAW_ARROW
#property indicator_color2  clrRed
#property indicator_width2  2

#property indicator_label3  "EMA Cepat"
#property indicator_type3   DRAW_LINE
#property indicator_color3  clrDodgerBlue
#property indicator_width3  1

#property indicator_label4  "EMA Perlahan"
#property indicator_type4   DRAW_LINE
#property indicator_color4  clrOrange
#property indicator_width4  1

#property indicator_label5  "EMA Trend"
#property indicator_type5   DRAW_LINE
#property indicator_color5  clrSilver
#property indicator_width5  2

#include <ScalpSignal/SignalCore.mqh>

input group "=== Signal ==="
input ENUM_ENTRY_MODE InpEntryMode = ENTRY_PULLBACK; // Jenis entry
input int    InpFastEMA      = 9;     // EMA cepat
input int    InpSlowEMA      = 21;    // EMA perlahan
input int    InpTrendEMA     = 200;   // EMA trend (penapis arah)
input int    InpRSIPeriod    = 14;    // Tempoh RSI
input double InpRSIBuyMin    = 50.0;  // RSI min untuk BUY (mod cross)
input double InpRSIBuyMax    = 70.0;  // RSI max untuk BUY (mod cross)
input double InpRSISellMin   = 30.0;  // RSI min untuk SELL (mod cross)
input double InpRSISellMax   = 50.0;  // RSI max untuk SELL (mod cross)
input int    InpATRPeriod    = 14;    // Tempoh ATR
input double InpMinATRPoints = 0.0;   // ATR minimum (points), 0 = tiada penapis

input group "=== Sesi ==="
input bool   InpUseSession   = true;  // Signal dalam sesi London/NY sahaja
input int    InpSessionStartUTC = 7;  // Sesi mula (jam UTC)
input int    InpSessionEndUTC   = 17; // Sesi tamat (jam UTC)
input int    InpServerGMTOffset = 99; // Offset jam server dari UTC (99 = auto)

input group "=== SL / TP ==="
input double InpSLATRMult    = 2.0;   // SL = ATR x nilai ini
input double InpTP1R         = 1.0;   // TP1 (R): trailing SL mula
input double InpTP2R         = 3.0;   // TP2 (R): sasaran akhir
input bool   InpDrawLevels   = true;  // Lukis Entry/SL/TP untuk signal terakhir

input group "=== Alert ==="
input bool   InpAlertPopup   = true;  // Popup alert
input bool   InpAlertPush    = false; // Push notification ke telefon (MT5 mobile)
input bool   InpAlertSound   = false; // Bunyi

double BufBuy[],BufSell[],BufFast[],BufSlow[],BufTrend[],BufRsi[],BufAtr[];
int    hFast=INVALID_HANDLE,hSlow=INVALID_HANDLE,hTrend=INVALID_HANDLE,hRsi=INVALID_HANDLE,hAtr=INVALID_HANDLE;
SignalParams P;
datetime g_lastAlertBar=0;
int      g_minBars=0;
int      g_gmtOffset=0;

#define OBJ_PFX "SSIG_"

//+------------------------------------------------------------------+
int OnInit()
  {
   SetIndexBuffer(0,BufBuy,INDICATOR_DATA);
   SetIndexBuffer(1,BufSell,INDICATOR_DATA);
   SetIndexBuffer(2,BufFast,INDICATOR_DATA);
   SetIndexBuffer(3,BufSlow,INDICATOR_DATA);
   SetIndexBuffer(4,BufTrend,INDICATOR_DATA);
   SetIndexBuffer(5,BufRsi,INDICATOR_CALCULATIONS);
   SetIndexBuffer(6,BufAtr,INDICATOR_CALCULATIONS);

   PlotIndexSetInteger(0,PLOT_ARROW,233);
   PlotIndexSetInteger(1,PLOT_ARROW,234);
   PlotIndexSetInteger(0,PLOT_ARROW_SHIFT,15);
   PlotIndexSetInteger(1,PLOT_ARROW_SHIFT,-15);
   PlotIndexSetDouble(0,PLOT_EMPTY_VALUE,EMPTY_VALUE);
   PlotIndexSetDouble(1,PLOT_EMPTY_VALUE,EMPTY_VALUE);

   P.entryMode=InpEntryMode;
   P.fastPeriod=InpFastEMA;
   P.slowPeriod=InpSlowEMA;
   P.trendPeriod=InpTrendEMA;
   P.rsiPeriod=InpRSIPeriod;
   P.rsiBuyMin=InpRSIBuyMin;
   P.rsiBuyMax=InpRSIBuyMax;
   P.rsiSellMin=InpRSISellMin;
   P.rsiSellMax=InpRSISellMax;
   P.atrPeriod=InpATRPeriod;
   P.minAtrPoints=InpMinATRPoints;
   P.useSession=InpUseSession;
   P.sessionStartUTC=InpSessionStartUTC;
   P.sessionEndUTC=InpSessionEndUTC;
   P.slAtrMult=InpSLATRMult;
   P.tp1R=InpTP1R;
   P.tp2R=InpTP2R;
   P.useOppositeExit=true;
   P.useMomentumExit=false;
   P.useRsiExit=false;
   P.rsiExitBuy=75.0;
   P.rsiExitSell=25.0;
   P.beTriggerR=0.0;
   P.beBufferPoints=0.0;
   P.trailAtr=1.5;
   P.trailStartR=InpTP1R;
   g_gmtOffset=ResolveGmtOffset(InpServerGMTOffset);

   if(InpFastEMA>=InpSlowEMA)
     {
      Print("ScalpSignal: EMA cepat mesti lebih kecil daripada EMA perlahan");
      return INIT_PARAMETERS_INCORRECT;
     }

   hFast =iMA(_Symbol,_Period,InpFastEMA,0,MODE_EMA,PRICE_CLOSE);
   hSlow =iMA(_Symbol,_Period,InpSlowEMA,0,MODE_EMA,PRICE_CLOSE);
   hTrend=iMA(_Symbol,_Period,InpTrendEMA,0,MODE_EMA,PRICE_CLOSE);
   hRsi  =iRSI(_Symbol,_Period,InpRSIPeriod,PRICE_CLOSE);
   hAtr  =iATR(_Symbol,_Period,InpATRPeriod);
   if(hFast==INVALID_HANDLE || hSlow==INVALID_HANDLE || hTrend==INVALID_HANDLE ||
      hRsi==INVALID_HANDLE || hAtr==INVALID_HANDLE)
     {
      Print("ScalpSignal: gagal cipta handle indicator, error ",GetLastError());
      return INIT_FAILED;
     }

   g_minBars=MathMax(InpTrendEMA,MathMax(InpSlowEMA,MathMax(InpRSIPeriod,InpATRPeriod)))+2;
   PlotIndexSetInteger(0,PLOT_DRAW_BEGIN,g_minBars);
   PlotIndexSetInteger(1,PLOT_DRAW_BEGIN,g_minBars);
   PlotIndexSetInteger(2,PLOT_DRAW_BEGIN,InpFastEMA);
   PlotIndexSetInteger(3,PLOT_DRAW_BEGIN,InpSlowEMA);
   PlotIndexSetInteger(4,PLOT_DRAW_BEGIN,InpTrendEMA);

   IndicatorSetString(INDICATOR_SHORTNAME,
                      StringFormat("ScalpSignal(%s %d,%d,%d | ATR %d x%.1f | UTC%+d)",
                                   InpEntryMode==ENTRY_PULLBACK ? "pullback" : "cross",
                                   InpFastEMA,InpSlowEMA,InpTrendEMA,InpATRPeriod,InpSLATRMult,g_gmtOffset));
   IndicatorSetInteger(INDICATOR_DIGITS,_Digits);
   return INIT_SUCCEEDED;
  }

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   ObjectsDeleteAll(0,OBJ_PFX);
   if(hFast!=INVALID_HANDLE)
      IndicatorRelease(hFast);
   if(hSlow!=INVALID_HANDLE)
      IndicatorRelease(hSlow);
   if(hTrend!=INVALID_HANDLE)
      IndicatorRelease(hTrend);
   if(hRsi!=INVALID_HANDLE)
      IndicatorRelease(hRsi);
   if(hAtr!=INVALID_HANDLE)
      IndicatorRelease(hAtr);
  }

//+------------------------------------------------------------------+
void Notify(const string msg)
  {
   if(InpAlertPopup)
      Alert(msg);
   else
      Print(msg);
   if(InpAlertPush)
      SendNotification(msg);
   if(InpAlertSound)
      PlaySound("alert.wav");
  }

//+------------------------------------------------------------------+
void DrawLevel(const string name,const datetime t1,const datetime t2,const double price,
               const color clr,const ENUM_LINE_STYLE style,const string label)
  {
   string ln=OBJ_PFX+name;
   if(ObjectFind(0,ln)<0)
      ObjectCreate(0,ln,OBJ_TREND,0,t1,price,t2,price);
   ObjectSetInteger(0,ln,OBJPROP_TIME,0,t1);
   ObjectSetDouble(0,ln,OBJPROP_PRICE,0,price);
   ObjectSetInteger(0,ln,OBJPROP_TIME,1,t2);
   ObjectSetDouble(0,ln,OBJPROP_PRICE,1,price);
   ObjectSetInteger(0,ln,OBJPROP_COLOR,clr);
   ObjectSetInteger(0,ln,OBJPROP_STYLE,style);
   ObjectSetInteger(0,ln,OBJPROP_RAY_RIGHT,true);
   ObjectSetInteger(0,ln,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,ln,OBJPROP_BACK,true);
   ObjectSetString(0,ln,OBJPROP_TOOLTIP,label);

   string tn=OBJ_PFX+name+"_T";
   if(ObjectFind(0,tn)<0)
      ObjectCreate(0,tn,OBJ_TEXT,0,t1,price);
   ObjectSetInteger(0,tn,OBJPROP_TIME,0,t1);
   ObjectSetDouble(0,tn,OBJPROP_PRICE,0,price);
   ObjectSetString(0,tn,OBJPROP_TEXT,label);
   ObjectSetInteger(0,tn,OBJPROP_COLOR,clr);
   ObjectSetInteger(0,tn,OBJPROP_FONTSIZE,8);
   ObjectSetInteger(0,tn,OBJPROP_ANCHOR,ANCHOR_RIGHT_LOWER);
   ObjectSetInteger(0,tn,OBJPROP_SELECTABLE,false);
  }

//+------------------------------------------------------------------+
//| Lukis Entry / SL / TP untuk signal terakhir.                     |
//+------------------------------------------------------------------+
void DrawLastSignalLevels(const int rates_total,const datetime &time[],const double &close[])
  {
   if(!InpDrawLevels)
      return;
   int from=rates_total-2;
   int to=MathMax(g_minBars,rates_total-2000);
   for(int i=from; i>=to; i--)
     {
      bool isBuy=(BufBuy[i]!=EMPTY_VALUE);
      bool isSell=(BufSell[i]!=EMPTY_VALUE);
      if(!isBuy && !isSell)
         continue;
      double entry=close[i];
      double risk=BufAtr[i]*InpSLATRMult;
      double dir=isBuy ? 1.0 : -1.0;
      double sl =NormalizeDouble(entry-dir*risk,_Digits);
      double tp1=NormalizeDouble(entry+dir*risk*InpTP1R,_Digits);
      double tp2=NormalizeDouble(entry+dir*risk*InpTP2R,_Digits);
      datetime t1=time[i];
      datetime t2=time[rates_total-1];
      string side=isBuy ? "BUY" : "SELL";
      DrawLevel("ENTRY",t1,t2,entry,clrWhite,STYLE_DOT,side+" entry "+DoubleToString(entry,_Digits));
      DrawLevel("SL",t1,t2,sl,clrRed,STYLE_DASH,"SL "+DoubleToString(sl,_Digits));
      DrawLevel("TP1",t1,t2,tp1,clrLime,STYLE_DASH,StringFormat("1R trail %.1fR ",InpTP1R)+DoubleToString(tp1,_Digits));
      DrawLevel("TP2",t1,t2,tp2,clrLime,STYLE_SOLID,StringFormat("TP2 %.1fR ",InpTP2R)+DoubleToString(tp2,_Digits));
      return;
     }
  }

//+------------------------------------------------------------------+
int OnCalculate(const int rates_total,
                const int prev_calculated,
                const datetime &time[],
                const double &open[],
                const double &high[],
                const double &low[],
                const double &close[],
                const long &tick_volume[],
                const long &volume[],
                const int &spread[])
  {
   if(rates_total<g_minBars+2)
      return 0;
   if(BarsCalculated(hFast)<rates_total || BarsCalculated(hSlow)<rates_total ||
      BarsCalculated(hTrend)<rates_total || BarsCalculated(hRsi)<rates_total ||
      BarsCalculated(hAtr)<rates_total)
      return 0;

   int to_copy;
   if(prev_calculated<=0 || prev_calculated>rates_total)
      to_copy=rates_total;
   else
      to_copy=rates_total-prev_calculated+1;

   if(CopyBuffer(hFast,0,0,to_copy,BufFast)<=0)
      return 0;
   if(CopyBuffer(hSlow,0,0,to_copy,BufSlow)<=0)
      return 0;
   if(CopyBuffer(hTrend,0,0,to_copy,BufTrend)<=0)
      return 0;
   if(CopyBuffer(hRsi,0,0,to_copy,BufRsi)<=0)
      return 0;
   if(CopyBuffer(hAtr,0,0,to_copy,BufAtr)<=0)
      return 0;

   bool fullCalc=(prev_calculated<=0 || prev_calculated>rates_total);
   if(fullCalc)
     {
      ArrayInitialize(BufBuy,EMPTY_VALUE);
      ArrayInitialize(BufSell,EMPTY_VALUE);
     }
   int start=fullCalc ? g_minBars : MathMax(g_minBars,prev_calculated-1);

   string r;
   for(int i=start; i<rates_total; i++)
     {
      BufBuy[i]=EMPTY_VALUE;
      BufSell[i]=EMPTY_VALUE;
      if(i==rates_total-1)
         continue;   // bar semasa belum tutup: tiada signal (elak repaint)
      int s=DetectSignal(BufFast[i-1],BufSlow[i-1],BufFast[i],BufSlow[i],BufTrend[i],
                         open[i],high[i],low[i],close[i],BufRsi[i],BufAtr[i],
                         UtcHour(time[i],g_gmtOffset),_Point,P,r);
      if(s==SIG_BUY)
         BufBuy[i]=low[i];
      else
         if(s==SIG_SELL)
            BufSell[i]=high[i];
     }

//--- alert & garisan bila bar baru dibuka
   int last=rates_total-2;
   if(fullCalc)
     {
      g_lastAlertBar=time[last];
      DrawLastSignalLevels(rates_total,time,close);
     }
   else
      if(time[last]!=g_lastAlertBar)
        {
         g_lastAlertBar=time[last];
         string tf=StringSubstr(EnumToString((ENUM_TIMEFRAMES)_Period),7);
         if(BufBuy[last]!=EMPTY_VALUE || BufSell[last]!=EMPTY_VALUE)
           {
            bool isBuy=(BufBuy[last]!=EMPTY_VALUE);
            double risk=BufAtr[last]*InpSLATRMult;
            double dir=isBuy ? 1.0 : -1.0;
            Notify(StringFormat("%s %s: %s @ %s | SL %s | 1R %s | TP %s",
                                _Symbol,tf,isBuy ? "BUY" : "SELL",
                                DoubleToString(close[last],_Digits),
                                DoubleToString(close[last]-dir*risk,_Digits),
                                DoubleToString(close[last]+dir*risk*InpTP1R,_Digits),
                                DoubleToString(close[last]+dir*risk*InpTP2R,_Digits)));
           }
         DrawLastSignalLevels(rates_total,time,close);
        }

   return rates_total;
  }
//+------------------------------------------------------------------+
