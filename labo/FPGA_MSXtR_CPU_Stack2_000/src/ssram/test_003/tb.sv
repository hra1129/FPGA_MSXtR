// -----------------------------------------------------------------------------
//	Test of ssram_copy_writer arbitration (cache side / copy / aux burst read)
//	with ssram.v and ssram_test_model.v
//	Copyright (C)2026 Takayuki Hara (HRA!)
// -----------------------------------------------------------------------------

`timescale 1ps/1ps

module tb ();
	localparam	clk_serial_base	= 1_000_000_000/214.77272;	//	ps
	localparam	clk_base		= 1_000_000_000/42.95454;	//	ps
	localparam	CACHE_OPS		= 400;
	localparam	AUX_OPS			= 120;

	reg				clk;
	reg				clk_serial;
	reg				reset_n;

	reg		[21:0]	copy_address;
	reg		[7:0]	copy_data;
	reg				copy_valid;
	wire			copy_ready;

	reg				cache_cs;
	reg		[22:0]	cache_address;
	reg				cache_write;
	reg				cache_valid;
	reg		[7:0]	cache_wdata;
	wire			cache_ready;
	reg				cache_burst;
	wire			cache_rdata_en;
	wire			cache_burst_rdata_en;

	reg				aux_req;
	reg		[22:0]	aux_address;
	wire	[63:0]	aux_rdata;
	wire			aux_done;

	wire			sram_cs;
	wire	[22:0]	sram_address;
	wire			sram_write;
	wire			sram_valid;
	wire	[7:0]	sram_wdata;
	wire			sram_ready;
	wire			sram_burst;
	wire	[7:0]	sram_rdata;
	wire			sram_rdata_en;
	wire	[63:0]	sram_burst_rdata;
	wire			sram_burst_rdata_en;
	wire			startup_busy;

	wire			sram_sclk;
	wire			sram_ce_n;
	wire	[3:0]	sram_sio;

	int				error_count;
	int				cache_done_count;
	int				aux_done_count;
	int				aux_while_busy_count;
	bit				expect_rdata;
	bit				expect_burst;
	bit				cache_finished;

	reg		[7:0]	shadow [0:4095];

	ssram_copy_writer u_dut (
		.reset_n				( reset_n				),
		.clk					( clk					),
		.copy_address			( copy_address			),
		.copy_data				( copy_data				),
		.copy_valid				( copy_valid			),
		.copy_ready				( copy_ready			),
		.cache_cs				( cache_cs				),
		.cache_address			( cache_address			),
		.cache_write			( cache_write			),
		.cache_valid			( cache_valid			),
		.cache_wdata			( cache_wdata			),
		.cache_ready			( cache_ready			),
		.cache_burst			( cache_burst			),
		.cache_rdata_en			( cache_rdata_en		),
		.cache_burst_rdata_en	( cache_burst_rdata_en	),
		.aux_req				( aux_req				),
		.aux_address			( aux_address			),
		.aux_rdata				( aux_rdata				),
		.aux_done				( aux_done				),
		.sram_cs				( sram_cs				),
		.sram_address			( sram_address			),
		.sram_write				( sram_write			),
		.sram_valid				( sram_valid			),
		.sram_wdata				( sram_wdata			),
		.sram_ready				( sram_ready			),
		.sram_burst				( sram_burst			),
		.sram_rdata_en			( sram_rdata_en			),
		.sram_burst_rdata		( sram_burst_rdata		),
		.sram_burst_rdata_en	( sram_burst_rdata_en	)
	);

	ssram u_ssram (
		.n_reset				( reset_n				),
		.clk					( clk					),
		.clk_serial				( clk_serial			),
		.bus_cs					( sram_cs				),
		.bus_address			( sram_address			),
		.bus_write				( sram_write			),
		.bus_valid				( sram_valid			),
		.bus_wdata				( sram_wdata			),
		.bus_burst				( sram_burst			),
		.bus_ready				( sram_ready			),
		.bus_rdata				( sram_rdata			),
		.bus_rdata_en			( sram_rdata_en			),
		.bus_burst_rdata		( sram_burst_rdata		),
		.bus_burst_rdata_en		( sram_burst_rdata_en	),
		.startup_busy			( startup_busy			),
		.sram_sclk				( sram_sclk				),
		.sram_ce_n				( sram_ce_n				),
		.sram_sio				( sram_sio				)
	);

	ssram_test_model u_model (
		.sclk					( sram_sclk				),
		.cs_n					( sram_ce_n				),
		.sio					( sram_sio				)
	);

	always #( clk_serial_base / 2 ) clk_serial <= ~clk_serial;
	always #( clk_base / 2 ) clk <= ~clk;

	function automatic [7:0] rom_byte( input [22:0] address );
		rom_byte = address[7:0] ^ address[15:8] ^ { 1'b0, address[22:16] } ^ 8'h3C;
	endfunction

	//	the cache side must never see a read strobe it did not ask for
	always @( posedge clk ) begin
		if( reset_n ) begin
			if( cache_rdata_en && !expect_rdata ) begin
				$display( "[ERROR] unexpected cache_rdata_en (t=%0t)", $time );
				error_count++;
			end
			if( cache_burst_rdata_en && !expect_burst ) begin
				$display( "[ERROR] unexpected cache_burst_rdata_en (t=%0t)", $time );
				error_count++;
			end
		end
	end

	// --------------------------------------------------------------------
	//	cache side access (same handshake as r800_cache)
	// --------------------------------------------------------------------
	task automatic cache_access( input [22:0] address, input bit write, input bit burst, input [7:0] wdata,
			output [7:0] rdata, output [63:0] burst_data );
		int timeout;
		cache_cs		<= 1'b1;
		cache_valid		<= 1'b1;
		cache_address	<= address;
		cache_write		<= write;
		cache_burst		<= burst;
		cache_wdata		<= wdata;
		expect_rdata	<= !write && !burst;
		expect_burst	<= !write && burst;
		timeout = 0;
		do begin
			@( posedge clk );
			timeout++;
		end while( !cache_ready && timeout < 100000 );
		if( timeout >= 100000 ) begin
			$display( "[ERROR] cache ready timeout" );
			error_count++;
		end
		cache_cs		<= 1'b0;
		cache_valid		<= 1'b0;
		rdata			= 8'd0;
		burst_data		= 64'd0;
		if( !write ) begin
			timeout = 0;
			do begin
				@( posedge clk );
				timeout++;
			end while( !(burst ? cache_burst_rdata_en : cache_rdata_en) && timeout < 100000 );
			if( timeout >= 100000 ) begin
				$display( "[ERROR] cache read data timeout" );
				error_count++;
			end
			rdata			= sram_rdata;
			burst_data		= sram_burst_rdata;
			expect_rdata	<= 1'b0;
			expect_burst	<= 1'b0;
		end
	endtask

	// --------------------------------------------------------------------
	initial begin
		reg		[7:0]	rdata;
		reg		[63:0]	burst_data;
		reg		[22:0]	address;
		reg		[22:0]	aux_target;
		int				i, j, k, op, aop;
		reg		[7:0]	wvalue;

		error_count		= 0;
		cache_done_count = 0;
		aux_done_count	= 0;
		aux_while_busy_count = 0;
		cache_finished	= 0;
		expect_rdata	= 0;
		expect_burst	= 0;
		clk				= 1'b1;
		clk_serial		= 1'b1;
		reset_n			= 1'b0;
		copy_address	= 22'd0;
		copy_data		= 8'd0;
		copy_valid		= 1'b0;
		cache_cs		= 1'b0;
		cache_address	= 23'd0;
		cache_write		= 1'b0;
		cache_valid		= 1'b0;
		cache_wdata		= 8'd0;
		cache_burst		= 1'b0;
		aux_req			= 1'b0;
		aux_address		= 23'd0;

		//	preload after the model's own memory clear
		#1000;
		for( i = 0; i < 4096; i++ ) begin
			shadow[i] = i[7:0] ^ 8'h5A;
			u_model.mem[i] = shadow[i];
		end
		for( i = 0; i < 16384; i++ ) begin
			u_model.mem[23'h600000 + i] = rom_byte( 23'h600000 + i );
		end

		repeat( 10 ) @( posedge clk );
		reset_n = 1'b1;
		while( startup_busy ) @( posedge clk );
		repeat( 10 ) @( posedge clk );

		$display( "[TEST 1] copy stream writes 400000h-" );
		for( i = 0; i < 16; i++ ) begin
			copy_address	<= i;
			copy_data		<= 8'hC0 + i;
			copy_valid		<= 1'b1;
			do @( posedge clk ); while( !copy_ready );
			copy_valid		<= 1'b0;
			@( posedge clk );
		end
		while( !copy_ready ) @( posedge clk );
		repeat( 50 ) @( posedge clk );
		for( i = 0; i < 16; i++ ) begin
			if( u_model.mem[23'h400000 + i] !== 8'hC0 + i ) begin
				$display( "[ERROR] copy mem[%06h]=%02h", 23'h400000 + i, u_model.mem[23'h400000 + i] );
				error_count++;
			end
		end

		$display( "[TEST 2] cache traffic and aux burst reads at the same time" );
		fork
			begin
				for( op = 0; op < CACHE_OPS; op++ ) begin
					address = $urandom_range( 0, 4095 );
					case( $urandom_range( 0, 2 ) )
					0: begin
						wvalue = $urandom_range( 0, 255 );
						cache_access( address, 1'b1, 1'b0, wvalue, rdata, burst_data );
						shadow[address] = wvalue;
					end
					1: begin
						cache_access( address, 1'b0, 1'b0, 8'd0, rdata, burst_data );
						if( rdata !== shadow[address] ) begin
							$display( "[ERROR] cache read %06h=%02h expected %02h", address, rdata, shadow[address] );
							error_count++;
						end
					end
					default: begin
						address[2:0] = 3'd0;
						cache_access( address, 1'b0, 1'b1, 8'd0, rdata, burst_data );
						for( j = 0; j < 8; j++ ) begin
							if( burst_data[j * 8 +: 8] !== shadow[address + j] ) begin
								$display( "[ERROR] cache burst %06h+%0d=%02h expected %02h", address, j, burst_data[j * 8 +: 8], shadow[address + j] );
								error_count++;
							end
						end
					end
					endcase
					cache_done_count++;
					repeat( $urandom_range( 0, 3 ) ) @( posedge clk );
				end
				cache_finished = 1;
			end
			begin
				for( aop = 0; aop < AUX_OPS; aop++ ) begin
					repeat( $urandom_range( 0, 40 ) ) @( posedge clk );
					aux_target	= 23'h600000 + { $urandom_range( 0, 2047 ), 3'd0 };
					aux_address	<= aux_target;
					aux_req		<= 1'b1;
					do @( posedge clk ); while( !aux_done );
					if( !cache_finished ) begin
						aux_while_busy_count++;
					end
					for( k = 0; k < 8; k++ ) begin
						if( aux_rdata[k * 8 +: 8] !== rom_byte( aux_target + k ) ) begin
							$display( "[ERROR] aux %06h+%0d=%02h expected %02h", aux_target, k, aux_rdata[k * 8 +: 8], rom_byte( aux_target + k ) );
							error_count++;
						end
					end
					aux_req		<= 1'b0;
					aux_done_count++;
				end
			end
		join

		$display( "[TEST 3] cache data is intact after the mixed traffic" );
		for( i = 0; i < 4096; i += 7 ) begin
			cache_access( i, 1'b0, 1'b0, 8'd0, rdata, burst_data );
			if( rdata !== shadow[i] ) begin
				$display( "[ERROR] final read %06h=%02h expected %02h", i, rdata, shadow[i] );
				error_count++;
			end
		end

		repeat( 100 ) @( posedge clk );
		$display( "cache ops: %0d, aux ops: %0d (overlapped: %0d)", cache_done_count, aux_done_count, aux_while_busy_count );
		if( aux_while_busy_count < AUX_OPS / 2 ) begin
			$display( "[ERROR] aux reads did not overlap with cache traffic" );
			error_count++;
		end
		if( error_count == 0 ) begin
			$display( "[PASS] All tests passed!" );
		end
		else begin
			$display( "[FAIL] %0d error(s) detected.", error_count );
		end
		$finish;
	end
endmodule
