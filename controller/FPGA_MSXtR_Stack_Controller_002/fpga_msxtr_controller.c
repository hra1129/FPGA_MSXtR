//
// FPGA MSXtR Controller by Raspberry Pi Pico 2W
// Revision 1.00
//
// Copyright (c) 2026 Takayuki Hara.
// All rights reserved.
//
// Redistribution and use of this source code or any derivative works, are
// permitted provided that the following conditions are met:
//
// 1. Redistributions of source code must retain the above copyright notice,
//    this list of conditions and the following disclaimer.
// 2. Redistributions in binary form must reproduce the above copyright
//    notice, this list of conditions and the following disclaimer in the
//    documentation and/or other materials provided with the distribution.
// 3. Redistributions may not be sold, nor may they be used in a commercial
//    product or activity without specific prior written permission.
//
// THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
// "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED
// TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR
// CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
// EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
// PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS;
// OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY,
// WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR
// OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF
// ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
//
// ----------------------------------------------------------------------------

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "pico/stdlib.h"
#include "pico/multicore.h"
#include "hardware/i2c.h"
#include "ff.h"
#include "sdcard.h"
#include "keyboard.h"
#include "mode_switch.h"
#include "dipsw.h"
#include "vdp_control.h"
#include "fpga_config.h"
#include "fpga_io.h"
#include "flashrom.h"
#include "debugger.h"
#include "vdp_logger.h"
#include "diag_log.h"
#include "disk_emu.h"

// I2C (キーボードコントローラー)
#define I2C_PORT	 i2c0
#define I2C_SDA_PIN	 20
#define I2C_SCL_PIN	 21
#define I2C_BAUDRATE (400 * 1000)  // 400 kHz (Fast mode)
#define I2C_ADDR	 0x08

// SPI1 (SDカード) -- ピン設定・初期化は sdcard.c で管理
// RX=8, CSN=9, SCK=10, TX=11, BAUDRATE=12.5MHz

static uint8_t keymatrix[ KEYBOARD_KEY_MATRIX_SIZE ];
static uint8_t prev_keymatrix[ KEYBOARD_KEY_MATRIX_SIZE ];

static bool prev_reset_pressed;

static uint8_t s_dipsw_startup_state;
static bool s_keyboard_to_cpu = true;
static bool s_suppress_menu_until_release;
static bool s_internal_soft;

static bool vdp_log_enabled = false;
static uint32_t vdp_log_time;
static uint8_t vdp_log_records[FPGA_VDP_LOG_CAPACITY * FPGA_VDP_LOG_RECORD_SIZE];

static void poll_vdp_log( void ) {
	uint16_t count = fpga_get_vdp_log( vdp_log_records );
	uint32_t time = vdp_log_time++;
	vdp_logger_begin_batch();
	for( uint16_t index = 0; index < count; index++ ) {
		uint16_t offset = index * FPGA_VDP_LOG_RECORD_SIZE;
		uint16_t pc = (uint16_t)vdp_log_records[offset + 2] | ((uint16_t)vdp_log_records[offset + 3] << 8);
		vdp_logger_decode( time, vdp_log_records[offset], vdp_log_records[offset + 1], pc );
	}
}

// ---------------------------------------------------------
static void dump_ssg_r14( void ) {
	uint8_t r14_value;

	fpga_outport( 0xA0, 14 );
	r14_value = fpga_inport( 0xA2 );
	printf( "SSG R#14 = 0x%02X\r\n", r14_value );
}

// ---------------------------------------------------------
static void i2c0_init(void) {
	i2c_init(I2C_PORT, I2C_BAUDRATE);
	gpio_set_function(I2C_SDA_PIN, GPIO_FUNC_I2C);
	gpio_set_function(I2C_SCL_PIN, GPIO_FUNC_I2C);
	gpio_pull_up(I2C_SDA_PIN);
	gpio_pull_up(I2C_SCL_PIN);
}

// ---------------------------------------------------------
// Core 1: I2C通信（キーボード）+ printf
static volatile uint8_t s_fpga_led_state = 0;

#if DIAG_LOG_ENABLE
static volatile uint32_t s_core0_loop_count;
static volatile uint32_t s_core1_loop_count;
static int s_idle_scl = 1;
static int s_idle_sda = 1;
static uint32_t s_idle_low_count;

static uint32_t keyboard_error_total( const keyboard_stats_t *stats ) {
	return stats->write_addr_nack_count + stats->write_data_nack_count + stats->write_timeout_count +
		stats->read_nack_count + stats->read_timeout_count;
}

