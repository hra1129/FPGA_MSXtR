//
// ip_spi.v
//   SPI Slave Controller
//   Revision 1.00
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

module ip_spi (
	input			reset_n,
	input			clk,					//	System Clock
	input			clk_serial,				//	Serial Clock
	//	Bus (Master)
	output			bus_io,
	output			bus_write,
	output			bus_valid,
	input			bus_ready,
	output	[7:0]	bus_wdata,
	output	[19:0]	bus_address,
	output			bus_flash_en,
	input	[7:0]	bus_rdata,
	input			bus_rdata_en,
	//	SPI
	input			spi_cs_n,
	input			spi_clk,
	input			spi_mosi,
	output			spi_miso,
	output			spi_intr,
	//	MSX Hardware control
	input			slot_wait_n,
	input			ssram_startup_busy,
	input	[1:0]	cpu_sel,
	output			msx_reset_n,
	output			msx_pause,
	input			r800_led,
	input			pause_led,
	input			caps_led,
	input			kana_led,
	output			bootrom_en,
	output			pico_change_req,
	output			pico_change_target,
	output	[3:0]	keyboard_matrix_row,
	output	[7:0]	keyboard_matrix,
	output			keyboard_matrix_valid,
	output	[7:0]	keyboard_update_count,
	input	[255:0]	debug_signal,
	input	[223:0]	performance_signal,
	input	[11:0]	vdp_log_count,
	output			vdp_log_read_request,
	input			vdp_log_read_valid,
	input	[7:0]	vdp_log_read_a,
	input	[7:0]	vdp_log_read_d,
	input	[15:0]	vdp_log_read_pc,
	output			vdp_log_consume,
	output srom_request,
	output [1:0] srom_operation,
	output [23:0] srom_address,
	output [8:0] srom_length,
	output srom_buffer_write,
	output [7:0] srom_buffer_index,
	output [7:0] srom_buffer_wdata,
	input [7:0] srom_buffer_rdata,
	input srom_done,
	input [7:0] srom_status,
	output [1:0] slot1_rom_mode,
	output	[9:0]	slot_trace_read_index,
	input	[127:0]	slot_trace_signal,
	output			slot_trace_control_write,
	output	[7:0]	slot_trace_control,
	output	[7:0]	slot_trace_trigger_value,
	//	disk_if
	input			disk_req,
	input	[7:0]	disk_status,
	input	[7:0]	disk_seq,
	input	[7:0]	disk_cmd,
	input	[7:0]	disk_drive,
	input	[7:0]	disk_media,
	input	[31:0]	disk_sector,
	output	[8:0]	disk_buf_address,
	output			disk_buf_write,
	output	[7:0]	disk_buf_wdata,
	output	[7:0]	disk_buf_seq,
	input	[7:0]	disk_buf_rdata,
	output			disk_done,
	output	[7:0]	disk_done_seq,
	output	[7:0]	disk_done_result,
	output			disk_media_set,
	output	[7:0]	disk_media_value,
	output			internal_soft_switch		//	SSW2 (25h, kept through MSX reset)
);
	localparam	[4:0]	ST_IDLE				 = 5'd0;
	localparam	[4:0]	ST_COMMAND			 = 5'd1;
	localparam	[4:0]	ST_ADDRESS			 = 5'd2;
	localparam	[4:0]	ST_MEM_ADDR_L		 = 5'd3;
	localparam	[4:0]	ST_MEM_ADDR_H		 = 5'd4;
	localparam	[4:0]	ST_WDATA			 = 5'd5;
	localparam	[4:0]	ST_DO				 = 5'd6;
	localparam	[4:0]	ST_SEND				 = 5'd7;
	localparam	[4:0]	ST_WAIT_RDATA		 = 5'd8;
	localparam	[4:0]	ST_FLASH_ADDR_L		 = 5'd9;
	localparam	[4:0]	ST_FLASH_ADDR_M		 = 5'd10;
	localparam	[4:0]	ST_FLASH_ADDR_H		 = 5'd11;
	localparam	[4:0]	ST_BUS_OWNER		 = 5'd12;
	localparam	[4:0]	ST_KEYBOARD			 = 5'd13;
	localparam	[4:0]	ST_BUS_OWNER_WAIT	 = 5'd14;
	localparam	[4:0]	ST_DEBUG_H			 = 5'd15;
	localparam	[4:0]	ST_KEYBOARD_SEND	 = 5'd16;
	localparam [4:0] ST_LOG_COUNT_H = 5'd17;
	localparam [4:0] ST_LOG_START = 5'd18;
	localparam [4:0] ST_LOG_REQUEST = 5'd19;
	localparam [4:0] ST_LOG_WAIT = 5'd20;
	localparam [4:0] ST_LOG_A = 5'd21;
	localparam [4:0] ST_LOG_D = 5'd22;
	localparam [4:0] ST_LOG_PC_L = 5'd23;
	localparam [4:0] ST_LOG_PC_H = 5'd24;
	localparam [4:0] ST_PERF_H = 5'd25;
	reg [11:0] ff_log_remaining;
	reg [7:0] ff_log_data;
	reg [15:0] ff_log_pc;
	reg ff_log_active;
	localparam			SPI_RX_WDATA		 = 8'h64;
	localparam	[5:0]	DEBUG_SIGNAL_BYTES	 = 6'd33;	//	debug_signal 32byte + 通信確認用の固定パターン(0xA5) 1byte
	localparam	[5:0]	PERF_SIGNAL_BYTES	 = 6'd29;	//	performance 28byte + 0xA5 marker
	localparam			DEBUG_SIGNAL_PATTERN = 8'hA5;
	reg				ff_spi_cs_n_pre;
	reg				ff_spi_cs_n;
	localparam [5:0] ST_SROM_ADDR_L = 6'd26;
	localparam [5:0] ST_SROM_ADDR_M = 6'd27;
	localparam [5:0] ST_SROM_ADDR_H = 6'd28;
	localparam [5:0] ST_SROM_LENGTH = 6'd29;
	localparam [5:0] ST_SROM_DATA = 6'd30;
	localparam [5:0] ST_SROM_LAUNCH = 6'd31;
	localparam [5:0] ST_SROM_ACCEPT = 6'd32;
	localparam [5:0] ST_SROM_WAIT = 6'd33;
	localparam [5:0] ST_SROM_PAYLOAD = 6'd34;
	localparam [5:0] ST_SROM_FETCH = 6'd35;
	localparam [5:0] ST_SLOT1_ROM_MODE = 6'd36;
	localparam [5:0] ST_TRACE_ARG0 = 6'd37;
	localparam [5:0] ST_TRACE_ARG1 = 6'd38;
	localparam [5:0] ST_TRACE_WAIT = 6'd39;
	localparam [5:0] ST_TRACE_H = 6'd40;
	localparam [5:0] ST_DISK_INFO = 6'd41;
	localparam [5:0] ST_DISK_SEQ = 6'd42;
	localparam [5:0] ST_DISK_RD_ACK = 6'd43;
	localparam [5:0] ST_DISK_RD_FETCH = 6'd44;
	localparam [5:0] ST_DISK_RD_PAYLOAD = 6'd45;
	localparam [5:0] ST_DISK_WR_ACK = 6'd46;
	localparam [5:0] ST_DISK_WR_DATA = 6'd47;
	localparam [5:0] ST_DISK_RESULT = 6'd48;
	localparam [5:0] ST_DISK_MEDIA = 6'd49;
	localparam [5:0] ST_INTERNAL_SOFT = 6'd50;
	localparam [3:0] DISK_INFO_BYTES = 4'd9;		//	status, seq, cmd, drive, media, sector[31:0]
	reg		[7:0]	ff_disk_op;
	reg		[7:0]	ff_disk_arg_seq;
	reg		[8:0]	ff_disk_index;
	reg		[3:0]	ff_disk_info_index;
	reg		[71:0]	ff_disk_info;
	reg		[1:0]	ff_disk_delay;
	wire			w_disk_seq_ok;
	localparam [4:0] TRACE_SIGNAL_BYTES = 5'd17;	//	slot trace 16byte + 0xA5 marker
	reg				ff_trace_read;
	reg		[7:0]	ff_trace_arg0;
	reg		[9:0]	ff_trace_read_index;
	reg		[7:0]	ff_trace_control;
	reg		[7:0]	ff_trace_trigger_value;
	reg				ff_trace_control_toggle;
	reg				ff_trace_control_toggle_d;
	reg		[2:0]	ff_trace_wait;
	reg		[127:0]	ff_trace_signal;
	reg		[4:0]	ff_trace_byte_index;
	reg [5:0] ff_state;
	reg [1:0] ff_slot1_rom_mode;
	reg ff_internal_soft;
	reg [1:0] ff_srom_operation;
	reg [23:0] ff_srom_address;
	reg [8:0] ff_srom_length;
	reg [7:0] ff_srom_index;
	reg [1:0] ff_srom_delay;
	reg [7:0] ff_srom_rejection;
	reg		[7:0]	ff_spi_wdata;
	reg				ff_spi_write;
	reg				ff_spi_valid;
	reg				ff_spi_intr;
	reg				ff_spi_tx_load_en_d1;
	wire			spi_ready;
	wire	[7:0]	spi_rdata;
	wire			spi_rdata_en;
	wire			spi_tx_load_en;
	assign srom_request = reset_n && !spi_cs_n && !ff_spi_cs_n && ff_state == ST_SROM_LAUNCH && ff_srom_rejection == 8'd0;
	assign srom_operation = ff_srom_operation;
	assign srom_address = ff_srom_address;
	assign srom_length = ff_srom_length;
	assign srom_buffer_write = reset_n && !spi_cs_n && !ff_spi_cs_n &&
		ff_state == ST_SROM_DATA && spi_rdata_en && cpu_sel[1] && !srom_status[0] && ff_srom_rejection == 8'd0;
	assign srom_buffer_index = ff_srom_index;
	assign srom_buffer_wdata = spi_rdata;
	assign slot1_rom_mode = ff_slot1_rom_mode;
	assign internal_soft_switch = ff_internal_soft;
	assign slot_trace_read_index = ff_trace_read_index;
	assign slot_trace_control_write = ff_trace_control_toggle ^ ff_trace_control_toggle_d;
	assign slot_trace_control = ff_trace_control;
	assign slot_trace_trigger_value = ff_trace_trigger_value;
	//	disk_if: SEQ と BUSY を照合する。disk_if 側も同じ条件で受理するので、応答の 00h/01h と一致する
	assign w_disk_seq_ok = disk_req && (disk_seq == ff_disk_arg_seq);
	assign disk_buf_address = ff_disk_index;
	assign disk_buf_write = reset_n && !spi_cs_n && !ff_spi_cs_n && ff_state == ST_DISK_WR_DATA && spi_rdata_en;
	assign disk_buf_wdata = spi_rdata;
	assign disk_buf_seq = ff_disk_arg_seq;
	assign disk_done = reset_n && !spi_cs_n && !ff_spi_cs_n && ff_state == ST_DISK_RESULT && spi_rdata_en;
	assign disk_done_seq = ff_disk_arg_seq;
	assign disk_done_result = spi_rdata;
	assign disk_media_set = reset_n && !spi_cs_n && !ff_spi_cs_n && ff_state == ST_DISK_MEDIA && spi_rdata_en;
	assign disk_media_value = spi_rdata;
	reg		[15:0]	ff_bus_address;
	reg		[7:0]	ff_bus_wdata;
	reg				ff_bus_io;
	reg				ff_bus_write;
	reg				ff_bus_valid;
	reg				ff_msx_reset_n = 1'b0;
	reg				ff_msx_pause;
	reg				ff_bootrom_en;
	reg				ff_pico_change_target;
	reg				ff_pico_change_req;
	reg		[3:0]	ff_keyboard_matrix_row;
	reg		[7:0]	ff_keyboard_matrix;
	reg		[3:0]	ff_keyboard_output_row;
	reg		[7:0]	ff_keyboard_output_data;
	reg				ff_keyboard_matrix_valid;
	reg				ff_keyboard_update_toggle;
	reg				ff_keyboard_update_toggle_d;
	reg		[7:0]	ff_keyboard_update_count;
	reg		[255:0]	ff_debug_signal;
	reg		[5:0]	ff_debug_byte_index;
	reg		[223:0]	ff_performance_signal;
	reg		[4:0]	ff_performance_byte_index;

	reg		[19:0]	ff_flashrom_address;
	reg				ff_flashrom_access;
	reg				ff_slot_wait_n;
	reg				ff_spi_intr_req;
	assign vdp_log_read_request = reset_n & ~spi_cs_n & ~ff_spi_cs_n & (ff_state == ST_LOG_REQUEST);
	assign vdp_log_consume = reset_n & ~spi_cs_n & ~ff_spi_cs_n & (ff_state == ST_LOG_PC_H) & ~ff_spi_valid & spi_ready;

	always @( posedge clk ) begin
		if( !reset_n ) begin
			ff_spi_cs_n_pre <= 1'b1;
			ff_spi_cs_n     <= 1'b1;
		end
		else begin
			ff_spi_cs_n_pre <= spi_cs_n;
			ff_spi_cs_n     <= ff_spi_cs_n_pre;
		end
	end

	always @( posedge clk ) begin
		if( !reset_n ) begin
			ff_slot_wait_n <= 1'b1;
		end
		else begin
			ff_slot_wait_n <= slot_wait_n;
		end
	end

	// ---------------------------------------------------------
	//	State machine
	// ---------------------------------------------------------
	always @( posedge clk ) begin
		if( !reset_n ) begin
			ff_state					<= ST_IDLE;
			ff_slot1_rom_mode			<= 2'b00;
			ff_internal_soft			<= 1'b0;
			ff_bus_address				<= 16'd0;
			ff_bus_wdata				<= 8'd0;
			ff_bus_io					<= 1'b0;
			ff_bus_write				<= 1'b0;
			ff_bus_valid				<= 1'b0;
			ff_spi_wdata				<= SPI_RX_WDATA;
			ff_spi_write				<= 1'b0;
			ff_spi_valid				<= 1'b0;
			ff_msx_reset_n				<= 1'b0;
			ff_msx_pause				<= 1'b0;
			ff_spi_intr_req				<= 1'b0;
			ff_bootrom_en				<= 1'b1;
			ff_pico_change_target		<= 1'b1;
			ff_pico_change_req			<= 1'b0;
			ff_keyboard_matrix_row		<= 4'd0;
			ff_keyboard_matrix			<= 8'hFF;
			ff_keyboard_output_row		<= 4'd0;
			ff_keyboard_output_data		<= 8'hFF;
			ff_keyboard_update_toggle	<= 1'b0;
			ff_keyboard_update_count	<= 8'd0;
			ff_debug_signal				<= 256'd0;
			ff_performance_signal		<= 224'd0;
			ff_performance_byte_index	<= 5'd0;
			ff_flashrom_address			<= 20'd0;
			ff_flashrom_access			<= 1'b0;
			ff_debug_byte_index			<= 5'd0;
			ff_log_remaining <= 12'd0;
			ff_log_data <= 8'd0;
			ff_log_pc <= 16'd0;
			ff_log_active <= 1'b0;
			ff_srom_operation <= 2'd0;
			ff_srom_address <= 24'd0;
			ff_srom_length <= 9'd0;
			ff_srom_index <= 8'd0;
			ff_srom_delay <= 2'd0;
			ff_srom_rejection <= 8'd0;
			ff_trace_read <= 1'b0;
			ff_trace_arg0 <= 8'd0;
			ff_trace_read_index <= 10'd0;
			ff_trace_control <= 8'h02;
			ff_trace_trigger_value <= 8'h22;
			ff_trace_control_toggle <= 1'b0;
			ff_trace_wait <= 3'd0;
			ff_trace_signal <= 128'd0;
			ff_trace_byte_index <= 5'd0;
			ff_disk_op <= 8'd0;
			ff_disk_arg_seq <= 8'd0;
			ff_disk_index <= 9'd0;
			ff_disk_info_index <= 4'd0;
			ff_disk_info <= 72'd0;
			ff_disk_delay <= 2'd0;
		end
		//	spi_cs_n解除は異常時のリカバリを兼ねるため、どのステートより優先して ST_IDLE へ戻す
		else if( ff_spi_cs_n ) begin
			ff_log_active <= 1'b0;
			ff_state					<= ST_IDLE;
			ff_spi_valid				<= 1'b0;
			ff_bus_valid				<= 1'b0;
			ff_flashrom_access			<= 1'b0;
			ff_spi_intr_req				<= 1'b0;
		end
		else if( ff_state == ST_SEND ) begin
			if( ff_spi_valid && spi_ready ) begin
				ff_spi_valid			<= 1'b0;
				ff_spi_write			<= 1'b0;
				ff_state				<= ST_COMMAND;
				ff_spi_wdata			<= SPI_RX_WDATA;
				ff_spi_valid			<= 1'b1;
				ff_spi_write			<= 1'b0;
			end
		end
		else if( ff_state == ST_DO ) begin
			if( bus_ready ) begin
				ff_bus_valid	<= 1'b0;
				if( ff_bus_write ) begin
					ff_state			<= ST_COMMAND;
					ff_spi_wdata		<= SPI_RX_WDATA;
					ff_spi_valid		<= 1'b1;
					ff_spi_write		<= 1'b0;
				end
				else begin
					ff_state			<= ST_WAIT_RDATA;
				end
			end
		end
		else if( ff_state == ST_WAIT_RDATA ) begin
			if( bus_rdata_en ) begin
				ff_state			<= ST_SEND;
				ff_spi_wdata		<= bus_rdata;
				ff_spi_valid		<= 1'b1;
				ff_spi_write		<= 1'b1;
			end
		end
		else if( ff_state == ST_BUS_OWNER_WAIT ) begin
			if( !ff_pico_change_target && !srom_status[0] && srom_status[7:1] == 7'd0 ) begin
				ff_pico_change_req <= 1'b1;
			end
			//	実際に s2026 側の cpu_sel[1] が切り替わるまで待ってから intr を上げる
			if( cpu_sel[1] == ff_pico_change_target ) begin
				ff_spi_intr_req		<= 1'b1;
				ff_pico_change_req	<= 1'b0;
				ff_state			<= ST_IDLE;
//				ff_spi_wdata		<= SPI_RX_WDATA;
//				ff_spi_valid		<= 1'b1;
//				ff_spi_write		<= 1'b1;
			end
		end
		else if( ff_spi_valid && !(ff_state == ST_KEYBOARD && spi_rdata_en) ) begin
			if( spi_ready ) begin
				ff_spi_valid	<= 1'b0;
			end
		end
		else begin
			case( ff_state )
			ST_IDLE: begin
				ff_state		<= ST_COMMAND;
				ff_spi_wdata	<= SPI_RX_WDATA;
				ff_spi_valid	<= 1'b1;
				ff_spi_write	<= 1'b0;
				ff_spi_intr_req	<= 1'b0;
			end
			// -------------------------------------------------
			// COMMAND:
			//   01h, io#, data                    ... I/O write
			//   02h, io#, (dummy byte)            ... I/O read (return data on dummy byte)
			//   03h, addr_l, addr_h, data         ... Memory write
			//   04h, addr_l, addr_h, (dummy byte) ... Memory read (return data on dummy byte)
			//   05h, (dummy byte)                 ... Busy check (bit0: bus busy, bit1: slot wait, bit2: SerialSRAM startup busy, bit3: DISK_REQ)
			//   06h                               ... MSX Hardware reset ON  (msx_reset_n = 0)
			//   07h                               ... MSX Hardware reset OFF (msx_reset_n = 1)
			//   08h                               ... MSX Hardware pause ON  (msx_pause = 1)
			//   09h                               ... MSX Hardware pause OFF (msx_pause = 0)
			//   0Ah, (dummy byte) x DEBUG_SIGNAL_BYTES ... Debug signal read (LSB first, last byte fixed 0xA5) without SPI interrupt
			//   0Bh                               ... MSX BootROM enable  (bootrom_en = 1)
			//   0Ch                               ... MSX BootROM disable (bootrom_en = 0)
			//   0Dh, addr_l, addr_m, addr_h, data  ... FlashROM write
			//   0Eh, addr_l, addr_m, addr_h, dummy ... FlashROM read
			//   0Fh, dummy x PERF_SIGNAL_BYTES   ... R800 performance snapshot, A5h marker
			//   10h, owner                         ... Bus owner select (0: CPU, 1: SPI/Pico)
			//   11h, matrix[0..11]                 ... Keyboard matrix update (1st response bit4: DISK_REQ)
			//   1Ah, idx_l, idx_h, dummy x TRACE_SIGNAL_BYTES ... Slot trace read (after spi_intr, last byte 0xA5)
			//   1Bh, control, trigger_value        ... Slot trace control (spi_intr on completion)
			//   20h, dummy x 9                     ... Disk request info (status, seq, cmd, drive, media, sector[31:0] LE)
			//   21h, seq, dummy(ack), dummy x 512  ... Disk buffer read  (ack 00h: accepted / 01h: rejected, data only when accepted)
			//   22h, seq, dummy(ack), data x 512   ... Disk buffer write (ack 00h: accepted / 01h: rejected, data only when accepted)
			//   23h, seq, result, dummy(ack)       ... Disk request done (result bit7: ERROR, bit6-0: ERRCODE)
			//   24h, media_state                   ... Disk media state (bit0: READY, bit1: WPROT, bit7: set CHANGED, spi_intr on completion)
			//   25h, switch                        ... Internal software switch SSW2 (bit0: 1 = ON, spi_intr on completion)
			//   FFh                               ... presence check
			ST_COMMAND: begin
				if( spi_rdata_en ) begin
					case( spi_rdata )
					8'h01: begin
						ff_state			<= ST_ADDRESS;
						ff_bus_io			<= 1'b1;
						ff_bus_write		<= 1'b1;
						ff_flashrom_access	<= 1'b0;
						ff_spi_valid		<= 1'b1;
						ff_spi_write		<= 1'b0;
					end
					8'h02: begin
						ff_state			<= ST_ADDRESS;
						ff_bus_io			<= 1'b1;
						ff_bus_write		<= 1'b0;
						ff_flashrom_access	<= 1'b0;
						ff_spi_valid		<= 1'b1;
						ff_spi_write		<= 1'b0;
					end
					8'h03: begin
						ff_state			<= ST_MEM_ADDR_L;
						ff_bus_io			<= 1'b0;
						ff_bus_write		<= 1'b1;
						ff_flashrom_access	<= 1'b0;
						ff_spi_valid		<= 1'b1;
						ff_spi_write		<= 1'b0;
					end
					8'h04: begin
						ff_state			<= ST_MEM_ADDR_L;
						ff_bus_io			<= 1'b0;
						ff_bus_write		<= 1'b0;
						ff_flashrom_access	<= 1'b0;
						ff_spi_valid		<= 1'b1;
						ff_spi_write		<= 1'b0;
					end
					8'h05: begin
						//	busy check --> respond immediately, no bus access involved
						ff_state			<= ST_SEND;
						ff_bus_write		<= 1'b1;		//	spi_intr は出さない
						ff_spi_wdata		<= { 4'd0, disk_req, ssram_startup_busy, ~ff_slot_wait_n, ff_bus_valid };
						ff_spi_valid		<= 1'b1;
						ff_spi_write		<= 1'b1;
					end
					8'h06: begin
						ff_msx_reset_n		<= 1'b0;
						ff_bus_write		<= 1'b1;		//	spi_intr は出さない
						ff_state			<= ST_COMMAND;
						ff_spi_wdata		<= SPI_RX_WDATA;
						ff_spi_valid		<= 1'b1;
						ff_spi_write		<= 1'b0;
					end
					8'h07: begin
						ff_msx_reset_n		<= 1'b1;
						ff_bus_write		<= 1'b1;		//	spi_intr は出さない
						ff_state			<= ST_COMMAND;
						ff_spi_wdata		<= SPI_RX_WDATA;
						ff_spi_valid		<= 1'b1;
						ff_spi_write		<= 1'b0;
						ff_bus_write		<= 1'b1;
					end
					8'h08: begin
						ff_msx_pause		<= 1'b1;
						ff_bus_write		<= 1'b1;		//	spi_intr は出さない
						ff_state			<= ST_COMMAND;
						ff_spi_wdata		<= SPI_RX_WDATA;
						ff_spi_valid		<= 1'b1;
						ff_spi_write		<= 1'b0;
					end
					8'h09: begin
						ff_msx_pause		<= 1'b0;
						ff_bus_write		<= 1'b1;		//	spi_intr は出さない
						ff_state			<= ST_COMMAND;
						ff_spi_wdata		<= SPI_RX_WDATA;
						ff_spi_valid		<= 1'b1;
						ff_spi_write		<= 1'b0;
						ff_bus_write		<= 1'b1;
					end
					8'h0a: begin
						ff_state			<= ST_DEBUG_H;
						ff_bus_write		<= 1'b1;		//	spi_intr は出さない
						ff_debug_signal		<= debug_signal;
						ff_spi_wdata		<= debug_signal[7:0];
						ff_debug_byte_index <= 6'd1;
						ff_spi_valid		<= 1'b1;
						ff_spi_write		<= 1'b1;
					end
					8'h0b: begin
						ff_bus_write		<= 1'b1;		//	spi_intr は出さない
						ff_bootrom_en		<= 1'b1;
						ff_state			<= ST_COMMAND;
						ff_spi_wdata		<= SPI_RX_WDATA;
						ff_spi_valid		<= 1'b1;
						ff_spi_write		<= 1'b0;
					end
					8'h0c: begin
						ff_bus_write		<= 1'b1;		//	spi_intr は出さない
						ff_bootrom_en		<= 1'b0;
						ff_state			<= ST_COMMAND;
						ff_spi_wdata		<= SPI_RX_WDATA;
						ff_spi_valid		<= 1'b1;
						ff_spi_write		<= 1'b0;
					end
					8'h0d: begin
						ff_bus_write		<= 1'b1;		//	spi_intr は出さない
						ff_state			<= ST_FLASH_ADDR_L;
						ff_bus_io			<= 1'b0;
						ff_flashrom_access	<= 1'b1;
						ff_spi_valid		<= 1'b1;
						ff_spi_write		<= 1'b0;
					end
					8'h0e: begin
						ff_bus_write		<= 1'b0;		//	spi_intr は 送信準備完了
						ff_state			<= ST_FLASH_ADDR_L;
						ff_bus_io			<= 1'b0;
						ff_flashrom_access	<= 1'b1;
						ff_spi_valid		<= 1'b1;
						ff_spi_write		<= 1'b0;
					end
					8'h0f: begin
						ff_bus_write			<= 1'b1;		//	SPI interruptは出さない
						ff_performance_signal <= performance_signal;
						ff_performance_byte_index <= 5'd1;
						ff_spi_wdata			<= performance_signal[7:0];
						ff_spi_valid			<= 1'b1;
						ff_spi_write			<= 1'b1;
						ff_state				<= ST_PERF_H;
					end
					8'h10: begin
						ff_bus_write		<= 1'b1;		//	spi_intr は出さない
						ff_state			<= ST_BUS_OWNER;
						ff_spi_valid		<= 1'b1;
						ff_spi_write		<= 1'b0;
					end
					8'h11: begin
						ff_bus_write			<= 1'b0;		//	spi_intr は 送信準備完了
						ff_state				<= ST_KEYBOARD_SEND;
						ff_spi_wdata			<= { 3'd0, disk_req, r800_led, kana_led, caps_led, pause_led };
						ff_spi_valid			<= 1'b1;
						ff_spi_write			<= 1'b1;
						ff_keyboard_matrix_row	<= 4'd0;
					end
					8'h12: begin
						ff_log_active <= 1'b1;
						ff_bus_write <= 1'b1;
						ff_log_remaining <= vdp_log_count;
						ff_spi_wdata <= vdp_log_count[7:0];
						ff_state <= ST_LOG_COUNT_H;
						ff_spi_valid <= 1'b1;
						ff_spi_write <= 1'b1;
					end
					8'h15, 8'h16: begin
						ff_srom_rejection <= !cpu_sel[1] ? 8'd2 : srom_status[0] ? 8'd6 : 8'd0;
						ff_bus_write <= 1'b0;
						ff_srom_operation <= spi_rdata == 8'h15 ? 2'd1 : 2'd2;
						ff_srom_index <= 8'd0;
						ff_srom_length <= 9'd256;
						ff_state <= ST_SROM_ADDR_L;
						ff_spi_valid <= 1'b1;
						ff_spi_write <= 1'b0;
					end
					8'h17: begin
						ff_srom_rejection <= !cpu_sel[1] ? 8'd2 : srom_status[0] ? 8'd6 : 8'd0;
						ff_bus_write <= 1'b0;
						ff_srom_operation <= 2'd3;
						ff_state <= ST_SROM_ADDR_L;
						ff_spi_valid <= 1'b1;
						ff_spi_write <= 1'b0;
					end
					8'h18: begin
						ff_bus_write <= 1'b0;
						ff_spi_wdata <= srom_status;
						ff_spi_valid <= 1'b1;
						ff_spi_write <= 1'b1;
						ff_state <= ST_SEND;
					end
					8'h19: begin
						ff_bus_write <= 1'b1;
						ff_state <= ST_SLOT1_ROM_MODE;
						ff_spi_valid <= 1'b1;
						ff_spi_write <= 1'b0;
					end
					8'h1a, 8'h1b: begin
						//	1Ah: 送信準備完了で spi_intr, 1Bh: 制御完了で spi_intr
						ff_bus_write <= (spi_rdata == 8'h1b);
						ff_trace_read <= (spi_rdata == 8'h1a);
						ff_state <= ST_TRACE_ARG0;
						ff_spi_valid <= 1'b1;
						ff_spi_write <= 1'b0;
					end
					8'h20: begin
						//	要求内容のスナップショットを 9byte 送る (byte 毎に spi_intr)
						ff_log_active <= 1'b1;
						ff_bus_write <= 1'b0;
						ff_disk_info <= { disk_sector, disk_media, disk_drive, disk_cmd, disk_seq, disk_status };
						ff_disk_info_index <= 4'd1;
						ff_spi_wdata <= disk_status;
						ff_spi_valid <= 1'b1;
						ff_spi_write <= 1'b1;
						ff_state <= ST_DISK_INFO;
					end
					8'h21, 8'h22, 8'h23: begin
						ff_log_active <= 1'b1;
						ff_bus_write <= 1'b0;
						ff_disk_op <= spi_rdata;
						ff_state <= ST_DISK_SEQ;
						ff_spi_valid <= 1'b1;
						ff_spi_write <= 1'b0;
					end
					8'h24: begin
						ff_bus_write <= 1'b1;
						ff_state <= ST_DISK_MEDIA;
						ff_spi_valid <= 1'b1;
						ff_spi_write <= 1'b0;
					end
					8'h25: begin
						//	内蔵ソフトスイッチ (SSW2) の設定。引数 bit0 = 1: ON
						ff_bus_write <= 1'b1;
						ff_state <= ST_INTERNAL_SOFT;
						ff_spi_valid <= 1'b1;
						ff_spi_write <= 1'b0;
					end
					8'hff: begin
						//	presence check --> just keep receiving the next command
						ff_bus_write		<= 1'b1;		//	spi_intr は出さない
						ff_state			<= ST_COMMAND;
						ff_spi_wdata		<= SPI_RX_WDATA;
						ff_spi_valid		<= 1'b1;
						ff_spi_write		<= 1'b0;
					end
					default: begin
						// unknown command --> ignore
					end
					endcase
				end
				else begin
					//	hold
				end
			end
			ST_ADDRESS: begin
				if( spi_rdata_en ) begin
					ff_bus_address			<= { 8'd0, spi_rdata };
					if( ff_bus_write ) begin
						ff_state			<= ST_WDATA;
						ff_spi_valid		<= 1'b1;
						ff_spi_write		<= 1'b0;
					end
					else begin
						ff_state			<= ST_DO;
						ff_bus_valid		<= 1'b1;
					end
				end
			end
			ST_MEM_ADDR_L: begin
				if( spi_rdata_en ) begin
					ff_bus_address[7:0]	<= spi_rdata;
					ff_state				<= ST_MEM_ADDR_H;
					ff_spi_valid			<= 1'b1;
					ff_spi_write			<= 1'b0;
				end
			end
			ST_MEM_ADDR_H: begin
				if( spi_rdata_en ) begin
					ff_bus_address[15:8]	<= spi_rdata;
					if( ff_bus_write ) begin
						ff_state			<= ST_WDATA;
						ff_spi_valid		<= 1'b1;
						ff_spi_write		<= 1'b0;
					end
					else begin
						ff_state			<= ST_DO;
						ff_bus_valid		<= 1'b1;
					end
				end
			end
			ST_FLASH_ADDR_L: begin
				if( spi_rdata_en ) begin
					ff_bus_address[7:0]		<= spi_rdata;
					ff_flashrom_address[7:0]	<= spi_rdata;
					ff_state				<= ST_FLASH_ADDR_M;
					ff_spi_valid			<= 1'b1;
					ff_spi_write			<= 1'b0;
				end
			end
			ST_FLASH_ADDR_M: begin
				if( spi_rdata_en ) begin
					ff_bus_address[15:8]		<= spi_rdata;
					ff_flashrom_address[15:8]	<= spi_rdata;
					ff_state				<= ST_FLASH_ADDR_H;
					ff_spi_valid			<= 1'b1;
					ff_spi_write			<= 1'b0;
				end
			end
			ST_FLASH_ADDR_H: begin
				if( spi_rdata_en ) begin
					ff_flashrom_address[19:16]	<= spi_rdata[3:0];
					if( ff_bus_write ) begin
						ff_state			<= ST_WDATA;
						ff_spi_valid		<= 1'b1;
						ff_spi_write		<= 1'b0;
					end
					else begin
						ff_state			<= ST_DO;
						ff_bus_valid		<= 1'b1;
					end
				end
			end
			ST_BUS_OWNER: begin
				if( spi_rdata_en ) begin
					//	コマンドのowner bitは(0:CPU, 1:SPI/Pico)なので、pico_change_target(1:Pico)へは反転して格納する
					ff_pico_change_target	<= spi_rdata[0];
					ff_pico_change_req <= spi_rdata[0] || (!srom_status[0] && srom_status[7:1] == 7'd0);
					ff_state				<= ST_BUS_OWNER_WAIT;
				end
			end
			ST_SLOT1_ROM_MODE: begin
				if( spi_rdata_en ) begin
					ff_slot1_rom_mode <= spi_rdata[0] ? spi_rdata[1:0] : 2'b00;
					ff_spi_intr_req <= 1'b1;
					ff_state <= ST_IDLE;
				end
			end
			ST_TRACE_ARG0: begin
				if( spi_rdata_en ) begin
					ff_trace_arg0 <= spi_rdata;
					ff_state <= ST_TRACE_ARG1;
					ff_spi_valid <= 1'b1;
					ff_spi_write <= 1'b0;
				end
			end
			ST_TRACE_ARG1: begin
				if( spi_rdata_en ) begin
					if( ff_trace_read ) begin
						ff_trace_read_index <= { spi_rdata[1:0], ff_trace_arg0 };
						ff_trace_wait <= 3'd7;
						ff_state <= ST_TRACE_WAIT;
					end
					else begin
						ff_trace_control <= ff_trace_arg0;
						ff_trace_trigger_value <= spi_rdata;
						ff_trace_control_toggle <= ~ff_trace_control_toggle;
						ff_spi_intr_req <= 1'b1;
						ff_state <= ST_IDLE;
					end
				end
			end
			ST_TRACE_WAIT: begin
				//	slot_trace の BSRAM 読み出しレイテンシ待ち
				if( ff_trace_wait == 3'd0 ) begin
					ff_trace_signal <= slot_trace_signal;
					ff_spi_wdata <= slot_trace_signal[7:0];
					ff_trace_byte_index <= 5'd1;
					ff_spi_valid <= 1'b1;
					ff_spi_write <= 1'b1;
					ff_state <= ST_TRACE_H;
				end
				else begin
					ff_trace_wait <= ff_trace_wait - 3'd1;
				end
			end
			ST_TRACE_H: begin
				if( spi_ready ) begin
					if( ff_trace_byte_index == (TRACE_SIGNAL_BYTES - 5'd1) ) begin
						ff_spi_wdata <= DEBUG_SIGNAL_PATTERN;
						ff_state <= ST_SEND;
					end
					else begin
						ff_spi_wdata <= ff_trace_signal[ff_trace_byte_index * 8 +: 8];
						ff_trace_byte_index <= ff_trace_byte_index + 5'd1;
					end
					ff_spi_valid <= 1'b1;
					ff_spi_write <= 1'b1;
				end
			end
			ST_SROM_ADDR_L: begin
				if( spi_rdata_en ) begin
					ff_srom_address[7:0] <= spi_rdata;
					ff_state <= ST_SROM_ADDR_M;
					ff_spi_valid <= 1'b1;
					ff_spi_write <= 1'b0;
				end
			end
			ST_SROM_ADDR_M: begin
				if( spi_rdata_en ) begin
					ff_srom_address[15:8] <= spi_rdata;
					ff_state <= ST_SROM_ADDR_H;
					ff_spi_valid <= 1'b1;
					ff_spi_write <= 1'b0;
				end
			end
			ST_SROM_ADDR_H: begin
				if( spi_rdata_en ) begin
					ff_srom_address[23:16] <= spi_rdata;
					if( ff_srom_operation == 2'd3 ) begin
						ff_state <= ST_SROM_LAUNCH;
					end
					else begin
						ff_state <= ff_srom_operation == 2'd1 ? ST_SROM_LENGTH : ST_SROM_DATA;
						ff_spi_valid <= 1'b1;
						ff_spi_write <= 1'b0;
					end
				end
			end
			ST_SROM_LENGTH: begin
				if( spi_rdata_en ) begin
					ff_srom_length <= {1'b0, spi_rdata} + 9'd1;
					ff_state <= ST_SROM_LAUNCH;
				end
			end
			ST_SROM_DATA: begin
				if( spi_rdata_en ) begin
					if( ff_srom_index == 8'hFF ) begin
						ff_state <= ST_SROM_LAUNCH;
					end
					else begin
						ff_srom_index <= ff_srom_index + 8'd1;
						ff_spi_valid <= 1'b1;
						ff_spi_write <= 1'b0;
					end
				end
			end
			ST_SROM_LAUNCH: begin
				ff_srom_delay <= 2'd0;
				if( ff_srom_rejection != 8'd0 ) begin
					ff_spi_wdata <= ff_srom_rejection;
					ff_spi_valid <= 1'b1;
					ff_spi_write <= 1'b1;
					ff_state <= ST_SEND;
				end
				else begin
					ff_state <= ST_SROM_ACCEPT;
				end
			end
			ST_SROM_ACCEPT: begin
				ff_srom_delay <= ff_srom_delay + 2'd1;
				if( ff_srom_delay == 2'd2 ) begin
					if( ff_srom_operation == 2'd1 && srom_status == 8'd1 ) begin
						ff_state <= ST_SROM_WAIT;
					end
					else begin
						ff_spi_wdata <= srom_status;
						ff_spi_valid <= 1'b1;
						ff_spi_write <= 1'b1;
						ff_state <= ST_SEND;
					end
				end
			end
			ST_SROM_WAIT: begin
				if( srom_done ) begin
					ff_spi_wdata <= srom_status;
					ff_spi_valid <= 1'b1;
					ff_spi_write <= 1'b1;
					ff_srom_index <= 8'd0;
					ff_log_active <= 1'b1;
					ff_state <= srom_status == 8'd0 ? ST_SROM_PAYLOAD : ST_SEND;
				end
			end
			ST_SROM_PAYLOAD: begin
				if( spi_ready ) begin
					ff_spi_wdata <= srom_buffer_rdata;
					ff_spi_valid <= 1'b1;
					ff_spi_write <= 1'b1;
					if( {1'b0, ff_srom_index} + 9'd1 == ff_srom_length ) begin
						ff_state <= ST_SEND;
					end
					else begin
						ff_srom_index <= ff_srom_index + 8'd1;
						ff_srom_delay <= 2'd0;
						ff_state <= ST_SROM_FETCH;
					end
				end
			end
			ST_SROM_FETCH: begin
				ff_srom_delay <= ff_srom_delay + 2'd1;
				if( ff_srom_delay == 2'd2 ) begin
					ff_state <= ST_SROM_PAYLOAD;
				end
			end
			ST_DISK_INFO: begin
				if( spi_ready ) begin
					ff_spi_wdata <= ff_disk_info[ff_disk_info_index * 8 +: 8];
					ff_spi_valid <= 1'b1;
					ff_spi_write <= 1'b1;
					if( ff_disk_info_index == (DISK_INFO_BYTES - 4'd1) ) begin
						ff_state <= ST_SEND;
					end
					else begin
						ff_disk_info_index <= ff_disk_info_index + 4'd1;
					end
				end
			end
			ST_DISK_SEQ: begin
				if( spi_rdata_en ) begin
					ff_disk_arg_seq <= spi_rdata;
					if( ff_disk_op == 8'h21 ) begin
						ff_state <= ST_DISK_RD_ACK;
					end
					else if( ff_disk_op == 8'h22 ) begin
						ff_state <= ST_DISK_WR_ACK;
					end
					else begin
						ff_state <= ST_DISK_RESULT;
						ff_spi_valid <= 1'b1;
						ff_spi_write <= 1'b0;
					end
				end
			end
			ST_DISK_RD_ACK: begin
				ff_spi_wdata <= w_disk_seq_ok ? 8'h00 : 8'h01;
				ff_spi_valid <= 1'b1;
				ff_spi_write <= 1'b1;
				ff_disk_index <= 9'd0;
				ff_disk_delay <= 2'd0;
				ff_state <= w_disk_seq_ok ? ST_DISK_RD_FETCH : ST_SEND;
			end
			ST_DISK_RD_FETCH: begin
				//	disk_if のバッファ(同期読み出し)のレイテンシ待ち
				ff_disk_delay <= ff_disk_delay + 2'd1;
				if( ff_disk_delay == 2'd2 ) begin
					ff_state <= ST_DISK_RD_PAYLOAD;
				end
			end
			ST_DISK_RD_PAYLOAD: begin
				if( spi_ready ) begin
					ff_spi_wdata <= disk_buf_rdata;
					ff_spi_valid <= 1'b1;
					ff_spi_write <= 1'b1;
					if( ff_disk_index == 9'd511 ) begin
						ff_state <= ST_SEND;
					end
					else begin
						ff_disk_index <= ff_disk_index + 9'd1;
						ff_disk_delay <= 2'd0;
						ff_state <= ST_DISK_RD_FETCH;
					end
				end
			end
			ST_DISK_WR_ACK: begin
				ff_spi_wdata <= w_disk_seq_ok ? 8'h00 : 8'h01;
				ff_spi_valid <= 1'b1;
				ff_spi_write <= 1'b1;
				ff_disk_index <= 9'd0;
				ff_state <= w_disk_seq_ok ? ST_DISK_WR_DATA : ST_SEND;
			end
			ST_DISK_WR_DATA: begin
				if( spi_rdata_en ) begin
					//	disk_buf_write は組み合わせ回路でこのサイクルに出る
					if( ff_disk_index == 9'd511 ) begin
						ff_state <= ST_COMMAND;
					end
					else begin
						ff_disk_index <= ff_disk_index + 9'd1;
					end
					ff_spi_wdata <= SPI_RX_WDATA;
					ff_spi_valid <= 1'b1;
					ff_spi_write <= 1'b0;
				end
				else if( spi_ready ) begin
					//	ACK 送信完了 --> 最初の受信を設定
					ff_spi_wdata <= SPI_RX_WDATA;
					ff_spi_valid <= 1'b1;
					ff_spi_write <= 1'b0;
				end
			end
			ST_DISK_RESULT: begin
				if( spi_rdata_en ) begin
					//	disk_done は組み合わせ回路でこのサイクルに出る。disk_if も同じ条件で受理する
					ff_spi_wdata <= w_disk_seq_ok ? 8'h00 : 8'h01;
					ff_spi_valid <= 1'b1;
					ff_spi_write <= 1'b1;
					ff_state <= ST_SEND;
				end
			end
			ST_DISK_MEDIA: begin
				if( spi_rdata_en ) begin
					ff_spi_intr_req <= 1'b1;
					ff_state <= ST_IDLE;
				end
			end
			ST_INTERNAL_SOFT: begin
				if( spi_rdata_en ) begin
					ff_internal_soft <= spi_rdata[0];
					ff_spi_intr_req <= 1'b1;
					ff_state <= ST_IDLE;
				end
			end
			ST_DEBUG_H: begin
				if( spi_ready ) begin
					//	byte_index(1..DEBUG_SIGNAL_BYTES-1)を順番に送信し、最後のbyteでST_SENDへ抜ける
					//	最終byteはff_debug_signal範囲外なので固定パターンを送る(通信経路そのものの確認用)
					if( ff_debug_byte_index == (DEBUG_SIGNAL_BYTES - 6'd1) ) begin
						ff_spi_wdata	<= DEBUG_SIGNAL_PATTERN;
						ff_state	<= ST_SEND;
					end
					else begin
						ff_spi_wdata	<= ff_debug_signal[ ff_debug_byte_index * 8 +: 8 ];
						ff_debug_byte_index <= ff_debug_byte_index + 6'd1;
					end
					ff_spi_valid	<= 1'b1;
					ff_spi_write	<= 1'b1;
				end
			end
			ST_PERF_H: begin
				if( spi_ready ) begin
					if( ff_performance_byte_index == (PERF_SIGNAL_BYTES - 6'd1) ) begin
						ff_spi_wdata <= DEBUG_SIGNAL_PATTERN;
						ff_state <= ST_SEND;
					end
					else begin
						ff_spi_wdata <= ff_performance_signal[ff_performance_byte_index * 8 +: 8];
						ff_performance_byte_index <= ff_performance_byte_index + 5'd1;
					end
					ff_spi_valid <= 1'b1;
					ff_spi_write <= 1'b1;
				end
			end
			ST_LOG_COUNT_H: begin
				if( spi_ready ) begin
					ff_spi_wdata <= {4'd0, ff_log_remaining[11:8]};
					ff_spi_valid <= 1'b1;
					ff_spi_write <= 1'b1;
					ff_state <= ST_LOG_START;
				end
			end
			ST_LOG_START: begin
				if( spi_ready ) begin
					if( ff_log_remaining == 12'd0 ) begin
						ff_state <= ST_COMMAND;
						ff_spi_wdata <= SPI_RX_WDATA;
						ff_spi_valid <= 1'b1;
						ff_spi_write <= 1'b0;
					end
					else begin
						ff_state <= ST_LOG_REQUEST;
					end
				end
			end
			ST_LOG_REQUEST: begin
				ff_state <= ST_LOG_WAIT;
			end
			ST_LOG_WAIT: begin
				if( vdp_log_read_valid ) begin
					ff_log_data <= vdp_log_read_d;
					ff_log_pc <= vdp_log_read_pc;
					ff_spi_wdata <= vdp_log_read_a;
					ff_spi_valid <= 1'b1;
					ff_spi_write <= 1'b1;
					ff_state <= ST_LOG_A;
				end
			end
			ST_LOG_A: begin
				if( spi_ready ) begin
					ff_spi_wdata <= ff_log_data;
					ff_spi_valid <= 1'b1;
					ff_spi_write <= 1'b1;
					ff_state <= ST_LOG_D;
				end
			end
			ST_LOG_D: begin
				if( spi_ready ) begin
					ff_spi_wdata <= ff_log_pc[7:0];
					ff_spi_valid <= 1'b1;
					ff_spi_write <= 1'b1;
					ff_state <= ST_LOG_PC_L;
				end
			end
			ST_LOG_PC_L: begin
				if( spi_ready ) begin
					ff_spi_wdata <= ff_log_pc[15:8];
					ff_spi_valid <= 1'b1;
					ff_spi_write <= 1'b1;
					ff_state <= ST_LOG_PC_H;
				end
			end
			ST_LOG_PC_H: begin
				if( spi_ready ) begin
					ff_log_remaining <= ff_log_remaining - 12'd1;
					if( ff_log_remaining == 12'd1 ) begin
						ff_state <= ST_COMMAND;
						ff_spi_wdata <= SPI_RX_WDATA;
						ff_spi_valid <= 1'b1;
						ff_spi_write <= 1'b0;
					end
					else begin
						ff_state <= ST_LOG_REQUEST;
					end
				end
			end
			ST_KEYBOARD_SEND: begin
				if( spi_ready ) begin
					ff_state		<= ST_KEYBOARD;
					ff_spi_wdata	<= SPI_RX_WDATA;
					ff_spi_valid	<= 1'b1;
					ff_spi_write	<= 1'b0;
				end
			end
			ST_KEYBOARD: begin
				if( spi_rdata_en ) begin
					ff_keyboard_matrix		<= spi_rdata;
					ff_keyboard_output_row	<= ff_keyboard_matrix_row;
					ff_keyboard_output_data	<= spi_rdata;
					ff_keyboard_update_toggle	<= ~ff_keyboard_update_toggle;
					ff_keyboard_update_count	<= ff_keyboard_update_count + 8'd1;
					if( ff_keyboard_matrix_row == 4'd11 ) begin
						ff_state		<= ST_COMMAND;
					end
					else begin
						ff_keyboard_matrix_row	<= ff_keyboard_matrix_row + 4'd1;
					end
					ff_spi_wdata	<= SPI_RX_WDATA;
					ff_spi_valid	<= 1'b1;
					ff_spi_write	<= 1'b0;
				end
			end
			ST_WDATA: begin
				if( spi_rdata_en ) begin
					ff_bus_wdata	<= spi_rdata;
					ff_state		<= ST_DO;
					ff_bus_valid	<= 1'b1;
				end
			end
			default: begin
				// unknown state
				ff_state <= ST_COMMAND;
			end
			endcase
		end
	end

	always @( posedge clk ) begin
		if( !reset_n ) begin
			ff_keyboard_matrix_valid <= 1'b0;
			ff_keyboard_update_toggle_d <= 1'b0;
		end
		else begin
			ff_keyboard_matrix_valid <= ff_keyboard_update_toggle ^ ff_keyboard_update_toggle_d;
			ff_keyboard_update_toggle_d <= ff_keyboard_update_toggle;
		end
	end

	always @( posedge clk ) begin
		if( !reset_n ) begin
			ff_trace_control_toggle_d <= 1'b0;
		end
		else begin
			ff_trace_control_toggle_d <= ff_trace_control_toggle;
		end
	end

	// ---------------------------------------------------------
	// 	SPI interrupt control
	// 	Set when TX data is actually loaded to the SPI shifter
	// 	(first MISO bit is ready), clear only after spi_clk goes high.
	// ---------------------------------------------------------
	always @( posedge clk ) begin
		if( !reset_n ) begin
			ff_spi_tx_load_en_d1	<= 1'b0;
		end
		else if( ff_spi_cs_n ) begin
			ff_spi_tx_load_en_d1	<= 1'b0;
		end
		else begin
			ff_spi_tx_load_en_d1	<= spi_tx_load_en;
		end
	end

	always @( posedge clk ) begin
		if( !reset_n ) begin
			ff_spi_intr				<= 1'b0;
		end
		else if( ff_spi_cs_n ) begin
			ff_spi_intr				<= 1'b0;
		end
		else if( ff_spi_intr_req ) begin
			//	内部処理が完了したことを通知
			ff_spi_intr				<= 1'b1;
		end
		else if( ff_log_active ) begin
			if( ff_spi_tx_load_en_d1 ) begin
				ff_spi_intr <= 1'b1;
			end
			else if( spi_ready && !ff_spi_valid ) begin
				ff_spi_intr <= 1'b0;
			end
		end
		else if( ff_bus_write ) begin
			//	内部BUSへの書き込みの場合
			if( ff_bus_valid && bus_ready ) begin
				//	内部BUS への書き込みが受理されたところで Picoへ通知
				ff_spi_intr				<= 1'b1;
			end
		end
		else begin
			//	それ以外の場合
			if( ff_spi_tx_load_en_d1 ) begin
				//	送信準備完了（Pico にいつでも 1byte受信していいよ、と通知）
				ff_spi_intr				<= 1'b1;
			end
		end
	end

	// ---------------------------------------------------------
	//	SPI slave module for connect the micro controller.
	// ---------------------------------------------------------
	spi u_spi (
	.reset_n		( reset_n			),
	.clk			( clk				),
	.clk_serial		( clk_serial		),
	.spi_valid		( ff_spi_valid		),
	.spi_ready		( spi_ready			),
	.spi_write		( ff_spi_write		),
	.spi_wdata		( ff_spi_wdata		),
	.spi_rdata		( spi_rdata			),
	.spi_rdata_en	( spi_rdata_en		),
	.spi_tx_load_en	( spi_tx_load_en	),
	.spi_cs_n		( spi_cs_n			),
	.spi_clk		( spi_clk			),
	.spi_mosi		( spi_mosi			),
	.spi_miso		( spi_miso			)
	);

	//	CS=Low の間は応答の通知、CS=High の間は DISK_REQ (Pico はポーリングで要求を検知する)
	//	CS を High にした直後は ff_spi_cs_n が追いつくまで 0 にして、前の応答が残って見えないようにする
	assign spi_intr					= spi_cs_n ? (ff_spi_cs_n & disk_req) : ff_spi_intr;

	// ---------------------------------------------------------
	//	BUS access
	// ---------------------------------------------------------
	assign bus_io					= ff_bus_io;
	assign bus_write				= ff_bus_write;
	assign bus_address				= ff_flashrom_access ? ff_flashrom_address :{ 4'd0, ff_bus_address };
	assign bus_wdata				= ff_bus_wdata;
	assign bus_valid				= ff_bus_valid;
	assign bus_flash_en				= ff_flashrom_access;

	// ---------------------------------------------------------
	//	MSX Hardware control
	// ---------------------------------------------------------
	assign msx_reset_n				= ff_msx_reset_n;
	assign msx_pause				= ff_msx_pause;
	assign bootrom_en				= ff_bootrom_en;
	assign pico_change_req			= ff_pico_change_req;
	assign pico_change_target		= ff_pico_change_target;
	assign keyboard_matrix_row		= ff_keyboard_output_row;
	assign keyboard_matrix			= ff_keyboard_output_data;
	assign keyboard_matrix_valid	= ff_keyboard_matrix_valid;
	assign keyboard_update_count	= ff_keyboard_update_count;
endmodule
