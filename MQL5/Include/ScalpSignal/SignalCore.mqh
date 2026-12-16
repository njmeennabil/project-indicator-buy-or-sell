//+------------------------------------------------------------------+
//|                                                  SignalCore.mqh  |
//|  Logik signal BUY/SELL dan cadangan CLOSE / ALIH SL yang         |
//|  dikongsi oleh indicator ScalpSignal.mq5 dan EA                  |
//|  PositionAdvisor.mq5.                                            |
//|                                                                  |
//|  Default (v1.1, ikut ujian dalam README):                        |
//|   BUY (pullback): EMA9 > EMA21 > EMA200, bar turun sentuh EMA21  |
//|        lalu tutup di atas EMA9 sebagai candle naik, RSI > 50,    |
//|        dalam sesi London/NY (07:00-17:00 UTC)                    |
//|   SELL: cermin kepada BUY                                        |
//|   SL = 2 x ATR, TP = 3R, trailing 1.5 x ATR selepas untung 1R    |
//|   Mod lama (EMA cross) masih boleh dipilih.                      |
//|   Semua signal dikira pada bar yang SUDAH TUTUP (tiada repaint). |
//+------------------------------------------------------------------+
#ifndef SCALP_SIGNAL_CORE_MQH
#define SCALP_SIGNAL_CORE_MQH

#define SIG_NONE  0
#define SIG_BUY   1
#define SIG_SELL -1

enum ENUM_ENTRY_MODE
  {
   ENTRY_PULLBACK = 0,   // Pullback ke EMA21 dalam trend (disyorkan)
   ENTRY_CROSS    = 1    // EMA cepat potong EMA perlahan (versi lama)
  };

//--- parameter strategi
struct SignalParams
  {
   int               entryMode;       // ENUM_ENTRY_MODE
   int               fastPeriod;
   int               slowPeriod;
   int               trendPeriod;
   int               rsiPeriod;
   double            rsiBuyMin;       // mod cross sahaja
   double            rsiBuyMax;
   double            rsiSellMin;
   double            rsiSellMax;
   int               atrPeriod;
   double            minAtrPoints;    // 0 = tiada penapis
   bool              useSession;
   int               sessionStartUTC;
   int               sessionEndUTC;
   double            slAtrMult;
   double            tp1R;            // paras rujukan 1R (trailing/BE mula)
   double            tp2R;            // sasaran akhir
   //--- peraturan keluar
   bool              useOppositeExit;
   bool              useMomentumExit;
   bool              useRsiExit;
   double            rsiExitBuy;
   double            rsiExitSell;
   double            beTriggerR;      // 0 = tiada breakeven
   double            beBufferPoints;
   double            trailAtr;        // 0 = tiada trailing
   double            trailStartR;
  };

//--- cadangan untuk position terbuka
enum ENUM_ADVICE
  {
   ADVICE_HOLD    = 0,
   ADVICE_MOVE_SL = 1,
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
   double            open;
   double            high;
   double            low;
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
   m.open=0.0;
   m.high=0.0;
   m.low=0.0;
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
   if(a==ADVICE_MOVE_SL)
      return "ALIH SL";
   return "HOLD";
  }

//+------------------------------------------------------------------+
//| Jam UTC bagi masa server. gmtOffsetHours = server - UTC.         |
//+------------------------------------------------------------------+
int UtcHour(const datetime serverTime,const int gmtOffsetHours)
  {
   MqlDateTime dt;
   datetime utc=(datetime)((long)serverTime-(long)gmtOffsetHours*3600);
   TimeToStruct(utc,dt);
   return dt.hour;
  }

