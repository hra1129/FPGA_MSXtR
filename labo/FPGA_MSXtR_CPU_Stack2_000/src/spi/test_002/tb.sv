// -----------------------------------------------------------------------------
//	Test of ip_spi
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
//	Description:
//		ip_spi SPI slave controller test.
//		Simulates an SPI master sending multi-byte command packets and verifies
//		that ip_spi asserts the correct bus_* access signals.
//
//	Tested commands:
//		0x01: I/O write     [cmd=0x01][io_addr][data]              (3 bytes)
//			  → bus_io=1, bus_address[7:0]=io_addr, bus_wdata=data, bus_valid=1
//		0x02: I/O read      [cmd=0x02][io_addr][dummy]              (3 bytes)
//			  → bus_io=1, bus_write=0, bus_address[7:0]=io_addr, returns bus_rdata on dummy byte
//		0x03: Memory write  [cmd=0x03][addr_l][addr_h][data]        (4 bytes)
//			  → bus_io=0, bus_address=16bit(addr_l,addr_h), bus_wdata=data, bus_valid=1
//		0x04: Memory read   [cmd=0x04][addr_l][addr_h][dummy]       (4 bytes)
//			  → bus_io=0, bus_write=0, bus_address=16bit(addr_l,addr_h), returns bus_rdata on dummy byte
//		0x0A: Debug read    [cmd=0x0A][dummy]x23                    (24 bytes)
//			  -> returns registered 160bit debug_signal LSB byte first, then a fixed 0xA5 link-check byte, without asserting spi_intr
//		0x0B: BootROM enable                                       (1 byte)
//			  -> bootrom_en=1, no bus access
//		0x0C: BootROM disable                                      (1 byte)
//			  -> bootrom_en=0, no bus access
//		0x0D: FlashROM write [cmd=0x0D][addr_l][addr_m][addr_h][data]
//			  -> bus_flash_en=1 during bus access, bus_address=20bit address
//		0x0E: FlashROM read  [cmd=0x0E][addr_l][addr_m][addr_h][dummy]
//			  -> bus_flash_en=1 during bus access, returns bus_rdata on dummy byte
//		0x10: Bus owner select [cmd=0x10][owner]
//			  -> bus_owner=owner[0], no bus access
//		0xFF: Presence check [cmd=0xFF]                             (1 byte)
//			  -> returns 0x64 on MISO, no bus access, ip_spi stays ready to receive the next command
//
//	SPI timing note (same convention as test_001/tb.sv):
//		The edge-detection naming inside spi.v is reversed from convention:
//		  w_spi_clk_falling_edge  fires on actual SPI RISING  edge → shifts MISO
//		  w_spi_clk_rising_edge   fires on actual SPI FALLING edge → samples MOSI
//		Master behaviour reproduced here:
//		  - Drive MOSI before the rising edge of spi_clk.
//		  - DUT latches MOSI on the falling edge.
// -----------------------------------------------------------------------------

