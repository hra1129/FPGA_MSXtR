// -----------------------------------------------------------------------------
//	disk_emu.h
//	Copyright (C)2026 Takayuki Hara (HRA!)
//
//	 Permission is hereby granted, free of charge, to any person obtaining a
//	copy of this software and associated documentation files (the "Software"),
//	to deal in the Software without restriction, including without limitation
//	the rights to use, copy, modify, merge, publish, distribute, sublicense,
//	and/or sell copies of the Software, and to permit persons to whom the
//	Software is furnished to do so, subject to the following conditions:
//
//	The above copyright notice and this permission notice shall be included in
//	all copies or substantial portions of the Software.
//
//	The Software is provided "as is", without warranty of any kind, express or
//	implied, including but not limited to the warranties of merchantability,
//	fitness for a particular purpose and noninfringement. In no event shall the
//	authors or copyright holders be liable for any claim, damages or other
//	liability, whether in an action of contract, tort or otherwise, arising
//	from, out of or in connection with the Software or the use or other dealings
//	in the Software.
// -----------------------------------------------------------------------------

#ifndef __DISK_EMU_H__
#define __DISK_EMU_H__

#include <stdbool.h>

typedef enum {
	DISK_EMU_MODE_IMAGE = 0,		//	/DSK/BOOT.INI の BOOT= で指定した DSK イメージ
	DISK_EMU_MODE_DIRECT = 1,		//	SD カードのセクターを直接
} disk_emu_mode_t;

//	SD のマウント、/DSK/BOOT.INI による起動モードの決定、イメージのオープン、
//	24h によるメディア状態の設定を行う
//	MSX のリセットを解除する前に呼ぶこと
void disk_emu_init( void );

//	SD をマウントし直して、今のモードに入り直す (リセットボタンを離したとき用)
//	MSX がリセット中 (DISK_REQ が来ない間) に呼ぶこと
void disk_emu_reset( void );

//	DISK_REQ=1 のときに呼ぶ。要求を 1 件処理する
void disk_emu_service( void );

//	SD 直接モードがオフラインの間、カード挿入を定期的に再確認する
void disk_emu_poll( void );

disk_emu_mode_t disk_emu_get_mode( void );
void disk_emu_print_status( void );

#define DISK_EMU_TITLE_MAX	64			//	SET の title= / titleN= の長さ

//	番号の入力。0〜count-1 を返す。Q なら -1。入力待ちの間も DISK_REQ を処理すること
typedef int (*disk_emu_input_t)( int count );

//	S キー: 0 = SD 直接モード、1 以降 = /DSK/ の SET ファイルを選び、その中のディスクをイメージモードでマウントする
//	切り替えたら CHANGED を立てて true。Q で抜けたら今のディスク / モードのまま false
bool disk_emu_select_set( disk_emu_input_t input );

//	E キー: 今の SET ファイルの中のディスクを選んでマウントする (イメージモードのみ)
bool disk_emu_select_disk( disk_emu_input_t input );

//	SD の /config.ini の INTERNAL_SOFT= (1 = ON, 0 = OFF) を返す。ファイルや項目がなければ false
//	disk_emu_init() で SD をマウントした後に呼ぶこと
bool disk_emu_read_internal_soft( void );

#endif
