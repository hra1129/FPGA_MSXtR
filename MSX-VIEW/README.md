# MSX-View v1.3（MSXtR / V9968 用）の作成

A1GT の ROM Disk に入っている MSX-View（[a1gt_view](./a1gt_view)）に手を加えて、次のように動く v1.3 を作る。

- SLOT#3-3（Panasonic Mapper）を使わず、標準の MapperRAM と DOS2 のマッパーサポートルーチンで動作する。
- 起動時に V9968 のコマンド高速モードを有効にし、終了時に元に戻す。
- 版数表示を 1.30 にする。
- 12×12 ドットの文字を読みやすくする。

原本は無断配布禁止のため、[a1gt_view](./a1gt_view) と生成物 [patched](./patched) は Git 管理対象外。

## 使い方

```bat
make_view_1_3.bat
```

- 引数は不要。カレントディレクトリーに依存しない。
- [patched](./patched) を削除してから、a1gt_view の内容をコピーし、下表の 2 ファイルを差し替える。
- 必要なもの: Python 3.9 以降（標準ライブラリーのみ）。アセンブラーには [tools/zma.exe](./tools/zma.exe) を使う。
- 原本の SHA-256 が想定と異なる場合は、エラーで終了する。

## ファイルの扱い

| 出力ファイル | 方式 | 内容 |
|---|---|---|
| `utils/view.com` | **作り直し** | [tools/view_loader.asm](./tools/view_loader.asm) から生成する新しいローダー |
| `view/msxview.mv` | **パッチ** | [tools/make_view13.py](./tools/make_view13.py) で修正したカーネル |
| 上記以外のすべて | そのままコピー | アプリ、オーバーレイ、フォント、ユーティリティー、バッチファイルなど |

### view.com（新しいローダー）

1. DOS2、turbo R であることと、TPA 上端（0006h）が **D800h 以上**あることを確認する。
   - 足りない場合は、実際の値を表示してエラー終了する。
   - スタックは DOS が設定した TPA 上端直下（ページ 3）をそのまま使う。CALSLT やマッパーサポートルーチンがページ 0 を切り替えるため。D700h〜D7FFh をスタック用に空けておく。
2. マッパーサポートルーチンで 11 セグメントを確保する。
3. 環境変数 VIEW のフォルダーから msxview.mv を各セグメントに読み込む。
4. PREF.MV を読み込む。
5. V9968 を高速モードにして、カーネルを起動する。

元のローダーにあった「R800 DRAM モードで最後の 4 セグメントを流用する処理」はやめた。CPU モードは起動前の状態に戻す。

### msxview.mv の主な修正

- Panasonic のバンク切り替え（7000h/7800h/FFFFh への書き込み）を、PUT_P2/GET_P2（CF00h/CF03h に置くジャンプ）に置き換える。
- 共有ワーク 9844h〜9FFFh を +3700h して、CF44h〜D6FFh（ページ 3）に移す。
  - 元は Panasonic の 8KB 共通バンクにあったが、16KB セグメントでは各セグメントにコピーができてしまうため。
  - 移す対象のオペランド一覧は [tools/view13_reloc.txt](./tools/view13_reloc.txt)。[tools/gen_reloc.py](./tools/gen_reloc.py) で生成した（実行には `pip install z80dis` が必要。ビルドでは使わない）。
- 内蔵フォント ROM の代わりに、標準の漢字 ROM を使う。
- 版数を 1.22 から 1.30 にする。
  - VSHELL は、カーネル関数 0173h の戻り値から 1 を引いて表示する。そのため、戻り値は 0131h にする。
