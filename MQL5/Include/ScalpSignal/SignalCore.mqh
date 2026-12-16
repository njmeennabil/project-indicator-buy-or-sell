//+------------------------------------------------------------------+
//|                                                  SignalCore.mqh  |
//|  Logik signal BUY/SELL dan cadangan CLOSE yang dikongsi oleh     |
//|  indicator ScalpSignal.mq5 dan EA PositionAdvisor.mq5.           |
//|                                                                  |
//|  Strategi (scalping M1-M15, Forex / XAUUSD):                     |
//|   BUY  : EMA cepat potong ke ATAS EMA perlahan                   |
//|          + harga tutup di atas EMA trend                         |
//|          + RSI dalam zon BUY (cth 50-70, ada momentum, belum OB) |
//|   SELL : cermin kepada BUY                                       |
//|   SL   : ATR x pengganda; TP1 = 1R, TP2 = 2R                     |
//|   Semua signal dikira pada bar yang SUDAH TUTUP (tiada repaint). |
//+------------------------------------------------------------------+
#ifndef SCALP_SIGNAL_CORE_MQH
#define SCALP_SIGNAL_CORE_MQH

#define SIG_NONE  0
#define SIG_BUY   1
#define SIG_SELL -1

//--- parameter strategi
struct SignalParams
  {
   int               fastPeriod;
   int               slowPeriod;
   int               trendPeriod;
   int               rsiPeriod;
   double            rsiBuyMin;
   double            rsiBuyMax;
   double            rsiSellMin;
   double            rsiSellMax;
   int               atrPeriod;
   double            minAtrPoints;   // 0 = tiada penapis
   double            slAtrMult;
   double            tp1R;
   double            tp2R;
   double            rsiExitBuy;     // RSI >= ini, BUY yang untung patut close
   double            rsiExitSell;    // RSI <= ini, SELL yang untung patut close
  };

//--- cadangan untuk position terbuka
enum ENUM_ADVICE
  {
   ADVICE_HOLD    = 0,
   ADVICE_MOVE_BE = 1,
   ADVICE_CLOSE   = 2
  };

//--- keadaan market pada bar tertutup terakhir
struct MarketState
  {
   bool              ready;
   int               signal;          // signal pada bar tertutup terakhir
   int               lastSignal;      // signal terakhir dalam lookback
   int               lastSignalAgo;   // 0 = bar tertutup terakhir, -1 = tiada
   double            lastSignalPrice;
   double            fast;
   double            slow;
   double            trend;
   double            rsi;
   double            atr;
   double            close;
   string            reason;
  };

//+------------------------------------------------------------------+
void ResetState(MarketState &m)
  {
   m.ready=false;
   m.signal=SIG_NONE;
   m.lastSignal=SIG_NONE;
   m.lastSignalAgo=-1;
   m.lastSignalPrice=0.0;
   m.fast=0.0;
   m.slow=0.0;
   m.trend=0.0;
   m.rsi=0.0;
   m.atr=0.0;
   m.close=0.0;
   m.reason="";
  }

//+------------------------------------------------------------------+
string SignalText(const int s)
  {
   if(s==SIG_BUY)
      return "BUY";
   if(s==SIG_SELL)
      return "SELL";
   return "TUNGGU";
  }

//+------------------------------------------------------------------+
string AdviceText(const ENUM_ADVICE a)
  {
   if(a==ADVICE_CLOSE)
      return "CLOSE";
   if(a==ADVICE_MOVE_BE)
      return "SL->BE";
   return "HOLD";
  }

//+------------------------------------------------------------------+
//| Signal pada satu bar. "Prev" = bar sebelum, "Cur" = bar dinilai. |
//+------------------------------------------------------------------+
int DetectSignal(const double fastPrev,const double slowPrev,
                 const double fastCur,const double slowCur,
                 const double closeCur,const double trendCur,
                 const double rsiCur,const double atrCur,
                 const double point,const SignalParams &p,string &reason)
  {
   reason="";
   bool crossUp=(fastPrev<=slowPrev && fastCur>slowCur);
   bool crossDn=(fastPrev>=slowPrev && fastCur<slowCur);
   if(!crossUp && !crossDn)
     {
      reason="Tiada persilangan EMA";
      return SIG_NONE;
     }
   if(p.minAtrPoints>0.0 && atrCur<p.minAtrPoints*point)
     {
      reason="Market terlalu perlahan (ATR rendah)";
      return SIG_NONE;
     }
   if(crossUp)
     {
      if(closeCur<=trendCur)
        {
         reason="EMA cross naik tapi harga bawah EMA trend";
         return SIG_NONE;
        }
      if(rsiCur<p.rsiBuyMin || rsiCur>p.rsiBuyMax)
        {
         reason=StringFormat("EMA cross naik tapi RSI %.1f luar zon",rsiCur);
         return SIG_NONE;
        }
      reason=StringFormat("EMA%d potong atas EMA%d, atas EMA%d, RSI %.1f",
                          p.fastPeriod,p.slowPeriod,p.trendPeriod,rsiCur);
      return SIG_BUY;
     }
//--- crossDn
   if(closeCur>=trendCur)
     {
      reason="EMA cross turun tapi harga atas EMA trend";
      return SIG_NONE;
     }
   if(rsiCur<p.rsiSellMin || rsiCur>p.rsiSellMax)
     {
      reason=StringFormat("EMA cross turun tapi RSI %.1f luar zon",rsiCur);
      return SIG_NONE;
     }
   reason=StringFormat("EMA%d potong bawah EMA%d, bawah EMA%d, RSI %.1f",
                       p.fastPeriod,p.slowPeriod,p.trendPeriod,rsiCur);
   return SIG_SELL;
  }

