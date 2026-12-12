`timescale 1ns/1ps
// -----------------------------------------------------------------------------
//	panasonic_mapper test
// -----------------------------------------------------------------------------

module tb;
	reg				clk = 1'b0;
	reg				reset_n = 1'b0;
	reg				slot_cs = 1'b0;
	reg		[15:0]	bus_address = 16'd0;
	reg				bus_write = 1'b0;
	reg		[7:0]	bus_wdata = 8'd0;
	reg				bus_valid = 1'b0;
	wire			bus_ready;
	wire	[7:0]	bus_rdata;
	wire			bus_rdata_en;
	wire			ssram_sel;
	wire	[8:0]	bank;
	integer			i;

	always #11.64 clk = ~clk;

	panasonic_mapper u_dut (
		.clk			( clk			),
		.reset_n		( reset_n		),
		.slot_cs		( slot_cs		),
		.bus_address	( bus_address	),
		.bus_write		( bus_write		),
		.bus_wdata		( bus_wdata		),
		.bus_valid		( bus_valid		),
		.bus_ready		( bus_ready		),
		.bus_rdata		( bus_rdata		),
		.bus_rdata_en	( bus_rdata_en	),
		.ssram_sel		( ssram_sel		),
		.bank			( bank			)
	);

	//	Memory write: returns ssram_sel for the access
	task automatic mem_write( input [15:0] address, input [7:0] data, input expected_sel );
		begin
			@( posedge clk );
			#1;
			slot_cs = 1'b1;
			bus_address = address;
			bus_write = 1'b1;
			bus_wdata = data;
			bus_valid = 1'b1;
			#1;
			if( ssram_sel !== expected_sel ) $fatal(1, "write %04h: ssram_sel expected %0d got %0d", address, expected_sel, ssram_sel);
			if( bus_ready !== 1'b1 ) $fatal(1, "write %04h: not ready", address);
			@( posedge clk );
			#1;
			slot_cs = 1'b0;
			bus_valid = 1'b0;
			bus_write = 1'b0;
		end
	endtask

	task automatic reg_read( input [15:0] address, input [7:0] expected );
		begin
			@( posedge clk );
			#1;
			slot_cs = 1'b1;
			bus_address = address;
			bus_write = 1'b0;
			bus_valid = 1'b1;
			#1;
			if( ssram_sel !== 1'b0 ) $fatal(1, "read %04h: expected register read", address);
			@( posedge clk );
			#1;
			slot_cs = 1'b0;
			bus_valid = 1'b0;
			if( bus_rdata_en !== 1'b1 ) $fatal(1, "read %04h: no rdata_en", address);
			if( bus_rdata !== expected ) $fatal(1, "read %04h: expected %02h got %02h", address, expected, bus_rdata);
		end
	endtask

	task automatic check_mem_read( input [15:0] address, input [8:0] expected_bank );
		begin
			@( posedge clk );
			#1;
			bus_address = address;
			bus_write = 1'b0;
			#1;
			if( ssram_sel !== 1'b1 ) $fatal(1, "read %04h: expected SSRAM read", address);
			if( bank !== expected_bank ) $fatal(1, "read %04h: bank expected %03h got %03h", address, expected_bank, bank);
		end
	endtask

	initial begin
		repeat(4) @( posedge clk );
		#1 reset_n = 1'b1;

		//	reset: all banks 0, registers are not readable
		for( i = 0; i < 8; i = i + 1 ) begin
			check_mem_read( i * 16'h2000, 9'd0 );
		end
		check_mem_read( 16'h7FF0, 9'd0 );
		check_mem_read( 16'h7FF9, 9'd0 );
		$display("reset state: OK");

		//	bank low 8 bits (regions 5/6 swapped)
		mem_write( 16'h6000, 8'h10, 1'b0 );
		mem_write( 16'h6400, 8'h11, 1'b0 );
		mem_write( 16'h6800, 8'h12, 1'b0 );
		mem_write( 16'h6C00, 8'h13, 1'b0 );
		mem_write( 16'h7000, 8'h14, 1'b0 );
		mem_write( 16'h7400, 8'h15, 1'b0 );		//	-> region 6
		mem_write( 16'h7800, 8'h16, 1'b0 );		//	-> region 5
		mem_write( 16'h7FEF, 8'h17, 1'b0 );		//	region 7
		check_mem_read( 16'h0000, 9'h010 );
		check_mem_read( 16'h3FFF, 9'h011 );
		check_mem_read( 16'h4000, 9'h012 );
		check_mem_read( 16'h6000, 9'h013 );
		check_mem_read( 16'h8000, 9'h014 );
		check_mem_read( 16'hA000, 9'h016 );
		check_mem_read( 16'hC000, 9'h015 );
		check_mem_read( 16'hFFFE, 9'h017 );
		$display("bank low bits / region 5-6 swap: OK");

		//	bit8
		mem_write( 16'h7FF8, 8'b1000_0101, 1'b0 );
		check_mem_read( 16'h0000, 9'h110 );
		check_mem_read( 16'h2000, 9'h011 );
		check_mem_read( 16'h4000, 9'h112 );
		check_mem_read( 16'hE000, 9'h117 );
		//	low byte write keeps bit8
		mem_write( 16'h6000, 8'hFF, 1'b0 );
		check_mem_read( 16'h0000, 9'h1FF );
		$display("bank bit8: OK");

		//	register read back
		mem_write( 16'h7FF9, 8'h1C, 1'b0 );
		reg_read( 16'h7FF0, 8'hFF );
		reg_read( 16'h7FF5, 8'h16 );
		reg_read( 16'h7FF6, 8'h15 );
		reg_read( 16'h7FF8, 8'b1000_0101 );
		reg_read( 16'h7FF9, 8'h1C );
		check_mem_read( 16'h7FFA, 9'h013 );
		mem_write( 16'h7FF9, 8'h04, 1'b0 );
		reg_read( 16'h7FF7, 8'h17 );
		check_mem_read( 16'h7FF8, 9'h013 );
		check_mem_read( 16'h7FF9, 9'h013 );
		mem_write( 16'h7FF9, 8'h00, 1'b0 );
		check_mem_read( 16'h7FF0, 9'h013 );
		$display("register read back: OK");

		//	SRAM banks 0F0h-0FFh are writable, others are ROM
		mem_write( 16'h8000, 8'h55, 1'b0 );			//	region 4 = bank 014h (ROM)
		mem_write( 16'h6400, 8'hF0, 1'b0 );			//	region 1 = 0F0h (bit8 = 0)
		mem_write( 16'h2000, 8'hAA, 1'b1 );
		mem_write( 16'h3FFF, 8'hAA, 1'b1 );
		mem_write( 16'h6400, 8'hFF, 1'b0 );
		mem_write( 16'h2000, 8'hAA, 1'b1 );
		mem_write( 16'h6400, 8'h00, 1'b0 );
		mem_write( 16'h2000, 8'hAA, 1'b0 );
		mem_write( 16'h6400, 8'hEF, 1'b0 );
		mem_write( 16'h2000, 8'hAA, 1'b0 );
		//	bank 1F0h (bit8 = 1) is not SRAM
		mem_write( 16'h6000, 8'hF0, 1'b0 );			//	region 0 = 1F0h
		mem_write( 16'h0000, 8'hAA, 1'b0 );
		//	region 3 with SRAM bank: register area is still the register
		mem_write( 16'h6C00, 8'hF1, 1'b0 );
		check_mem_read( 16'h6000, 9'h0F1 );
		mem_write( 16'h6000, 8'hF1, 1'b0 );			//	bank register write
		mem_write( 16'h7FFA, 8'h00, 1'b1 );			//	SRAM write
		$display("SRAM bank write: OK");

		//	reset clears the registers
		@( posedge clk );
		#1 reset_n = 1'b0;
		@( posedge clk );
		#1 reset_n = 1'b1;
		check_mem_read( 16'h0000, 9'd0 );
		check_mem_read( 16'h7FF9, 9'd0 );

		$display("PASS: panasonic_mapper");
		$finish;
	end

	initial begin
		#1000000;
		$fatal(1, "test timeout");
	end
endmodule
