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
#define DISK_PATH_MAX			256
#define DISK_INI_MAX			2048			//	BOOT.INI / SET ファイルの読み込み上限
#define DISK_MAX_IMAGE_SECTORS	2880			//	ERR テーブルの大きさ (2HD まで)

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

typedef struct {
	char	name[ DISK_PATH_MAX ];		//	disk1 のファイル名 (空なら記載なし)
	bool	protect;
	int		disks;
} set_info_t;

static void set_handler( const char *key, char *value, void *context ) {
	set_info_t *info = (set_info_t *)context;
	char *option;
	char *next;

	if( strcasecmp( key, "disks" ) == 0 ) {
		info->disks = atoi( value );
		return;
	}
	if( strcasecmp( key, "disk1" ) != 0 ) {
		return;
	}
	//	disk1=名前[,protect]
	option = strchr( value, ',' );
	if( option != NULL ) {
		*option++ = '\0';
	}
	snprintf( info->name, sizeof(info->name), "%s", trim( value ) );
	info->protect = false;
	while( option != NULL ) {
		next = strchr( option, ',' );
		if( next != NULL ) {
			*next++ = '\0';
		}
		if( strcasecmp( trim( option ), "protect" ) == 0 ) {
			info->protect = true;
		}
		option = next;
	}
}

static bool file_exists( const char *path ) {
	FILINFO info;

	return f_stat( path, &info ) == FR_OK && (info.fattrib & AM_DIR) == 0;
}

//	/DSK/BOOT.INI を読んで起動イメージを決める。イメージがあれば true
//	SD はマウント済みのこと
static bool load_boot_config( void ) {
	char boot[ DISK_PATH_MAX ];
	char path[ DISK_PATH_MAX ];
	char dir[ DISK_PATH_MAX ];
	set_info_t set;
	char *sep;
	char *back;

	s_image_path[0] = '\0';
	s_error_path[0] = '\0';
	s_image_protect = false;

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
		memset( &set, 0, sizeof(set) );
		if( !ini_read( path, set_handler, &set ) ) {
			printf( "[DISK] %s not found\r\n", path );
			return false;
		}
		if( set.name[0] == '\0' ) {
			printf( "[DISK] %s: disk1= is missing\r\n", path );
			return false;
		}
		//	SET の disk1 は SET ファイルと同じフォルダからの相対パス。拡張子は省略可
		strcpy( dir, path );
		sep = strrchr( dir, '/' );
		back = strrchr( dir, '\\' );
		if( sep == NULL || (back != NULL && back > sep) ) {
			sep = back;
		}
		sep[1] = '\0';
		if( !join_path( path, dir, set.name ) ) {
			printf( "[DISK] disk1=%s: path too long\r\n", set.name );
			return false;
		}
		if( find_extension( path ) == NULL && !replace_extension( path, path, ".DSK" ) ) {
			printf( "[DISK] disk1=%s: path too long\r\n", set.name );
			return false;
		}
		s_image_protect = set.protect;
	}
	else if( !has_extension( path, ".DSK" ) ) {
		printf( "[DISK] BOOT=%s: not a DSK/SET file\r\n", boot );
		return false;
	}

	if( !file_exists( path ) ) {
		printf( "[DISK] %s not found\r\n", path );
		s_image_protect = false;
		return false;
	}
	if( !replace_extension( s_error_path, path, ".ERR" ) ) {
		s_error_path[0] = '\0';
	}
	strcpy( s_image_path, path );
	printf( "[DISK] boot image %s%s\r\n", s_image_path, s_image_protect ? " (protect)" : "" );
	return true;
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

static bool direct_detect_fat12_16( void ) {
	uint32_t lba;

	if( disk_read( 0, s_buffer, 0, 1 ) != RES_OK ) {
		return false;
	}
	if( is_fat12_16_bpb( s_buffer ) ) {
		//	パーティションのない SD (先頭がブートセクター)
		return true;
	}
	if( s_buffer[510] != 0x55 || s_buffer[511] != 0xAA ) {
		return false;
	}
	//	MBR: 最初の有効なパーティションを調べる
	for( int i = 0; i < 4; i++ ) {
		const uint8_t *entry = &s_buffer[446 + i * 16];
		if( entry[4] == 0x00 ) {
			continue;
		}
		lba = get_le32( &entry[8] );
		if( disk_read( 0, s_buffer, lba, 1 ) != RES_OK ) {
			return false;
		}
		return is_fat12_16_bpb( s_buffer );
	}
	return false;
}

static void direct_enter( void ) {
	image_close();
	sdcard_unmount();
	s_ready = false;
	s_wprot = false;
	s_sector_count = 0;
	if( !sdcard_init_card() ) {
		printf( "[DISK] SD init failed\r\n" );
		return;
	}
	s_sector_count = sdcard_get_sector_count();
	if( !direct_detect_fat12_16() ) {
		printf( "[DISK] SD is not FAT12/FAT16 --> offline\r\n" );
		return;
	}
	s_ready = true;
}

static uint8_t direct_read( uint32_t sector ) {
	if( s_sector_count != 0 && sector >= s_sector_count ) {
		return DISK_RESULT( DISK_ERR_RNF );
	}
	if( disk_read( 0, s_buffer, sector, 1 ) != RES_OK ) {
		printf( "[DISK] SD read failed: sector %lu\r\n", (unsigned long)sector );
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
		return DISK_RESULT( DISK_ERR_WRITE_FAULT );
	}
	return DISK_RESULT_OK;
}

// ---------------------------------------------------------
static void enter_mode( disk_emu_mode_t mode ) {
	s_mode = mode;
	if( mode == DISK_EMU_MODE_DIRECT ) {
		direct_enter();
	}
	else {
		//	D キーでイメージモードに入るときに、BOOT.INI が未設定なら読み直す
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
		result = (s_mode == DISK_EMU_MODE_DIRECT) ? direct_write( info.sector ) : image_write( info.sector );
	}
	(void)fpga_disk_done( info.seq, result );

	//	開き直しなどで READY/WPROT が変わったら FPGA に反映する
	send_media( false );
}

// ---------------------------------------------------------
bool disk_emu_toggle_mode( void ) {
	if( fpga_disk_get_request() ) {
		printf( "[DISK] busy; mode not changed\r\n" );
		return false;
	}
	if( s_mode == DISK_EMU_MODE_DIRECT ) {
		enter_mode( DISK_EMU_MODE_IMAGE );
	}
	else {
		enter_mode( DISK_EMU_MODE_DIRECT );
	}
	send_media( true );
	disk_emu_print_status();
	return true;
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
