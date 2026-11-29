; ============================================================================
;	cpu_bench.asm  ( CPU_BENCH.ROM : 16KB ROM at 4000h )
;	CPU instruction speed benchmark ( Z80 / R800, ROM / RAM )
;
;	build : bench_build.bat
;		make_bench.py generates bench_info.asm / bench_kernels_rom.asm /
;		bench_kernels_ram.asm ( measurement kernels )
;
;	Each kernel executes 14000 units ( 112 copies x 125 loops ) of the
;	instruction under test. The time is measured by the S1990 system timer
;	( E6h/E7h, 3.911us = 28 R800 clocks = 14 Z80 clocks ), and the time of
;	the base kernel ( the same loop without the instruction ) is subtracted.
;		R800 clocks / unit = ticks x 28 / 14000 = ticks x 2 / 1000
;		Z80  clocks / unit = ticks x 14 / 14000 = ticks / 1000
;	ROM : the kernels on this ROM ( page 1 ) are executed
;	RAM : the kernels are copied to main RAM ( BENCH_RAM_ADDR, page 2 ) and executed
; ============================================================================

CHPUT			:= 0x00A2
INITXT			:= 0x006C
MSXVER			:= 0x002D
CHGCPU			:= 0x0180
LINL40			:= 0xF3AE

SYSTIMER_L		:= 0xE6
SYSTIMER_H		:= 0xE7

COLUMNS			:= 4
RESULT			:= 0xE000						; TEST_COUNT x COLUMNS x 3 bytes
pass_table		:= 0xE200
pass_col		:= 0xE202
pass_r800		:= 0xE203
test_index		:= 0xE204
test_ticks		:= 0xE206
digit			:= 0xE208
numbuf			:= 0xE210						; 6 digits
has_r800		:= 0xE218

			include	"bench_def.asm"

			org		0x4000
			defb	0x41, 0x42
			defw	entry
			defw	0, 0, 0
			space	6, 0

entry:
			di
			ld		a, 80
			ld		[LINL40], a
			call	INITXT

			;	copy the RAM kernels to page 2 and verify
			ld		hl, ram_image
			ld		de, BENCH_RAM_ADDR
			ld		bc, ram_image_end - ram_image
			ldir
			ld		hl, ram_image
			ld		de, BENCH_RAM_ADDR
			ld		bc, ram_image_end - ram_image
verify_loop:
			ld		a, [de]
			cpi
			jp		nz, ram_error
			inc		de
			jp		pe, verify_loop

			;	clear the results ( FFFFFFh = not measured )
			ld		hl, RESULT
			ld		de, RESULT + 1
			ld		bc, TEST_COUNT * COLUMNS * 3 - 1
			ld		[hl], 0xFF
			ldir

			xor		a, a
			ld		[has_r800], a
			ld		a, [MSXVER]
			cp		a, 3
			jr		c, run_z80
			ld		a, 1
			ld		[has_r800], a
			ld		a, 0x80
			call	CHGCPU
run_z80:
			ld		hl, kr_table
			ld		bc, 0x0000					; B = R800, C = column
			call	run_pass
			ld		hl, BENCH_RAM_ADDR			; km_table
			ld		bc, 0x0001
			call	run_pass
			ld		a, [has_r800]
			or		a, a
			jr		z, show
			ld		a, 0x81
			call	CHGCPU
			ld		hl, kr_table
			ld		bc, 0x0102
			call	run_pass
			ld		hl, BENCH_RAM_ADDR
			ld		bc, 0x0103
			call	run_pass
			ld		a, 0x80
			call	CHGCPU
show:
			call	show_result
			ld		hl, msg_end
			call	puts
finish:
			jr		finish

ram_error:
			ld		hl, msg_ram_error
			call	puts
			jr		finish

; ----------------------------------------------------------------------------
;	run_pass : measure all tests
;	input : HL = kernel table, B = 1 if R800, C = column
; ----------------------------------------------------------------------------
run_pass:
			ld		[pass_table], hl
			ld		a, b
			ld		[pass_r800], a
			ld		a, c
			ld		[pass_col], a
			xor		a, a
			ld		[test_index], a
run_pass_loop:
			;	HL = test_info + index x 4
			ld		a, [test_index]
			ld		l, a
			ld		h, 0
			add		hl, hl
			add		hl, hl
			ld		de, test_info + 3
			add		hl, de
			ld		a, [hl]						; flags
			and		a, 1
			jr		z, run_pass_do
			ld		a, [pass_r800]
			or		a, a
			jr		z, run_pass_next
run_pass_do:
			dec		hl
			ld		a, [hl]						; base kernel
			push	af
			ld		a, [test_index]
			call	measure
			ld		[test_ticks], hl
			pop		af
			call	measure
			ex		de, hl						; DE = base ticks
			ld		hl, [test_ticks]
			or		a, a
			sbc		hl, de
			ld		c, 0
			jr		nc, run_pass_positive
			ld		hl, 0
run_pass_positive:
			ld		a, [pass_r800]
			or		a, a
			jr		z, run_pass_store
			add		hl, hl						; R800 : ticks x 2
			rl		c
run_pass_store:
			push	hl
			call	result_address
			pop		de
			ld		[hl], e
			inc		hl
			ld		[hl], d
			inc		hl
			ld		[hl], c