//+------------------------------------------------------------------+
//| Offset jam server berbanding UTC. input 99 = auto.               |
//| Dalam Strategy Tester TimeGMT() sama dengan masa server, jadi    |
//| auto tak boleh dikesan: guna 2 (kebanyakan broker GMT+2/+3).     |
//+------------------------------------------------------------------+
int ResolveGmtOffset(const int input_offset)
  {
   if(input_offset!=99)
      return input_offset;
   if(MQLInfoInteger(MQL_TESTER)!=0)
     {
      Print("Strategy Tester: offset GMT server tak dapat dikesan, guna +2. Set InpServerGMTOffset jika broker anda lain.");
      return 2;
     }
   return (int)MathRound(((double)TimeTradeServer()-(double)TimeGMT())/3600.0);
  }

bool InSessionUTC(const int hourUTC,const SignalParams &p)
  {
   if(!p.useSession)
      return true;
   if(p.sessionStartUTC<=p.sessionEndUTC)
      return (hourUTC>=p.sessionStartUTC && hourUTC<p.sessionEndUTC);
   return (hourUTC>=p.sessionStartUTC || hourUTC<p.sessionEndUTC);
  }

//+------------------------------------------------------------------+
//| Signal pada satu bar tertutup.                                   |
//| "Prev" = bar sebelum, selebihnya = bar yang dinilai.             |
//+------------------------------------------------------------------+
int DetectSignal(const double fastPrev,const double slowPrev,
                 const double fast,const double slow,const double trend,
                 const double open,const double high,const double low,const double close,
                 const double rsi,const double atr,const int hourUTC,
                 const double point,const SignalParams &p,string &reason)
  {
   reason="";
   int s=SIG_NONE;
   if(p.entryMode==ENTRY_CROSS)
     {
      bool crossUp=(fastPrev<=slowPrev && fast>slow);
      bool crossDn=(fastPrev>=slowPrev && fast<slow);
      if(!crossUp && !crossDn)
        {
         reason="Tiada persilangan EMA";
         return SIG_NONE;
        }
      if(crossUp)
        {
         if(close<=trend)
           {
            reason="EMA cross naik tapi harga bawah EMA trend";
            return SIG_NONE;
           }
         if(rsi<p.rsiBuyMin || rsi>p.rsiBuyMax)
           {
            reason=StringFormat("EMA cross naik tapi RSI %.1f luar zon",rsi);
            return SIG_NONE;
           }
         reason=StringFormat("EMA%d potong atas EMA%d, atas EMA%d, RSI %.1f",
                             p.fastPeriod,p.slowPeriod,p.trendPeriod,rsi);
         s=SIG_BUY;
        }
      else
        {
         if(close>=trend)
           {
            reason="EMA cross turun tapi harga atas EMA trend";
            return SIG_NONE;
           }
         if(rsi<p.rsiSellMin || rsi>p.rsiSellMax)
           {
            reason=StringFormat("EMA cross turun tapi RSI %.1f luar zon",rsi);
            return SIG_NONE;
           }
         reason=StringFormat("EMA%d potong bawah EMA%d, bawah EMA%d, RSI %.1f",
                             p.fastPeriod,p.slowPeriod,p.trendPeriod,rsi);
         s=SIG_SELL;
        }
     }
   else
     {
      //--- pullback dalam trend
      bool upTrend=(fast>slow && slow>trend);
      bool dnTrend=(fast<slow && slow<trend);
      if(upTrend && low<=slow && close>fast && close>open && rsi>50.0)
        {
         reason=StringFormat("Pullback ke EMA%d dalam uptrend, candle naik, RSI %.1f",p.slowPeriod,rsi);
         s=SIG_BUY;
        }
      else
         if(dnTrend && high>=slow && close<fast && close<open && rsi<50.0)
           {
            reason=StringFormat("Pullback ke EMA%d dalam downtrend, candle turun, RSI %.1f",p.slowPeriod,rsi);
            s=SIG_SELL;
           }
         else
           {
            if(upTrend)
               reason="Uptrend - tunggu pullback ke EMA perlahan";
            else
               if(dnTrend)
                  reason="Downtrend - tunggu pullback ke EMA perlahan";
               else
                  reason="Tiada trend jelas (EMA bercampur)";
            return SIG_NONE;
           }
     }
//--- penapis umum
   if(!InSessionUTC(hourUTC,p))
     {
      reason=StringFormat("Setup %s tapi luar sesi (%02d-%02d UTC)",SignalText(s),p.sessionStartUTC,p.sessionEndUTC);
      return SIG_NONE;
     }
   if(p.minAtrPoints>0.0 && atr<p.minAtrPoints*point)
     {
      reason="Market terlalu perlahan (ATR rendah)";
      return SIG_NONE;
     }
   return s;
  }

