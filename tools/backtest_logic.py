#!/usr/bin/env python3
"""
Semakan logik ScalpSignal / PositionAdvisor di luar MT5.

Port Python bagi peraturan dalam MQL5/Include/ScalpSignal/SignalCore.mqh
(v1.1), supaya logik boleh diuji pada data sejarah tanpa MetaTrader.

Input: satu atau lebih fail JSON carta Yahoo Finance (v8/finance/chart), contohnya
  https://query2.finance.yahoo.com/v8/finance/chart/GC=F?range=60d&interval=15m

  python3 tools/backtest_logic.py gc15m.json --cost 0.30
  python3 tools/backtest_logic.py gc15m.json --cost 0.30 --legacy   # tetapan v1.0

Anggaran kasar sahaja: masuk pada open bar selepas signal, SL/TP disemak
dengan high/low bar (kalau dua-dua kena dalam satu bar, dikira SL dulu),
cadangan CLOSE dilaksana pada harga close bar, dan SL dialih (trailing)
pada close bar. Masa Yahoo ialah UTC. Keputusan sebenar mesti diuji
dalam MT5 Strategy Tester dengan data broker anda.
"""
import argparse
import json
from datetime import datetime, timezone

SIG_NONE, SIG_BUY, SIG_SELL = 0, 1, -1

# Default v1.1 (sama dengan input EA)
DEFAULT = dict(entry="pullback", fast=9, slow=21, trend=200, rsi=14, atr=14,
               rsi_buy=(50, 70), rsi_sell=(30, 50),          # mod cross sahaja
               session=(7, 17),                                # jam UTC, None = tiada
               sl_mult=2.0, tp1=1.0, tp2=3.0,
               max_cost_pct=10.0,                              # 0 = tiada
               exit_opposite=True, exit_momentum=False, exit_rsi=False,
               rsi_exit_buy=75, rsi_exit_sell=25,
               be_trigger=0.0, trail_atr=1.5)

# Tetapan v1.0 (untuk perbandingan)
LEGACY = dict(DEFAULT, entry="cross", session=None, sl_mult=1.5, tp2=2.0, max_cost_pct=0.0,
              exit_momentum=True, exit_rsi=True, be_trigger=1.0, trail_atr=0.0)


def ema(x, n):
    k = 2.0 / (n + 1)
    out = [x[0]]
    for v in x[1:]:
        out.append(v * k + out[-1] * (1 - k))
    return out


def rsi(c, n):  # gaya MT5: purata mudah dahulu, kemudian Wilder
    out = [50.0] * len(c)
    g = [0.0] + [max(c[i] - c[i - 1], 0) for i in range(1, len(c))]
    l = [0.0] + [max(c[i - 1] - c[i], 0) for i in range(1, len(c))]
    ag, al = sum(g[1:n + 1]) / n, sum(l[1:n + 1]) / n
    for i in range(n + 1, len(c)):
        ag = (ag * (n - 1) + g[i]) / n
        al = (al * (n - 1) + l[i]) / n
        out[i] = 100.0 if al == 0 else 100 - 100 / (1 + ag / al)
    return out


def atr(h, l, c, n):  # iATR MT5 = purata mudah True Range
    tr = [h[0] - l[0]] + [max(h[i], c[i - 1]) - min(l[i], c[i - 1]) for i in range(1, len(c))]
    out, s = [], 0.0
    for i, v in enumerate(tr):
        s += v
        if i >= n:
            s -= tr[i - n]
        out.append(s / min(i + 1, n))
    return out


def detect(i, X, P):
    f, s, tr, r = X["f"], X["s"], X["tr"], X["r"]
    o, h, l, c = X["o"], X["h"], X["l"], X["c"]
    sig = SIG_NONE
    if P["entry"] == "cross":
        up = f[i - 1] <= s[i - 1] and f[i] > s[i]
        dn = f[i - 1] >= s[i - 1] and f[i] < s[i]
        if up and c[i] > tr[i] and P["rsi_buy"][0] <= r[i] <= P["rsi_buy"][1]:
            sig = SIG_BUY
        elif dn and c[i] < tr[i] and P["rsi_sell"][0] <= r[i] <= P["rsi_sell"][1]:
            sig = SIG_SELL
    else:
        if f[i] > s[i] > tr[i] and l[i] <= s[i] and c[i] > f[i] and c[i] > o[i] and r[i] > 50:
            sig = SIG_BUY
        elif f[i] < s[i] < tr[i] and h[i] >= s[i] and c[i] < f[i] and c[i] < o[i] and r[i] < 50:
            sig = SIG_SELL
    if sig and P["session"]:
        a, b = P["session"]
        hr = X["hour"][i]
        if not ((a <= hr < b) if a <= b else (hr >= a or hr < b)):
            return SIG_NONE
    return sig


