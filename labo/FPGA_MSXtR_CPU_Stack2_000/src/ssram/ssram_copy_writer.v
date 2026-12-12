// -----------------------------------------------------------------------------
//	ssram_copy_writer.v
//	Copyright (C)2026 Takayuki Hara (HRA!)
//	
//	 Permission is hereby granted, free of charge, to any person obtaining a 
//	copy of this software and associated documentation files (the "Software"), 
//	to deal in the Software without restriction, including without limitation 
//	the rights to use, copy, modify, merge, publish, distribute, sublicense, 
//	and/or sell copies of the Software, and to permit persons to whom the 
//	Software is furnished to do so, subject to the following conditions:
//	
//	 The above copyright notice and this permission notice shall be included in 
//	all copies or substantial portions of the Software.
//	
//	 The Software is provided "as is", without warranty of any kind, express or 
//	implied, including but not limited to the warranties of merchantability, 
//	fitness for a particular purpose and noninfringement. In no event shall the 
//	authors or copyright holders be liable for any claim, damages or other 
//	liability, whether in an action of contract, tort or otherwise, arising 
//	from, out of or in connection with the Software or the use or other dealings 
//	in the Software.
// -----------------------------------------------------------------------------
//	Description:
//		Writes the SLOT#3-3 ROM image (streamed from ip_kanji_rom) into the
//		upper 4MB of the Serial SRAM (400000h-7FFFFFh).
//		Sits between r800_cache and ssram. While a copy byte is being
//		written, the ssram bus is owned by this module and the cache side
//		sees sram_ready = 0. The CPUs are held in reset during the copy,
//		so the cache side is normally idle.
//		It also serves 8 byte burst reads for the disk_if ROM disk (aux port),
//		arbitrated with the cache side.
// -----------------------------------------------------------------------------

module ssram_copy_writer (
	input			reset_n,
	input			clk,
	//	copy stream (ip_kanji_rom)
	input	[21:0]	copy_address,
	input	[7:0]	copy_data,
	input			copy_valid,
	output			copy_ready,
	//	cache side
	input			cache_cs,
	input	[22:0]	cache_address,
	input			cache_write,
	input			cache_valid,
	input	[7:0]	cache_wdata,
	output			cache_ready,
	input			cache_burst,
	output			cache_rdata_en,
	output			cache_burst_rdata_en,
	//	aux burst read (disk_if ROM disk)
	input			aux_req,				//	held until aux_done
	input	[22:0]	aux_address,
	output	[63:0]	aux_rdata,
	output			aux_done,
	//	ssram side
	output			sram_cs,
	output	[22:0]	sram_address,
	output			sram_write,
	output			sram_valid,
	output	[7:0]	sram_wdata,
	input			sram_ready,
	output			sram_burst,
	input			sram_rdata_en,
	input	[63:0]	sram_burst_rdata,
	input			sram_burst_rdata_en
);
	localparam [2:0] c_idle		= 3'd0;
	localparam [2:0] c_issue	= 3'd1;
	localparam [2:0] c_wait		= 3'd2;
	localparam [2:0] c_aux_issue	= 3'd3;
	localparam [2:0] c_aux_wait	= 3'd4;

	reg		[2:0]	ff_state;
	reg		[21:0]	ff_address;
	reg		[7:0]	ff_data;
	wire			w_copy;
	wire			w_aux;
	wire			w_active;

	//	The aux port gets the bus only while SSRAM is idle (ready=1) and the cache
	//	is not requesting. SSRAM returns the read data before ready, so no cache
	//	read is outstanding at that time. While the aux port owns the bus, the
	//	cache sees ready=0 and its read data strobes are masked.
	assign w_copy		= (ff_state == c_issue) || (ff_state == c_wait);
	assign w_aux		= (ff_state == c_aux_issue) || (ff_state == c_aux_wait);
	assign w_active		= w_copy || w_aux;
	assign copy_ready	= !w_active;

	assign sram_cs		= w_copy ? (ff_state == c_issue) :
						  w_aux  ? (ff_state == c_aux_issue) : cache_cs;
	assign sram_address	= w_copy ? { 1'b1, ff_address } :
						  w_aux  ? aux_address : cache_address;
	assign sram_write	= w_copy ? 1'b1 :
						  w_aux  ? 1'b0 : cache_write;
	assign sram_valid	= w_copy ? (ff_state == c_issue) :
						  w_aux  ? (ff_state == c_aux_issue) : cache_valid;
	assign sram_wdata	= w_copy ? ff_data : cache_wdata;
	assign sram_burst	= w_copy ? 1'b0 :
						  w_aux  ? 1'b1 : cache_burst;
	assign cache_ready	= w_active ? 1'b0 : sram_ready;
	assign cache_rdata_en		= w_aux ? 1'b0 : sram_rdata_en;
	assign cache_burst_rdata_en	= w_aux ? 1'b0 : sram_burst_rdata_en;
	assign aux_rdata	= sram_burst_rdata;
	assign aux_done		= (ff_state == c_aux_wait) && sram_burst_rdata_en;

	always @( posedge clk ) begin
		if( !reset_n ) begin
			ff_state	<= c_idle;
			ff_address	<= 22'd0;
			ff_data		<= 8'd0;
		end
		else begin
			case( ff_state )
			c_idle: begin
				if( copy_valid ) begin
					ff_address	<= copy_address;
					ff_data		<= copy_data;
					ff_state	<= c_issue;
				end
				else if( aux_req && sram_ready && !(cache_cs && cache_valid) ) begin
					ff_state	<= c_aux_issue;
				end
			end
			c_issue: begin
				if( sram_ready ) begin
					ff_state	<= c_wait;
				end
			end
			c_wait: begin
				if( sram_ready ) begin
					ff_state	<= c_idle;
				end
			end
			c_aux_issue: begin
				if( sram_ready ) begin
					ff_state	<= c_aux_wait;
				end
			end
			c_aux_wait: begin
				if( sram_burst_rdata_en ) begin
					ff_state	<= c_idle;
				end
			end
			default: begin
				ff_state	<= c_idle;
			end
			endcase
		end
	end
endmodule
