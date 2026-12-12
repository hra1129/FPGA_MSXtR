// -----------------------------------------------------------------------------
//	disk_emu.c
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
//	ディスクエミュレーター (FPGA disk_if の相手側)
//	仕様: labo/FPGA_MSXtR_CPU_Stack2_000/src/disk_if/readme.md
// -----------------------------------------------------------------------------

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include "pico/stdlib.h"
#include "ff.h"
#include "diskio.h"
#include "sdcard.h"
#include "fpga_io.h"
#include "disk_emu.h"

#define DISK_DIR				"/DSK/"
#define DISK_BOOT_INI_PATH		"/DSK/BOOT.INI"
#define CONFIG_INI_PATH			"/config.ini"
#define DISK_PATH_MAX			256
#define DISK_INI_MAX			2048			//	BOOT.INI / SET ファイルの読み込み上限
#define DISK_MAX_IMAGE_SECTORS	2880			//	ERR テーブルの大きさ (2HD まで)
#define DISK_SET_MAX_DISKS		16				//	SET ファイルの disk1〜disk16
#define DISK_SET_LIST_MAX		100				//	S キーで一覧にする SET ファイルの数
#define DISK_SET_FILE_MAX		128				//	一覧にする SET ファイル名の長さ (これ以上は無視)

//	DSKIO のエラーコード
#define DISK_ERR_WPROT			0
#define DISK_ERR_NOT_READY		2
#define DISK_ERR_RNF			8
#define DISK_ERR_WRITE_FAULT	10
#define DISK_ERR_OTHER			12

#define DISK_RESULT_OK			0x00
#define DISK_RESULT( code )		(FPGA_DISK_RESULT_ERROR | ((code) & 0x7F))

static disk_emu_mode_t s_mode = DISK_EMU_MODE_IMAGE;
static bool s_ready;
static bool s_wprot;
static uint32_t s_sector_count;

static FIL s_image;
static bool s_image_open;
static uint8_t s_error_table[ DISK_MAX_IMAGE_SECTORS ];

//	BOOT.INI で決まる起動イメージ (空ならイメージなし)
static char s_image_path[ DISK_PATH_MAX ];
static char s_error_path[ DISK_PATH_MAX ];
static bool s_image_protect;

static char s_ini_buffer[ DISK_INI_MAX ];

static uint8_t s_buffer[ FPGA_DISK_SECTOR_SIZE ];
static int s_sent_media = -1;
static uint32_t s_direct_retry_at;

#define DISK_DIRECT_RETRY_INTERVAL_MS	1000u

// ---------------------------------------------------------
static uint16_t get_le16( const uint8_t *p ) {
	return (uint16_t)p[0] | ((uint16_t)p[1] << 8);
}