//+------------------------------------------------------------------+
//| Cadangan untuk satu position.                                    |
//| curPrice: Bid untuk BUY, Ask untuk SELL.                         |
//| rMultiple: untung/rugi dalam unit risiko (1R = jarak SL asal,    |
//| atau ATR x pengganda jika tiada SL di sebelah rugi).             |
//+------------------------------------------------------------------+
ENUM_ADVICE AdvisePosition(const bool isBuy,const double openPrice,const double curPrice,
                           const double sl,const MarketState &m,const SignalParams &p,
                           double &rMultiple,string &reason)
  {
   rMultiple=0.0;
   double risk=0.0;
   if(sl>0.0 && ((isBuy && sl<openPrice) || (!isBuy && sl>openPrice)))
      risk=MathAbs(openPrice-sl);
   else
      risk=m.atr*p.slAtrMult;
   if(risk<=0.0)
     {
      reason="Data ATR belum sedia";
      return ADVICE_HOLD;
     }
   double move=isBuy ? (curPrice-openPrice) : (openPrice-curPrice);
   rMultiple=move/risk;

//--- 1. lindungi modal
   if(rMultiple<=-1.0)
     {
      reason="Rugi capai 1R - cut loss";
      return ADVICE_CLOSE;
     }
//--- 2. signal bertentangan
   if(isBuy && m.signal==SIG_SELL)
     {
      reason="Signal SELL baru muncul";
      return ADVICE_CLOSE;
     }
   if(!isBuy && m.signal==SIG_BUY)
     {
      reason="Signal BUY baru muncul";
      return ADVICE_CLOSE;
     }
//--- 3. momentum berbalik
   if(isBuy && m.fast<m.slow && m.close<m.slow)
     {
      reason="Momentum patah: EMA cepat & harga bawah EMA perlahan";
      return ADVICE_CLOSE;
     }
   if(!isBuy && m.fast>m.slow && m.close>m.slow)
     {
      reason="Momentum patah: EMA cepat & harga atas EMA perlahan";
      return ADVICE_CLOSE;
     }
//--- 4. sasaran tercapai
   if(rMultiple>=p.tp2R)
     {
      reason=StringFormat("Sasaran %.1fR tercapai - ambil untung",p.tp2R);
      return ADVICE_CLOSE;
     }
//--- 5. RSI melampau semasa untung
   if(rMultiple>0.0 && isBuy && m.rsi>=p.rsiExitBuy)
     {
      reason=StringFormat("RSI %.1f overbought - ambil untung",m.rsi);
      return ADVICE_CLOSE;
     }
   if(rMultiple>0.0 && !isBuy && m.rsi<=p.rsiExitSell)
     {
      reason=StringFormat("RSI %.1f oversold - ambil untung",m.rsi);
      return ADVICE_CLOSE;
     }
//--- 6. kunci risiko sifar
   bool slProtected=(sl>0.0 && ((isBuy && sl>=openPrice) || (!isBuy && sl<=openPrice)));
   if(rMultiple>=p.tp1R && !slProtected)
     {
      reason=StringFormat("Untung %.1fR - alih SL ke breakeven",rMultiple);
      return ADVICE_MOVE_BE;
     }
//--- 7. hold
   if(rMultiple<0.0)
      reason="Trend belum patah - tunggu, SL jaga risiko";
   else
      reason="Trend masih sokong - hold";
   return ADVICE_HOLD;
  }

