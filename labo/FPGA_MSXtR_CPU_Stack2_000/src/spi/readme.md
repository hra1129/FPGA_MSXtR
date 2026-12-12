# FPGA → Pico
spi_intr = L にする。
FPGA は、Pico側がそれを認知して、それに対応するアクションを起こすまで、出したい内容を FIFO に蓄えておきます。
FPGA は、受信時に mosi で 1byte を受け取るとともに、miso で 64h (1byte) を返します。
FPGA存在確認は、その 64h によって、存在して通信可能であることを通知します。
通信相手であるマイコンは、64h を受け取ったら、存在していると認識します。
spi_cs_n = H にすると、通信途中であっても、中断して初期状態に戻ります。

# Pico → FPGA
spi_cs_n = L にして、次の 1byte を送ります。
- 01h ... FPGA I/O 書込み要求
- 02h ... FPGA I/O 読み出し要求
- 03h ... FPGA Memory 書込み要求
- 04h ... FPGA Memory 読み出し要求
- 05h ... FPGA BUSY check
- 06h ... MSX Hardware reset ON
- 07h ... MSX Hardware reset OFF
- 08h ... MSX Hardware pause ON
- 09h ... MSX Hardware pause OFF
- 0Ah ... Debug
- 0Bh ... MSX BootROM enable
- 0Ch ... MSX BootROM disable
- 0Dh ... FlashROM 書き込み要求
- 0Eh ... FlashROM 読み出し要求
- 10h ... 内部バス所有者選択
- 11h ... キーマトリクス一括更新 (12byte)
- 20h ... ディスク要求内容の読み出し (disk_if)
- 21h ... ディスクバッファの読み出し (disk_if)
- 22h ... ディスクバッファへの書き込み (disk_if)
- 23h ... ディスク要求の完了通知 (disk_if)
- 24h ... ディスクのメディア状態の設定 (disk_if)
- 25h ... 内蔵ソフトスイッチ (SSW2) の設定
- FFh ... FPGA 存在確認

# FPGA I/O 書き込み要求
FPGAが出したいと思っている内容を受け取る要求です。
つまり、FPGAに送信権を与えるコマンドです。

|順番|値|内容|
|---|---|---|
|#1|01h|FPGA受信要求|
|#2|アドレス番号|書き込み対象となるFPGA内のI/Oアドレス番号|
|#3|データ|指定のI/Oアドレスに書き込むデータ|

# FPGA I/O 読み出し要求
FPGAに対して、Picoから制御を要求するコマンドです。

|順番|値|内容|
|---|---|---|
|#1|02h|FPGA送信要求|
|#2|アドレス番号|書き込み対象となるFPGA内のI/Oアドレス番号|
|-|待機|応答を返せるタイミングで SPI_INTR=1 にする|
|#3|データ|指定のI/Oアドレスから読み込んだデータ（FPGAから出力)|

# FPGA Memory 書き込み要求
FPGAが出したいと思っている内容を受け取る要求です。
つまり、FPGAに送信権を与えるコマンドです。

|順番|値|内容|
|---|---|---|
|#1|03h|FPGA Memory 書き込み要求|
|#2|アドレス番号(下位8bit)|書き込み対象となるFPGA内のMemoryアドレス番号|
|#3|アドレス番号(上位8bit)|書き込み対象となるFPGA内のMemoryアドレス番号|
|#4|データ|指定のMemoryアドレスに書き込むデータ|

# FPGA Memory 読み出し要求
FPGAに対して、Picoから制御を要求するコマンドです。

|順番|値|内容|
|---|---|---|
|#1|04h|FPGA Memory 読み出し要求|
|#2|アドレス番号(下位8bit)|書き込み対象となるFPGA内のMemoryアドレス番号|
|#3|アドレス番号(上位8bit)|書き込み対象となるFPGA内のMemoryアドレス番号|
|-|待機|応答を返せるタイミングで SPI_INTR=1 にする|
|#4|データ|指定のMemoryアドレスから読み込んだデータ（FPGAから出力)|

# FPGA BUSY check
FPGAがBUSY状態かどうかを確認する要求です。

|順番|値|内容|
|---|---|---|
|#1|05h|FPGA BUSY check|
|#2|応答|busy status を返す。(FPGAから出力)|

busy status の bit 定義:

|bit|内容|
|---|---|
|bit0|FPGA内部BUSY。BUSY状態の場合は1、BUSY状態でない場合は0。|
|bit1|MSX slot WAIT。WAIT中の場合は1、WAIT中でない場合は0。|
|bit2|SerialSRAM起動BUSY。SerialSRAM起動中の場合は1、起動完了済みの場合は0。|
|bit3|DISK_REQ。MSX のディスク要求を処理中 (disk_if の BUSY=1) の場合は1。|
|bit7-4|予約。0を返す。|

# MSX Hardware reset ON
PicoからFPGAに対して、MSXのハードウェアリセットを要求するコマンドです。

|順番|値|内容|
|---|---|---|
|#1|06h|MSX Hardware reset ON|