`timescale 1ns/1ps

module tb ();
	localparam real	CLK_PERIOD			= 1000.0 / 42.95454;	//	~23.28 ns  (42.95454 MHz, clk42m)
	localparam real	CLK_SERIAL_PERIOD	= 1000.0 / 214.0;		//	~4.67 ns   (214 MHz)
	localparam real	SPI_HALF			= 1000.0 / 75.0 / 2.0;	//	~6.67 ns   (75 MHz SPI, Pico's maximum SPI clock)

	int			test_no;
	int			pass_count;
	int			fail_count;

	//	System signals
	reg				reset_n;
	reg				clk;
	reg				clk_serial;

	//	Bus interface (ip_spi outputs / TB inputs)
	wire			bus_io;
	wire			bus_write;
	wire			bus_valid;
	reg				bus_ready;
	wire	[7:0]	bus_wdata;
	wire	[19:0]	bus_address;
	wire			bus_flash_en;
	reg		[7:0]	bus_rdata;
	reg				bus_rdata_en;

	//	SPI bus (TB acts as SPI master)
	reg				spi_cs_n;
	reg				spi_clk;
	reg				spi_mosi;
	wire			spi_miso;
	wire			spi_intr;
	reg				slot_wait_n;
	reg				ssram_startup_busy;
	reg	[1:0]	cpu_sel;
	wire			bootrom_en;
	wire [1:0] slot1_rom_mode;
	wire			bus_owner;
	wire			pico_change_req;
	wire			pico_change_target;
	wire	[3:0]	keyboard_matrix_row;
	wire	[7:0]	keyboard_matrix;
	wire			keyboard_matrix_valid;
	wire	[7:0]	keyboard_rx_count;
	reg				r800_led;
	reg				pause_led;
	reg				caps_led;
	reg				kana_led;
	reg		[255:0]	debug_signal;
	reg				disk_req;

	//	--------------------------------------------------------------------
	//	Monitor: count bus_valid pulses and capture last transaction values
	//	  bus_valid_count : increments on every bus_valid posedge in clk domain
	//	  captured_*      : updated on every bus_valid pulse
	//	--------------------------------------------------------------------
	int				bus_valid_count;
	reg		[7:0]	captured_wdata;
	reg		[19:0]	captured_address;
	reg				captured_io;
	reg				captured_write;
	reg				captured_bus_flash_en;
	reg				bus_valid_d;		//	1-cycle delayed bus_valid for edge detection
	int				keyboard_update_count;
	reg		[7:0]	captured_keyboard [0:11];

	//	 bus_valid is held high until bus_ready acknowledges (multi-cycle).
	//	 Count only the rising edge (0→1) so each transaction is counted once.
	always @( posedge clk ) begin
		if ( !reset_n ) begin
			bus_valid_d      <= 1'b0;
			bus_valid_count  <= 0;
			captured_wdata   <= 8'h00;
			captured_address <= 20'h00000;
			captured_io      <= 1'b0;
			captured_write   <= 1'b0;
			captured_bus_flash_en <= 1'b0;
			keyboard_update_count <= 0;
		end else begin
			bus_valid_d <= bus_valid;
			if ( bus_valid && !bus_valid_d ) begin
				bus_valid_count  <= bus_valid_count + 1;
				captured_wdata   <= bus_wdata;
				captured_address <= bus_address;
				captured_io      <= bus_io;
				captured_write   <= bus_write;
				captured_bus_flash_en <= bus_flash_en;
			end
			if( keyboard_matrix_valid ) begin
				if( keyboard_matrix_row < 4'd12 ) begin
					captured_keyboard[ keyboard_matrix_row ] <= keyboard_matrix;
				end
				keyboard_update_count <= keyboard_update_count + 1;
			end
		end
	end

	//	Automatically acknowledge bus transactions (ready on the next cycle)
	always @( posedge clk ) begin
		if ( !reset_n ) bus_ready <= 1'b0;
		else            bus_ready <= bus_valid;
	end
	always @( posedge clk ) begin
		if( !reset_n ) cpu_sel <= 2'd0;
		else if( pico_change_req ) cpu_sel <= pico_change_target ? 2'd2 : 2'd0;
	end
	assign bus_owner = cpu_sel[1];

	// --------------------------------------------------------------------
	//	Clock generators
	// --------------------------------------------------------------------
	always #( CLK_PERIOD / 2.0 ) begin
		clk <= ~clk;
	end

	always #( CLK_SERIAL_PERIOD / 2.0 ) begin
		clk_serial <= ~clk_serial;
	end

	// --------------------------------------------------------------------
	//	DUT: ip_spi (instantiates spi.v internally)
	// --------------------------------------------------------------------
	ip_spi u_dut (
		.reset_n				( reset_n					),
		.clk					( clk						),
		.clk_serial				( clk_serial				),
		.bus_io					( bus_io					),
		.bus_write				( bus_write					),
		.bus_valid				( bus_valid					),
		.bus_ready				( bus_ready					),
		.bus_wdata				( bus_wdata					),
		.bus_address			( bus_address				),
		.bus_flash_en			( bus_flash_en				),
		.bus_rdata				( bus_rdata					),
		.bus_rdata_en			( bus_rdata_en				),
		.spi_cs_n				( spi_cs_n					),
		.spi_clk				( spi_clk					),
		.spi_mosi				( spi_mosi					),
		.spi_miso				( spi_miso					),
		.spi_intr				( spi_intr					),
		.slot_wait_n			( slot_wait_n				),
		.ssram_startup_busy		( ssram_startup_busy		),
		.cpu_sel				( cpu_sel					),
		.msx_reset_n			( 							),
		.msx_pause				( 							),
		.r800_led				( r800_led					),
		.pause_led				( pause_led					),
		.caps_led				( caps_led					),
		.kana_led				( kana_led					),
		.bootrom_en				( bootrom_en				),
		.pico_change_req		( pico_change_req			),
		.pico_change_target	( pico_change_target		),
		.keyboard_matrix_row	( keyboard_matrix_row		),
		.keyboard_matrix		( keyboard_matrix			),
		.keyboard_matrix_valid	( keyboard_matrix_valid		),
		.keyboard_update_count	( keyboard_rx_count			),
		.debug_signal			( debug_signal				),
		.srom_request(), .srom_operation(), .srom_address(), .srom_length(),
		.srom_buffer_write(), .srom_buffer_index(), .srom_buffer_wdata(),
		.srom_buffer_rdata(8'd0), .srom_done(1'b0), .srom_status(8'd0),
		.slot1_rom_mode(slot1_rom_mode),
		.disk_req				( disk_req					)
	);

	// --------------------------------------------------------------------
	//	Task: spi_send_byte
	//	  Sends one byte MSB-first on the SPI bus.
	//	  Precondition : spi_cs_n = 0, spi_clk = 0
	//	  Postcondition: spi_clk = 0; spi_rdata_en propagated after 20 clk cycles
	// --------------------------------------------------------------------
	task automatic spi_send_byte(
		input	[7:0]	data
	);
		int		i;
		//	Clock out 8 bits MSB first
		for ( i = 7; i >= 0; i-- ) begin
			//	Drive MOSI before the rising edge
			spi_mosi = data[i];
			#( SPI_HALF );
			//	Rising edge → DUT shifts MISO to next bit
			spi_clk = 1'b1;
			#( SPI_HALF );
			//	Falling edge → DUT samples MOSI
			spi_clk = 1'b0;
		end
		//	Allow the byte-done toggle to propagate through spi.v's 3-stage
		//	clk_serial→clk synchronizer and be seen by ip_spi's state machine.
		repeat( 20 ) @( posedge clk );
	endtask

	// --------------------------------------------------------------------
	//	Task: spi_transfer_byte
	//	  Sends one byte and captures one byte from MISO (MSB-first).
	//	  In TX mode, DUT shifts on SPI rising edge, so sample MISO while
	//	  SCK is low (before the next rising edge).
	// --------------------------------------------------------------------
	task automatic spi_transfer_byte(
		input	[7:0]	tx_data,
		output	[7:0]	rx_data
	);
		int		i;
		begin
			rx_data = 8'h00;
			for ( i = 7; i >= 0; i-- ) begin
				spi_mosi = tx_data[i];
				#( 1 );
				rx_data[i] = spi_miso;
				#( SPI_HALF );
				spi_clk = 1'b1;
				#( SPI_HALF );
				spi_clk = 1'b0;
			end
			repeat( 20 ) @( posedge clk );
		end
	endtask

	// --------------------------------------------------------------------
	//	Test bench
	// --------------------------------------------------------------------
	initial begin
		reset_n		= 1'b0;
		clk			= 1'b0;
		clk_serial	= 1'b0;
		bus_ready	= 1'b0;
		bus_rdata	= 8'h00;
		bus_rdata_en = 1'b0;
		spi_cs_n	= 1'b1;
		spi_clk		= 1'b0;
		spi_mosi	= 1'b0;
		slot_wait_n = 1'b1;
		ssram_startup_busy = 1'b0;
		cpu_sel = 2'd0;
		r800_led	= 1'b0;
		pause_led	= 1'b0;
		caps_led	= 1'b0;
		kana_led	= 1'b0;
		disk_req	= 1'b0;
		debug_signal = 256'd0;
		test_no		= 0;
		pass_count	= 0;
		fail_count	= 0;

		//	Apply reset for 5 clock cycles then release
		repeat( 5 ) @( posedge clk );
		reset_n = 1'b1;
		repeat( 5 ) @( posedge clk );

		// ================================================================
		//	Test 1: I/O Write (command 0x01)
		//	  Packet  : [0x01][0xAB][0xCD]
		//	  Expected: bus_valid=1, bus_io=1, bus_address=0x00AB, bus_wdata=0xCD
		// ================================================================
		test_no = 1;
		$display( "------------------------------------------------------------" );
		$display( "[TEST %0d] I/O Write: cmd=0x01, addr=0xAB, data=0xCD", test_no );

		begin
			int cnt_before;
			cnt_before = bus_valid_count;

			//	Assert CS
			spi_cs_n = 1'b0;
			repeat( 20 ) @( posedge clk );

			//	Byte 1: command byte → ip_spi: ST_COMMAND → ST_2OPERANDS
			$display( "[TEST %0d]   Sending command byte 0x01 ...", test_no );
			spi_send_byte( 8'h01 );

			//	Byte 2: I/O address → ip_spi: ST_2OPERANDS → ST_1OPERAND
			$display( "[TEST %0d]   Sending address byte 0xAB ...", test_no );
			spi_send_byte( 8'hAB );

			//	Byte 3: data → ip_spi: ST_1OPERAND → ST_DO, bus_valid asserts
			$display( "[TEST %0d]   Sending data byte 0xCD ...", test_no );
			spi_send_byte( 8'hCD );

			//	Wait for bus_valid → bus_ready handshake to complete
			repeat( 10 ) @( posedge clk );

			//	Deassert CS
			spi_cs_n = 1'b1;
			spi_mosi = 1'b0;
			repeat( 10 ) @( posedge clk );

			//	Check: bus_valid pulsed exactly once
			if ( bus_valid_count === cnt_before + 1 ) begin
				$display( "[TEST %0d] PASS: bus_valid pulsed once (count=%0d)", test_no, bus_valid_count );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: bus_valid pulse count=%0d (expected %0d)", test_no, bus_valid_count, cnt_before + 1 );
				fail_count = fail_count + 1;
			end

			//	Check: bus_io
			if ( captured_io === 1'b1 ) begin
				$display( "[TEST %0d] PASS: bus_io = 1", test_no );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: bus_io = %b (expected 1)", test_no, captured_io );
				fail_count = fail_count + 1;
			end

			//	Check: bus_address
			if ( captured_address === 20'h000AB ) begin
				$display( "[TEST %0d] PASS: bus_address = 0x%05X", test_no, captured_address );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: bus_address = 0x%05X (expected 0x000AB)", test_no, captured_address );
				fail_count = fail_count + 1;
			end

			//	Check: bus_wdata
			if ( captured_wdata === 8'hCD ) begin
				$display( "[TEST %0d] PASS: bus_wdata = 0x%02X", test_no, captured_wdata );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: bus_wdata = 0x%02X (expected 0xCD)", test_no, captured_wdata );
				fail_count = fail_count + 1;
			end
		end

		// ================================================================
		//	Test 2: CS abort after the command byte only
		//	  Send 0x01 then deassert CS before remaining operands.
		//	  Expected: bus_valid does NOT pulse (state returns to ST_IDLE).
		// ================================================================
		test_no = 2;
		$display( "------------------------------------------------------------" );
		$display( "[TEST %0d] CS abort after command byte", test_no );

		begin
			int cnt_before;
			cnt_before = bus_valid_count;

			spi_cs_n = 1'b0;
			repeat( 20 ) @( posedge clk );

			$display( "[TEST %0d]   Sending command byte 0x01 ...", test_no );
			spi_send_byte( 8'h01 );

			//	Abort: deassert CS without sending remaining bytes
			spi_cs_n = 1'b1;
			spi_mosi = 1'b0;
			spi_clk  = 1'b0;
			repeat( 20 ) @( posedge clk );

			if ( bus_valid_count === cnt_before ) begin
				$display( "[TEST %0d] PASS: bus_valid did not pulse after CS abort (count=%0d)", test_no, bus_valid_count );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: bus_valid pulsed unexpectedly after CS abort (count=%0d)", test_no, bus_valid_count );
				fail_count = fail_count + 1;
			end
		end

		// ================================================================
		//	Test 3: Unknown command byte (no action defined in ip_spi)
		//	  Send 0x55.
		//	  Expected: command ignored, bus_valid does NOT pulse.
		// ================================================================
		test_no = 3;
		$display( "------------------------------------------------------------" );
		$display( "[TEST %0d] Unknown command 0x55 (should be ignored)", test_no );

		begin
			int cnt_before;
			cnt_before = bus_valid_count;

			spi_cs_n = 1'b0;
			repeat( 20 ) @( posedge clk );

			$display( "[TEST %0d]   Sending unknown command byte 0x55 ...", test_no );
			spi_send_byte( 8'h55 );

			//	Send extra bytes to confirm nothing happens
			spi_send_byte( 8'h12 );
			spi_send_byte( 8'h34 );

			spi_cs_n = 1'b1;
			spi_mosi = 1'b0;
			repeat( 20 ) @( posedge clk );

			if ( bus_valid_count === cnt_before ) begin
				$display( "[TEST %0d] PASS: bus_valid did not pulse for unknown command (count=%0d)", test_no, bus_valid_count );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: bus_valid pulsed for unknown command (count=%0d)", test_no, bus_valid_count );
				fail_count = fail_count + 1;
			end
		end

		// ================================================================
		//	Test 4: Second I/O Write (new CS assertion, different values)
		//	  Packet  : [0x01][0x34][0x56]
		//	  Expected: bus_valid=1, bus_io=1, bus_address=0x0034, bus_wdata=0x56
		// ================================================================
		test_no = 4;
		$display( "------------------------------------------------------------" );
		$display( "[TEST %0d] Second I/O Write: cmd=0x01, addr=0x34, data=0x56", test_no );

		//	Brief reset to clear captured values and counter for clean checking
		reset_n = 1'b0;
		repeat( 3 ) @( posedge clk );
		reset_n = 1'b1;
		repeat( 5 ) @( posedge clk );

		begin
			int cnt_before;
			cnt_before = bus_valid_count;		//	should be 0 after reset

			spi_cs_n = 1'b0;
			repeat( 20 ) @( posedge clk );

			$display( "[TEST %0d]   Sending command byte 0x01 ...", test_no );
			spi_send_byte( 8'h01 );

			$display( "[TEST %0d]   Sending address byte 0x34 ...", test_no );
			spi_send_byte( 8'h34 );

			$display( "[TEST %0d]   Sending data byte 0x56 ...", test_no );
			spi_send_byte( 8'h56 );

			repeat( 10 ) @( posedge clk );
			spi_cs_n = 1'b1;
			spi_mosi = 1'b0;
			repeat( 10 ) @( posedge clk );

			//	Check: bus_valid pulsed exactly once
			if ( bus_valid_count === cnt_before + 1 ) begin
				$display( "[TEST %0d] PASS: bus_valid pulsed once (count=%0d)", test_no, bus_valid_count );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: bus_valid pulse count=%0d (expected %0d)", test_no, bus_valid_count, cnt_before + 1 );
				fail_count = fail_count + 1;
			end

			//	Check: bus_address
			if ( captured_address === 20'h00034 ) begin
				$display( "[TEST %0d] PASS: bus_address = 0x%05X", test_no, captured_address );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: bus_address = 0x%05X (expected 0x00034)", test_no, captured_address );
				fail_count = fail_count + 1;
			end

			//	Check: bus_wdata
			if ( captured_wdata === 8'h56 ) begin
				$display( "[TEST %0d] PASS: bus_wdata = 0x%02X", test_no, captured_wdata );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: bus_wdata = 0x%02X (expected 0x56)", test_no, captured_wdata );
				fail_count = fail_count + 1;
			end
		end

		// ================================================================
		//	Test 5: I/O Read (command 0x02)
		//	  Packet : [0x02][0x66][dummy]
		//	  Expected:
		//		    - MISO returns 0x64 during the 0xFF byte
		//	    - bus_valid pulse once with bus_write=0, bus_address=0x0066
		//	    - spi_intr asserts only after TX data is load-ready on MISO
		//	    - dummy byte clocks out bus_rdata (0xA5)
		// ================================================================
		test_no = 5;
		$display( "------------------------------------------------------------" );
		$display( "[TEST %0d] I/O Read: cmd=0x02, addr=0x66, expect data=0xA5", test_no );

		//	Brief reset for clean capture state
		reset_n = 1'b0;
		repeat( 3 ) @( posedge clk );
		reset_n = 1'b1;
		repeat( 5 ) @( posedge clk );

		begin
			int cnt_before;
			int bus_timeout;
			int intr_timeout;
			reg [7:0] read_data;
			cnt_before = bus_valid_count;
			read_data  = 8'h00;

			spi_cs_n = 1'b0;
			repeat( 20 ) @( posedge clk );

			$display( "[TEST %0d]   Sending command byte 0x02 ...", test_no );
			spi_send_byte( 8'h02 );

			$display( "[TEST %0d]   Sending address byte 0x66 ...", test_no );
			spi_send_byte( 8'h66 );

			//	Wait for bus_valid pulse generated by read request.
			bus_timeout = 0;
			while ( (bus_valid_count == cnt_before) && (bus_timeout < 200) ) begin
				bus_timeout = bus_timeout + 1;
				@( posedge clk );
			end

			//	Provide read data for ST_WAIT_RDATA.
			repeat( 2 ) @( posedge clk );
			bus_rdata    = 8'hBF;
			bus_rdata_en = 1'b1;
			@( posedge clk );
			bus_rdata_en = 1'b0;

			//	Wait for SPI interrupt assertion (first MISO bit is ready)
			intr_timeout = 0;
			while ( (spi_intr == 1'b0) && (intr_timeout < 200) ) begin
				intr_timeout = intr_timeout + 1;
				@( posedge clk );
			end

			if ( spi_intr == 1'b1 ) begin
				$display( "[TEST %0d] PASS: spi_intr asserted before dummy read", test_no );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: spi_intr did not assert (timeout)", test_no );
				fail_count = fail_count + 1;
			end

			$display( "[TEST %0d]   Sending dummy byte and capturing read data ...", test_no );
			spi_transfer_byte( 8'h00, read_data );

			spi_cs_n = 1'b1;
			spi_mosi = 1'b0;
			repeat( 10 ) @( posedge clk );

			if ( bus_valid_count === cnt_before + 1 ) begin
				$display( "[TEST %0d] PASS: bus_valid pulsed once (count=%0d)", test_no, bus_valid_count );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: bus_valid pulse count=%0d (expected %0d)", test_no, bus_valid_count, cnt_before + 1 );
				fail_count = fail_count + 1;
			end

			if ( captured_io === 1'b1 ) begin
				$display( "[TEST %0d] PASS: bus_io = 1", test_no );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: bus_io = %b (expected 1)", test_no, captured_io );
				fail_count = fail_count + 1;
			end

			if ( captured_write === 1'b0 ) begin
				$display( "[TEST %0d] PASS: bus_write = 0 (read)", test_no );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: bus_write = %b (expected 0)", test_no, captured_write );
				fail_count = fail_count + 1;
			end

			if ( captured_address === 20'h00066 ) begin
				$display( "[TEST %0d] PASS: bus_address = 0x%05X", test_no, captured_address );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: bus_address = 0x%05X (expected 0x00066)", test_no, captured_address );
				fail_count = fail_count + 1;
			end

			if ( read_data === 8'hBF ) begin
				$display( "[TEST %0d] PASS: read data = 0x%02X", test_no, read_data );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: read data = 0x%02X (expected 0xBF)", test_no, read_data );
				fail_count = fail_count + 1;
			end
		end

		// ================================================================
		//	Test 6: Memory Write (command 0x03)
		//	  Packet  : [0x03][addr_l][addr_h][data]
		//	  Expected: bus_valid=1, bus_io=0, bus_write=1,
		//	            bus_address=0x1234, bus_wdata=0x78
		// ================================================================
		test_no = 6;
		$display( "------------------------------------------------------------" );
		$display( "[TEST %0d] Memory Write: cmd=0x03, addr=0x1234, data=0x78", test_no );

		//	Brief reset for clean capture state
		reset_n = 1'b0;
		repeat( 3 ) @( posedge clk );
		reset_n = 1'b1;
		repeat( 5 ) @( posedge clk );

		begin
			int cnt_before;
			cnt_before = bus_valid_count;

			spi_cs_n = 1'b0;
			repeat( 20 ) @( posedge clk );

			$display( "[TEST %0d]   Sending command byte 0x03 ...", test_no );
			spi_send_byte( 8'h03 );

			$display( "[TEST %0d]   Sending address byte (low) 0x34 ...", test_no );
			spi_send_byte( 8'h34 );

			$display( "[TEST %0d]   Sending address byte (high) 0x12 ...", test_no );
			spi_send_byte( 8'h12 );

			$display( "[TEST %0d]   Sending data byte 0x78 ...", test_no );
			spi_send_byte( 8'h78 );

			repeat( 10 ) @( posedge clk );
			spi_cs_n = 1'b1;
			spi_mosi = 1'b0;
			repeat( 10 ) @( posedge clk );

			if ( bus_valid_count === cnt_before + 1 ) begin
				$display( "[TEST %0d] PASS: bus_valid pulsed once (count=%0d)", test_no, bus_valid_count );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: bus_valid pulse count=%0d (expected %0d)", test_no, bus_valid_count, cnt_before + 1 );
				fail_count = fail_count + 1;
			end

			if ( captured_io === 1'b0 ) begin
				$display( "[TEST %0d] PASS: bus_io = 0 (memory)", test_no );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: bus_io = %b (expected 0)", test_no, captured_io );
				fail_count = fail_count + 1;
			end

			if ( captured_write === 1'b1 ) begin
				$display( "[TEST %0d] PASS: bus_write = 1 (write)", test_no );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: bus_write = %b (expected 1)", test_no, captured_write );
				fail_count = fail_count + 1;
			end

			if ( captured_address === 20'h01234 ) begin
				$display( "[TEST %0d] PASS: bus_address = 0x%05X", test_no, captured_address );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: bus_address = 0x%05X (expected 0x01234)", test_no, captured_address );
				fail_count = fail_count + 1;
			end

			if ( captured_wdata === 8'h78 ) begin
				$display( "[TEST %0d] PASS: bus_wdata = 0x%02X", test_no, captured_wdata );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: bus_wdata = 0x%02X (expected 0x78)", test_no, captured_wdata );
				fail_count = fail_count + 1;
			end
		end

		// ================================================================
		//	Test 7: Memory Read (command 0x04)
		//	  Packet : [0x04][addr_l][addr_h][dummy]
		//	  Expected:
		//	    - bus_valid pulse once with bus_io=0, bus_write=0, bus_address=0xABCD
		//	    - spi_intr asserts only after TX data is load-ready on MISO
		//	    - dummy byte clocks out bus_rdata (0xE7)
		// ================================================================
		test_no = 7;
		$display( "------------------------------------------------------------" );
		$display( "[TEST %0d] Memory Read: cmd=0x04, addr=0xABCD, expect data=0xE7", test_no );

		//	Brief reset for clean capture state
		reset_n = 1'b0;
		repeat( 3 ) @( posedge clk );
		reset_n = 1'b1;
		repeat( 5 ) @( posedge clk );

		begin
			int cnt_before;
			int bus_timeout;
			int intr_timeout;
			reg [7:0] read_data;
			cnt_before = bus_valid_count;
			read_data  = 8'h00;

			spi_cs_n = 1'b0;
			repeat( 20 ) @( posedge clk );

			$display( "[TEST %0d]   Sending command byte 0x04 ...", test_no );
			spi_send_byte( 8'h04 );

			$display( "[TEST %0d]   Sending address byte (low) 0xCD ...", test_no );
			spi_send_byte( 8'hCD );

			$display( "[TEST %0d]   Sending address byte (high) 0xAB ...", test_no );
			spi_send_byte( 8'hAB );

			//	Wait for bus_valid pulse generated by read request.
			bus_timeout = 0;
			while ( (bus_valid_count == cnt_before) && (bus_timeout < 200) ) begin
				bus_timeout = bus_timeout + 1;
				@( posedge clk );
			end

			//	Provide read data for ST_WAIT_RDATA.
			repeat( 2 ) @( posedge clk );
			bus_rdata    = 8'hE7;
			bus_rdata_en = 1'b1;
			@( posedge clk );
			bus_rdata_en = 1'b0;

			//	Wait for SPI interrupt assertion (first MISO bit is ready)
			intr_timeout = 0;
			while ( (spi_intr == 1'b0) && (intr_timeout < 200) ) begin
				intr_timeout = intr_timeout + 1;
				@( posedge clk );
			end

			if ( spi_intr == 1'b1 ) begin
				$display( "[TEST %0d] PASS: spi_intr asserted before dummy read", test_no );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: spi_intr did not assert (timeout)", test_no );
				fail_count = fail_count + 1;
			end

			$display( "[TEST %0d]   Sending dummy byte and capturing read data ...", test_no );
			spi_transfer_byte( 8'h00, read_data );
			spi_cs_n = 1'b1;
			spi_mosi = 1'b0;
			repeat( 10 ) @( posedge clk );

			if ( bus_valid_count === cnt_before + 1 ) begin
				$display( "[TEST %0d] PASS: bus_valid pulsed once (count=%0d)", test_no, bus_valid_count );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: bus_valid pulse count=%0d (expected %0d)", test_no, bus_valid_count, cnt_before + 1 );
				fail_count = fail_count + 1;
			end

			if ( captured_io === 1'b0 ) begin
				$display( "[TEST %0d] PASS: bus_io = 0 (memory)", test_no );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: bus_io = %b (expected 0)", test_no, captured_io );
				fail_count = fail_count + 1;
			end

			if ( captured_write === 1'b0 ) begin
				$display( "[TEST %0d] PASS: bus_write = 0 (read)", test_no );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: bus_write = %b (expected 0)", test_no, captured_write );
				fail_count = fail_count + 1;
			end

			if ( captured_address === 20'h0ABCD ) begin
				$display( "[TEST %0d] PASS: bus_address = 0x%05X", test_no, captured_address );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: bus_address = 0x%05X (expected 0x0ABCD)", test_no, captured_address );
				fail_count = fail_count + 1;
			end

			if ( read_data === 8'hE7 ) begin
				$display( "[TEST %0d] PASS: read data = 0x%02X", test_no, read_data );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: read data = 0x%02X (expected 0xE7)", test_no, read_data );
				fail_count = fail_count + 1;
			end
		end

		// ================================================================
		//	Test 8: Presence check (command 0xFF)
		//	  Packet  : [0xFF]  (no operand bytes)
		//	  Expected:
		//	    - bus_valid does NOT pulse
		//	    - ip_spi returns to ST_COMMAND, ready to accept the next
		//	      command within the same CS assertion (send 0x01 write
		//	      right after and confirm it completes normally)
		// ================================================================
		test_no = 8;
		$display( "------------------------------------------------------------" );
		$display( "[TEST %0d] Presence check: cmd=0xFF", test_no );

		//	Brief reset for clean capture state
		reset_n = 1'b0;
		repeat( 3 ) @( posedge clk );
		reset_n = 1'b1;
		repeat( 5 ) @( posedge clk );

		begin
			int cnt_before;
			reg [7:0] presence_data;
			cnt_before = bus_valid_count;
			presence_data = 8'h00;

			spi_cs_n = 1'b0;
			repeat( 20 ) @( posedge clk );

			$display( "[TEST %0d]   Sending presence-check byte 0xFF ...", test_no );
			spi_transfer_byte( 8'hFF, presence_data );

			if ( presence_data === 8'h64 ) begin
				$display( "[TEST %0d] PASS: presence response = 0x%02X", test_no, presence_data );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: presence response = 0x%02X (expected 0x64)", test_no, presence_data );
				fail_count = fail_count + 1;
			end

			if ( bus_valid_count === cnt_before ) begin
				$display( "[TEST %0d] PASS: bus_valid did not pulse for 0xFF (count=%0d)", test_no, bus_valid_count );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: bus_valid pulsed for 0xFF (count=%0d)", test_no, bus_valid_count );
				fail_count = fail_count + 1;
			end

			//	Confirm ip_spi still accepts a normal command afterward
			$display( "[TEST %0d]   Sending command byte 0x01 ...", test_no );
			spi_send_byte( 8'h01 );

			$display( "[TEST %0d]   Sending address byte 0x77 ...", test_no );
			spi_send_byte( 8'h77 );

			$display( "[TEST %0d]   Sending data byte 0x88 ...", test_no );
			spi_send_byte( 8'h88 );

			repeat( 10 ) @( posedge clk );
			spi_cs_n = 1'b1;
			spi_mosi = 1'b0;
			repeat( 10 ) @( posedge clk );

			if ( bus_valid_count === cnt_before + 1 ) begin
				$display( "[TEST %0d] PASS: bus_valid pulsed once for command after 0xFF (count=%0d)", test_no, bus_valid_count );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: bus_valid pulse count=%0d (expected %0d)", test_no, bus_valid_count, cnt_before + 1 );
				fail_count = fail_count + 1;
			end

			if ( captured_address === 20'h00077 && captured_wdata === 8'h88 ) begin
				$display( "[TEST %0d] PASS: address=0x%05X, wdata=0x%02X after 0xFF", test_no, captured_address, captured_wdata );
				pass_count = pass_count + 1;
			end else begin
				$display( "[TEST %0d] FAIL: address=0x%05X, wdata=0x%02X (expected 0x00077 / 0x88)", test_no, captured_address, captured_wdata );
				fail_count = fail_count + 1;
			end
		end

		// ================================================================
		//	Test 9: Debug signal read (command 0x0A)
		// ================================================================
		test_no = 9;
		$display( "------------------------------------------------------------" );
		$display( "[TEST %0d] Debug signal read: cmd=0x0A, expect 256bit data (byte0 first)", test_no );

		reset_n = 1'b0;
		repeat( 3 ) @( posedge clk );
		reset_n = 1'b1;
		debug_signal = { 96'h89ABCDEF01234567FEDCBA98, 160'h2233445566778899AABBCCDDEEFF001122334455 };
		repeat( 5 ) @( posedge clk );

		begin
			int cnt_before;
			reg [7:0] read_data [0:32];
			reg [255:0] read_value;
			cnt_before = bus_valid_count;

			spi_cs_n = 1'b0;
			repeat( 20 ) @( posedge clk );
			spi_send_byte( 8'h0A );
			repeat( 20 ) @( posedge clk );

			if( spi_intr === 1'b0 ) begin
				$display( "[TEST %0d] PASS: spi_intr remained low", test_no );
				pass_count = pass_count + 1;
			end
			else begin
				$display( "[TEST %0d] FAIL: spi_intr asserted", test_no );
				fail_count = fail_count + 1;
			end

			for( int byte_index = 0; byte_index < 33; byte_index = byte_index + 1 ) begin
				spi_transfer_byte( 8'h00, read_data[byte_index] );
			end
			spi_cs_n = 1'b1;
			spi_mosi = 1'b0;
			repeat( 10 ) @( posedge clk );

			for( int byte_index = 0; byte_index < 32; byte_index = byte_index + 1 ) begin
				read_value[byte_index * 8 +: 8] = read_data[byte_index];
			end
			if( read_value === debug_signal ) begin
				$display( "[TEST %0d] PASS: debug response = 0x%064X", test_no, read_value );
				pass_count = pass_count + 1;
			end
			else begin
				$display( "[TEST %0d] FAIL: debug response = 0x%064X", test_no, read_value );
				fail_count = fail_count + 1;
			end

			if( read_data[32] === 8'hA5 ) begin
				$display( "[TEST %0d] PASS: link pattern byte = 0x%02X", test_no, read_data[32] );
				pass_count = pass_count + 1;
			end
			else begin
				$display( "[TEST %0d] FAIL: link pattern byte = 0x%02X (expected 0xA5)", test_no, read_data[32] );
				fail_count = fail_count + 1;
			end

			if( bus_valid_count === cnt_before ) begin
				$display( "[TEST %0d] PASS: bus_valid did not pulse", test_no );
				pass_count = pass_count + 1;
			end
			else begin
				$display( "[TEST %0d] FAIL: bus_valid pulsed unexpectedly", test_no );
				fail_count = fail_count + 1;
			end
		end

		// ================================================================
		//	Test 10: BootROM enable / disable (command 0x0B / 0x0C)
		// ================================================================
		test_no = 10;
		$display( "------------------------------------------------------------" );
		$display( "[TEST %0d] BootROM enable/disable: cmd=0x0B / 0x0C", test_no );

		begin
			int cnt_before;
			cnt_before = bus_valid_count;

			if( bootrom_en === 1'b1 ) begin
				$display( "[TEST %0d] PASS: bootrom_en initial value = 1", test_no );
				pass_count = pass_count + 1;
			end
			else begin
				$display( "[TEST %0d] FAIL: bootrom_en initial value = %b (expected 1)", test_no, bootrom_en );
				fail_count = fail_count + 1;
			end

			spi_cs_n = 1'b0;
			repeat( 20 ) @( posedge clk );
			spi_send_byte( 8'h0C );
			repeat( 20 ) @( posedge clk );
			spi_cs_n = 1'b1;
			spi_mosi = 1'b0;
			repeat( 10 ) @( posedge clk );

			if( bootrom_en === 1'b0 && spi_intr === 1'b0 && bus_valid_count === cnt_before ) begin
				$display( "[TEST %0d] PASS: cmd=0x0C sets bootrom_en=0, spi_intr=0, no bus access", test_no );
				pass_count = pass_count + 1;
			end
			else begin
				$display( "[TEST %0d] FAIL: after cmd=0x0C bootrom_en=%b, spi_intr=%b, bus_count=%0d", test_no, bootrom_en, spi_intr, bus_valid_count );
				fail_count = fail_count + 1;
			end

			spi_cs_n = 1'b0;
			repeat( 20 ) @( posedge clk );
			spi_send_byte( 8'h0B );
			repeat( 20 ) @( posedge clk );
			spi_cs_n = 1'b1;
			spi_mosi = 1'b0;
			repeat( 10 ) @( posedge clk );

			if( bootrom_en === 1'b1 && spi_intr === 1'b0 && bus_valid_count === cnt_before ) begin
				$display( "[TEST %0d] PASS: cmd=0x0B sets bootrom_en=1, spi_intr=0, no bus access", test_no );
				pass_count = pass_count + 1;
			end
			else begin
				$display( "[TEST %0d] FAIL: after cmd=0x0B bootrom_en=%b, spi_intr=%b, bus_count=%0d", test_no, bootrom_en, spi_intr, bus_valid_count );
				fail_count = fail_count + 1;
			end
		end

		// ================================================================
		//	Test 11: FlashROM Write (command 0x0D)
		//	  Packet  : [0x0D][addr_l][addr_m][addr_h][data]
		//	  Expected: bus_valid=1, bus_io=0, bus_write=1,
		//	            bus_address=0x23456, bus_wdata=0x9A,
		//	            bus_flash_en=1
		// ================================================================
		test_no = 11;
		$display( "------------------------------------------------------------" );
		$display( "[TEST %0d] FlashROM Write: cmd=0x0D, addr=0x23456, data=0x9A", test_no );

		reset_n = 1'b0;
		repeat( 3 ) @( posedge clk );
		reset_n = 1'b1;
		repeat( 5 ) @( posedge clk );

		begin
			int cnt_before;
			cnt_before = bus_valid_count;

			spi_cs_n = 1'b0;
			repeat( 20 ) @( posedge clk );
			spi_send_byte( 8'h0D );
			spi_send_byte( 8'h56 );
			spi_send_byte( 8'h34 );
			spi_send_byte( 8'h02 );
			spi_send_byte( 8'h9A );

			repeat( 10 ) @( posedge clk );
			spi_cs_n = 1'b1;
			spi_mosi = 1'b0;
			repeat( 10 ) @( posedge clk );

			if( bus_valid_count === cnt_before + 1 ) begin
				$display( "[TEST %0d] PASS: bus_valid pulsed once (count=%0d)", test_no, bus_valid_count );
				pass_count = pass_count + 1;
			end
			else begin
				$display( "[TEST %0d] FAIL: bus_valid pulse count=%0d (expected %0d)", test_no, bus_valid_count, cnt_before + 1 );
				fail_count = fail_count + 1;
			end

			if( captured_io === 1'b0 && captured_write === 1'b1 && captured_address === 20'h23456 && captured_wdata === 8'h9A && captured_bus_flash_en === 1'b1 ) begin
				$display( "[TEST %0d] PASS: bus access io=%b write=%b address=0x%05X wdata=0x%02X bus_flash_en=%b", test_no, captured_io, captured_write, captured_address, captured_wdata, captured_bus_flash_en );
				pass_count = pass_count + 1;
			end
			else begin
				$display( "[TEST %0d] FAIL: bus access io=%b write=%b address=0x%05X (expected 0x23456) wdata=0x%02X bus_flash_en=%b (expected 1)", test_no, captured_io, captured_write, captured_address, captured_wdata, captured_bus_flash_en );
				fail_count = fail_count + 1;
			end
		end

		// ================================================================
		//	Test 12: FlashROM Read (command 0x0E)
		// ================================================================
		test_no = 12;
		$display( "------------------------------------------------------------" );
		$display( "[TEST %0d] FlashROM Read: cmd=0x0E, addr=0xFEDCB, expect data=0x5C", test_no );

		reset_n = 1'b0;
		repeat( 3 ) @( posedge clk );
		reset_n = 1'b1;
		repeat( 5 ) @( posedge clk );

		begin
			int cnt_before;
			int bus_timeout;
			int intr_timeout;
			reg [7:0] read_data;
			cnt_before = bus_valid_count;
			read_data = 8'h00;

			spi_cs_n = 1'b0;
			repeat( 20 ) @( posedge clk );
			spi_send_byte( 8'h0E );
			spi_send_byte( 8'hCB );
			spi_send_byte( 8'hED );
			spi_send_byte( 8'h0F );

			bus_timeout = 0;
			while( (bus_valid_count == cnt_before) && (bus_timeout < 200) ) begin
				bus_timeout = bus_timeout + 1;
				@( posedge clk );
			end

			repeat( 2 ) @( posedge clk );
			bus_rdata    = 8'h5C;
			bus_rdata_en = 1'b1;
			@( posedge clk );
			bus_rdata_en = 1'b0;

			intr_timeout = 0;
			while( (spi_intr == 1'b0) && (intr_timeout < 200) ) begin
				intr_timeout = intr_timeout + 1;
				@( posedge clk );
			end

			if( spi_intr === 1'b1 ) begin
				$display( "[TEST %0d] PASS: spi_intr asserted before dummy read", test_no );
				pass_count = pass_count + 1;
			end
			else begin
				$display( "[TEST %0d] FAIL: spi_intr did not assert (timeout)", test_no );
				fail_count = fail_count + 1;
			end

			spi_transfer_byte( 8'h00, read_data );
			spi_cs_n = 1'b1;
			spi_mosi = 1'b0;
			repeat( 10 ) @( posedge clk );

			if( bus_valid_count === cnt_before + 1 ) begin
				$display( "[TEST %0d] PASS: bus_valid pulsed once (count=%0d)", test_no, bus_valid_count );
				pass_count = pass_count + 1;
			end
			else begin
				$display( "[TEST %0d] FAIL: bus_valid pulse count=%0d (expected %0d)", test_no, bus_valid_count, cnt_before + 1 );
				fail_count = fail_count + 1;
			end

			if( captured_io === 1'b0 && captured_write === 1'b0 && captured_address === 20'hFEDCB && captured_bus_flash_en === 1'b1 ) begin
				$display( "[TEST %0d] PASS: bus read access io=%b write=%b address=0x%05X bus_flash_en=%b", test_no, captured_io, captured_write, captured_address, captured_bus_flash_en );
				pass_count = pass_count + 1;
			end
			else begin
				$display( "[TEST %0d] FAIL: bus read access io=%b write=%b address=0x%05X (expected 0xFEDCB) bus_flash_en=%b (expected 1)", test_no, captured_io, captured_write, captured_address, captured_bus_flash_en );
				fail_count = fail_count + 1;
			end

			if( read_data === 8'h5C ) begin
				$display( "[TEST %0d] PASS: flashrom read data = 0x%02X", test_no, read_data );
				pass_count = pass_count + 1;
			end
			else begin
				$display( "[TEST %0d] FAIL: flashrom read data = 0x%02X (expected 0x5C)", test_no, read_data );
				fail_count = fail_count + 1;
			end
		end

		// ================================================================
		//	Test 13: Bus owner select (command 0x10)
		// ================================================================
		test_no = 13;
		$display( "------------------------------------------------------------" );
		$display( "[TEST %0d] Bus owner select: cmd=0x10", test_no );

		reset_n = 1'b0;
		repeat( 3 ) @( posedge clk );
		reset_n = 1'b1;
		repeat( 5 ) @( posedge clk );

		begin
			int cnt_before;
			cnt_before = bus_valid_count;

			if( bus_owner === 1'b0 ) begin
				$display( "[TEST %0d] PASS: bus_owner initial value = 0", test_no );
				pass_count = pass_count + 1;
			end
			else begin
				$display( "[TEST %0d] FAIL: bus_owner initial value = %b (expected 0)", test_no, bus_owner );
				fail_count = fail_count + 1;
			end

			spi_cs_n = 1'b0;
			repeat( 20 ) @( posedge clk );
			spi_send_byte( 8'h10 );
			spi_send_byte( 8'h01 );
			repeat( 20 ) @( posedge clk );
			spi_cs_n = 1'b1;
			spi_mosi = 1'b0;
			repeat( 10 ) @( posedge clk );

			if( bus_owner === 1'b1 && spi_intr === 1'b0 && bus_valid_count === cnt_before ) begin
				$display( "[TEST %0d] PASS: cmd=0x10 owner=1 sets bus_owner=1, no bus access", test_no );
				pass_count = pass_count + 1;
			end
			else begin
				$display( "[TEST %0d] FAIL: owner=1 bus_owner=%b spi_intr=%b bus_count=%0d", test_no, bus_owner, spi_intr, bus_valid_count );
				fail_count = fail_count + 1;
			end

			spi_cs_n = 1'b0;
			repeat( 20 ) @( posedge clk );
			spi_send_byte( 8'h10 );
			spi_send_byte( 8'h00 );
			repeat( 20 ) @( posedge clk );
			spi_cs_n = 1'b1;
			spi_mosi = 1'b0;
			repeat( 10 ) @( posedge clk );

			if( bus_owner === 1'b0 && spi_intr === 1'b0 && bus_valid_count === cnt_before ) begin
				$display( "[TEST %0d] PASS: cmd=0x10 owner=0 sets bus_owner=0, no bus access", test_no );
				pass_count = pass_count + 1;
			end
			else begin
				$display( "[TEST %0d] FAIL: owner=0 bus_owner=%b spi_intr=%b bus_count=%0d", test_no, bus_owner, spi_intr, bus_valid_count );
				fail_count = fail_count + 1;
			end
		end

		// ================================================================
		//	Test 14: Keyboard matrix bulk update (command 0x11)
		// ================================================================
		test_no = 14;
		$display( "------------------------------------------------------------" );
		$display( "[TEST %0d] Keyboard matrix bulk update: cmd=0x11", test_no );

		reset_n = 1'b0;
		repeat( 3 ) @( posedge clk );
		reset_n = 1'b1;
		repeat( 5 ) @( posedge clk );

		begin
			int cnt_before;
			int i;
			reg [7:0] expected [0:11];
			reg [7:0] led_response;

			r800_led	= 1'b1;
			pause_led	= 1'b0;
			caps_led	= 1'b1;
			kana_led	= 1'b0;

			cnt_before = bus_valid_count;
			for( i = 0; i < 12; i++ ) begin
				expected[i] = 8'h80 + i;
			end

			spi_cs_n = 1'b0;
			repeat( 20 ) @( posedge clk );
			spi_send_byte( 8'h11 );
			spi_transfer_byte( 8'h00, led_response );
			for( i = 0; i < 12; i++ ) begin
				spi_send_byte( expected[i] );
				repeat( 20 ) @( posedge clk );
			end
			repeat( 20 ) @( posedge clk );
			spi_cs_n = 1'b1;
			spi_mosi = 1'b0;
			repeat( 10 ) @( posedge clk );

			if( led_response === 8'h0A && keyboard_update_count === 12 && keyboard_rx_count === 8'd12 &&
				bus_valid_count === cnt_before && spi_intr === 1'b0 ) begin
				$display( "[TEST %0d] PASS: LED state (0x%02X) read and 12 rows updated without bus access or interrupt", test_no, led_response );
				pass_count = pass_count + 1;
			end
			else begin
				$display( "[TEST %0d] FAIL: led_response=0x%02X (expected 0x0A) valid_count=%0d rx_count=%0d bus_count=%0d spi_intr=%b",
					test_no, led_response, keyboard_update_count, keyboard_rx_count, bus_valid_count, spi_intr );
				fail_count = fail_count + 1;
			end

			for( i = 0; i < 12; i++ ) begin
				if( captured_keyboard[i] === expected[i] ) begin
					$display( "[TEST %0d] PASS: row %0d = 0x%02X", test_no, i, captured_keyboard[i] );
					pass_count = pass_count + 1;
				end
				else begin
					$display( "[TEST %0d] FAIL: row %0d = 0x%02X (expected 0x%02X)", test_no, i, captured_keyboard[i], expected[i] );
					fail_count = fail_count + 1;
				end
			end
		end

		// ================================================================
		//	Test 15: Busy check status includes SerialSRAM startup busy on bit2
		// ================================================================
		test_no = 15;
		$display( "------------------------------------------------------------" );
		$display( "[TEST %0d] Busy check status: SerialSRAM startup busy bit", test_no );

		begin
			int cnt_before;
			reg [7:0] status;

			cnt_before = bus_valid_count;
			ssram_startup_busy = 1'b1;
			spi_cs_n = 1'b0;
			repeat( 20 ) @( posedge clk );
			spi_send_byte( 8'h05 );
			spi_transfer_byte( 8'h00, status );
			repeat( 20 ) @( posedge clk );
			spi_cs_n = 1'b1;
			spi_mosi = 1'b0;
			repeat( 10 ) @( posedge clk );

			if( status === 8'h04 && bus_valid_count === cnt_before ) begin
				$display( "[TEST %0d] PASS: startup busy status = 0x%02X", test_no, status );
				pass_count = pass_count + 1;
			end
			else begin
				$display( "[TEST %0d] FAIL: startup busy status = 0x%02X, bus_count=%0d", test_no, status, bus_valid_count );
				fail_count = fail_count + 1;
			end

			ssram_startup_busy = 1'b0;
			spi_cs_n = 1'b0;
			repeat( 20 ) @( posedge clk );
			spi_send_byte( 8'h05 );
			spi_transfer_byte( 8'h00, status );
			repeat( 20 ) @( posedge clk );
			spi_cs_n = 1'b1;
			spi_mosi = 1'b0;
			repeat( 10 ) @( posedge clk );

			if( status === 8'h00 && bus_valid_count === cnt_before ) begin
				$display( "[TEST %0d] PASS: startup ready status = 0x%02X", test_no, status );
				pass_count = pass_count + 1;
			end
			else begin
				$display( "[TEST %0d] FAIL: startup ready status = 0x%02X, bus_count=%0d", test_no, status, bus_valid_count );
				fail_count = fail_count + 1;
			end
		end

		// ================================================================
		// Test 16: SLOT#1 ROM mode config (command 19h)
		// ================================================================
		test_no = 16;
		$display( "------------------------------------------------------------" );
		$display( "[TEST %0d] SLOT#1 ROM mode startup configuration", test_no );
		begin
			int cnt_before;
			reg [1:0] mode_value;
			reg [1:0] expected_mode;
			cnt_before = bus_valid_count;
			for( int mode_index = 0; mode_index < 4; mode_index++ ) begin
				mode_value = mode_index[1:0];
				expected_mode = mode_value[0] ? mode_value : 2'b00;
				spi_cs_n = 1'b0;
				repeat(20) @( posedge clk );
				spi_send_byte(8'h19);
				spi_send_byte({6'd0, mode_value});
				repeat(10) @( posedge clk );
				if( slot1_rom_mode !== expected_mode || spi_intr !== 1'b1 ) begin
					$fatal(1, "SLOT#1 mode input=%b latched=%b expected=%b intr=%b", mode_value, slot1_rom_mode, expected_mode, spi_intr);
				end
				spi_cs_n = 1'b1;
				spi_mosi = 1'b0;
				repeat(10) @( posedge clk );
			end
			if( bus_valid_count != cnt_before ) $fatal(1, "SLOT#1 mode configuration leaked to MSX bus");
			$display("[TEST %0d] PASS: 00/01/10/11 maps to physical/ASCII8/physical/ASCII16 without bus cycles", test_no);
			pass_count = pass_count + 1;
		end

		// ================================================================
		// Test 17: spi_intr shows DISK_REQ while CS=High
		// ================================================================
		test_no = 17;
		$display( "------------------------------------------------------------" );
		$display( "[TEST %0d] spi_intr = DISK_REQ while CS=High", test_no );
		begin
			bit ok;
			ok = 1'b1;
			disk_req = 1'b1;
			repeat(5) @( posedge clk );
			if( spi_intr !== 1'b1 ) begin
				$display( "[TEST %0d] FAIL: CS=High, DISK_REQ=1 -> spi_intr=%b", test_no, spi_intr );
				ok = 1'b0;
			end
			//	CS=Low にした瞬間に 0 (応答待ちと見分けがつくこと)
			spi_cs_n = 1'b0;
			#1;
			if( spi_intr !== 1'b0 ) begin
				$display( "[TEST %0d] FAIL: CS=Low right after falling edge -> spi_intr=%b", test_no, spi_intr );
				ok = 1'b0;
			end
			//	応答 (19h) の spi_intr=1 が CS=High の直後に残って見えないこと
			repeat(20) @( posedge clk );
			disk_req = 1'b0;
			spi_send_byte(8'h19);
			spi_send_byte(8'h00);
			repeat(10) @( posedge clk );
			if( spi_intr !== 1'b1 ) begin
				$display( "[TEST %0d] FAIL: 19h response spi_intr=%b", test_no, spi_intr );
				ok = 1'b0;
			end
			spi_cs_n = 1'b1;
			#1;
			if( spi_intr !== 1'b0 ) begin
				$display( "[TEST %0d] FAIL: CS=High right after rising edge, DISK_REQ=0 -> spi_intr=%b", test_no, spi_intr );
				ok = 1'b0;
			end
			repeat(5) @( posedge clk );
			if( spi_intr !== 1'b0 ) begin
				$display( "[TEST %0d] FAIL: CS=High, DISK_REQ=0 -> spi_intr=%b", test_no, spi_intr );
				ok = 1'b0;
			end
			disk_req = 1'b1;
			#1;
			if( spi_intr !== 1'b1 ) begin
				$display( "[TEST %0d] FAIL: DISK_REQ rise not visible -> spi_intr=%b", test_no, spi_intr );
				ok = 1'b0;
			end
			disk_req = 1'b0;
			if( ok ) begin
				$display( "[TEST %0d] PASS", test_no );
				pass_count = pass_count + 1;
			end
			else begin
				fail_count = fail_count + 1;
			end
		end

		// ================================================================
		//	Summary
		// ================================================================
		$display( "============================================================" );
		$display( "Results: PASS = %0d, FAIL = %0d", pass_count, fail_count );
		if ( fail_count == 0 ) $display( "All tests PASSED." );
		else                   $display( "Some tests FAILED." );
		$finish;
	end
endmodule