//+------------------------------------------------------------------+
//| Enjin: handle indicator untuk satu simbol (dipakai EA).          |
//+------------------------------------------------------------------+
class CSignalEngine
  {
private:
   string            m_symbol;
   ENUM_TIMEFRAMES   m_tf;
   SignalParams      m_p;
   int               m_hFast;
   int               m_hSlow;
   int               m_hTrend;
   int               m_hRsi;
   int               m_hAtr;

   bool              HandleReady(const int h,const int bars) const
     {
      return (h!=INVALID_HANDLE && BarsCalculated(h)>=bars);
     }

public:
                     CSignalEngine(void) : m_symbol(""),m_tf(PERIOD_CURRENT),
                     m_hFast(INVALID_HANDLE),m_hSlow(INVALID_HANDLE),m_hTrend(INVALID_HANDLE),
                     m_hRsi(INVALID_HANDLE),m_hAtr(INVALID_HANDLE) {}
                    ~CSignalEngine(void) { Release(); }

   string            GetSymbol(void) const { return m_symbol; }

   bool              Init(const string symbol,const ENUM_TIMEFRAMES tf,const SignalParams &p)
     {
      m_symbol=symbol;
      m_tf=tf;
      m_p=p;
      SymbolSelect(symbol,true);
      m_hFast =iMA(symbol,tf,p.fastPeriod,0,MODE_EMA,PRICE_CLOSE);
      m_hSlow =iMA(symbol,tf,p.slowPeriod,0,MODE_EMA,PRICE_CLOSE);
      m_hTrend=iMA(symbol,tf,p.trendPeriod,0,MODE_EMA,PRICE_CLOSE);
      m_hRsi  =iRSI(symbol,tf,p.rsiPeriod,PRICE_CLOSE);
      m_hAtr  =iATR(symbol,tf,p.atrPeriod);
      return (m_hFast!=INVALID_HANDLE && m_hSlow!=INVALID_HANDLE &&
              m_hTrend!=INVALID_HANDLE && m_hRsi!=INVALID_HANDLE && m_hAtr!=INVALID_HANDLE);
     }

   void              Release(void)
     {
      if(m_hFast!=INVALID_HANDLE)
         IndicatorRelease(m_hFast);
      if(m_hSlow!=INVALID_HANDLE)
         IndicatorRelease(m_hSlow);
      if(m_hTrend!=INVALID_HANDLE)
         IndicatorRelease(m_hTrend);
      if(m_hRsi!=INVALID_HANDLE)
         IndicatorRelease(m_hRsi);
      if(m_hAtr!=INVALID_HANDLE)
         IndicatorRelease(m_hAtr);
      m_hFast=m_hSlow=m_hTrend=m_hRsi=m_hAtr=INVALID_HANDLE;
     }

   //--- baca keadaan market; lookback = berapa bar tertutup diimbas untuk signal terakhir
   bool              Read(const int lookback,MarketState &m)
     {
      ResetState(m);
      int bars=Bars(m_symbol,m_tf);
      int n=MathMax(lookback,1)+1;
      if(bars<n+2)
         return false;
      if(!HandleReady(m_hFast,bars) || !HandleReady(m_hSlow,bars) || !HandleReady(m_hTrend,bars) ||
         !HandleReady(m_hRsi,bars) || !HandleReady(m_hAtr,bars))
         return false;

      double fast[],slow[],trend[],rsi[],atr[],close[];
      ArraySetAsSeries(fast,true);
      ArraySetAsSeries(slow,true);
      ArraySetAsSeries(trend,true);
      ArraySetAsSeries(rsi,true);
      ArraySetAsSeries(atr,true);
      ArraySetAsSeries(close,true);
      //--- mula dari shift 1 = bar tertutup terakhir
      if(CopyBuffer(m_hFast,0,1,n,fast)!=n)
         return false;
      if(CopyBuffer(m_hSlow,0,1,n,slow)!=n)
         return false;
      if(CopyBuffer(m_hTrend,0,1,n,trend)!=n)
         return false;
      if(CopyBuffer(m_hRsi,0,1,n,rsi)!=n)
         return false;
      if(CopyBuffer(m_hAtr,0,1,n,atr)!=n)
         return false;
      if(CopyClose(m_symbol,m_tf,1,n,close)!=n)
         return false;

      double point=SymbolInfoDouble(m_symbol,SYMBOL_POINT);
      m.fast=fast[0];
      m.slow=slow[0];
      m.trend=trend[0];
      m.rsi=rsi[0];
      m.atr=atr[0];
      m.close=close[0];

      string r;
      for(int i=0; i<n-1; i++)
        {
         int s=DetectSignal(fast[i+1],slow[i+1],fast[i],slow[i],close[i],trend[i],rsi[i],atr[i],point,m_p,r);
         if(i==0)
           {
            m.signal=s;
            m.reason=r;
           }
         if(s!=SIG_NONE)
           {
            m.lastSignal=s;
            m.lastSignalAgo=i;
            m.lastSignalPrice=close[i];
            break;
           }
        }
      m.ready=true;
      return true;
     }
  };

#endif // SCALP_SIGNAL_CORE_MQH
//+------------------------------------------------------------------+
