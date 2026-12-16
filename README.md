# Project Indicator: Buy or Sell

Alat MetaTrader 5 untuk scalper Forex / Gold (XAUUSD) yang menjawab dua soalan:

1. **Bila nak BUY atau SELL?** Ia beri signal, harga entry, SL, TP1, TP2 dan saiz lot ikut % risiko.
2. **Position mana patut di-close?** Setiap position terbuka dinilai dan diberi cadangan
   **CLOSE**, **SL→BE** (alih SL ke breakeven) atau **HOLD**, berserta sebabnya.

> ⚠️ **Bukan nasihat kewangan.** Kebanyakan scalper rugi. Uji di akaun **DEMO** dulu.
> Lihat bahagian [Keputusan ujian](#keputusan-ujian-awal) di bawah sebelum guna duit sebenar.

## Kandungan

| Fail | Fungsi |
| --- | --- |
| `MQL5/Indicators/ScalpSignal.mq5` | Indicator chart: anak panah BUY/SELL, 3 garisan EMA, garisan Entry/SL/TP untuk signal terakhir, dan alert |
| `MQL5/Experts/PositionAdvisor.mq5` | EA dashboard: signal semasa, cadangan entry dan lot, senarai position dengan cadangan close, serta butang 1-klik |
| `MQL5/Include/ScalpSignal/SignalCore.mqh` | Logik dikongsi oleh indicator dan EA, jadi kedua-duanya sentiasa beri jawapan yang sama |
| `tools/backtest_logic.py` | Salinan logik dalam Python untuk uji peraturan pada data sejarah tanpa MT5 |

## Pasang

1. Dalam MT5: **File → Open Data Folder**.
2. Salin folder `MQL5` dari repo ini ke dalam Data Folder dan gabungkan dengan folder `MQL5` yang sedia ada.
3. Buka **MetaEditor** (F4), kemudian buka `ScalpSignal.mq5` dan `PositionAdvisor.mq5`, dan tekan **Compile (F7)** untuk setiap satu.
4. Kembali ke MT5. Dalam Navigator, klik kanan dan pilih **Refresh**.
5. Seret **ScalpSignal** ke chart (contohnya XAUUSD M5), dan seret **PositionAdvisor** ke chart yang sama.
6. Untuk EA, tandakan **Allow Algo Trading** jika mahu guna butang BUY/SELL/CLOSE.

**Alert ke telefon:** pasang MT5 di telefon dan salin *MetaQuotes ID* (Settings → Messages).
Di PC, buka **Tools → Options → Notifications**, masukkan ID itu, kemudian set `InpAlertPush = true`.

## Bila BUY / SELL

Signal dikira pada **bar yang sudah tutup** sahaja, jadi anak panah tidak repaint.

| | BUY | SELL |
| --- | --- | --- |
| Pencetus | EMA 9 potong **ke atas** EMA 21 | EMA 9 potong **ke bawah** EMA 21 |
| Arah trend | Harga tutup **atas** EMA 200 | Harga tutup **bawah** EMA 200 |
| Momentum | RSI(14) antara 50 dan 70 | RSI(14) antara 30 dan 50 |
| SL | Entry − 1.5 × ATR(14) | Entry + 1.5 × ATR(14) |
| TP1 / TP2 | 1R / 2R | 1R / 2R |

Dashboard akan kata **TUNGGU** (jangan masuk) jika:
- signal sudah lebih 3 bar (`InpSignalValidBars`), atau momentum dah hilang;
- harga dah lari lebih 1 × ATR dari harga signal (*jangan kejar*);
- spread melebihi `InpMaxSpreadPoints`, atau di luar waktu sesi (jika dihidupkan).

**Lot** dikira supaya rugi pada SL = `InpRiskPercent` % daripada equity (default 1%).
Jika lot yang dikira lebih kecil daripada lot minimum broker, lot minimum digunakan dan risiko sebenar jadi lebih besar.

## Position mana patut close

Setiap position dinilai mengikut urutan ini. Peraturan pertama yang kena akan menentukan cadangan:

| # | Keadaan | Cadangan |
| --- | --- | --- |
| 1 | Rugi sudah capai 1R | **CLOSE**: cut loss |
| 2 | Signal bertentangan muncul (ada BUY terbuka, keluar signal SELL) | **CLOSE** |
| 3 | Momentum patah: EMA 9 dan harga dah lintas EMA 21 melawan arah position | **CLOSE** |
| 4 | Untung capai 2R (TP2) | **CLOSE**: ambil untung |
| 5 | Sedang untung dan RSI ≥ 75 (BUY) atau ≤ 25 (SELL) | **CLOSE**: ambil untung |
| 6 | Untung ≥ 1R tetapi SL belum di breakeven | **SL→BE** |
| 7 | Selain itu | **HOLD** |

**R** = untung/rugi dibahagi risiko. Jika position ada SL di sebelah rugi, 1R = jarak SL itu. Jika tiada SL, 1R = 1.5 × ATR.
Senarai disusun dengan **CLOSE di atas**, jadi baris paling atas ialah position yang paling patut di-close.
Ia berfungsi untuk **semua** position, termasuk trade manual dan simbol lain (contohnya ada XAUUSD dan EURUSD serentak).

### Butang dashboard
- **BUY / SELL**: buka trade dengan SL (1.5 × ATR), TP (2R) dan lot ikut risiko. Ada amaran jika anda melawan signal.
- **CLOSE yg dicadang**: close semua position yang bertanda CLOSE.
- **Close semua untung / rugi**: close position mengikut keadaan untung atau rugi.
- **CLOSE** pada setiap baris: close position itu sahaja.

Semua butang minta pengesahan dahulu (`InpConfirmClicks`).

### Mod automatik (semua OFF secara default)
| Input | Fungsi |
| --- | --- |
| `InpAutoClose` | Close sendiri bila cadangan jadi CLOSE |
| `InpAutoBreakeven` | Alih SL ke breakeven sendiri bila untung ≥ 1R |
| `InpAutoTrade` | Buka trade sendiri bila signal muncul. Paling sesuai untuk **Strategy Tester** atau akaun demo |

Jika `InpAutoClose` dihidupkan dengan `InpMagicFilter = -1`, EA akan close trade manual anda juga.
Set `InpMagicFilter = 0` untuk urus trade manual sahaja, atau set kepada `InpMagic` untuk urus trade EA sahaja.

## Keputusan ujian awal

`tools/backtest_logic.py` dijalankan pada data emas (GC=F, futures) 5 minit dari Yahoo Finance: 60 hari, 13,580 bar, sehingga 16 Dis 2026.
Kos yang diandaikan ialah 0.30 setiap trade (lebih kurang spread 30 points).

| Cara keluar | Trade | Menang | Purata | Profit factor |
| --- | --- | --- | --- | --- |
| SL/TP sahaja, tanpa kos | 269 | 36% | +0.09R | 1.15 |
| SL/TP sahaja, dengan kos | 269 | 36% | +0.04R | 1.06 |
| Dengan semua cadangan EA, dengan kos | 318 | 29% | +0.00R | 1.00 |

**Maksudnya:** pada sampel ini, strategi hampir pulang modal sahaja selepas kos. Cadangan close yang awal,
terutamanya *momentum patah* dan *SL→BE*, memotong sebahagian trade yang sepatutnya sampai TP.
60 hari pada satu instrumen terlalu sedikit untuk membuat kesimpulan. Jangan anggap ini strategi yang untung.

Langkah seterusnya yang disyorkan:
1. Uji dalam **MT5 Strategy Tester** (Every tick based on real ticks) dengan data broker anda, menggunakan `InpAutoTrade = true` dan `InpAutoClose = true`.
2. Cuba timeframe M5 dan M15, dan sesi London/NY sahaja (`InpUseSession`).
3. Ubah satu input pada satu masa, dan sahkan pada tempoh data yang **berbeza** supaya tidak overfit.

Untuk uji logik dengan data sendiri:

```bash
curl -A "Mozilla/5.0" "https://query2.finance.yahoo.com/v8/finance/chart/GC=F?range=60d&interval=5m" -o gc5m.json
```

```bash
python3 tools/backtest_logic.py gc5m.json --cost 0.30
```

## Status

Kod MQL5 ini **belum di-compile** kerana MetaEditor tiada dalam persekitaran pembangunan ini.
Logiknya sudah diuji melalui salinan Python di atas. Jika compile dalam MetaEditor keluar error, salin mesej error itu dan hantar ke sini untuk dibetulkan.

## Skill Claude yang dipasang

`.claude/skills/trader-*` mengandungi 11 skill daripada
[Jakeschincariol/day-trader-skill](https://github.com/Jakeschincariol/day-trader-skill) (lesen MIT,
lihat `.claude/skills/DAY-TRADER-SKILL-LICENSE`). Contohnya `/trader-scanner`, `/trader-entry`,
`/trader-exit`, `/trader-risk` dan `/trader-timemachine`.
Skill ini direka untuk **saham AS** (data Yahoo, broker Alpaca/IBKR) dan bukan untuk MT5, tetapi kaedah exit plan dan risk check boleh dijadikan rujukan.