// I2C 診断: エラー数が増えた時は 1 秒毎、変化が無ければ 5 秒毎に状態を記録する
static void log_keyboard_status( void ) {
	static uint32_t last_status_ms;
	static uint32_t last_error_total;
	static uint32_t last_matrix_ms;
	static uint8_t last_matrix[ KEYBOARD_KEY_MATRIX_SIZE ];
	static bool matrix_logged;
	keyboard_stats_t stats;
	uint32_t now = to_ms_since_boot( get_absolute_time() );
	uint32_t error_total;
	char hex[ KEYBOARD_KEY_MATRIX_SIZE * 3 + 1 ];
	int i;

	keyboard_get_stats( &stats );
	error_total = keyboard_error_total( &stats );
	if( (error_total != last_error_total && now - last_status_ms >= 1000) || now - last_status_ms >= 5000 ) {
		// post: 通信直後の線の状態, idle: 前回の通信から 10ms 後 (次の通信直前) の線の状態
		diag_log( "[KB] c0=%lu c1=%lu ok=%lu wANACK=%lu wDNACK=%lu wTO=%lu rNACK=%lu rTO=%lu rec=%lu post SCL=%d SDA=%d idle SCL=%d SDA=%d idleLow=%lu",
			(unsigned long)s_core0_loop_count, (unsigned long)s_core1_loop_count, (unsigned long)stats.ok_count,
			(unsigned long)stats.write_addr_nack_count, (unsigned long)stats.write_data_nack_count,
			(unsigned long)stats.write_timeout_count, (unsigned long)stats.read_nack_count,
			(unsigned long)stats.read_timeout_count, (unsigned long)stats.recover_count,
			keyboard_get_scl(), keyboard_get_sda(), s_idle_scl, s_idle_sda,
			(unsigned long)s_idle_low_count );
		last_status_ms = now;
		last_error_total = error_total;
	}

	if( (!matrix_logged || memcmp( last_matrix, keymatrix, KEYBOARD_KEY_MATRIX_SIZE ) != 0) && now - last_matrix_ms >= 100 ) {
		for( i = 0; i < KEYBOARD_KEY_MATRIX_SIZE; i++ ) {
			snprintf( hex + i * 3, 4, "%02X ", keymatrix[ i ] );
		}
		diag_log( "[KB] matrix %s", hex );
		memcpy( last_matrix, keymatrix, KEYBOARD_KEY_MATRIX_SIZE );
		last_matrix_ms = now;
		matrix_logged = true;
	}
}

// 通信の合間 (前回の通信から 10ms 後) の線の状態を記録する
static void sample_keyboard_idle_level( void ) {
	s_idle_scl = keyboard_get_scl();
	s_idle_sda = keyboard_get_sda();
	if( !s_idle_scl || !s_idle_sda ) {
		if( s_idle_low_count == 0 ) {
			diag_log( "[KB] first idle low: SCL=%d SDA=%d (c1=%lu)", s_idle_scl, s_idle_sda, (unsigned long)s_core1_loop_count );
		}
		s_idle_low_count++;
	}
}
#endif

static void core1_entry(void) {
	diag_log( "[C1] start" );
	keyboard_init( I2C_PORT, I2C_ADDR, I2C_SDA_PIN, I2C_SCL_PIN, I2C_BAUDRATE );
	diag_log( "[C1] I2C idle level SCL=%d SDA=%d", keyboard_get_scl(), keyboard_get_sda() );

	while (true) {
#if DIAG_LOG_ENABLE
		sample_keyboard_idle_level();
#endif
		keyboard_update( s_fpga_led_state );
		memcpy( keymatrix, keyboard_get_matrix(), KEYBOARD_KEY_MATRIX_SIZE );
#if DIAG_LOG_ENABLE
		s_core1_loop_count++;
		log_keyboard_status();
		diag_log_flush();
#endif

		sleep_ms(10);
	}
}