run_pass_next:
			ld		hl, test_index
			inc		[hl]
			ld		a, [hl]
			cp		a, TEST_COUNT
			jr		c, run_pass_loop
			ret

;	HL = RESULT + ( test_index x COLUMNS + pass_col ) x 3
result_address:
			ld		a, [test_index]
			add		a, a
			add		a, a
			ld		hl, pass_col
			add		a, [hl]
			ld		l, a
			ld		h, 0
			ld		e, l
			ld		d, h
			add		hl, hl
			add		hl, de
			ld		de, RESULT
			add		hl, de
			ret

; ----------------------------------------------------------------------------
;	measure : execute a kernel and return the timer ticks
;	input : A = kernel index   output : HL = ticks
;	all registers ( including IX, IY ) are broken
; ----------------------------------------------------------------------------
measure:
			ld		l, a
			ld		h, 0
			add		hl, hl
			ld		de, [pass_table]
			add		hl, de
			ld		a, [hl]
			inc		hl
			ld		h, [hl]
			ld		l, a
			di
			out		[SYSTIMER_L], a				; reset the system timer
			call	jp_hl
measure_read:
			in		a, [SYSTIMER_H]
			ld		h, a
			in		a, [SYSTIMER_L]
			ld		l, a
			in		a, [SYSTIMER_H]
			cp		a, h
			jr		nz, measure_read
			ret

jp_hl:
			jp		hl

; ----------------------------------------------------------------------------
;	show_result
; ----------------------------------------------------------------------------
show_result:
			ld		hl, msg_header
			call	puts
			xor		a, a
			ld		[test_index], a
show_loop:
			ld		a, [test_index]
			ld		l, a
			ld		h, 0
			add		hl, hl
			add		hl, hl
			ld		de, test_info
			add		hl, de
			ld		a, [hl]
			inc		hl
			ld		h, [hl]
			ld		l, a
			call	puts
			xor		a, a
			ld		[pass_col], a
show_col_loop:
			call	result_address
			call	put_value
			ld		hl, pass_col
			inc		[hl]
			ld		a, [hl]
			cp		a, COLUMNS
			jr		c, show_col_loop
			ld		hl, msg_crlf
			call	puts
			ld		hl, test_index
			inc		[hl]
			ld		a, [hl]
			cp		a, TEST_COUNT
			jr		c, show_loop
			ret

;	put " ddd.ddd" ( value / 1000 ), or "       -" if not measured
;	input : HL = address of the 24bit value
put_value:
			ld		e, [hl]
			inc		hl
			ld		d, [hl]
			inc		hl
			ld		c, [hl]
			ld		a, e
			and		a, d
			and		a, c
			inc		a
			jr		nz, put_value_num
			ld		hl, msg_none
			jp		puts
put_value_num:
			ex		de, hl						; C:HL = value
			ld		ix, numbuf
			ld		b, 0x01
			ld		de, 0x86A0					; 100000
			call	sub24
			ld		b, 0x00
			ld		de, 10000
			call	sub24
			ld		de, 1000
			call	sub24
			ld		de, 100
			call	sub24
			ld		de, 10
			call	sub24
			ld		a, l
			add		a, 0x30
			ld		[ix+0], a
			;	suppress the leading zeros of the integer part
			ld		a, [numbuf + 0]
			cp		a, 0x30
			jr		nz, put_value_print
			ld		a, 0x20
			ld		[numbuf + 0], a
			ld		a, [numbuf + 1]
			cp		a, 0x30
			jr		nz, put_value_print
			ld		a, 0x20
			ld		[numbuf + 1], a
put_value_print:
			ld		a, 0x20
			call	CHPUT
			ld		hl, numbuf
			ld		b, 3
			call	put_chars
			ld		a, 0x2E
			call	CHPUT
			ld		b, 3
put_chars:
			ld		a, [hl]
			call	CHPUT
			inc		hl
			djnz	put_chars
			ret

;	C:HL -= B:DE as many times as possible, the count ( ASCII ) is stored to [IX], IX++
sub24:
			ld		a, 0x30
			ld		[digit], a
sub24_loop:
			or		a, a
			sbc		hl, de
			ld		a, c
			sbc		a, b
			jr		c, sub24_undo
			ld		c, a
			ld		a, [digit]
			inc		a
			ld		[digit], a
			jr		sub24_loop
sub24_undo:
			add		hl, de
			ld		a, [digit]
			ld		[ix+0], a
			inc		ix
			ret

puts:
			ld		a, [hl]
			or		a, a
			ret		z
			call	CHPUT
			inc		hl
			jr		puts

;	clocks / unit ( Z80: 3.58MHz clocks, R800: 7.16MHz clocks )
msg_header:
			defb	"CPU_BENCH clocks Z80 ROM Z80 RAM R800ROM R800RAM", 0x0D, 0x0A, 0
msg_none:
			defb	"       -", 0
msg_end:
			defb	"END", 0
msg_ram_error:
			defb	"RAM error ( page 2 )", 0x0D, 0x0A, 0
msg_crlf:
			defb	0x0D, 0x0A, 0

			include	"bench_info.asm"
			include	"bench_kernels_rom.asm"

ram_image:
			binary_link	"bench_kernels_ram.bin"
ram_image_end:
rom_end:
			if rom_end > 0x8000
				error "ROM overflow"
			endif
			space	0x8000 - rom_end, 0xFF