- 16×16 ドットのフォントから 12×12 ドットへの縮小を、グリフに合わせた方式に置き換える（[tools/font12.asm](./tools/font12.asm)）。
  - 元は位置固定の間引き（隣接する列・行を OR）で、隣り合う線がくっついて読みにくかった。
  - 縦横それぞれで、OR でまとめる隣接 2 列（2 行）を、線がくっつきにくい順に 4 回選ぶ。
  - 詰め表示（メニューなど）では、カーネルが元の縮小表で求めた左右の余白を切り取って表示する。この余白は、グリフを読まずに文字幅を測るときにも使われる。そのため、横方向は 16 ドット側の余白を除いた範囲だけを、12 ドット側の余白の内側に縮小する。こうすると文字の左端が欠けず、文字幅も元と同じになる。file3 AC40h で 16 ドット側の余白を受け取る。
  - 16×16 → 12×12 以外のサイズは、元の処理を使う。
- 終了処理で V9968 を元に戻す（[tools/view_exit.asm](./tools/view_exit.asm)）。
- 移設後に、スロットやマッパーのレジスターへのアクセスが想定外に残っていないかを検査する。

## V9968 の切り替え

[tools/v9968.asm](./tools/v9968.asm) で行う。

| 処理 | 設定 |
|---|---|
| 起動 | ポート 9Ch の bit7=0 でロック解除 → R#21 bit0（V58）=0 で V9968 モード → R#20 bit0（HS）=1 で高速モード → 再ロック |
| 終了 | ロック解除 → R#20=0 → R#21=1 で V9958 互換モード → 再ロック |

- ポート 9Ch（制御ポート 99h + 3）の bit7 は拡張レジスターのロックで、リセット後は 1（ロック）。
- 割り込みの許可状態とレジスターは保存する。
## 制限事項

- TPA 上端が D800h 以上必要。TPA 上端は主に MSXDOS2.SYS の版で決まる。
  - MSXDOS2.SYS 2.30（ASCII 純正）: FS-A1GT（openMSX）で D606h、MSXtR で D406h。どちらも不足するため起動できない。
  - MSXDOS2.SYS 2.40（NYYRIKKI 版）: FS-A1GT（openMSX）、MSXtR ともに DB06h。起動できる。
  - View 用に 11 セグメント（176KB）の空きが必要。RAM 512KB の FS-A1GT で `RAMDISK 1024` を指定すると、セグメントが足りずに起動できない。
## パッチ元のファイル
A1GTのROM Disk に入っている内容をそのまま入れる。
正し、一部の日本語ファイル名のものは、変換の都合上アルファベットに変えてある。

   a1gt_view
    │  autoexec.bat
    │  reboot.bat
    │  
    ├─home
    │  │  basic.bas
    │  │  demo.)))
    │  │  KEIRIN.BTM
    │  │  KEIRIN.TXT
    │  │  VIEW.DRW
    │  │  
    │  └─CLIP
    ├─utils
    │      ANKF.COM
    │      DUP.COM
    │      KANJIF.COM
    │      KXCOPY.BAT
    │      view.com
    │      viewsys.com
    │      XCOPY.COM
    │      
    └─view
        │  gaiji.mv
        │  iconext.vs
        │  iconpat.vs
        │  msxview.mv
        │  vshell.)vs
        │  
        ├─bin
        │      BGV.)))
        │      DRAW.)DR
        │      PAGEEDIT.)CM
        │      PAGELINK.)PL
        │      pageview.)bo
        │      PAINT.)BT
        │      TED.)TX
        │      
        ├─da
        │      ADJUST.DA
        │      GAIJI.DA
        │      PRINT.DA
        │      SYSTEM.DA
        │      WORDDEL.DA
        │      WORDREG.DA
        │      
        ├─font
        │      EGYPT.!IB
        │      EGYPT.!IJ
        │      europe.!fb
        │      europe.!fj
        │      nasa.!gb
        │      nasa.!gj
        │      newyork.!hb
        │      newyork.!hj
        │      
        ├─ovl
        │      dosmenu.mv
        │      filemenu.mv
        │      filepack.mv
        │      fontmenu.mv
        │      format.mv
        │      rgb.ovl
        │      seticon.mv
        │      
        └─PD
                FS-PA1.PD
                FS-PC1.PD
                FS-PK1.PD
                FS-PW1.PD
                HBP-F1.PD
                M-1024X.PD
                M-1024X2.PD
                PRN-T24.PD
                PRN-T24K.PD
