`ifndef TIMEOUT_NS
`define TIMEOUT_NS 200_000_000
`endif
`timescale 1ns/1ps
// -----------------------------------------------------------------------------
//	test_010 : ROM disk read on the Z80 (SSRAM access vs aux burst)
//	  ROM0 : msxtr.rom with the boot code (rom0.asm) patched at 0000h
//	  SLOT#1 : cart.asm (physical cartridge model)
//	  Serial SRAM 600000h- is preloaded with the ROM disk pattern:
//	    byte i of sector s = i + s + (i >= 256 ? 80h : 0)
//	  The Z80 reads sectors through disk_if (DRIVE=1) and verifies them,
//	  touching SSRAM (fetch / stack / RAM) while the ROM engine is busy.
//	  F3h = A5h pass, 5Ah data fail, 5Bh RAM read-back fail
//	  Z80 SSRAM accesses that miss their bus deadline are reported.
// -----------------------------------------------------------------------------

module tb;
	reg				clk_28m = 1'b0;
	reg				clk_50m = 1'b0;
	reg				mcu_cs_n = 1'b1;
	reg				mcu_sclk = 1'b0;
	reg				mcu_mosi = 1'b0;
	wire			mcu_miso;
	wire			mcu_intr;
	wire	[3:0]	sram_sio;
	wire			sram_sclk;
	wire			sram_ce_n;
	wire	[15:0]	slot_a;
	wire	[18:13]	slot_ma;
	wire			slot_m1_n;
	wire			slot_oe_n;
	wire			slot_oe2_n;
	wire			slot_data_dir;
	wire			slot_rd_n;
	wire			slot_wr_n;
	wire			slot_merq_n;
	wire			slot_iorq_n;
	wire			slot_rfsh_n;
	wire			slot_rom0_ce_n;
	wire			slot_rom1_ce_n;
	wire			slot_reset_n;
	wire			slot_sltsl1_n;
	wire			slot_sltsl2_n;
	wire			slot_cs1_n;
	wire			slot_cs2_n;
	wire			slot_cs12_n;
	wire	[3:0]	flash_spi_io;
	tri		[7:0]	slot_d;
	tri		[7:0]	cartridge_d;

	reg		[7:0]	rom0 [0:524287];
	reg		[7:0]	rom1 [0:524287];
	reg		[7:0]	cart_bank [0:3];
	reg		[1:0]	previous_cpu_sel;
	reg		[7:0]	previous_f3;
	integer			index;
	integer			sector;

	wire	[18:0]	flash_address = { slot_ma, slot_a[12:0] };
	wire			rom0_drive = !slot_rom0_ce_n && !slot_rd_n;
	wire			rom1_drive = !slot_rom1_ce_n && !slot_rd_n;
	wire			cart_drive_raw = !slot_sltsl1_n && !slot_rd_n && slot_iorq_n && (!slot_cs1_n || !slot_cs2_n);
	wire			cart_drive;
	wire	[7:0]	cart_data_raw = rom1[{ cart_bank[{ slot_a[15], slot_a[13] }][5:0], slot_a[12:0] }];
	wire	[7:0]	cart_data;
	wire			forward_drive = !slot_oe_n && slot_data_dir;
	wire			reverse_drive = !slot_oe_n && !slot_data_dir;

	always #(1000.0 / 28.63636 / 2.0) clk_28m = ~clk_28m;
	always #10 clk_50m = ~clk_50m;

	assign slot_d = rom0_drive ? rom0[flash_address] : 8'hzz;
	assign slot_d = rom1_drive ? rom1[flash_address] : 8'hzz;
	assign #(80, 20) cart_drive = cart_drive_raw;
	assign #80 cart_data = cart_data_raw;
	assign cartridge_d = cart_drive ? cart_data : 8'hzz;
	assign cartridge_d = forward_drive ? slot_d : 8'hzz;
	assign slot_d = reverse_drive ? cartridge_d : 8'hzz;
	assign (weak0, weak1) cartridge_d = 8'hff;
	assign (weak0, weak1) slot_d = 8'hff;
	assign (weak0, weak1) flash_spi_io = 4'hf;

	//	ASCII8K bank registers of the physical cartridge (6000h/6800h/7000h/7800h)
	always @( posedge slot_wr_n ) begin
		if( !slot_sltsl1_n && slot_a[15:13] == 3'b011 ) begin
			cart_bank[slot_a[12:11]] <= cartridge_d;
		end
	end

	fpga_msxtr_cpu_stack2 u_dut (
		.clk_28m			( clk_28m			),
		.clk_50m			( clk_50m			),
		.mcu_cs_n			( mcu_cs_n			),
		.mcu_sclk			( mcu_sclk			),
		.mcu_mosi			( mcu_mosi			),
		.mcu_miso			( mcu_miso			),
		.mcu_intr			( mcu_intr			),
		.sram_ce_n			( sram_ce_n			),
		.sram_sclk			( sram_sclk			),
		.sram_sio			( sram_sio			),
		.slot_m1_n			( slot_m1_n			),
		.slot_oe_n			( slot_oe_n			),
		.slot_oe2_n			( slot_oe2_n		),
		.slot_sltsl1_n		( slot_sltsl1_n		),
		.slot_sltsl2_n		( slot_sltsl2_n		),
		.slot_clock_n		(					),
		.slot_cs1_n			( slot_cs1_n		),
		.slot_cs2_n			( slot_cs2_n		),
		.slot_cs12_n		( slot_cs12_n		),
		.slot_a				( slot_a			),
		.slot_ma			( slot_ma			),
		.slot_int_n			( 1'b1				),
		.slot_wait_n		( 1'b1				),
		.slot_reset_n		( slot_reset_n		),
		.slot_busdir		( 1'b1				),
		.slot_data_dir		( slot_data_dir		),
		.slot_wr_n			( slot_wr_n			),
		.slot_rd_n			( slot_rd_n			),
		.slot_rom0_ce_n		( slot_rom0_ce_n	),
		.slot_rom1_ce_n		( slot_rom1_ce_n	),
		.slot_rfsh_n		( slot_rfsh_n		),
		.slot_iorq_n		( slot_iorq_n		),
		.slot_merq_n		( slot_merq_n		),
		.slot_d				( slot_d			),
		.flash_spi_clk		(					),
		.flash_spi_cs_n		(					),
		.flash_spi_io		( flash_spi_io		),
		.uart_tx			(					),
		.uart_rx			( 1'b1				)
	);

	ssram_test_model u_sram (
		.sclk				( sram_sclk			),
		.cs_n				( sram_ce_n			),
		.sio				( sram_sio			)
	);

	task automatic spi_byte( input [7:0] value );
		integer bit_index;
		for( bit_index = 7; bit_index >= 0; bit_index = bit_index - 1 ) begin
			@( posedge u_dut.clk42m );
			mcu_mosi = value[bit_index];
			@( posedge u_dut.clk42m );
			mcu_sclk = 1'b1;
			@( posedge u_dut.clk42m );
			mcu_sclk = 1'b0;
		end
		repeat( 6 ) @( posedge u_dut.clk42m );
	endtask

	task automatic spi_command( input [7:0] command );
		@( posedge u_dut.clk42m );
		mcu_cs_n = 1'b0;
		repeat( 10 ) @( posedge u_dut.clk42m );
		spi_byte( command );
		repeat( 10 ) @( posedge u_dut.clk42m );
		mcu_cs_n = 1'b1;
		repeat( 10 ) @( posedge u_dut.clk42m );
	endtask

	task automatic spi_command2_intr( input [7:0] command, input [7:0] value );
		@( posedge u_dut.clk42m );
		mcu_cs_n = 1'b0;
		repeat( 10 ) @( posedge u_dut.clk42m );
		spi_byte( command );
		spi_byte( value );
		wait( mcu_intr === 1'b1 );
		mcu_cs_n = 1'b1;
		repeat( 10 ) @( posedge u_dut.clk42m );
	endtask

	always @( posedge u_dut.clk42m ) begin
		if( slot_reset_n ) begin
			if( previous_cpu_sel !== u_dut.w_cpu_sel ) begin
				$display( "[CPU_SEL] %0d -> %0d Z80_PC=%04h R800_PC=%04h at %0t",
					previous_cpu_sel, u_dut.w_cpu_sel, u_dut.w_z80_pc, u_dut.w_r800_pc, $time );
			end
			if( previous_f3 !== u_dut.w_debug_f3 ) begin
				$display( "[F3] %02h cpu_sel=%0d R800_PC=%04h at %0t",
					u_dut.w_debug_f3, u_dut.w_cpu_sel, u_dut.w_z80_pc, $time );
			end
		end
		previous_cpu_sel <= u_dut.w_cpu_sel;
		previous_f3 <= u_dut.w_debug_f3;
	end

	//	ROM disk engine activity
	always @( posedge u_dut.clk42m ) begin
		if( u_dut.u_dos_mapper.u_disk_if.w_cmd_write ) begin
			$display( "[DISK] CMD=%02h drive=%02h sector=%08h at %0t",
				u_dut.u_dos_mapper.u_disk_if.bus_wdata, u_dut.u_dos_mapper.u_disk_if.ff_drive,
				u_dut.u_dos_mapper.u_disk_if.ff_sector, $time );
		end
		if( u_dut.w_romdisk_done ) begin
			$display( "[AUX] address=%06h data=%016h at %0t", u_dut.w_romdisk_address, u_dut.w_romdisk_rdata, $time );
		end
	end

	//	Z80 SSRAM accesses that miss the CZ80 bus deadline
	//	read : the wait for bus_rdata_en ends without it (slot_d is latched instead)
	//	write: bus_valid drops without bus_ready (the write is lost)
	reg				ff_z80_ssram = 1'b0;
	reg		[15:0]	ff_z80_address;
	reg				ff_prev_wait = 1'b0;
	reg				ff_prev_valid = 1'b0;
	reg				ff_prev_write = 1'b0;
	reg				ff_prev_rdata_en = 1'b0;
	reg				ff_prev_ready = 1'b0;
	integer			z80_ssram_reads;
	integer			z80_ssram_writes;
	integer			z80_read_timeouts;
	integer			z80_write_drops;
	integer			aux_bursts;

	always @( posedge u_dut.clk42m ) begin
		ff_prev_wait	<= u_dut.u_z80.ff_wait_bus_rdata_en;
		ff_prev_valid	<= u_dut.u_z80.ff_bus_valid;
		ff_prev_write	<= u_dut.u_z80.ff_bus_write && !u_dut.u_z80.ff_bus_io;
		ff_prev_rdata_en	<= u_dut.w_z80_bus_rdata_en;
		ff_prev_ready	<= u_dut.w_z80_bus_ready;
		if( u_dut.w_cpu_sel == 2'd0 ) begin
			if( u_dut.u_z80.ff_bus_valid && !ff_prev_valid ) begin
				ff_z80_ssram	<= u_dut.w_device_ssram_active && !u_dut.w_device_io;
				ff_z80_address	<= u_dut.w_z80_bus_address;
			end
			if( ff_z80_ssram && ff_prev_wait && !u_dut.u_z80.ff_wait_bus_rdata_en ) begin
				if( ff_prev_rdata_en ) begin
					z80_ssram_reads = z80_ssram_reads + 1;
				end
				else begin
					z80_read_timeouts = z80_read_timeouts + 1;
					$display( "[Z80 SSRAM READ TIMEOUT] address=%04h Z80_PC=%04h aux_state=%0d at %0t",
						ff_z80_address, u_dut.w_z80_pc, u_dut.u_ssram_copy_writer.ff_state, $time );
				end
			end
			if( ff_z80_ssram && ff_prev_write && ff_prev_valid && !u_dut.u_z80.ff_bus_valid ) begin
				if( ff_prev_ready ) begin
					z80_ssram_writes = z80_ssram_writes + 1;
				end
				else begin
					z80_write_drops = z80_write_drops + 1;
					$display( "[Z80 SSRAM WRITE DROPPED] address=%04h Z80_PC=%04h aux_state=%0d at %0t",
						ff_z80_address, u_dut.w_z80_pc, u_dut.u_ssram_copy_writer.ff_state, $time );
				end
			end
		end
		if( u_dut.w_romdisk_done ) begin
			aux_bursts = aux_bursts + 1;
		end
	end

	task automatic summary;
		$display( "SUMMARY: aux_bursts=%0d z80_ssram_reads=%0d z80_ssram_writes=%0d read_timeouts=%0d write_drops=%0d",
			aux_bursts, z80_ssram_reads, z80_ssram_writes, z80_read_timeouts, z80_write_drops );
	endtask

	initial begin
		z80_ssram_reads = 0;
		z80_ssram_writes = 0;
		z80_read_timeouts = 0;
		z80_write_drops = 0;
		aux_bursts = 0;
		previous_cpu_sel = 2'b10;
		previous_f3 = 8'h00;
		for( index = 0; index < 4; index = index + 1 ) begin
			cart_bank[index] = 8'd0;
		end
		$readmemh( "rom0.hex", rom0 );
		$readmemh( "rom1.hex", rom1 );
		$display( "test_010: ROM disk read on the Z80" );
		#10;
		for( sector = 0; sector < 8; sector = sector + 1 ) begin
			for( index = 0; index < 512; index = index + 1 ) begin
				u_sram.mem[ 23'h600000 + sector * 512 + index ] = ( index + sector + ( (index >= 256) ? 8'h80 : 8'h00 ) ) & 8'hFF;
			end
		end

		repeat( 15000 ) @( posedge u_dut.clk42m );
		spi_command( 8'h0c );
		spi_command2_intr( 8'h10, 8'h00 );
		spi_command( 8'h07 );
		wait( u_dut.w_debug_f3 == 8'ha5 || u_dut.w_debug_f3 == 8'h5a || u_dut.w_debug_f3 == 8'h5b );
		repeat( 24 ) @( posedge u_dut.clk42m );
		summary;
		if( u_dut.w_debug_f3 != 8'ha5 ) begin
			$display( "RESULT: NG (fail routine F3=%02h) Z80_PC=%04h", u_dut.w_debug_f3, u_dut.w_z80_pc );
			$finish;
		end
		if( z80_read_timeouts != 0 || z80_write_drops != 0 ) begin
			$display( "RESULT: NG (Z80 SSRAM access missed its deadline)" );
			$finish;
		end
		$display( "RESULT: OK" );
		$finish;
	end

	initial begin
		#(`TIMEOUT_NS);
		summary;
		$display( "RESULT: NG (timeout) F3=%02h cpu_sel=%0d Z80_PC=%04h rom_busy=%b rom_req=%b aux_state=%0d sram_ready=%b cache_state=%0d",
			u_dut.w_debug_f3, u_dut.w_cpu_sel, u_dut.w_z80_pc,
			u_dut.u_dos_mapper.u_disk_if.ff_rom_busy, u_dut.u_dos_mapper.u_disk_if.ff_rom_req,
			u_dut.u_ssram_copy_writer.ff_state, u_dut.w_sram_ready, u_dut.u_r800_cache.ff_state );
		$finish;
	end
endmodule
