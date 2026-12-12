# ROMマップ
slot_a, slot_wr_n, slot_rd_n, slot_d は、MSX カートリッジスロットだけでなく、２つの 512KB フラッシュROM にも接続されている。
そのチップセレクトが、slot_rom0_ce_n, slot_rom1_ce_n である。
特定のスロットにアクセスする際に、slot_rom0_ce_n, slot_rom1_ce_n が Low になる。

ROM0 msxtr.rom
00000h +---------------------+
       | MAIN-ROM前半 16KB   | SLOT#0-0 page0			bios/a1stbios.rom 0000h-3FFFh
04000h +---------------------+
	   | MAIN-ROM後半 16KB   | SLOT#0-0 page1			bios/a1stbios.rom 4000h-7FFFh
08000h +---------------------+
       | Option-ROM0 16KB    | SLOT#0-1 page0			ff_fill.rom 0000h-3FFFh
0C000h +---------------------+
	   | Option-ROM1 16KB    | SLOT#0-1 page1			ff_fill.rom 0000h-3FFFh
10000h +---------------------+
	   | Option-ROM2 16KB    | SLOT#0-2 page0			ff_fill.rom 0000h-3FFFh
14000h +---------------------+
	   | MSX-MUSIC 16KB      | SLOT#0-2 page1			bios/a1stmus.rom 0000h-3FFFh
18000h +---------------------+
	   | Option-ROM3 16KB    | SLOT#0-3 page0			ff_fill.rom 0000h-3FFFh
1C000h +---------------------+
	   | Boot Logo 16KB      | SLOT#0-3 page1			bios/a1stopt.rom 0000h-3FFFh
20000h +---------------------+
	   | EXT-ROM 16KB        | SLOT#3-1 page0			bios/a1stext.rom 0000h-3FFFh
24000h +---------------------+
	   | KanjiDriver0 16KB   | SLOT#3-1 page1			bios/a1stkdr.rom 0000h-3FFFh
28000h +---------------------+
	   | KanjiDriver1 16KB   | SLOT#3-1 page2			bios/a1stkdr.rom 4000h-7FFFh
2C000h +---------------------+
	   | Option-ROM4 16KB    | SLOT#3-1 page3			ff_fill.rom 0000h-3FFFh
30000h +---------------------+
	   | DiskROM 16KB        | SLOT#3-2 page1 (BANK#0)	bios/a1stdosb.rom
34000h +---------------------+
	   | DiskROM 16KB        | SLOT#3-2 page1 (BANK#1)	bios/a1stdosb.rom
38000h +---------------------+
	   | DiskROM 16KB        | SLOT#3-2 page1 (BANK#2)	bios/a1stdosb.rom
3C000h +---------------------+
	   | DiskROM 16KB        | SLOT#3-2 page1 (BANK#3)	bios/a1stdosb.rom
40000h +---------------------+
	   | Reserved 256KB      | Reserved					ff_fill.rom 0000h-3FFFh * 16
80000h +---------------------+

ROM1 kanji.rom
00000h +---------------------+
	   | KanjiROM 128KB      | JIS1 Kanji				bios/a1stkfn.rom 00000h-1FFFFh
20000h +---------------------+
	   | KanjiROM 128KB      | JIS2 Kanji				bios/a1stkfn.rom 20000h-3FFFFh
40000h +---------------------+
	   | Reserved 256KB      | Reserved					ff_fill.rom 0000h-3FFFh * 16
80000h +---------------------+

slot33.rom (SLOT#3-3 panasonic mapper ROM 4MB。Pico の 7キーで ConfigROM 3C0000h に書き込む)
000000h +---------------------+
        | FreeJE 1920KB       | BANK 000h-0EFh			bios/freeje_pna.rom 000000h-1DFFFFh
1E0000h +---------------------+
        | FreeJE RAM 128KB    | BANK 0F0h-0FFh (RAM)	bios/freeje_pna.rom 1E0000h-1FFFFFh (初期値)
200000h +---------------------+
        | ROM Disk 2MB        | BANK 100h-1FFh			romdisk.rom
400000h +---------------------+

romdisk.rom は make_rom_disk.py が rom_disk_image フォルダの内容から作る。
FAT12、512byte/sector、4096 sectors、2 sectors/cluster、FAT 6 sectors x 2、ルート 112 エントリー、
メディア ID F8h、MSX-DOS2 形式のブートセクター (VOL_ID)、ボリュームラベル ROMDISK。未使用領域は FFh。
セクター N は ROM Disk 先頭から N x 512 byte の位置 (BANK 100h + N / 16)。ファイル名は大文字の 8.3 に変換する。

ROM Disk は gt_diskrom_fat16_v25.rom 内の disk_driver (driver.asm) が MSX-DOS2 のドライブ C: として扱う (読み出し専用)。
内蔵ソフトスイッチ (S1990 R#5 bit6、Pico の 8キーまたは SD カードの /config.ini の INTERNAL_SOFT=1) が ON のときだけ有効で、
判定は MSX リセット後のドライバー初期化時に行う。MSX-DOS1 では見えない。
ジオメトリーは driver.asm の rom_dpb に固定で書いてあるので、make_rom_disk.py の構成を変えるときは両方を合わせて直し、
disk_driver/build_dos_rom.py で gt_diskrom_fat16_v25.rom を作り直すこと。
`python build_dos_rom.py --trace <コピーした DOS ROM>` とすると、DOS2 側の ROM Disk の DSKIO/DSKCHG/GETDPB の
呼び出しと結果を画面に表示するデバッグ版になる (`[R<先頭セクター>:<数>><アドレス>`、`[C<B><C>`、`[G<B><C>><HL>`、
結果 `=<A><Cy><B>]`)。リリース用の ROM には使わないこと。