# MSX Hardware reset OFF
PicoからFPGAに対して、MSXのハードウェアリセットを解除するコマンドです。

|順番|値|内容|
|---|---|---|
|#1|07h|MSX Hardware reset OFF|

# MSX Hardware pause ON
PicoからFPGAに対して、MSXのハードウェアポーズを要求するコマンドです。

|順番|値|内容|
|---|---|---|
|#1|08h|MSX Hardware pause ON|

# MSX Hardware pause OFF
PicoからFPGAに対して、MSXのハードウェアポーズを解除するコマンドです。

|順番|値|内容|
|---|---|---|
|#1|09h|MSX Hardware pause OFF|

# Debug
FPGA内の診断情報32byteを下位byteから読み出し、最後に通信確認用A5hを受信します。

|順番|値|内容|
|---|---|---|
|#1|0Ah|Debug|
|#2〜#21|応答|従来のCPU・スロット・システムフラグ等の診断20byte|
|#22〜#25|応答|R800キャッシュ読み出しヒット数 (32bit、下位byteから)|
|#26〜#29|応答|R800キャッシュ読み出しミス数 (32bit、下位byteから)|
|#30〜#33|応答|R800キャッシュライン補充待ちクロック数 (32bit、下位byteから)|
|#34|A5h|通信確認パターン|

# MSX BootROM enable
PicoからFPGAに対して、MSXのBootROMを有効にする要求です。

|順番|値|内容|
|---|---|---|
|#1|0Bh|MSX BootROM enable|

# MSX BootROM disable
PicoからFPGAに対して、MSXのBootROMを無効にする要求です。

|順番|値|内容|
|---|---|---|
|#1|0Ch|MSX BootROM disable|

# FlashROM への書き込み要求
Picoから、FPGA(CPU) に搭載の パラレルFlashROM へ書き込む要求です。
内部バスに対して `bus_flash_en = 1`、`bus_address` に20bitアドレスを出力して書き込みを行います。

|順番|値|内容|
|---|---|---|
|#1|0Dh|FlashROM 書き込み要求|
|#2|アドレス番号(下位8bit)|書き込み対象となるFlashROMのアドレス番号 (bus_address[7:0])|
|#3|アドレス番号(中位8bit)|書き込み対象となるFlashROMのアドレス番号 (bus_address[15:8])|
|#4|アドレス番号(上位4bit)|書き込み対象となるFlashROMのアドレス番号 (bus_address[19:16])|
|#5|データ|指定のFlashROMアドレスに書き込むデータ|

# FlashROM への読み出し要求
Picoから、FPGA(CPU) に搭載の パラレルFlashROM から読み出す要求です。
内部バスに対して `bus_flash_en = 1`、`bus_address` に20bitアドレスを出力して読み出しを行います。

|順番|値|内容|
|---|---|---|
|#1|0Eh|FlashROM 読み出し要求|
|#2|アドレス番号(下位8bit)|読み出し対象となるFlashROMのアドレス番号 (bus_address[7:0])|
|#3|アドレス番号(中位8bit)|読み出し対象となるFlashROMのアドレス番号 (bus_address[15:8])|
|#4|アドレス番号(上位4bit)|読み出し対象となるFlashROMのアドレス番号 (bus_address[19:16])|
|-|待機|応答を返せるタイミングで SPI_INTR=1 にする|
|#5|データ|指定のFlashROMアドレスから読み込んだデータ（FPGAから出力)|

# キーマトリクス一括更新
Picoが保持しているMSXキーマトリクス12行をFPGAのPPIへ更新します。
各行のデータは、PPIのキーマトリクス入力ポートへ内部的に書き込まれます。

|順番|値|内容|
|---|---|---|
|#1|11h|キーマトリクス更新要求|
|#2|行0|キーマトリクス行0のデータ|
|#3|行1|キーマトリクス行1のデータ|
|...|...|...|
|#13|行11|キーマトリクス行11のデータ|

#2 の送信と同時に、FPGA は LED 状態を返す (bit0: pause, bit1: caps, bit2: kana, bit3: r800, bit4: DISK_REQ, bit7-5: 0)。

# ディスクエミュレーター (20h〜24h)
disk_if (MSX のディスクドライバーとのセクター単位の I/F) 用のコマンドです。
バイト列と動作の詳細は [../disk_if/readme.md](../disk_if/readme.md) の §11 を参照してください。

|コマンド|バイト列|
|---|---|
|20h|応答 9byte: STATUS, SEQ, CMD, DRIVE, MEDIA, SECTOR (32bit, 下位から)|
|21h|SEQ を送る → 応答 00h (受理) / 01h (拒否) → 受理なら 512byte を受信|
|22h|SEQ を送る → 応答 00h / 01h → 受理なら 512byte を送信|
|23h|SEQ、結果 (bit7: ERROR, bit6-0: ERRCODE) を送る → 応答 00h / 01h|
|24h|メディア状態 (bit0: READY, bit1: WPROT, bit7: CHANGED を立てる) を送る|

