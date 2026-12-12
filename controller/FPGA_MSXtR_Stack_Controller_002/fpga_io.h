// -----------------------------------------------------------------------------
//	fpga_io.h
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

#ifndef __FPGA_IO_H__
#define __FPGA_IO_H__

#include "pico/stdlib.h"

#define IO_UART						0x10

#define IO_EXTIO_MANUFACTURER_ID	0x40
#define IO_EXTIO_DEVICE_ID			0x41
#define IO_EXTIO_ROM_COMMAND_PORT	0x42
#define IO_EXTIO_ROM_DATA_PORT		0x43

#define IO_VDP_PORT0				0x98
#define IO_VDP_PORT1				0x99
#define IO_VDP_PORT2				0x9A
#define IO_VDP_PORT3				0x9B
#define IO_VDP_PORT4				0x9C

//	SPIコマンド0Ahが返す診断32byteと通信確認パターン
typedef struct {
	uint16_t	z80_pc;
	uint8_t		primary_slot;
	uint8_t		secondary_slot0;
	uint8_t		secondary_slot3;
	uint8_t		f3;
	uint8_t		f4;
	uint8_t		f5;
	uint16_t	r800_pc;
	uint16_t	z80_bus_address;
	uint16_t	r800_bus_address;
	uint8_t		cpu_status;			//	bit0:mode bit1:pause bit2:z80_reset_n bit3:r800_reset_n
	uint8_t		cpu_mode_change_count;
	uint32_t	r800_cache_hits;
	uint32_t	r800_cache_misses;
	uint32_t	r800_cache_fill_wait_cycles;
	uint8_t		link_pattern;		//	SPI通信経路確認用の固定パターン。0xA5でなければ通信自体が不成立
} fpga_debug_signal_t;

typedef struct {
	uint32_t	active;
	uint32_t	total_cycles;
	uint32_t	wait_cycles;
	uint32_t	flash_cycles;
	uint32_t	rom_cache_hits;
	uint32_t	rom_cache_misses;
	uint32_t	rom_cache_fill_cycles;
	uint8_t		link_pattern;
} fpga_r800_performance_t;

#define FPGA_LED_R800				(1 << 0)
#define FPGA_LED_PAUSE				(1 << 1)
#define FPGA_LED_CAPS				(1 << 2)
#define FPGA_LED_KANA				(1 << 3)

typedef enum {
	BUS_OWNER_CPU = 0,
	BUS_OWNER_PICO = 1,
} BUS_OWNER_T;

void fpga_io_init( void );
bool fpga_get_wait_status( void );
void fpga_outport( uint8_t io_address, uint8_t data );
uint8_t fpga_inport( uint8_t io_address );
void fpga_poke( uint16_t io_address, uint8_t data );
uint8_t fpga_peek( uint16_t io_address );
void flashrom_write( uint32_t address, uint8_t data );
uint8_t flashrom_read( uint32_t address );
//	ConfigROM (8MB) area accessible from the Pico (absolute flash address)
//	  3C0000h-7BFFFFh: SLOT#3-3 ROM image (4MB, copied to the Serial SRAM at boot)
//	  7C0000h-7FFFFFh: Kanji ROM image (256KB)
#define FPGA_SERIALROM_BASE 0x3C0000u
#define FPGA_SERIALROM_END 0x800000u
#define FPGA_SERIALROM_SLOT33_BASE 0x3C0000u
#define FPGA_SERIALROM_SLOT33_SIZE (4096u * 1024u)
#define FPGA_SERIALROM_KANJI_BASE 0x7C0000u
#define FPGA_SERIALROM_KANJI_SIZE (256u * 1024u)
#define FPGA_SERIALROM_BLOCK_SIZE (64u * 1024u)
#define FPGA_SERIALROM_PAGE_SIZE 256u
#define FPGA_SLOT1_ROM_MODE_CARTRIDGE 0x00u
#define FPGA_SLOT1_ROM_MODE_ASCII8K 0x01u
#define FPGA_SLOT1_ROM_MODE_ASCII16K 0x03u
bool fpga_serialrom_read( uint32_t address, uint8_t *data, size_t length );
bool fpga_serialrom_program_page( uint32_t address, const uint8_t *data );
bool fpga_serialrom_erase( uint32_t address );
bool fpga_serialrom_get_status( uint8_t *status );
void fpga_serialrom_set_verified( bool verified );
bool fpga_set_slot1_rom_mode( uint8_t mode );
bool fpga_set_internal_soft_switch( bool on );
void fpga_msx_reset( bool reset_on );
void fpga_msx_pause( bool pause_on );
void fpga_bootrom_enable( bool enable );
void fpga_set_bus_owner( BUS_OWNER_T owner );
BUS_OWNER_T fpga_get_bus_owner( void );
bool fpga_get_bus_owner_timeout( void );
bool fpga_get_bus_owner_wait_ready_timeout( void );
bool fpga_get_bootrom_enable_timeout( void );
bool fpga_get_msx_pause_timeout( void );
bool fpga_get_msx_reset_timeout( void );
uint8_t fpga_set_keyboard_matrix( const uint8_t *matrix );
void fpga_get_debug_signal( fpga_debug_signal_t *debug_signal );
bool fpga_get_r800_performance( fpga_r800_performance_t *performance );
bool fpga_get_r800_performance( fpga_r800_performance_t *performance );