// ---------------------------------------------------------
static void reset_button( void ) {
	bool reset_pressed;

	reset_pressed = mode_switch_is_reset_pressed();
	if( reset_pressed != prev_reset_pressed ) {
		//	リセットボタン状態を FPGA のリセットに反映する
		printf( "Reset button %s\r\n", reset_pressed ? "pressed" : "released" );
		if( !reset_pressed ) {
			//	リセット解除前に DIPSW を読み直して再設定する
			s_dipsw_startup_state = dipsw_read();
			printf( "DIPSW state: 0x%X\r\n", s_dipsw_startup_state );
			if( !fpga_set_slot1_rom_mode( s_dipsw_startup_state & 0x03 ) ) {
				printf( "Failed to set SLOT#1 ROM mode; using physical cartridge slot.\r\n" );
			}
			disk_emu_reset();
		}
		fpga_msx_reset( reset_pressed );
		vdp_logger_reset();
		prev_reset_pressed = reset_pressed;
		sleep_ms( 500 );
	}
}

// ---------------------------------------------------------
//	内蔵ソフトスイッチ (S1990 R#5 bit6)。ROM Disk はこれが ON のときに有効 (MSX リセット時に判定)
static void set_internal_soft( bool on ) {
	if( fpga_set_internal_soft_switch( on ) ) {
		s_internal_soft = on;
		printf( "Internal soft switch: %s\r\n", on ? "ON" : "OFF" );
	}
	else {
		printf( "Failed to set the internal soft switch.\r\n" );
	}
}

// ---------------------------------------------------------
static void initialization( void ) {

	diag_log_init();
	stdio_init_all();
	diag_log( "[C0] boot (I2C diagnostic build, %u Hz)", (unsigned)I2C_BAUDRATE );
	i2c0_init();
	fpga_io_init();
	diag_log( "[C0] fpga_io_init done" );
	mode_switch_init();
	dipsw_init();
	s_dipsw_startup_state = dipsw_get_startup_state();
	printf( "DIPSW startup state: 0x%X\r\n", s_dipsw_startup_state );
	diag_log( "[C0] DIPSW startup state: 0x%X", s_dipsw_startup_state );
	fpga_set_bus_owner( BUS_OWNER_PICO );
	if( !fpga_set_slot1_rom_mode( s_dipsw_startup_state & 0x03 ) ) {
		printf( "Failed to set SLOT#1 ROM mode; using physical cartridge slot.\r\n" );
	}
	fpga_set_bus_owner( BUS_OWNER_CPU );
	// SPI1 (SDカード) の初期化とマウントは disk_emu_init() (Core 0) で行う
	memset( prev_keymatrix, 0xFF, KEYBOARD_KEY_MATRIX_SIZE );
	memset( keymatrix, 0xFF, KEYBOARD_KEY_MATRIX_SIZE );
	multicore_launch_core1(core1_entry);
	diag_log( "[C0] core1 launched" );
	// fpga_io_init() を抜けてきた時点で CPU Board の FPGA の起動は完了しているが、
	// 他のボードが起動しているかわからないので、念のため 100ms 待機する
	sleep_ms(100);
	// DOS が起動したときに READY が確定しているように、リセット解除前にメディア状態を設定する
	disk_emu_init();
	set_internal_soft( disk_emu_read_internal_soft() );
	fpga_bootrom_enable( false );
	fpga_msx_reset( false );
	diag_log( "[C0] MSX reset released" );
	sleep_ms( 500 );
}

// ---------------------------------------------------------
static bool key_press( uint8_t row, uint8_t col ) {
	return (keymatrix[row] & (1 << col)) && !(prev_keymatrix[row] & (1 << col));
}

static uint8_t send_keyboard_matrix( void ) {
	uint8_t matrix[KEYBOARD_KEY_MATRIX_SIZE];
	memcpy( matrix, keymatrix, sizeof(matrix) );
	if( s_suppress_menu_until_release ) {
		matrix[11] |= 0x01;
		if( (keymatrix[11] & 0x01) != 0 ) {
			s_suppress_menu_until_release = false;
		}
	}
	return fpga_set_keyboard_matrix( matrix );
}

// ---------------------------------------------------------
//	11h の LED 応答を受け取り、DISK_REQ を処理してから LED 部分 (bit3-0) だけを Core 1 に渡す
static void update_led_state( uint8_t led_status ) {
	s_fpga_led_state = led_status & (FPGA_LED_R800 | FPGA_LED_PAUSE | FPGA_LED_CAPS | FPGA_LED_KANA);
	if( led_status & FPGA_LED_DISK_REQ ) {
		disk_emu_service();
	}
}