def run(X, P, cost):
    o, h, l, c, f, s, r, a = (X[k] for k in ("o", "h", "l", "c", "f", "s", "r", "a"))
    trades, pos = [], None
    for i in range(P["trend"] + 22, len(c) - 1):
        sig = detect(i, X, P)
        if pos:
            d, entry, sl, tp, risk0 = pos
            hit = None
            if d == 1:
                hit = sl if l[i] <= sl else (tp if h[i] >= tp else None)
            else:
                hit = sl if h[i] >= sl else (tp if l[i] <= tp else None)
            if hit is not None:
                trades.append((d * (hit - entry) - cost) / risk0)
                pos = None
            else:
                protected = d * (sl - entry) >= 0
                risk = risk0 if not protected else a[i] * P["sl_mult"]
                R = d * (c[i] - entry) / risk
                close = (R <= -1) or (P["exit_opposite"] and sig == -d) or \
                        (P["exit_momentum"] and d * (f[i] - s[i]) < 0 and d * (c[i] - s[i]) < 0) or \
                        R >= P["tp2"] or \
                        (P["exit_rsi"] and R > 0 and ((d == 1 and r[i] >= P["rsi_exit_buy"]) or
                                                      (d == -1 and r[i] <= P["rsi_exit_sell"])))
                if close:
                    trades.append((d * (c[i] - entry) - cost) / risk0)
                    pos = None
                else:
                    ext = max(h[i], c[i]) if d == 1 else min(l[i], c[i])
                    r_best = d * (ext - entry) / risk
                    best = None
                    if P["be_trigger"] and r_best >= P["be_trigger"]:
                        best = entry
                    if P["trail_atr"] and r_best >= P["tp1"]:
                        t = ext - d * P["trail_atr"] * a[i]
                        if best is None or d * (t - best) > 0:
                            best = t
                    if best is not None and d * (best - sl) >= 0.1 * a[i] and d * (c[i] - best) > 0:
                        sl = best
                    pos = (d, entry, sl, tp, risk0)
        if not pos and sig:
            risk = a[i] * P["sl_mult"]
            if P["max_cost_pct"] and 100.0 * cost / risk > P["max_cost_pct"]:
                continue
            entry = o[i + 1]
            pos = (sig, entry, entry - sig * risk, entry + sig * risk * P["tp2"], risk)
    return trades


def load(path, P):
    d = json.load(open(path))["chart"]["result"][0]
    q = d["indicators"]["quote"][0]
    rows = [(t, o, h, l, c) for t, o, h, l, c in zip(d["timestamp"], q["open"], q["high"], q["low"], q["close"])
            if None not in (o, h, l, c)]
    t, o, h, l, c = (list(x) for x in zip(*rows))
    return d["meta"]["symbol"], dict(
        o=o, h=h, l=l, c=c, hour=[datetime.fromtimestamp(x, timezone.utc).hour for x in t],
        f=ema(c, P["fast"]), s=ema(c, P["slow"]), tr=ema(c, P["trend"]),
        r=rsi(c, P["rsi"]), a=atr(h, l, c, P["atr"]))


def summary(name, t):
    if not t:
        print(f"{name}: tiada trade")
        return
    wins = sum(1 for x in t if x > 0)
    gp = sum(x for x in t if x > 0)
    gl = -sum(x for x in t if x < 0)
    pf = gp / gl if gl else float("inf")
    print(f"{name}: {len(t)} trade | menang {wins / len(t):.0%} | purata {sum(t) / len(t):+.3f}R | "
          f"jumlah {sum(t):+.1f}R | profit factor {pf:.2f}")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("chart_json", nargs="+")
    ap.add_argument("--cost", type=float, default=0.0,
                    help="kos spread+komisen setiap trade, dalam harga (cth 0.30 emas, 0.0001 EURUSD)")
    ap.add_argument("--legacy", action="store_true", help="guna tetapan v1.0 untuk perbandingan")
    a = ap.parse_args()
    P = LEGACY if a.legacy else DEFAULT
    allt = []
    for path in a.chart_json:
        sym, X = load(path, P)
        t = run(X, P, a.cost)
        allt += t
        summary(f"{sym:10s} ({len(X['c'])} bar)", t)
    if len(a.chart_json) > 1:
        summary("JUMLAH", allt)


if __name__ == "__main__":
    main()