//+------------------------------------------------------------------+
//| Cadangan untuk satu position.                                    |
//| curPrice: Bid untuk BUY, Ask untuk SELL.                         |
//| rMultiple: untung/rugi dalam unit risiko (1R = jarak SL di       |
//| sebelah rugi, atau ATR x pengganda jika SL sudah dilindungi).    |
//| newSL: SL dicadangkan bila keputusan = ADVICE_MOVE_SL.           |
//+------------------------------------------------------------------+
ENUM_ADVICE AdvisePosition(const bool isBuy,const double openPrice,const double curPrice,
                           const double sl,const double point,const int digits,
                           const MarketState &m,const SignalParams &p,
                           double &rMultiple,double &newSL,string &reason)
  {
   rMultiple=0.0;
   newSL=0.0;
   double dir=isBuy ? 1.0 : -1.0;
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
   rMultiple=dir*(curPrice-openPrice)/risk;
   //--- untung terbaik dalam bar terakhir (untuk mula trailing)
   double ext=isBuy ? MathMax(m.high,curPrice) : MathMin(m.low,curPrice);
   double rBest=dir*(ext-openPrice)/risk;

//--- 1. lindungi modal (jika SL broker tiada / tak kena)
   if(rMultiple<=-1.0)
     {
      reason="Rugi capai 1R - cut loss";
      return ADVICE_CLOSE;
     }
//--- 2. signal bertentangan
   if(p.useOppositeExit && ((isBuy && m.signal==SIG_SELL) || (!isBuy && m.signal==SIG_BUY)))
     {
      reason=isBuy ? "Signal SELL baru muncul" : "Signal BUY baru muncul";
      return ADVICE_CLOSE;
     }
//--- 3. momentum berbalik (OFF secara default: ujian tunjuk ia memotong untung)
   if(p.useMomentumExit)
     {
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
     }
//--- 4. sasaran tercapai (TP broker biasanya dah kena dulu)
   if(rMultiple>=p.tp2R)
     {
      reason=StringFormat("Sasaran %.1fR tercapai - ambil untung",p.tp2R);
      return ADVICE_CLOSE;
     }
//--- 5. RSI melampau semasa untung (OFF secara default)
   if(p.useRsiExit && rMultiple>0.0)
     {
      if(isBuy && m.rsi>=p.rsiExitBuy)
        {
         reason=StringFormat("RSI %.1f overbought - ambil untung",m.rsi);
         return ADVICE_CLOSE;
        }
      if(!isBuy && m.rsi<=p.rsiExitSell)
        {
         reason=StringFormat("RSI %.1f oversold - ambil untung",m.rsi);
         return ADVICE_CLOSE;
        }
     }
//--- 6. alih SL: pilih SL terbaik antara breakeven dan trailing
   double best=0.0;
   string why="";
   if(p.beTriggerR>0.0 && rBest>=p.beTriggerR)
     {
      best=openPrice+dir*p.beBufferPoints*point;
      why=StringFormat("Untung %.1fR - alih SL ke breakeven",rBest);
     }
   if(p.trailAtr>0.0 && rBest>=p.trailStartR && m.atr>0.0)
     {
      double t=ext-dir*p.trailAtr*m.atr;
      if(best==0.0 || dir*(t-best)>0.0)
        {
         best=t;
         why=StringFormat("Trailing %.1f x ATR - kunci untung",p.trailAtr);
        }
     }
   if(best>0.0)
     {
      best=NormalizeDouble(best,digits);
      //--- hanya jika SL baru lebih baik dengan jarak bermakna (elak ubah setiap tick)
      double minStep=MathMax(0.1*m.atr,point);
      bool better=(sl<=0.0) || (dir*(best-sl)>=minStep);
      if(better && dir*(curPrice-best)>0.0)
        {
         newSL=best;
         reason=why+" ("+DoubleToString(best,digits)+")";
         return ADVICE_MOVE_SL;
        }
     }
//--- 7. hold
   if(rMultiple<0.0)
      reason="Setup belum gagal - biar SL jaga risiko";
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
   int               m_gmtOffset;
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
                     CSignalEngine(void) : m_symbol(""),m_tf(PERIOD_CURRENT),m_gmtOffset(0),
                     m_hFast(INVALID_HANDLE),m_hSlow(INVALID_HANDLE),m_hTrend(INVALID_HANDLE),
                     m_hRsi(INVALID_HANDLE),m_hAtr(INVALID_HANDLE) {}
                    ~CSignalEngine(void) { Release(); }

   string            GetSymbol(void) const { return m_symbol; }

   bool              Init(const string symbol,const ENUM_TIMEFRAMES tf,const SignalParams &p,const int gmtOffset)
     {
      m_symbol=symbol;
      m_tf=tf;
      m_p=p;
      m_gmtOffset=gmtOffset;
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
      m_hFast=INVALID_HANDLE;
      m_hSlow=INVALID_HANDLE;
      m_hTrend=INVALID_HANDLE;
      m_hRsi=INVALID_HANDLE;
      m_hAtr=INVALID_HANDLE;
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

      double fast[],slow[],trend[],rsi[],atr[],op[],hi[],lo[],cl[];
      datetime tm[];
      ArraySetAsSeries(fast,true);
      ArraySetAsSeries(slow,true);
      ArraySetAsSeries(trend,true);
      ArraySetAsSeries(rsi,true);
      ArraySetAsSeries(atr,true);
      ArraySetAsSeries(op,true);
      ArraySetAsSeries(hi,true);
      ArraySetAsSeries(lo,true);
      ArraySetAsSeries(cl,true);
      ArraySetAsSeries(tm,true);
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
      if(CopyOpen(m_symbol,m_tf,1,n,op)!=n)
         return false;
      if(CopyHigh(m_symbol,m_tf,1,n,hi)!=n)
         return false;
      if(CopyLow(m_symbol,m_tf,1,n,lo)!=n)
         return false;
      if(CopyClose(m_symbol,m_tf,1,n,cl)!=n)
         return false;
      if(CopyTime(m_symbol,m_tf,1,n,tm)!=n)
         return false;

      double point=SymbolInfoDouble(m_symbol,SYMBOL_POINT);
      m.fast=fast[0];
      m.slow=slow[0];
      m.trend=trend[0];
      m.rsi=rsi[0];
      m.atr=atr[0];
      m.open=op[0];
      m.high=hi[0];
      m.low=lo[0];
      m.close=cl[0];

      string r;
      for(int i=0; i<n-1; i++)
        {
         int s=DetectSignal(fast[i+1],slow[i+1],fast[i],slow[i],trend[i],
                            op[i],hi[i],lo[i],cl[i],rsi[i],atr[i],
                            UtcHour(tm[i],m_gmtOffset),point,m_p,r);
         if(i==0)
           {
            m.signal=s;
            m.reason=r;
           }
         if(s!=SIG_NONE)
           {
            m.lastSignal=s;
            m.lastSignalAgo=i;
            m.lastSignalPrice=cl[i];
            break;
           }
        }
      m.ready=true;
      return true;
     }
  };

#endif // SCALP_SIGNAL_CORE_MQH
//+------------------------------------------------------------------+