// ---------------------------------------------------------
static bool run_with_pico_bus( void (*operation)(void) ) {
	bool return_to_cpu = fpga_get_bus_owner() == BUS_OWNER_CPU;
	if( return_to_cpu ) {
		fpga_set_bus_owner( BUS_OWNER_PICO );
		if( fpga_get_bus_owner() != BUS_OWNER_PICO ) {
			printf( "Cannot acquire Pico bus ownership.\r\n" );
			return false;
		}
	}

	operation();

	if( return_to_cpu ) {
		fpga_set_bus_owner( BUS_OWNER_CPU );
		if( fpga_get_bus_owner() != BUS_OWNER_CPU ) {
			printf( "Pico retains bus ownership; check the command result before resuming.\r\n" );
			return false;
		}
	}
	return true;
}

static void print_local_key_menu( void ) {
	printf( "Pico keyboard mode. MENU: forward keys to CPU.\r\n" );
	printf( "1: CPU debug\r\n" );
	printf( "2: BIOS update\r\n" );
	printf( "3: ExtROM update\r\n" );
	printf( "4: KanjiROM update\r\n" );
	printf( "5: KanjiROM glyph test\r\n" );
	printf( "6: MapperRAM test\r\n" );
	printf( "7: SLOT#3-3 ROM update\r\n" );
	printf( "8: Internal soft switch ON/OFF (now %s, ROM Disk: after MSX reset)\r\n", s_internal_soft ? "ON" : "OFF" );
	printf( "S: Select disk mode / SET file (0 = SD direct)\r\n" );
	printf( "E: Select disk in current SET file (image mode)\r\n" );
	printf( "0: Help\r\n" );
}

// ---------------------------------------------------------
static void poll_disk_request( void ) {
	if( fpga_disk_get_request() ) {
		disk_emu_service();
	}
}

// ---------------------------------------------------------
//	ms ミリ秒待つ。その間は INTR ピン (CS=High の間は DISK_REQ) を見て、要求があればすぐに処理する
static void wait_ms_with_disk_service( uint32_t ms ) {
	absolute_time_t until = make_timeout_time_ms( ms );

	do {
		if( fpga_disk_request_pin() ) {
			disk_emu_service();
		}
		disk_emu_poll();
	} while( !time_reached( until ) );
}

// ---------------------------------------------------------
//	番号入力の 1 行エディタ。数字と Q を入力、[BS] で削除、[RETURN] で実行
//	0〜count-1 を返す。Q なら -1。入力待ちの間も DISK_REQ を処理する
static bool matrix_press( const uint8_t *now, uint8_t row, uint8_t col ) {
	return (now[row] & (1 << col)) && !(prev_keymatrix[row] & (1 << col));
}

static int input_menu_number( int count ) {
	static const uint8_t digit_key[10][2] = {
		{ 0, 0 }, { 0, 1 }, { 0, 2 }, { 0, 3 }, { 0, 4 },
		{ 0, 5 }, { 0, 6 }, { 0, 7 }, { 1, 0 }, { 1, 1 },
	};
	uint8_t now[ KEYBOARD_KEY_MATRIX_SIZE ];
	char line[4];
	int length = 0;
	int number;
	char ch;

	printf( "> " );
	fflush( stdout );
	memcpy( prev_keymatrix, keymatrix, KEYBOARD_KEY_MATRIX_SIZE );
	for( ;; ) {
		poll_disk_request();
		wait_ms_with_disk_service( 2 );
		memcpy( now, keymatrix, KEYBOARD_KEY_MATRIX_SIZE );
		ch = '\0';
		if( matrix_press( now, 4, 6 ) ) {
			ch = 'Q';
		}
		else if( matrix_press( now, 7, 5 ) ) {
			ch = '\b';
		}
		else if( matrix_press( now, 7, 7 ) ) {
			ch = '\r';
		}
		else {
			for( int i = 0; i < 10; i++ ) {
				if( matrix_press( now, digit_key[i][0], digit_key[i][1] ) ) {
					ch = (char)('0' + i);
					break;
				}
			}
		}
		memcpy( prev_keymatrix, now, KEYBOARD_KEY_MATRIX_SIZE );

		if( ch == '\b' ) {
			if( length > 0 ) {
				length--;
				printf( "\b \b" );
			}
		}
		else if( ch == '\r' ) {
			if( length == 0 ) {
				continue;
			}
			printf( "\r\n" );
			if( line[0] == 'Q' ) {
				return -1;
			}
			line[ length ] = '\0';
			number = atoi( line );
			if( number < count ) {
				return number;
			}
			printf( "Invalid number.\r\n> " );
			length = 0;
		}
		else if( ch == 'Q' ) {
			if( length == 0 ) {
				line[ length++ ] = ch;
				putchar( ch );
			}
		}
		else if( ch != '\0' ) {
			if( length < (int)sizeof(line) - 1 && (length == 0 || line[0] != 'Q') ) {
				line[ length++ ] = ch;
				putchar( ch );
			}
		}
		fflush( stdout );
	}
}

