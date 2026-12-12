// -----------------------------------------------------------------------------
// panasonic_mapper.v
// Panasonic mapper (FS-A1GT style) for SLOT#3-3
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

// ----------------------------------------------------------------------------
//	Panasonic mapper (SLOT#3-3, 0000h-FFFEh)
//
//	8 regions of 8KB (region = CPU address [15:13]), 9bit bank registers.
//	Bank 000h-1FFh x 8KB = 4MB = Serial SRAM 400000h-7FFFFFh.
//	  Bank 000h-0EFh : FreeJE ROM
//	  Bank 0F0h-0FFh : FreeJE work RAM (128KB, volatile)
//	  Bank 100h-1FFh : ROM Disk
//	  SRAM address [22]    = 1
//	  SRAM address [21:13] = bank
//	  SRAM address [12: 0] = CPU address [12:0]
//
//	Write 6000h-7FEFh : bank[region] bit7-0 (region = address[12:10],
//	                    regions 5 and 6 are swapped)
//	Write 7FF8h       : bank[0..7] bit8 (bit i -> bank[i])
//	Write 7FF9h       : control
//	Read  7FF0h-7FF7h : bank[address[2:0]] bit7-0 (control bit2 = 1)
//	Read  7FF8h       : bank[0..7] bit8           (control bit4 = 1)
//	Read  7FF9h       : control                   (control bit3 = 1)
//	Other writes go to the Serial SRAM only when the bank of the region is
//	a SRAM bank (SRAM_BANK_FIRST - SRAM_BANK_LAST). The SRAM area is a
//	part of the image copied at boot, so it is not backed up.
//	Other reads come from the Serial SRAM.
//
//	ssram_sel = 1: the current access (slot_cs) goes to the Serial SRAM.
//	ssram_sel = 0: the access is handled by this module (bus_ready = 1).
// ----------------------------------------------------------------------------

module panasonic_mapper #(
	parameter [8:0]	SRAM_BANK_FIRST	= 9'h0F0,
	parameter [8:0]	SRAM_BANK_LAST	= 9'h0FF
) (
	input			clk,
	input			reset_n,
	//	internal bus interface (SLOT#3-3 memory access, except FFFFh)
	input			slot_cs,
	input	[15:0]	bus_address,
	input			bus_write,
	input	[7:0]	bus_wdata,
	input			bus_valid,
	output			bus_ready,
	output	[7:0]	bus_rdata,
	output			bus_rdata_en,
	//	memory map output
	output			ssram_sel,
	output	[8:0]	bank				//	SRAM address [21:13]
);
	reg		[8:0]	ff_bank [0:7];
	reg		[7:0]	ff_control;
	reg		[7:0]	ff_rdata;
	reg				ff_rdata_en;
	wire	[2:0]	w_region;
	wire	[2:0]	w_write_region;
	wire			w_bank_write;
	wire			w_register_write;
	wire			w_bank_read;
	wire			w_bit8_read;
	wire			w_control_read;
	wire			w_register_read;
	wire			w_sram_bank;
	wire	[7:0]	w_bit8;
	wire			w_access;
	integer			i;

	assign w_region			= bus_address[15:13];
	assign w_write_region	= ( bus_address[12:10] == 3'd5 ) ? 3'd6 :
							  ( bus_address[12:10] == 3'd6 ) ? 3'd5 : bus_address[12:10];

	//	6000h-7FEFh
	assign w_bank_write		= ( bus_address[15:13] == 3'd3 ) && ( bus_address[12:4] != 9'h1FF );
	assign w_register_write	= w_bank_write || ( bus_address == 16'h7FF8 ) || ( bus_address == 16'h7FF9 );

	assign w_bank_read		= ff_control[2] && ( bus_address[15:3] == 13'h0FFE );
	assign w_bit8_read		= ff_control[4] && ( bus_address == 16'h7FF8 );
	assign w_control_read	= ff_control[3] && ( bus_address == 16'h7FF9 );
	assign w_register_read	= w_bank_read || w_bit8_read || w_control_read;

	assign bank				= ff_bank[ w_region ];
	assign w_sram_bank		= ( bank >= SRAM_BANK_FIRST ) && ( bank <= SRAM_BANK_LAST );
	assign ssram_sel		= bus_write ? ( !w_register_write && w_sram_bank ) : !w_register_read;
	assign w_access			= slot_cs && bus_valid && !ssram_sel;

	assign w_bit8			= { ff_bank[7][8], ff_bank[6][8], ff_bank[5][8], ff_bank[4][8],
								ff_bank[3][8], ff_bank[2][8], ff_bank[1][8], ff_bank[0][8] };

	// ---------------------------------------------------------
	//	Mapper registers
	// ---------------------------------------------------------
	always @( posedge clk ) begin
		if( !reset_n ) begin
			for( i = 0; i < 8; i = i + 1 ) begin
				ff_bank[i] <= 9'd0;
			end
			ff_control <= 8'd0;
		end
		else if( w_access && bus_write ) begin
			if( w_bank_write ) begin
				ff_bank[ w_write_region ][7:0] <= bus_wdata;
			end
			else if( bus_address == 16'h7FF8 ) begin
				for( i = 0; i < 8; i = i + 1 ) begin
					ff_bank[i][8] <= bus_wdata[i];
				end
			end
			else if( bus_address == 16'h7FF9 ) begin
				ff_control <= bus_wdata;
			end
		end
	end

	// ---------------------------------------------------------
	//	Register read
	// ---------------------------------------------------------
	always @( posedge clk ) begin
		if( !reset_n ) begin
			ff_rdata	<= 8'd0;
			ff_rdata_en	<= 1'b0;
		end
		else if( w_access && !bus_write ) begin
			if( w_bank_read ) begin
				ff_rdata <= ff_bank[ bus_address[2:0] ][7:0];
			end
			else if( w_bit8_read ) begin
				ff_rdata <= w_bit8;
			end
			else begin
				ff_rdata <= ff_control;
			end
			ff_rdata_en	<= 1'b1;
		end
		else begin
			ff_rdata_en	<= 1'b0;
		end
	end

	assign bus_ready	= 1'b1;
	assign bus_rdata	= ff_rdata;
	assign bus_rdata_en	= ff_rdata_en;
endmodule
