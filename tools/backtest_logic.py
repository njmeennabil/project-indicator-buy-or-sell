#!/usr/bin/env python3
"""
Semakan logik ScalpSignal / PositionAdvisor di luar MT5.

Port Python bagi peraturan dalam MQL5/Include/ScalpSignal/SignalCore.mqh,
supaya logik boleh diuji pada data sejarah tanpa MetaTrader.

Input: fail JSON carta Yahoo Finance (v8/finance/chart), contohnya:
  https://query2.finance.yahoo.com/v8/finance/chart/GC=F?range=60d&interval=5m

  python3 tools/backtest_logic.py gc5m.json --cost 0.30

Anggaran kasar sahaja: masuk pada open bar selepas signal, SL/TP disemak
dengan high/low bar (kalau dua-dua kena dalam satu bar, dikira SL dulu),
dan cadangan CLOSE dilaksana pada harga close bar. Keputusan sebenar
mesti diuji dalam MT5 Strategy Tester dengan data broker anda.
"""
import argparse
import json

SIG_NONE, SIG_BUY, SIG_SELL = 0, 1, -1
HOLD, MOVE_BE, CLOSE = 0, 1, 2

P = dict(fast=9, slow=21, trend=200, rsi=14, rsi_buy=(50, 70), rsi_sell=(30, 50),
         atr=14, sl_mult=1.5, tp1=1.0, tp2=2.0, rsi_exit_buy=75, rsi_exit_sell=25)


def ema(x, n):
    k = 2.0 / (n + 1)
    out = [x[0]]
    for v in x[1:]:
        out.append(v * k + out[-1] * (1 - k))
    return out


def rsi(c, n):  # gaya MT5: purata mudah dahulu, kemudian Wilder
    out = [50.0] * len(c)
    g = [max(c[i] - c[i - 1], 0) for i in range(1, len(c))]
    l = [max(c[i - 1] - c[i], 0) for i in range(1, len(c))]
    ag, al = sum(g[:n]) / n, sum(l[:n]) / n
    for i in range(n, len(c)):
        if i > n:
            ag = (ag * (n - 1) + g[i - 1]) / n
            al = (al * (n - 1) + l[i - 1]) / n
        out[i] = 100.0 if al == 0 else 100 - 100 / (1 + ag / al)
    return out


def atr(h, l, c, n):  # iATR MT5 = purata mudah True Range
    tr = [h[0] - l[0]] + [max(h[i], c[i - 1]) - min(l[i], c[i - 1]) for i in range(1, len(c))]
    out = [0.0] * len(c)
    s = 0.0
    for i, v in enumerate(tr):
        s += v
        if i >= n:
            s -= tr[i - n]
        out[i] = s / min(i + 1, n)
    return out


def detect(i, f, s, tr, r, c):
    up = f[i - 1] <= s[i - 1] and f[i] > s[i]
    dn = f[i - 1] >= s[i - 1] and f[i] < s[i]
    if up and c[i] > tr[i] and P["rsi_buy"][0] <= r[i] <= P["rsi_buy"][1]:
        return SIG_BUY
    if dn and c[i] < tr[i] and P["rsi_sell"][0] <= r[i] <= P["rsi_sell"][1]:
        return SIG_SELL
    return SIG_NONE


def advise(is_buy, entry, cur, sl, risk_atr, sig, f, s, c, r):
    risk = abs(entry - sl) if ((is_buy and sl < entry) or (not is_buy and sl > entry)) else risk_atr
    R = ((cur - entry) if is_buy else (entry - cur)) / risk
    if R <= -1:
        return CLOSE, R
    if (is_buy and sig == SIG_SELL) or (not is_buy and sig == SIG_BUY):
        return CLOSE, R
    if is_buy and f < s and c < s:
        return CLOSE, R
    if not is_buy and f > s and c > s:
        return CLOSE, R
    if R >= P["tp2"]:
        return CLOSE, R
    if R > 0 and ((is_buy and r >= P["rsi_exit_buy"]) or (not is_buy and r <= P["rsi_exit_sell"])):
        return CLOSE, R
    protected = (is_buy and sl >= entry) or (not is_buy and sl <= entry)
    if R >= P["tp1"] and not protected:
        return MOVE_BE, R
    return HOLD, R


def run(o, h, l, c, use_advice, cost):
    f, s, tr = ema(c, P["fast"]), ema(c, P["slow"]), ema(c, P["trend"])
    r, a = rsi(c, P["rsi"]), atr(h, l, c, P["atr"])
    start = P["trend"] + 2
    trades = []
    pos = None
    for i in range(start, len(c) - 1):
        sig = detect(i, f, s, tr, r, c)
        if pos:
            is_buy, entry, sl, tp, risk0 = pos
            # sasaran / SL di broker dalam bar i
            hit = None
            if is_buy:
                if l[i] <= sl:
                    hit = sl
                elif h[i] >= tp:
                    hit = tp
            else:
                if h[i] >= sl:
                    hit = sl
                elif l[i] <= tp:
                    hit = tp
            if hit is not None:
                trades.append(((hit - entry) if is_buy else (entry - hit)) - cost)
                trades[-1] /= risk0
                pos = None
            elif use_advice:
                adv, _ = advise(is_buy, entry, c[i], sl, a[i] * P["sl_mult"], sig, f[i], s[i], c[i], r[i])
                if adv == CLOSE:
                    trades.append((((c[i] - entry) if is_buy else (entry - c[i])) - cost) / risk0)
                    pos = None
                elif adv == MOVE_BE:
                    pos = (is_buy, entry, entry, tp, risk0)
        if not pos and sig != SIG_NONE:
            entry = o[i + 1]
            risk = a[i] * P["sl_mult"]
            d = 1 if sig == SIG_BUY else -1
            pos = (sig == SIG_BUY, entry, entry - d * risk, entry + d * risk * P["tp2"], risk)
    return trades


def summary(name, t):
    if not t:
        print(f"{name}: tiada trade")
        return
    wins = sum(1 for x in t if x > 0)
    gp = sum(x for x in t if x > 0)
    gl = -sum(x for x in t if x < 0)
    pf = gp / gl if gl else float("inf")
    print(f"{name}: {len(t)} trade | menang {wins / len(t):.0%} | purata {sum(t) / len(t):+.2f}R | "
          f"jumlah {sum(t):+.1f}R | profit factor {pf:.2f}")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("chart_json")
    ap.add_argument("--cost", type=float, default=0.0, help="kos spread+komisen setiap trade, dalam harga")
    a = ap.parse_args()
    d = json.load(open(a.chart_json))["chart"]["result"][0]
    q = d["indicators"]["quote"][0]
    rows = [(o, h, l, c) for o, h, l, c in zip(q["open"], q["high"], q["low"], q["close"])
            if None not in (o, h, l, c)]
    o, h, l, c = (list(x) for x in zip(*rows))
    print(f"{d['meta']['symbol']}: {len(c)} bar, kos {a.cost} setiap trade")
    summary("SL/TP sahaja        ", run(o, h, l, c, False, a.cost))
    summary("Dengan cadangan EA  ", run(o, h, l, c, True, a.cost))


if __name__ == "__main__":
    main()
