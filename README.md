# Project Indicator: Buy or Sell

Alat MetaTrader 5 untuk scalper Forex / Gold (XAUUSD) yang menjawab dua soalan:

1. **Bila nak BUY atau SELL?** Ia beri signal, harga entry, SL, TP1, TP2 dan saiz lot ikut % risiko.
2. **Position mana patut di-close?** Setiap position terbuka dinilai dan diberi cadangan
   **CLOSE**, **ALIH SL** (trailing, dengan harga SL baru) atau **HOLD**, berserta sebabnya.

> ⚠️ **Bukan nasihat kewangan.** Kebanyakan scalper rugi. Uji di akaun **DEMO** dulu.
> Lihat bahagian [Keputusan ujian](#keputusan-ujian) di bawah sebelum guna duit sebenar.

## Kandungan

| Fail | Fungsi |
| --- | --- |
| `MQL5/Indicators/ScalpSignal.mq5` | Indicator chart: anak panah BUY/SELL, 3 garisan EMA, garisan Entry/SL/1R/TP untuk signal terakhir, dan alert |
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
Default v1.1 menggunakan **pullback dalam trend**. Mod lama (EMA cross) masih ada di `InpEntryMode`.

| | BUY | SELL |
| --- | --- | --- |
| Trend | EMA 9 > EMA 21 > EMA 200 | EMA 9 < EMA 21 < EMA 200 |
| Pullback | Bar turun menyentuh EMA 21 (low ≤ EMA 21) | Bar naik menyentuh EMA 21 (high ≥ EMA 21) |
| Pengesahan | Tutup di atas EMA 9, candle naik, RSI > 50 | Tutup di bawah EMA 9, candle turun, RSI < 50 |
| Waktu | Sesi London/NY, 07:00–17:00 UTC | Sama |
| SL | Entry − 2 × ATR(14) | Entry + 2 × ATR(14) |
| TP | 3R, dengan trailing SL 1.5 × ATR selepas untung 1R | Sama |

Dashboard akan kata **TUNGGU** (jangan masuk) jika:
- **spread lebih 10% daripada jarak SL** (`InpMaxCostPct`). Ini sebab utama scalping rugi, lihat ujian di bawah;
- signal sudah lebih 3 bar (`InpSignalValidBars`), atau trend dah tidak selari;
- harga dah lari lebih 1 × ATR dari harga signal (*jangan kejar*);
- di luar sesi, atau spread melebihi `InpMaxSpreadPoints`.

Masa sesi dalam **UTC**. EA dan indicator mengesan sendiri beza masa server broker (`InpServerGMTOffset = 99`).
Dalam Strategy Tester ia tak boleh dikesan, jadi +2 digunakan. Tukar nilai itu jika broker anda lain (kebanyakan broker GMT+2, atau GMT+3 masa musim panas).

**Lot** dikira supaya rugi pada SL = `InpRiskPercent` % daripada equity (default 1%).
Jika lot yang dikira lebih kecil daripada lot minimum broker, lot minimum digunakan dan risiko sebenar jadi lebih besar.

## Position mana patut close

Setiap position dinilai mengikut urutan ini. Peraturan pertama yang kena akan menentukan cadangan:

| # | Keadaan | Cadangan | Default |
| --- | --- | --- | --- |
| 1 | Rugi sudah capai 1R | **CLOSE**: cut loss | ON |
| 2 | Signal bertentangan muncul | **CLOSE** | ON (`InpExitOpposite`) |
| 3 | Momentum patah: EMA 9 dan harga lintas EMA 21 melawan position | **CLOSE** | **OFF** (`InpExitMomentum`) |
| 4 | Untung capai TP (3R) | **CLOSE**: ambil untung | ON |
| 5 | Sedang untung dan RSI ≥ 75 (BUY) atau ≤ 25 (SELL) | **CLOSE** | **OFF** (`InpExitRSI`) |
| 6 | Untung ≥ 1R: SL boleh dialih ke 1.5 × ATR dari harga terbaik | **ALIH SL** (harga SL baru ditunjuk) | ON (`InpTrailATR`) |
| 7 | Selain itu | **HOLD** | |

Peraturan 3 dan 5 dimatikan dalam v1.1 kerana ujian menunjukkan ia memotong trade yang sepatutnya untung.
Breakeven pada 1R juga dimatikan (`InpBETriggerR = 0`) kerana kesannya hampir sifar. Trailing lebih baik.

**R** = untung/rugi dibahagi risiko. Jika position ada SL di sebelah rugi, 1R = jarak SL itu. Jika tiada SL, 1R = 2 × ATR.
Senarai disusun dengan **CLOSE di atas**, jadi baris paling atas ialah position yang paling patut di-close.
Ia berfungsi untuk **semua** position, termasuk trade manual dan simbol lain.

### Butang dashboard
- **BUY / SELL**: buka trade dengan SL (2 × ATR), TP (3R) dan lot ikut risiko. Ada amaran jika anda melawan signal.
- **CLOSE yg dicadang**: close semua position yang bertanda CLOSE.
- **Close semua untung / rugi**: close position mengikut keadaan untung atau rugi.
- Setiap baris ada butang **CLOSE**. Baris yang bertanda ALIH SL juga ada butang **ALIH SL**.

Semua butang minta pengesahan dahulu (`InpConfirmClicks`).

### Mod automatik (semua OFF secara default)
| Input | Fungsi |
| --- | --- |
| `InpAutoClose` | Close sendiri bila cadangan jadi CLOSE |
| `InpAutoMoveSL` | Alih SL sendiri (trailing / breakeven). **Disyorkan ON** kerana trailing adalah sebahagian daripada strategi |
| `InpAutoTrade` | Buka trade sendiri bila signal muncul. Paling sesuai untuk **Strategy Tester** atau akaun demo |

Jika `InpAutoClose` dihidupkan dengan `InpMagicFilter = -1`, EA akan close trade manual anda juga.
Set `InpMagicFilter = 0` untuk urus trade manual sahaja, atau set kepada `InpMagic` untuk urus trade EA sahaja.

## Keputusan ujian

Data: Yahoo Finance, 60 hari sehingga 16 Dis 2026, dengan kos spread setiap trade
(emas 0.30, perak 0.03, EURUSD 1 pip, pair lain 1.2–2 pip).

**Cara ujian:** 1,536 gabungan peraturan diuji pada emas, EURUSD, GBPUSD, USDJPY dan AUDUSD.
2/3 data awal digunakan untuk memilih, dan 1/3 akhir untuk menguji. Hanya perubahan yang membantu **secara konsisten** dalam kedua-dua tempoh dan kedua-dua timeframe yang diambil.
Kemudian v1.1 diuji pada **instrumen yang langsung tak digunakan semasa kajian**: USDCAD, NZDUSD, EURJPY, EURGBP dan perak.

| Data | TF | v1.0 (lama) | v1.1 (sekarang) |
| --- | --- | --- | --- |
| Kajian (5 instrumen) | M5 | 2004 trade, −0.33R/trade, PF 0.54 | 203 trade, −0.01R/trade, PF 0.98 |
| Kajian (5 instrumen) | M15 | 618 trade, −0.19R/trade, PF 0.68 | 178 trade, −0.02R/trade, PF 0.97 |
| **Baru, tak pernah dilihat** | M5 | 2097 trade, −0.43R/trade, PF 0.41 | 193 trade, −0.04R/trade, PF 0.92 |
| **Baru, tak pernah dilihat** | M15 | 611 trade, −0.21R/trade, PF 0.64 | 165 trade, −0.06R/trade, PF 0.88 |

**Apa yang dibetulkan:** kerugian berkurang lebih 90%. Pada data baru M5, jumlahnya turun dari −900R kepada −8R.
Kebanyakan penambahbaikan datang daripada **tidak masuk** trade yang kosnya terlalu tinggi, iaitu spread besar berbanding SL. Penapis ini menyekat kebanyakan pair forex pada M5.

**Apa yang belum selesai:** keseluruhannya masih **sedikit negatif**. Tiada satu pun daripada 1,536 gabungan yang untung secara konsisten pada M5.
Emas dan perak lebih baik daripada forex (emas M15 +0.14R/trade, perak +0.2 hingga +0.3R/trade), tetapi sampelnya kecil (50–150 trade).

**Kesimpulan jujur:** dengan spread retail, scalping M5 menggunakan indicator seperti ini sukar untung.
Gunakan alat ini untuk **disiplin**: SL setiap trade, saiz lot ikut risiko, jangan masuk bila spread mahal, dan trailing untuk biarkan untung berjalan. Jangan anggap ia mesin duit.

Langkah seterusnya yang disyorkan:
1. Uji dalam **MT5 Strategy Tester** (*Every tick based on real ticks*) dengan data dan spread broker anda. Set `InpAutoTrade`, `InpAutoClose` dan `InpAutoMoveSL` kepada `true`.
2. Fokus pada **XAUUSD M15**. Jika broker anda ECN dengan spread rendah, cuba juga M5.
3. Demo sekurang-kurangnya 1–2 bulan sebelum guna duit sebenar.

Untuk uji logik sendiri (tanpa MT5):

```bash
curl -A "Mozilla/5.0" "https://query2.finance.yahoo.com/v8/finance/chart/GC=F?range=60d&interval=15m" -o gc15m.json
```

```bash
python3 tools/backtest_logic.py gc15m.json --cost 0.30
```

```bash
python3 tools/backtest_logic.py gc15m.json --cost 0.30 --legacy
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