# 内蔵ソフトスイッチ (25h)
S1990 (S2026) のレジスタ 5 の bit6 (SSW2) に見える、内蔵ソフトスイッチの状態を設定します。
値は FPGA のコンフィグ直後に 0 (OFF) になり、MSX のリセットでは変わりません。MSX からはすぐに読めます。

|順番|値|内容|
|---|---|---|
|#1|25h|内蔵ソフトスイッチの設定|
|#2|00h / 01h|bit0 = 1: ON、0: OFF|

# FPGA 存在確認
FPGAが存在するかどうかを確認する要求です。

|順番|値|内容|
|---|---|---|
|#1|FFh|FPGA 存在確認|

---

# モジュール I/F 仕様 (ip_spi)

### バス (Master) インタフェース

| ポート名 | 方向 | ビット幅 | 説明 |
|---|---|---|---|
| `bus_io` | output | 1 | 1: I/O空間アクセス / 0: メモリ空間アクセス |
| `bus_write` | output | 1 | 1: ライトアクセス / 0: リードアクセス |
| `bus_valid` | output | 1 | バストランザクション要求有効 |
| `bus_ready` | input | 1 | バススレーブ応答 (ライト完了 / リード受付) |
| `bus_wdata` | output | 8 | バス書き込みデータ |
| `bus_address` | output | 20 | バスアドレス (通常Memory/IOアクセス時は下位16bitを使用、FlashROMアクセス時は20bit全体を使用) |
| `bus_flash_en` | output | 1 | FlashROMアクセス有効フラグ (1: FlashROMアクセス / 0: 通常アクセス) |
| `bus_rdata` | input | 8 | バス読み出しデータ |
| `bus_rdata_en` | input | 1 | バス読み出しデータ有効パルス |

### `spi_intr` のコマンド別仕様

`spi_intr` はコマンドによって意味が異なる。CSnをHにすると、FPGA側は現在のSPI処理を
中断して初期状態へ戻り、`spi_intr`もLへ戻る。

CSn=H の間は、`spi_intr` に DISK_REQ (disk_if の BUSY) を出力する。Pico はコマンドを
発行していない間にこのピンを GPIO でポーリングし、H ならディスク要求の処理 (20h〜23h) を始める。
CSn を H にした直後の数クロック (CSn の同期が追いつくまで) は、前の応答の H が見えないように L に固定する。
CSn=L にした時点では、通常の応答用の `spi_intr` (L から始まる) に切り替わる。

| コマンド | `spi_intr`をHにする条件 | Pico側の動作 |
|---|---|---|
| `01h` I/O write | `bus_valid=1` に対して `bus_ready=1` が成立した後。ACK中はCSn解除までHを保持する | コマンド・アドレス・データ送信後、`spi_intr=H`を待ってCSnをHにする |
| `03h` Memory write | `bus_valid=1` に対して `bus_ready=1` が成立した後。ACK中はCSn解除までHを保持する | コマンド・アドレス・データ送信後、`spi_intr=H`を待ってCSnをHにする |
| `02h` I/O read | バス読み出しデータをSPI送信シフタへロードした後 | `spi_intr=H`を待ち、dummy byteを送信してデータを受信する |
| `04h` Memory read | バス読み出しデータをSPI送信シフタへロードした後 | `spi_intr=H`を待ち、dummy byteを送信してデータを受信する |
| `0Eh` FlashROM read | FlashROM読み出しデータをSPI送信シフタへロードした後 | `spi_intr=H`を待ち、dummy byteを送信してデータを受信する |
| `10h` Bus owner | CPUバス所有権が要求値へ切り替わり、応答byteを送信可能になった後 | `spi_intr=H`を待ち、応答byteを受信してCSnをHにする |
| `05h` Busy check | status byteをSPI送信シフタへロードした後 | status byteを受信してCSnをHにする。BUSY解除ACKではない |
| `0Ah` Debug | 応答byteの連続送信制御に使用。通常の完了ACKではない | 規定byte数を送受信してCSnをHにする |
| `11h` Keyboard | LED応答・キーマトリクス転送のSPI制御に使用。通常の完了ACKではない | 規定byte数を送受信してCSnをHにする |
| `20h`-`23h` Disk | 応答byteをSPI送信シフタへロードするたびにH、そのbyteの送信完了でL (12h と同じ) | 応答byteごとに`spi_intr=H`を待って受信する。Pico→FPGAのbyteは intr を待たずに送る |
| `24h` Disk media | メディア状態の受信完了後 | `spi_intr=H`を待ってCSnをHにする |
| `25h` Internal soft switch | スイッチ状態の受信完了後 | `spi_intr=H`を待ってCSnをHにする |
| `06h`-`09h`, `0Bh`, `0Ch`, `0Dh`, `0Fh`, `FFh` | SPI応答byteの送信準備時点。書込み完了ACKではない | 規定byteを送信後、CSnをHにする |

書込みコマンドのACKは、SPIシフタの送信準備ではなく、内部バスの`bus_ready`を根拠にする。
これにより、`cmcu`が受理可能なタイミングまで`bus_valid`を保持できる。