// ---------------------------------------------------------
// Core 0: SPI通信（FPGAモジュール・SDカード）
// ---------------------------------------------------------
int main(void) {
	uint8_t released_matrix[KEYBOARD_KEY_MATRIX_SIZE];

	initialization();
	prev_reset_pressed = mode_switch_is_reset_pressed();
	s_keyboard_to_cpu = (keymatrix[11] & 0x01) != 0;
	diag_log( "[C0] boot mode: %s (row11=%02X)", s_keyboard_to_cpu ? "keyboard forwarding" : "Pico-local menu", keymatrix[11] );
	if( s_keyboard_to_cpu ) {
		update_led_state( send_keyboard_matrix() );
		printf( "Boot MSX System. Keyboard forwarding enabled.\r\n" );
	}
	else {
		sleep_ms( 100 );
		printf( "Boot MSX System. Keyboard forwarding disabled.\r\n" );
		print_local_key_menu();
		memset( released_matrix, 0xFF, sizeof(released_matrix) );
		update_led_state( fpga_set_keyboard_matrix( released_matrix ) );
		while( (keymatrix[11] & 0x01) == 0 ) {
			poll_disk_request();
			wait_ms_with_disk_service( 10 );
		}
	}
	memcpy( prev_keymatrix, keymatrix, KEYBOARD_KEY_MATRIX_SIZE );
	diag_log( "[C0] main loop start" );

	while (true) {
#if DIAG_LOG_ENABLE
		s_core0_loop_count++;
#endif
		reset_button();
		if( key_press( 11, 0 ) ) {
			s_keyboard_to_cpu = !s_keyboard_to_cpu;
			diag_log( "[C0] MENU -> %s", s_keyboard_to_cpu ? "keyboard forwarding" : "Pico-local menu" );
			if( s_keyboard_to_cpu ) {
				s_suppress_menu_until_release = true;
				update_led_state( send_keyboard_matrix() );
				printf( "Keyboard forwarding enabled; CPU retains bus ownership.\r\n" );
			}
			else {
				memset( released_matrix, 0xFF, sizeof(released_matrix) );
				update_led_state( fpga_set_keyboard_matrix( released_matrix ) );
				printf( "Keyboard forwarding disabled; CPU retains bus ownership.\r\n" );
				print_local_key_menu();
			}
		}
		else if( !s_keyboard_to_cpu ) {
			if( key_press( 0, 0 ) ) print_local_key_menu();
			else if( key_press( 0, 1 ) ) dump_fpga_debug_signal();
			else if( key_press( 0, 2 ) ) run_with_pico_bus( write_flashrom_images );
			else if( key_press( 0, 3 ) ) run_with_pico_bus( write_extrom_image );
			else if( key_press( 0, 4 ) ) run_with_pico_bus( write_kanji_rom_image );
			else if( key_press( 0, 5 ) ) run_with_pico_bus( test_kanji_rom_glyph );
			else if( key_press( 0, 6 ) ) run_with_pico_bus( test_mapper_ram );
			else if( key_press( 0, 7 ) ) run_with_pico_bus( write_slot33_rom_image );
			else if( key_press( 1, 0 ) ) set_internal_soft( !s_internal_soft );
			else if( key_press( 5, 0 ) ) disk_emu_select_set( input_menu_number );
			else if( key_press( 3, 2 ) ) disk_emu_select_disk( input_menu_number );
			poll_disk_request();
		}
		else {
			if( key_press( 0, 3 ) ) dump_fpga_debug_signal();
			if( key_press( 0, 7 ) ) {
				vdp_log_enabled = !vdp_log_enabled;
				vdp_logger_reset();
				printf( "VDP log %s\r\n", vdp_log_enabled ? "ON" : "OFF" );
			}
			update_led_state( send_keyboard_matrix() );
			if( vdp_log_enabled && fpga_get_bus_owner() == BUS_OWNER_CPU ) poll_vdp_log();
		}
		memcpy( prev_keymatrix, keymatrix, KEYBOARD_KEY_MATRIX_SIZE );
		wait_ms_with_disk_service( 2 );
	}
	return 0;
}