#define FPGA_VDP_LOG_CAPACITY 2048
#define FPGA_VDP_LOG_RECORD_SIZE 4
uint16_t fpga_get_vdp_log( uint8_t records[FPGA_VDP_LOG_CAPACITY * FPGA_VDP_LOG_RECORD_SIZE] );

//	SPIコマンド1Ah/1Bh: スロットレジスタ書き込みトレース (A8h/FFFFh/CPU切替/MSXリセット)
#define FPGA_SLOT_TRACE_CAPACITY		1024
#define FPGA_SLOT_TRACE_EV_PRIMARY		1
#define FPGA_SLOT_TRACE_EV_SECONDARY0	2
#define FPGA_SLOT_TRACE_EV_SECONDARY3	3
#define FPGA_SLOT_TRACE_EV_CPU_SEL		4
#define FPGA_SLOT_TRACE_EV_RESET_ON		5
#define FPGA_SLOT_TRACE_EV_RESET_OFF	6
#define FPGA_SLOT_TRACE_EV_MAPPER		7
#define FPGA_SLOT_TRACE_CTRL_CLEAR		(1 << 0)
#define FPGA_SLOT_TRACE_CTRL_TRIGGER	(1 << 1)
#define FPGA_SLOT_TRACE_CTRL_MAPPER		(1 << 2)
#define FPGA_SLOT_TRACE_CTRL_HOLD		(1 << 3)
#define FPGA_SLOT_TRACE_FLAG_TRIGGER	(1 << 0)
#define FPGA_SLOT_TRACE_FLAG_MAPPER		(1 << 1)
#define FPGA_SLOT_TRACE_FLAG_HOLD		(1 << 2)
#define FPGA_SLOT_TRACE_FLAG_TRIGGERED	(1 << 3)
#define FPGA_SLOT_TRACE_FLAG_FROZEN		(1 << 4)

typedef struct {
	uint32_t	timestamp_us;		//	24bit wrap
	uint16_t	pc;
	uint8_t		new_value;
	uint8_t		old_value;
	uint8_t		type;				//	FPGA_SLOT_TRACE_EV_*
	uint8_t		cpu_sel;			//	0: Z80, 1: R800, 2/3: Pico
	uint16_t	count;				//	記録件数
	uint16_t	trigger_index;		//	トリガー記録の位置 (FLAG_TRIGGERED 時のみ有効)
	uint8_t		flags;				//	FPGA_SLOT_TRACE_FLAG_*
	uint8_t		trigger_value;
	uint8_t		link_pattern;
} fpga_slot_trace_t;

bool fpga_slot_trace_read( uint16_t index, fpga_slot_trace_t *trace );
bool fpga_slot_trace_control( uint8_t control, uint8_t trigger_value );

//	SPIコマンド20h〜24h: ディスクエミュレーター (disk_if)
#define FPGA_LED_DISK_REQ				(1 << 4)
#define FPGA_DISK_SECTOR_SIZE			512
#define FPGA_DISK_STATUS_BUSY			(1 << 7)
#define FPGA_DISK_STATUS_ERROR			(1 << 6)
#define FPGA_DISK_STATUS_CHANGED		(1 << 5)
#define FPGA_DISK_STATUS_READY			(1 << 4)
#define FPGA_DISK_STATUS_WPROT			(1 << 3)
#define FPGA_DISK_CMD_READ				0x01
#define FPGA_DISK_CMD_WRITE				0x02
#define FPGA_DISK_RESULT_ERROR			0x80
#define FPGA_DISK_MEDIA_READY			(1 << 0)
#define FPGA_DISK_MEDIA_WPROT			(1 << 1)
#define FPGA_DISK_MEDIA_CHANGED			(1 << 7)

typedef struct {
	uint8_t		status;				//	FPGA_DISK_STATUS_*
	uint8_t		seq;
	uint8_t		command;			//	FPGA_DISK_CMD_*
	uint8_t		drive;
	uint8_t		media;
	uint32_t	sector;
} fpga_disk_info_t;

bool fpga_disk_get_request( void );
//	CS=High の間の INTR ピン (= DISK_REQ)。SPI 通信をしないので頻繁に呼んでよい
//	古い FPGA では常に false なので、fpga_disk_get_request() や 11h の bit4 も併用すること
bool fpga_disk_request_pin( void );
bool fpga_disk_get_info( fpga_disk_info_t *info );
bool fpga_disk_read_buffer( uint8_t seq, uint8_t *data );
bool fpga_disk_write_buffer( uint8_t seq, const uint8_t *data );
bool fpga_disk_done( uint8_t seq, uint8_t result );
bool fpga_disk_set_media( uint8_t media );

#endif