static uint32_t get_le32( const uint8_t *p ) {
	return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

// ---------------------------------------------------------
//	24h でメディア状態を送る。changed=false のときは変化がなければ送らない
static void send_media( bool changed ) {
	uint8_t media;

	media = (s_ready ? FPGA_DISK_MEDIA_READY : 0) | (s_wprot ? FPGA_DISK_MEDIA_WPROT : 0);
	if( !changed && s_sent_media == (int)media ) {
		return;
	}
	if( changed || (s_sent_media & FPGA_DISK_MEDIA_READY) != (media & FPGA_DISK_MEDIA_READY) ) {
		media |= FPGA_DISK_MEDIA_CHANGED;
	}
	if( fpga_disk_set_media( media ) ) {
		s_sent_media = media & (FPGA_DISK_MEDIA_READY | FPGA_DISK_MEDIA_WPROT);
	}
	else {
		printf( "[DISK] media set timeout\r\n" );
	}
}

// ---------------------------------------------------------
//	BOOT.INI / SET ファイル
//	1 行 1 項目の key=value。; から行末まではコメント。key は大文字小文字を区別しない。
//	知らない key は無視する。
// ---------------------------------------------------------
typedef void (*ini_handler_t)( const char *key, char *value, void *context );

static char *trim( char *s ) {
	char *end;

	while( *s == ' ' || *s == '\t' ) {
		s++;
	}
	end = s + strlen( s );
	while( end > s && (end[-1] == ' ' || end[-1] == '\t') ) {
		end--;
	}
	*end = '\0';
	return s;
}

static bool ini_read( const char *path, ini_handler_t handler, void *context ) {
	FIL file;
	UINT read_size;
	char *line;
	char *next;
	char *p;
	char *key;

	if( f_open( &file, path, FA_READ ) != FR_OK ) {
		return false;
	}
	if( f_read( &file, s_ini_buffer, sizeof(s_ini_buffer) - 1, &read_size ) != FR_OK ) {
		(void)f_close( &file );
		return false;
	}
	if( read_size == sizeof(s_ini_buffer) - 1 && !f_eof( &file ) ) {
		printf( "[DISK] %s: only the first %u bytes are read\r\n", path, (unsigned)read_size );
	}
	(void)f_close( &file );
	s_ini_buffer[ read_size ] = '\0';

	for( line = s_ini_buffer; line != NULL; line = next ) {
		next = strpbrk( line, "\r\n" );
		if( next != NULL ) {
			*next = '\0';
			next++;
		}
		p = strchr( line, ';' );
		if( p != NULL ) {
			*p = '\0';
		}
		p = strchr( line, '=' );
		if( p == NULL ) {
			continue;
		}
		*p = '\0';
		key = trim( line );
		if( *key != '\0' ) {
			handler( key, trim( p + 1 ), context );
		}
	}
	return true;
}

static bool has_extension( const char *path, const char *ext ) {
	size_t path_len = strlen( path );
	size_t ext_len = strlen( ext );

	return path_len >= ext_len && strcasecmp( path + path_len - ext_len, ext ) == 0;
}

//	name が / か \ で始まればそのまま、それ以外は dir (末尾 / 付き) からの相対パス
static bool join_path( char *out, const char *dir, const char *name ) {
	int len;

	if( name[0] == '/' || name[0] == '\\' ) {
		len = snprintf( out, DISK_PATH_MAX, "%s", name );
	}
	else {
		len = snprintf( out, DISK_PATH_MAX, "%s%s", dir, name );
	}
	return len > 0 && len < DISK_PATH_MAX;
}

//	ファイル名部分の拡張子の '.' の位置 (なければ NULL)
static const char *find_extension( const char *path ) {
	const char *dot = strrchr( path, '.' );
	const char *sep1 = strrchr( path, '/' );
	const char *sep2 = strrchr( path, '\\' );

	if( dot != NULL && (sep1 == NULL || dot > sep1) && (sep2 == NULL || dot > sep2) ) {
		return dot;
	}
	return NULL;
}

//	path の拡張子を ext に置き換える (拡張子がなければ付け足す)。out と path は同じでもよい
static bool replace_extension( char *out, const char *path, const char *ext ) {
	const char *dot = find_extension( path );
	size_t base_len = (dot != NULL) ? (size_t)(dot - path) : strlen( path );

	if( base_len + strlen( ext ) >= DISK_PATH_MAX ) {
		return false;
	}
	memmove( out, path, base_len );
	strcpy( out + base_len, ext );
	return true;
}

static void boot_ini_handler( const char *key, char *value, void *context ) {
	char *boot = (char *)context;

	if( strcasecmp( key, "boot" ) == 0 ) {
		snprintf( boot, DISK_PATH_MAX, "%s", value );
	}
}

//	/config.ini: INTERNAL_SOFT=1 (ON) / 0 (OFF)
static void config_ini_handler( const char *key, char *value, void *context ) {
	bool *internal_soft = (bool *)context;

	if( strcasecmp( key, "internal_soft" ) == 0 ) {
		if( strcmp( value, "1" ) == 0 ) {
			*internal_soft = true;
		}
		else if( strcmp( value, "0" ) == 0 ) {
			*internal_soft = false;
		}
		else {
			printf( "[CONFIG] INTERNAL_SOFT=%s: use 0 or 1\r\n", value );
		}
	}
}

bool disk_emu_read_internal_soft( void ) {
	bool internal_soft = false;

	if( !ini_read( CONFIG_INI_PATH, config_ini_handler, &internal_soft ) ) {
		printf( "[CONFIG] %s not found\r\n", CONFIG_INI_PATH );
		return false;
	}
	return internal_soft;
}

//	SET ファイル: title=, disks=, diskN=名前[,protect], titleN=ディスクの表示名 (N = 1〜DISK_SET_MAX_DISKS)
typedef struct {
	char	name[ DISK_PATH_MAX ];		//	ファイル名 (空なら記載なし)
	char	title[ DISK_EMU_TITLE_MAX ];
	bool	protect;
} set_disk_t;

typedef struct {
	char		title[ DISK_EMU_TITLE_MAX ];
	int			disks;					//	disks= の値 (0 なら記載なし)
	set_disk_t	disk[ DISK_SET_MAX_DISKS ];
	int			count;					//	order[] の件数
	int			order[ DISK_SET_MAX_DISKS ];	//	記載のあるディスクの disk[] の添字 (diskN の順)
} set_info_t;

static set_info_t s_set;

//	今マウントしているイメージの SET ファイル (DSK を直接指定したときは空)
static char s_set_path[ DISK_PATH_MAX ];

//	key が prefix + 1〜DISK_SET_MAX_DISKS の数字なら、その番号 - 1 を返す。それ以外は -1
static int numbered_key( const char *key, const char *prefix ) {
	size_t prefix_len = strlen( prefix );
	const char *p;
	int number = 0;

	if( strncasecmp( key, prefix, prefix_len ) != 0 || key[ prefix_len ] == '\0' ) {
		return -1;
	}
	for( p = key + prefix_len; *p != '\0'; p++ ) {
		if( *p < '0' || *p > '9' || number > DISK_SET_MAX_DISKS ) {
			return -1;
		}
		number = number * 10 + (*p - '0');
	}
	return (number >= 1 && number <= DISK_SET_MAX_DISKS) ? number - 1 : -1;
}

static void set_handler( const char *key, char *value, void *context ) {
	set_info_t *info = (set_info_t *)context;
	set_disk_t *disk;
	char *option;
	char *next;
	int index;

	if( strcasecmp( key, "title" ) == 0 ) {
		snprintf( info->title, sizeof(info->title), "%s", value );
		return;
	}
	if( strcasecmp( key, "disks" ) == 0 ) {
		info->disks = atoi( value );
		return;
	}
	index = numbered_key( key, "title" );
	if( index >= 0 ) {
		snprintf( info->disk[ index ].title, sizeof(info->disk[ index ].title), "%s", value );
		return;
	}
	index = numbered_key( key, "disk" );
	if( index < 0 ) {
		return;
	}
	//	diskN=名前[,protect]
	disk = &info->disk[ index ];
	option = strchr( value, ',' );
	if( option != NULL ) {
		*option++ = '\0';
	}
	snprintf( disk->name, sizeof(disk->name), "%s", trim( value ) );
	disk->protect = false;
	while( option != NULL ) {
		next = strchr( option, ',' );
		if( next != NULL ) {
			*next++ = '\0';
		}
		if( strcasecmp( trim( option ), "protect" ) == 0 ) {
			disk->protect = true;
		}
		option = next;
	}
}

static bool file_exists( const char *path ) {
	FILINFO info;

	return f_stat( path, &info ) == FR_OK && (info.fattrib & AM_DIR) == 0;
}

//	path のファイル名部分 (拡張子なし) を out に入れる
static void base_name( char *out, size_t size, const char *path ) {
	const char *name = path;
	const char *dot;
	const char *p;
	size_t len;

	for( p = path; *p != '\0'; p++ ) {
		if( *p == '/' || *p == '\\' ) {
			name = p + 1;
		}
	}
	dot = find_extension( name );
	len = (dot != NULL) ? (size_t)(dot - name) : strlen( name );
	if( len >= size ) {
		len = size - 1;
	}
	memcpy( out, name, len );
	out[ len ] = '\0';
}

//	SET ファイルを s_set に読む。記載のあるディスクの枚数を返す (読めなければ -1)
static int set_load( const char *set_path ) {
	int limit;

	memset( &s_set, 0, sizeof(s_set) );
	if( !ini_read( set_path, set_handler, &s_set ) ) {
		printf( "[DISK] %s not found\r\n", set_path );
		return -1;
	}
	limit = (s_set.disks > 0 && s_set.disks < DISK_SET_MAX_DISKS) ? s_set.disks : DISK_SET_MAX_DISKS;
	for( int i = 0; i < limit; i++ ) {
		if( s_set.disk[ i ].name[0] != '\0' ) {
			s_set.order[ s_set.count++ ] = i;
		}
	}
	return s_set.count;
}

//	s_set の index 番目 (order[] の添字) のディスクの DSK ファイルのパスを作る
//	ディスクの名前は SET ファイルと同じフォルダからの相対パス。拡張子は省略可
static bool set_disk_path( char *out, const char *set_path, int index ) {
	const set_disk_t *disk = &s_set.disk[ s_set.order[ index ] ];
	char dir[ DISK_PATH_MAX ];
	char *sep;
	char *back;

	strcpy( dir, set_path );
	sep = strrchr( dir, '/' );
	back = strrchr( dir, '\\' );
	if( sep == NULL || (back != NULL && back > sep) ) {
		sep = back;
	}
	if( sep == NULL ) {
		dir[0] = '\0';
	}
	else {
		sep[1] = '\0';
	}
	if( !join_path( out, dir, disk->name ) ||
		(find_extension( out ) == NULL && !replace_extension( out, out, ".DSK" )) ) {
		printf( "[DISK] disk%d=%s: path too long\r\n", s_set.order[ index ] + 1, disk->name );
		return false;
	}
	return true;
}

//	s_set の index 番目のディスクの表示名 (titleN、なければファイル名)
static void set_disk_title( char *out, size_t size, int index ) {
	const set_disk_t *disk = &s_set.disk[ s_set.order[ index ] ];

	if( disk->title[0] != '\0' ) {
		snprintf( out, size, "%s", disk->title );
	}
	else {
		base_name( out, size, disk->name );
	}
}

//	起動イメージ (s_image_path / s_error_path / s_image_protect / s_set_path) を設定する
//	ファイルがなければ何も変えずに false
static bool set_boot_image( const char *image_path, bool protect, const char *set_path ) {
	if( !file_exists( image_path ) ) {
		printf( "[DISK] %s not found\r\n", image_path );
		return false;
	}
	if( !replace_extension( s_error_path, image_path, ".ERR" ) ) {
		s_error_path[0] = '\0';
	}
	strcpy( s_image_path, image_path );
	s_image_protect = protect;
	snprintf( s_set_path, sizeof(s_set_path), "%s", (set_path != NULL) ? set_path : "" );
	return true;
}

//	/DSK/BOOT.INI を読んで起動イメージを決める。イメージがあれば true
//	SD はマウント済みのこと
static bool load_boot_config( void ) {
	char boot[ DISK_PATH_MAX ];
	char path[ DISK_PATH_MAX ];
	char image[ DISK_PATH_MAX ];
	bool ok;

	s_image_path[0] = '\0';
	s_error_path[0] = '\0';
	s_image_protect = false;
	s_set_path[0] = '\0';

	boot[0] = '\0';
	if( !ini_read( DISK_BOOT_INI_PATH, boot_ini_handler, boot ) ) {
		printf( "[DISK] %s not found\r\n", DISK_BOOT_INI_PATH );
		return false;
	}
	if( boot[0] == '\0' ) {
		printf( "[DISK] BOOT= is empty\r\n" );
		return false;
	}
	if( !join_path( path, DISK_DIR, boot ) ) {
		printf( "[DISK] BOOT=%s: path too long\r\n", boot );
		return false;
	}

	if( has_extension( path, ".SET" ) ) {
		//	SET ファイルのときは最初のディスク (普通は disk1) で起動する
		ok = set_load( path ) > 0;
		if( !ok ) {
			printf( "[DISK] %s: no disk entry\r\n", path );
			return false;
		}
		ok = set_disk_path( image, path, 0 ) &&
			set_boot_image( image, s_set.disk[ s_set.order[0] ].protect, path );
	}
	else if( has_extension( path, ".DSK" ) ) {
		ok = set_boot_image( path, false, NULL );
	}
	else {
		printf( "[DISK] BOOT=%s: not a DSK/SET file\r\n", boot );
		return false;
	}
	if( ok ) {
		printf( "[DISK] boot image %s%s\r\n", s_image_path, s_image_protect ? " (protect)" : "" );
	}
	return ok;
}

// ---------------------------------------------------------
//	DSK イメージモード
// ---------------------------------------------------------
static void image_close( void ) {
	if( s_image_open ) {
		(void)f_close( &s_image );
		s_image_open = false;
	}
}

static void image_load_error_table( void ) {
	FIL file;
	UINT read_size;
	UINT size;

	memset( s_error_table, 0, sizeof(s_error_table) );
	if( s_error_path[0] == '\0' || f_open( &file, s_error_path, FA_READ ) != FR_OK ) {
		return;
	}
	size = (s_sector_count < DISK_MAX_IMAGE_SECTORS) ? s_sector_count : DISK_MAX_IMAGE_SECTORS;
	if( f_read( &file, s_error_table, size, &read_size ) != FR_OK ) {
		memset( s_error_table, 0, sizeof(s_error_table) );
	}
	(void)f_close( &file );
}

static bool image_open( void ) {
	FRESULT fr;

	image_close();
	s_ready = false;
	s_wprot = false;
	s_sector_count = 0;
	if( !sdcard_init_and_mount() ) {
		printf( "[DISK] SD mount failed\r\n" );
		return false;
	}
	if( s_image_path[0] == '\0' ) {
		printf( "[DISK] no boot image (set BOOT= in %s)\r\n", DISK_BOOT_INI_PATH );
		return false;
	}
	fr = f_open( &s_image, s_image_path, FA_READ | FA_WRITE );
	if( fr != FR_OK ) {
		//	読み取り専用属性のファイルなどは書き込み禁止で開く
		fr = f_open( &s_image, s_image_path, FA_READ );
		s_wprot = true;
	}
	if( fr != FR_OK ) {
		printf( "[DISK] %s open failed (%d)\r\n", s_image_path, (int)fr );
		s_wprot = false;
		return false;
	}
	s_image_open = true;
	s_wprot = s_wprot || s_image_protect;
	s_sector_count = (uint32_t)(f_size( &s_image ) / FPGA_DISK_SECTOR_SIZE);
	if( s_sector_count == 0 ) {
		printf( "[DISK] %s is empty\r\n", s_image_path );
		image_close();
		s_wprot = false;
		return false;
	}
	image_load_error_table();
	s_ready = true;
	return true;
}

static uint8_t image_error_code( uint32_t sector ) {
	if( sector >= DISK_MAX_IMAGE_SECTORS ) {
		return 0;
	}
	return s_error_table[ sector ];
}

//	f_mount のやり直し (flashrom の更新など) で FIL が無効になることがあるので、失敗したら 1 回だけ開き直す
static bool image_access( uint32_t sector, bool write ) {
	FRESULT fr;
	UINT size;

	for( int retry = 0; retry < 2; retry++ ) {
		if( !s_image_open && !image_open() ) {
			return false;
		}
		if( sector >= s_sector_count ) {
			return false;
		}
		fr = f_lseek( &s_image, (FSIZE_t)sector * FPGA_DISK_SECTOR_SIZE );
		if( fr == FR_OK ) {
			if( write ) {
				fr = f_write( &s_image, s_buffer, FPGA_DISK_SECTOR_SIZE, &size );
				if( fr == FR_OK ) {
					fr = f_sync( &s_image );
				}
			}
			else {
				fr = f_read( &s_image, s_buffer, FPGA_DISK_SECTOR_SIZE, &size );
			}
		}
		if( fr == FR_OK && size == FPGA_DISK_SECTOR_SIZE ) {
			return true;
		}
		printf( "[DISK] image %s failed: sector %lu (%d)\r\n", write ? "write" : "read", (unsigned long)sector, (int)fr );
		s_image_open = false;
	}
	return false;
}

static uint8_t image_read( uint32_t sector ) {
	uint8_t code;

	if( sector >= s_sector_count ) {
		return DISK_RESULT( DISK_ERR_RNF );
	}
	if( !image_access( sector, false ) ) {
		return s_ready ? DISK_RESULT( DISK_ERR_OTHER ) : DISK_RESULT( DISK_ERR_NOT_READY );
	}
	code = image_error_code( sector );
	return code ? DISK_RESULT( code ) : DISK_RESULT_OK;
}

static uint8_t image_write( uint32_t sector ) {
	uint8_t code;

	if( sector >= s_sector_count ) {
		return DISK_RESULT( DISK_ERR_RNF );
	}
	code = image_error_code( sector );
	if( code ) {
		return DISK_RESULT( code );
	}
	if( !image_access( sector, true ) ) {
		return s_ready ? DISK_RESULT( DISK_ERR_WRITE_FAULT ) : DISK_RESULT( DISK_ERR_NOT_READY );
	}
	return DISK_RESULT_OK;
}

// ---------------------------------------------------------
//	CALL FORMAT (DSKFMT) 要求
//	SECTOR=FFFFFF00h+種類 の WRITE で、バッファ先頭が
//	"MSXtRFMT" (DOS2 カーネル) か "MSXtRFM1" (DOS1 カーネル) のもの
// ---------------------------------------------------------
typedef struct {
	const char *name;
	uint16_t total_sectors;
	uint8_t media;
	uint8_t sectors_per_cluster;
	uint16_t root_entries;
	uint16_t fat_sectors;
	uint16_t sectors_per_track;
	uint16_t heads;
} disk_format_t;

static const disk_format_t s_formats[] = {
	{ "2DD", 1440, 0xF9, 2, 112, 3, 9, 2 },
	{ "2HD", 2880, 0xF0, 1, 224, 9, 18, 2 },
	{ "HDD", 65384, 0xF8, 16, 240, 12, 32, 2 },		//	FAT12 の上限 (4084 クラスタ)
};

#define DISK_FORMAT_SECTOR_BASE	0xFFFFFF00u
#define DISK_FORMAT_COUNT		(sizeof(s_formats) / sizeof(s_formats[0]))

//	DOS1 形式のブートセクターのブートプログラム (+1Eh から)。MSXDOS.SYS を読んで起動する。
//	ソースは controller/bios_image_tool/disk_driver/dos1_boot.asm (zma でアセンブル)
static const uint8_t s_dos1_boot[] = {
	0xD0, 0x32, 0x9B, 0xC0, 0xED, 0x53, 0x59, 0xC0, 0x11, 0x56, 0xC0, 0x73, 0x23, 0x72, 0x31, 0x1F,
	0xF5, 0x11, 0x9C, 0xC0, 0x0E, 0x0F, 0xCD, 0x7D, 0xF3, 0xB7, 0x20, 0x25, 0x11, 0x00, 0x01, 0x0E,
	0x1A, 0xCD, 0x7D, 0xF3, 0x21, 0x01, 0x00, 0x22, 0xAA, 0xC0, 0x21, 0x00, 0x3F, 0x11, 0x9C, 0xC0,
	0x0E, 0x27, 0xCD, 0x7D, 0xF3, 0xC3, 0x00, 0x01, 0x58, 0xC0, 0xCD, 0x00, 0x00, 0x79, 0xFE, 0x02,
	0xD8, 0x3A, 0x9B, 0xC0, 0xB7, 0xCA, 0x22, 0x40, 0x11, 0x75, 0xC0, 0x0E, 0x09, 0xCD, 0x7D, 0xF3,
	0x0E, 0x08, 0xCD, 0x7D, 0xF3, 0x18, 0xB7, 0x42, 0x6F, 0x6F, 0x74, 0x20, 0x65, 0x72, 0x72, 0x6F,
	0x72, 0x0D, 0x0A, 0x50, 0x72, 0x65, 0x73, 0x73, 0x20, 0x61, 0x6E, 0x79, 0x20, 0x6B, 0x65, 0x79,
	0x20, 0x66, 0x6F, 0x72, 0x20, 0x72, 0x65, 0x74, 0x72, 0x79, 0x0D, 0x0A, 0x24, 0x00, 0x00, 0x4D,
	0x53, 0x58, 0x44, 0x4F, 0x53, 0x20, 0x20, 0x53, 0x59, 0x53, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
	0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
	0x00, 0x00, 0x00,
};

static bool is_format_request( uint32_t sector ) {
	return sector > DISK_FORMAT_SECTOR_BASE && sector <= DISK_FORMAT_SECTOR_BASE + DISK_FORMAT_COUNT &&
		(memcmp( s_buffer, "MSXtRFMT", 8 ) == 0 || memcmp( s_buffer, "MSXtRFM1", 8 ) == 0);
}

static void put_le16( uint8_t *p, uint16_t v ) {
	p[0] = (uint8_t)v;
	p[1] = (uint8_t)(v >> 8);
}

static bool image_write_sector( uint32_t sector ) {
	FRESULT fr;
	UINT size;

	fr = f_lseek( &s_image, (FSIZE_t)sector * FPGA_DISK_SECTOR_SIZE );
	if( fr == FR_OK ) {
		fr = f_write( &s_image, s_buffer, FPGA_DISK_SECTOR_SIZE, &size );
	}
	return fr == FR_OK && size == FPGA_DISK_SECTOR_SIZE;
}

//	ERR ファイルがあれば、新しいセクター数分の「異常なし」で作り直す
static bool image_format_error_file( void ) {
	FIL file;
	UINT size;
	uint32_t remain;
	bool ok;

	memset( s_error_table, 0, sizeof(s_error_table) );
	if( s_error_path[0] == '\0' || !file_exists( s_error_path ) ) {
		return true;
	}
	if( f_open( &file, s_error_path, FA_WRITE | FA_CREATE_ALWAYS ) != FR_OK ) {
		return false;
	}
	memset( s_buffer, 0, sizeof(s_buffer) );
	ok = true;
	for( remain = s_sector_count; remain > 0 && ok; remain -= size ) {
		size = (remain < sizeof(s_buffer)) ? (UINT)remain : (UINT)sizeof(s_buffer);
		ok = f_write( &file, s_buffer, size, &size ) == FR_OK && size != 0;
	}
	return (f_close( &file ) == FR_OK) && ok;
}

static uint8_t image_format( uint32_t kind, bool dos1 ) {
	const disk_format_t *fmt;
	FSIZE_t size;
	uint32_t sector;
	uint32_t serial;
	uint32_t root_sectors;

	fmt = &s_formats[ kind - 1 ];
	printf( "[DISK] format %s%s: %s\r\n", fmt->name, dos1 ? " (DOS1)" : "", s_image_path );
	if( !s_image_open && !image_open() ) {
		return DISK_RESULT( DISK_ERR_NOT_READY );
	}

	//	ファイルを新しい大きさにする (データ領域の中身はそのまま)
	size = (FSIZE_t)fmt->total_sectors * FPGA_DISK_SECTOR_SIZE;
	if( f_lseek( &s_image, size ) != FR_OK || f_tell( &s_image ) != size || f_truncate( &s_image ) != FR_OK ) {
		printf( "[DISK] format: resize failed\r\n" );
		image_close();
		return DISK_RESULT( DISK_ERR_WRITE_FAULT );
	}
	s_sector_count = fmt->total_sectors;

	//	ブートセクター
	memset( s_buffer, 0, sizeof(s_buffer) );
	memcpy( s_buffer + 0x00, "\xEB\xFE\x90" "MSXtR   ", 11 );
	put_le16( s_buffer + 0x0B, FPGA_DISK_SECTOR_SIZE );
	s_buffer[0x0D] = fmt->sectors_per_cluster;
	put_le16( s_buffer + 0x0E, 1 );
	s_buffer[0x10] = 2;
	put_le16( s_buffer + 0x11, fmt->root_entries );
	put_le16( s_buffer + 0x13, fmt->total_sectors );
	s_buffer[0x15] = fmt->media;
	put_le16( s_buffer + 0x16, fmt->fat_sectors );
	put_le16( s_buffer + 0x18, fmt->sectors_per_track );
	put_le16( s_buffer + 0x1A, fmt->heads );
	if( dos1 ) {
		//	MSX-DOS1 形式: VOL_ID なし (turbo R は DOS1 / Z80 で起動する)、55AAh なし
		memcpy( s_buffer + 0x1E, s_dos1_boot, sizeof(s_dos1_boot) );
	}
	else {
		s_buffer[0x1E] = 0xC9;								//	ブートプログラムなし (RET)
		memcpy( s_buffer + 0x20, "VOL_ID", 6 );				//	MSX-DOS2 のディスクとして扱わせる
		serial = time_us_32();
		put_le16( s_buffer + 0x27, (uint16_t)serial );
		put_le16( s_buffer + 0x29, (uint16_t)(serial >> 16) );
		s_buffer[0x1FE] = 0x55;
		s_buffer[0x1FF] = 0xAA;
	}
	if( !image_write_sector( 0 ) ) {
		goto write_fault;
	}

	//	FAT × 2 とルートディレクトリ
	root_sectors = ((uint32_t)fmt->root_entries * 32 + FPGA_DISK_SECTOR_SIZE - 1) / FPGA_DISK_SECTOR_SIZE;
	for( sector = 1; sector < 1 + 2u * fmt->fat_sectors + root_sectors; sector++ ) {
		memset( s_buffer, 0, sizeof(s_buffer) );
		if( sector == 1 || sector == 1u + fmt->fat_sectors ) {
			s_buffer[0] = fmt->media;
			s_buffer[1] = 0xFF;
			s_buffer[2] = 0xFF;
		}
		if( !image_write_sector( sector ) ) {
			goto write_fault;
		}
	}
	if( f_sync( &s_image ) != FR_OK ) {
		goto write_fault;
	}
	if( !image_format_error_file() ) {
		printf( "[DISK] format: %s write failed\r\n", s_error_path );
		return DISK_RESULT( DISK_ERR_WRITE_FAULT );
	}
	return DISK_RESULT_OK;

write_fault:
	printf( "[DISK] format: write failed\r\n" );
	image_close();
	return DISK_RESULT( DISK_ERR_WRITE_FAULT );
}

// ---------------------------------------------------------
//	SD 直接モード
// ---------------------------------------------------------
//	ブートセクターの BPB が FAT12/16 なら true
static bool is_fat12_16_bpb( const uint8_t *bpb ) {
	uint16_t bytes_per_sector = get_le16( &bpb[11] );
	uint8_t sectors_per_cluster = bpb[13];
	uint16_t reserved = get_le16( &bpb[14] );
	uint8_t fats = bpb[16];
	uint16_t root_entries = get_le16( &bpb[17] );
	uint32_t total = get_le16( &bpb[19] );
	uint16_t fat_size = get_le16( &bpb[22] );
	uint32_t overhead;

	if( bpb[0] != 0xEB && bpb[0] != 0xE9 ) {
		return false;
	}
	if( bytes_per_sector != 512 || sectors_per_cluster == 0 || (sectors_per_cluster & (sectors_per_cluster - 1)) != 0 ) {
		return false;
	}
	if( reserved == 0 || fats == 0 || fats > 2 ) {
		return false;
	}
	if( fat_size == 0 ) {
		//	FAT32
		return false;
	}
	if( total == 0 ) {
		total = get_le32( &bpb[32] );
	}
	overhead = reserved + (uint32_t)fats * fat_size + ((uint32_t)root_entries * 32 + 511) / 512;
	if( total <= overhead ) {
		return false;
	}
	return (total - overhead) / sectors_per_cluster < 65525;
}

typedef enum {
	direct_probe_ready,
	direct_probe_io_error,
	direct_probe_unsupported
} direct_probe_result_t;

static direct_probe_result_t direct_detect_fat12_16( void ) {
	uint32_t lba;

	if( disk_read( 0, s_buffer, 0, 1 ) != RES_OK ) {
		printf( "[DISK] SD probe read failed: sector 0\r\n" );
		return direct_probe_io_error;
	}
	if( is_fat12_16_bpb( s_buffer ) ) {
		//	パーティションのない SD (先頭がブートセクター)
		return direct_probe_ready;
	}
	if( s_buffer[510] != 0x55 || s_buffer[511] != 0xAA ) {
		return direct_probe_unsupported;
	}
	//	MBR: 最初の有効なパーティションを調べる
	for( int i = 0; i < 4; i++ ) {
		const uint8_t *entry = &s_buffer[446 + i * 16];
		if( entry[4] == 0x00 ) {
			continue;
		}
		lba = get_le32( &entry[8] );
		if( disk_read( 0, s_buffer, lba, 1 ) != RES_OK ) {
			printf( "[DISK] SD probe read failed: sector %lu\r\n", (unsigned long)lba );
			return direct_probe_io_error;
		}
		return is_fat12_16_bpb( s_buffer ) ? direct_probe_ready : direct_probe_unsupported;
	}
	return direct_probe_unsupported;
}

static bool direct_initialize( bool quick_probe ) {
	sdcard_init_result_t init;
	direct_probe_result_t probe;
	uint32_t sector_count;

	init = sdcard_init_card( quick_probe );
	if( init != SDCARD_INIT_READY ) {
		if( init == SDCARD_INIT_FAILED ) {
			printf( "[DISK] SD init failed\r\n" );
		}
		return false;
	}
	sector_count = sdcard_get_sector_count();
	if( sector_count == 0 ) {
		printf( "[DISK] SD capacity read failed\r\n" );
		return false;
	}
	probe = direct_detect_fat12_16();
	if( probe != direct_probe_ready ) {
		if( probe == direct_probe_unsupported ) {
			printf( "[DISK] SD is not FAT12/FAT16 --> offline\r\n" );
		}
		return false;
	}
	s_sector_count = sector_count;
	return true;
}

static void direct_enter( bool quick_probe ) {
	image_close();
	sdcard_unmount();
	s_ready = false;
	s_wprot = false;
	s_sector_count = 0;
	s_ready = direct_initialize( quick_probe );
	s_direct_retry_at = s_ready ? 0 : to_ms_since_boot( get_absolute_time() ) + DISK_DIRECT_RETRY_INTERVAL_MS;
}

//	SD 直接モードで READY になるまで、SD カードの挿入を定期的に再確認する
void disk_emu_poll( void ) {
	uint8_t media;
	uint32_t now;

	if( s_mode != DISK_EMU_MODE_DIRECT ) {
		return;
	}
	if( s_ready ) {
		media = FPGA_DISK_MEDIA_READY | (s_wprot ? FPGA_DISK_MEDIA_WPROT : 0);
		if( s_sent_media != (int)media ) {
			now = to_ms_since_boot( get_absolute_time() );
			if( s_direct_retry_at == 0 || (int32_t)(now - s_direct_retry_at) >= 0 ) {
				if( fpga_disk_get_request() ) {
					return;
				}
				send_media( s_sent_media < 0 );
				s_direct_retry_at = (s_sent_media == (int)media) ? 0 : now + DISK_DIRECT_RETRY_INTERVAL_MS;
			}
		}
		return;
	}
	now = to_ms_since_boot( get_absolute_time() );
	if( (int32_t)(now - s_direct_retry_at) < 0 ) {
		return;
	}
	if( fpga_disk_get_request() ) {
		return;
	}
	send_media( false );
	direct_enter( true );
	if( !s_ready ) {
		return;
	}
	printf( "[DISK] SD direct mode ready\r\n" );
	send_media( true );
	disk_emu_print_status();
}

static void direct_invalidate( void ) {
	s_ready = false;
	s_sector_count = 0;
	sdcard_unmount();
	s_direct_retry_at = to_ms_since_boot( get_absolute_time() );
}

static uint8_t direct_read( uint32_t sector ) {
	if( s_sector_count != 0 && sector >= s_sector_count ) {
		return DISK_RESULT( DISK_ERR_RNF );
	}
	if( disk_read( 0, s_buffer, sector, 1 ) != RES_OK ) {
		printf( "[DISK] SD read failed: sector %lu\r\n", (unsigned long)sector );
		direct_invalidate();
		return DISK_RESULT( DISK_ERR_OTHER );
	}
	return DISK_RESULT_OK;
}

static uint8_t direct_write( uint32_t sector ) {
	if( s_sector_count != 0 && sector >= s_sector_count ) {
		return DISK_RESULT( DISK_ERR_RNF );
	}
	if( disk_write( 0, s_buffer, sector, 1 ) != RES_OK ) {
		printf( "[DISK] SD write failed: sector %lu\r\n", (unsigned long)sector );
		direct_invalidate();
		return DISK_RESULT( DISK_ERR_WRITE_FAULT );
	}
	return DISK_RESULT_OK;
}

// ---------------------------------------------------------
static void enter_mode( disk_emu_mode_t mode ) {
	s_mode = mode;
	if( mode == DISK_EMU_MODE_DIRECT ) {
		direct_enter( false );
	}
	else {
		//	イメージモードに入るときに、BOOT.INI が未設定なら読み直す
		if( s_image_path[0] == '\0' && sdcard_init_and_mount() ) {
			(void)load_boot_config();
		}
		(void)image_open();
	}
}

// ---------------------------------------------------------
//	/DSK/BOOT.INI の BOOT= にあるイメージで起動する。なければ SD 直接モード
void disk_emu_init( void ) {
	bool has_image = false;

	if( sdcard_init_and_mount() ) {
		has_image = load_boot_config();
	}
	else {
		printf( "[DISK] SD mount failed\r\n" );
	}
	enter_mode( has_image ? DISK_EMU_MODE_IMAGE : DISK_EMU_MODE_DIRECT );
	send_media( true );
	disk_emu_print_status();
}

// ---------------------------------------------------------
//	BIOS 更新などの f_mount で FIL が無効になっていることや、
//	ディスクアクセス中にリセットされて SD が中途半端な状態のことがあるので、作り直す
void disk_emu_reset( void ) {
	image_close();
	sdcard_unmount();
	enter_mode( s_mode );
	send_media( true );
	disk_emu_print_status();
}

// ---------------------------------------------------------
static uint8_t check_request( const fpga_disk_info_t *info ) {
	if( info->drive != 0 || !s_ready ) {
		return DISK_RESULT( DISK_ERR_NOT_READY );
	}
	if( info->command == FPGA_DISK_CMD_WRITE && s_wprot ) {
		return DISK_RESULT( DISK_ERR_WPROT );
	}
	if( info->command != FPGA_DISK_CMD_READ && info->command != FPGA_DISK_CMD_WRITE ) {
		return DISK_RESULT( DISK_ERR_OTHER );
	}
	return DISK_RESULT_OK;
}

void disk_emu_service( void ) {
	fpga_disk_info_t info;
	uint8_t result;

	if( !fpga_disk_get_info( &info ) || (info.status & FPGA_DISK_STATUS_BUSY) == 0 ) {
		return;
	}

	result = check_request( &info );
	if( result != DISK_RESULT_OK ) {
		if( info.command == FPGA_DISK_CMD_READ ) {
			//	READ はエラーでもバッファを返す仕様なので FFh で埋めておく
			memset( s_buffer, 0xFF, sizeof(s_buffer) );
			if( !fpga_disk_write_buffer( info.seq, s_buffer ) ) {
				return;
			}
		}
	}
	else if( info.command == FPGA_DISK_CMD_READ ) {
		result = (s_mode == DISK_EMU_MODE_DIRECT) ? direct_read( info.sector ) : image_read( info.sector );
		if( !fpga_disk_write_buffer( info.seq, s_buffer ) ) {
			//	ABORT 済み (SEQ 不一致)
			return;
		}
	}
	else {
		if( !fpga_disk_read_buffer( info.seq, s_buffer ) ) {
			return;
		}
		if( is_format_request( info.sector ) ) {
			if( s_mode == DISK_EMU_MODE_DIRECT ) {
				printf( "[DISK] format is not supported in SD direct mode\r\n" );
				result = DISK_RESULT( DISK_ERR_OTHER );
			}
			else {
				result = image_format( info.sector - DISK_FORMAT_SECTOR_BASE, s_buffer[7] == '1' );
				//	DSKCHG が古い DPB を使わないよう、完了通知より先に CHANGED を立てる
				send_media( true );
			}
		}
		else {
			result = (s_mode == DISK_EMU_MODE_DIRECT) ? direct_write( info.sector ) : image_write( info.sector );
		}
	}
	(void)fpga_disk_done( info.seq, result );

	//	開き直しなどで READY/WPROT が変わったら FPGA に反映する
	send_media( false );
}

// ---------------------------------------------------------
disk_emu_mode_t disk_emu_get_mode( void ) {
	return s_mode;
}

// ---------------------------------------------------------
void disk_emu_print_status( void ) {
	printf( "[DISK] mode=%s%s ready=%d wprot=%d sectors=%lu\r\n",
		(s_mode == DISK_EMU_MODE_DIRECT) ? "SD direct" : "image ",
		(s_mode == DISK_EMU_MODE_DIRECT) ? "" : (s_image_path[0] ? s_image_path : "(none)"),
		s_ready ? 1 : 0, s_wprot ? 1 : 0, (unsigned long)s_sector_count );
}

// ---------------------------------------------------------
//	SET ファイル / ディスクの選択 (S / E キー)
// ---------------------------------------------------------
typedef struct {
	char	file[ DISK_SET_FILE_MAX ];		//	/DSK/ の中のファイル名
	char	title[ DISK_EMU_TITLE_MAX ];
} set_entry_t;

static set_entry_t s_set_list[ DISK_SET_LIST_MAX ];

static int compare_set_entry( const void *a, const void *b ) {
	return strcasecmp( ((const set_entry_t *)a)->file, ((const set_entry_t *)b)->file );
}

//	/DSK/ 直下の *.SET を s_set_list に集めて、ファイル名順に並べる。件数を返す (失敗なら -1)
static int list_set_files( void ) {
	static FILINFO info;
	DIR dir;
	char path[ DISK_PATH_MAX ];
	int count = 0;
	bool overflow = false;

	if( f_opendir( &dir, "/DSK" ) != FR_OK ) {
		if( !sdcard_init_and_mount() || f_opendir( &dir, "/DSK" ) != FR_OK ) {
			printf( "[DISK] %s not found\r\n", DISK_DIR );
			return -1;
		}
		//	マウントし直したので、開いていたイメージは開き直しが必要
		s_image_open = false;
	}
	while( f_readdir( &dir, &info ) == FR_OK && info.fname[0] != '\0' ) {
		if( (info.fattrib & (AM_DIR | AM_HID | AM_SYS)) != 0 || !has_extension( info.fname, ".SET" ) ||
			strlen( info.fname ) >= DISK_SET_FILE_MAX ) {
			continue;
		}
		if( count >= DISK_SET_LIST_MAX ) {
			overflow = true;
			break;
		}
		strcpy( s_set_list[ count ].file, info.fname );
		count++;
	}
	(void)f_closedir( &dir );
	if( overflow ) {
		printf( "[DISK] too many SET files; only %d are listed\r\n", DISK_SET_LIST_MAX );
	}
	qsort( s_set_list, (size_t)count, sizeof(s_set_list[0]), compare_set_entry );

	for( int i = 0; i < count; i++ ) {
		snprintf( path, sizeof(path), "%s%s", DISK_DIR, s_set_list[ i ].file );
		memset( &s_set, 0, sizeof(s_set) );
		if( ini_read( path, set_handler, &s_set ) && s_set.title[0] != '\0' ) {
			snprintf( s_set_list[ i ].title, sizeof(s_set_list[ i ].title), "%s", s_set.title );
		}
		else {
			base_name( s_set_list[ i ].title, sizeof(s_set_list[ i ].title), s_set_list[ i ].file );
		}
	}
	return count;
}

//	イメージを差し替えてイメージモードでマウントし、MSX にディスク交換を知らせる
static bool mount_image( const char *image_path, bool protect, const char *set_path ) {
	if( fpga_disk_get_request() ) {
		//	処理中の要求は今のディスクで済ませてから入れ替える
		disk_emu_service();
	}
	if( !set_boot_image( image_path, protect, set_path ) ) {
		return false;
	}
	s_mode = DISK_EMU_MODE_IMAGE;
	(void)image_open();
	send_media( true );
	disk_emu_print_status();
	return s_ready;
}

//	SET ファイルのディスクを選んでマウントする。1 枚だけならそれをマウントする
//	戻り値: 1 = マウントした、0 = Q、-1 = 失敗
static int select_disk_in_set( const char *set_path_in, disk_emu_input_t input ) {
	char set_path[ DISK_PATH_MAX ];
	char image[ DISK_PATH_MAX ];
	char title[ DISK_EMU_TITLE_MAX ];
	int count;
	int select;
	bool is_current;

	//	マウントすると s_set_path が変わるので、写しを使う
	snprintf( set_path, sizeof(set_path), "%s", set_path_in );
	count = set_load( set_path );
	if( count <= 0 ) {
		if( count == 0 ) {
			printf( "[DISK] %s: no disk entry\r\n", set_path );
		}
		return -1;
	}
	if( count == 1 ) {
		select = 0;
	}
	else {
		if( s_set.title[0] != '\0' ) {
			printf( "-- %s --\r\n", s_set.title );
		}
		else {
			base_name( title, sizeof(title), set_path );
			printf( "-- %s --\r\n", title );
		}
		for( int i = 0; i < count; i++ ) {
			set_disk_title( title, sizeof(title), i );
			is_current = set_disk_path( image, set_path, i ) && strcasecmp( image, s_image_path ) == 0;
			printf( "%d: %s%s\r\n", i, title, is_current ? " *" : "" );
		}
		printf( "Q: exit\r\n" );
		select = input( count );
		if( select < 0 ) {
			return 0;
		}
	}
	if( !set_disk_path( image, set_path, select ) ) {
		return -1;
	}
	return mount_image( image, s_set.disk[ s_set.order[ select ] ].protect, set_path ) ? 1 : -1;
}

// ---------------------------------------------------------
//	0 = SD 直接モード、1 以降 = SET ファイル (選んだディスクをイメージモードでマウント)
bool disk_emu_select_set( disk_emu_input_t input ) {
	char path[ DISK_PATH_MAX ];
	bool is_direct;
	int count;
	int select;
	int result;

	for( ;; ) {
		is_direct = (s_mode == DISK_EMU_MODE_DIRECT);
		if( is_direct ) {
			//	MSX が SD に直接書いているので、FatFs のキャッシュを捨てて読み直させる
			sdcard_unmount();
		}
		count = list_set_files();
		if( count < 0 ) {
			count = 0;
		}
		else if( count == 0 ) {
			printf( "[DISK] no SET file in %s\r\n", DISK_DIR );
		}
		printf( "0: SD Direct Mode%s\r\n", is_direct ? " *" : "" );
		for( int i = 0; i < count; i++ ) {
			snprintf( path, sizeof(path), "%s%s", DISK_DIR, s_set_list[ i ].file );
			printf( "%d: %s%s\r\n", i + 1, s_set_list[ i ].title,
				(!is_direct && strcasecmp( path, s_set_path ) == 0) ? " *" : "" );
		}
		printf( "Q: exit\r\n" );
		select = input( count + 1 );
		if( select < 0 ) {
			//	まだ何もマウントしていないので、元のディスクが入ったまま
			if( is_direct ) {
				sdcard_unmount();
			}
			printf( "[DISK] keep current disk\r\n" );
			disk_emu_print_status();
			return false;
		}
		if( select == 0 ) {
			if( fpga_disk_get_request() ) {
				//	処理中の要求は今のディスクで済ませてから切り替える
				disk_emu_service();
			}
			enter_mode( DISK_EMU_MODE_DIRECT );
			send_media( true );
			disk_emu_print_status();
			return s_ready;
		}
		snprintf( path, sizeof(path), "%s%s", DISK_DIR, s_set_list[ select - 1 ].file );
		result = select_disk_in_set( path, input );
		if( result > 0 ) {
			return true;
		}
	}
}

// ---------------------------------------------------------
bool disk_emu_select_disk( disk_emu_input_t input ) {
	if( s_mode != DISK_EMU_MODE_IMAGE ) {
		printf( "[DISK] disk selection is available in image mode only\r\n" );
		return false;
	}
	if( s_set_path[0] == '\0' ) {
		printf( "[DISK] current image is not from a SET file\r\n" );
		return false;
	}
	return select_disk_in_set( s_set_path, input ) > 0;
}
