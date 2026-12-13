; ============================================================================
;	bios_bench_ram.asm  ( body of BIOS_BENCH.ROM, executed at C000h )
;	BIOS ( MAIN-ROM / SUB-ROM ) speed benchmark
;
;	Each item calls a BIOS routine COUNT times. The time of every call is
;	measured by the S1990 system timer ( E6h/E7h, 3.911us ), the time of an
;	empty call is subtracted, and the result is shown in us per call.
;		us x 10 = ticks x 3911 / ( 100 x COUNT )
;	SCORE = ( reference time / measured time ) x 100
;		reference : FS-A1GT Z80 ( = 100 )
;	"!" after a score : the result ( DAC ) differs from the Z80 result
;
;	turbo R : Z80 ( CHGCPU 80h ), R800 ROM ( 81h ), R800 DRAM ( 82h )
;	others  : Z80 only
; ============================================================================

RDSLT			:= 0x000C
ENASLT			:= 0x0024
MSXVER			:= 0x002D
WRTVDP			:= 0x0047
FILVRM			:= 0x0056
INITXT			:= 0x006C
CHPUT			:= 0x00A2
EXTROM			:= 0x015F
CHGCPU			:= 0x0180
REDCLK			:= 0x01F5						; SUB-ROM

DECADD			:= 0x269A
DECMUL			:= 0x27E6
DECDIV			:= 0x289F
SIN				:= 0x29AC
LOG				:= 0x2A72
SQR				:= 0x2AFF
EXP				:= 0x2B4A
FOUT			:= 0x3425

LINL40			:= 0xF3AE
RG1SAV			:= 0xF3E0
VALTYP			:= 0xF663
DAC				:= 0xF7F6
ARG				:= 0xF847
EXBRSA			:= 0xFAF8
EXPTBL			:= 0xFCC1

SYSTIMER_L		:= 0xE6
SYSTIMER_H		:= 0xE7

MODES			:= 3
BIG				:= 6							; bytes of the big numbers
ITEM_SIZE		:= 16
TICK_US_X1000	:= 3911

WORK			:= 0xD800
v_item			:= WORK + 0x00
v_mode			:= WORK + 0x01
v_count			:= WORK + 0x02
v_t0			:= WORK + 0x04
v_has_r800		:= WORK + 0x06
v_valid			:= WORK + 0x07
v_ptr			:= WORK + 0x08
v_width			:= WORK + 0x0A
v_decimals		:= WORK + 0x0B
v_ndigits		:= WORK + 0x0C
v_nscore		:= WORK + 0x0D
big_sum			:= WORK + 0x10
big_base		:= WORK + 0x18
big_a			:= WORK + 0x20
big_b			:= WORK + 0x28
big_r			:= WORK + 0x30
big_t			:= WORK + 0x38
big_total		:= WORK + 0x40
digits			:= WORK + 0x50					; 16 bytes
results			:= WORK + 0x100					; ITEM_COUNT x MODES x 4 bytes ( us x 10 )
checks			:= WORK + 0x200					; ITEM_COUNT x MODES x 8 bytes ( DAC )

			org		0xC000

main:
			di
			ld		a, 80
			ld		[LINL40], a
			call	INITXT
			;	page 1 = MAIN-ROM ( same as the BASIC environment )
			ld		a, [EXPTBL]
			ld		h, 0x40
			call	ENASLT
			di
			;	disable the VDP interrupt ( some BIOS routines execute EI )
			ld		a, [RG1SAV]
			and		a, 0xDF
			ld		b, a
			ld		c, 1
			call	WRTVDP
			di

			;	clear the results ( FFh = not measured )
			ld		hl, results
			ld		de, results + 1
			ld		bc, 0x0400 - 1
			ld		[hl], 0xFF
			ldir

			ld		hl, msg_title
			call	puts

			xor		a, a
			ld		[v_has_r800], a
			ld		a, [MSXVER]
			cp		a, 3
			jr		c, main_z80
			ld		a, 1
			ld		[v_has_r800], a
			ld		a, 0x80
			call	CHGCPU
			di
main_z80:
			;	sanity check of the Math-pack : SIN(0.5)
			call	setup_sin
			call	SIN
			call	FOUT
			push	hl
			ld		hl, msg_sin
			call	puts
			pop		hl
			call	puts
			ld		hl, msg_crlf
			call	puts
			ld		hl, msg_running
			call	puts

			xor		a, a
			call	run_mode
			ld		a, [v_has_r800]
			or		a, a
			jr		z, main_show
			ld		a, 0x81
			call	CHGCPU
			di
			ld		a, 1
			call	run_mode
			ld		a, 0x82
			call	CHGCPU
			di
			ld		a, 2
			call	run_mode
			ld		a, 0x80
			call	CHGCPU
			di
main_show:
			call	show_result
			ld		hl, msg_end
			call	puts
finish:
			jr		finish

; ----------------------------------------------------------------------------
;	run_mode : measure all items
;	input : A = mode ( 0 : Z80, 1 : R800 ROM, 2 : R800 DRAM )
; ----------------------------------------------------------------------------
run_mode:
			ld		[v_mode], a
			ld		hl, item_empty
			call	measure
			ld		hl, big_sum
			ld		de, big_base
			call	big_copy
			xor		a, a
			ld		[v_item], a
run_mode_loop:
			call	item_address
			call	measure
			;	big_a = max( sum - base, 0 )
			ld		hl, big_sum
			ld		de, big_a
			call	big_copy
			ld		de, big_a
			ld		hl, big_base
			call	big_sub
			jr		nc, run_mode_positive
			ld		hl, big_a
			call	big_clear
run_mode_positive:
			;	big_a = big_a x 3911 / ( 100 x COUNT )
			ld		bc, TICK_US_X1000
			call	big_mul16
			ld		hl, [v_ptr]
			ld		de, 6
			add		hl, de
			ld		c, [hl]
			inc		hl
			ld		b, [hl]
			ld		hl, big_b
			call	big_set16
			ld		bc, 100
			ld		hl, big_b
			call	big_mul16_hl
			call	big_div
			;	store the result
			call	result_address
			ex		de, hl
			ld		hl, big_a
			ld		bc, 4
			ldir
			;	store the check data
			call	check_address
			ex		de, hl
			ld		hl, DAC
			ld		bc, 8
			ldir
			ld		hl, v_item
			inc		[hl]
			ld		a, [hl]
			cp		a, ITEM_COUNT
			jr		c, run_mode_loop
			ret

;	HL = v_ptr = item_table + v_item x ITEM_SIZE
item_address:
			ld		a, [v_item]
			ld		l, a
			ld		h, 0
			add		hl, hl
			add		hl, hl
			add		hl, hl
			add		hl, hl
			ld		de, item_table
			add		hl, de
			ld		[v_ptr], hl
			ret

;	HL = ( v_item x MODES + v_mode )
item_mode_index:
			ld		a, [v_item]
			ld		b, a
			add		a, a
			add		a, b
			ld		hl, v_mode
			add		a, [hl]
			ld		l, a
			ld		h, 0
			ret

;	HL = results + index x 4
result_address:
			call	item_mode_index
			add		hl, hl
			add		hl, hl
			ld		de, results
			add		hl, de
			ret

;	HL = checks + index x 8
check_address:
			call	item_mode_index
			add		hl, hl
			add		hl, hl
			add		hl, hl
			ld		de, checks
			add		hl, de
			ret

; ----------------------------------------------------------------------------
;	measure : call the routine COUNT times and sum up the timer ticks
;	input : HL = item   output : big_sum = total ticks
; ----------------------------------------------------------------------------
measure:
			ld		[v_ptr], hl
			ld		de, 4
			add		hl, de
			ld		e, [hl]
			inc		hl
			ld		d, [hl]
			inc		hl
			ld		[measure_call + 1], de		; target routine
			ld		e, [hl]
			inc		hl
			ld		d, [hl]
			ld		[v_count], de
			ld		hl, big_sum
			call	big_clear
measure_loop:
			di
			ld		hl, [v_ptr]
			inc		hl
			inc		hl
			ld		a, [hl]
			inc		hl
			ld		h, [hl]
			ld		l, a
			call	jp_hl						; setup
			di
			call	read_timer
			ld		[v_t0], hl
measure_call:
			call	0							; target ( self-modified )
			di
			call	read_timer
			ld		de, [v_t0]
			or		a, a
			sbc		hl, de
			ex		de, hl
			ld		hl, big_sum
			ld		a, [hl]
			add		a, e
			ld		[hl], a
			inc		hl
			ld		a, [hl]
			adc		a, d
			ld		[hl], a
			ld		b, BIG - 2
measure_carry:
			inc		hl
			ld		a, [hl]
			adc		a, 0
			ld		[hl], a
			djnz	measure_carry
			ld		hl, [v_count]
			dec		hl
			ld		[v_count], hl
			ld		a, h
			or		a, l
			jr		nz, measure_loop
			ret

;	HL = system timer
read_timer:
			in		a, [SYSTIMER_H]
			ld		h, a
			in		a, [SYSTIMER_L]
			ld		l, a
			in		a, [SYSTIMER_H]
			cp		a, h
			jr		nz, read_timer
			ret

jp_hl:
			jp		hl

; ----------------------------------------------------------------------------
;	items
;	+0 : name ( 10 chars )   +2 : setup   +4 : target   +6 : COUNT
;	+8 : reference ( us x 10, 32bit, 0 = none )   +12 : check flag
; ----------------------------------------------------------------------------
item_empty:
			defw	0, setup_none, target_none, 100, 0, 0, 0, 0

item_table:
			defw	name_decadd, setup_add, DECADD, 100
			defd	REF_DECADD
			defw	1, 0
			defw	name_decmul, setup_add, DECMUL, 50
			defd	REF_DECMUL
			defw	1, 0
			defw	name_decdiv, setup_add, DECDIV, 50
			defd	REF_DECDIV
			defw	1, 0
			defw	name_sin, setup_sin, SIN, 20
			defd	REF_SIN
			defw	1, 0
			defw	name_sqr, setup_sqr, SQR, 20
			defd	REF_SQR
			defw	1, 0
			defw	name_exp, setup_exp, EXP, 20
			defd	REF_EXP
			defw	1, 0
			defw	name_log, setup_log, LOG, 20
			defd	REF_LOG
			defw	1, 0
			defw	name_fout, setup_fout, target_fout, 50
			defd	REF_FOUT
			defw	1, 0
			defw	name_rdslt, setup_none, target_rdslt, 50
			defd	REF_RDSLT
			defw	1, 0
			defw	name_redclk, setup_none, target_redclk, 50
			defd	REF_REDCLK
			defw	1, 0
			defw	name_filvrm, setup_none, target_filvrm, 50
			defd	REF_FILVRM
			defw	0, 0
item_table_end:
ITEM_COUNT		:= ( item_table_end - item_table ) / ITEM_SIZE

name_decadd:	defb	"DECADD    ", 0
name_decmul:	defb	"DECMUL    ", 0
name_decdiv:	defb	"DECDIV    ", 0
name_sin:		defb	"SIN       ", 0
name_sqr:		defb	"SQR       ", 0
name_exp:		defb	"EXP       ", 0
name_log:		defb	"LOG       ", 0
name_fout:		defb	"FOUT      ", 0
name_rdslt:		defb	"RDSLT x8  ", 0
name_redclk:	defb	"REDCLK x4 ", 0
name_filvrm:	defb	"FILVRM 256", 0

			include	"bios_bench_ref.asm"

;	double precision values ( BCD )
val_a:		defb	0x41, 0x12, 0x34, 0x56, 0x78, 0x90, 0x12, 0x34	; 1.2345678901234
val_b:		defb	0x41, 0x98, 0x76, 0x54, 0x32, 0x10, 0x98, 0x76	; 9.8765432109876
val_half:	defb	0x40, 0x50, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00	; 0.5
val_two:	defb	0x41, 0x20, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00	; 2
val_exp:	defb	0x41, 0x15, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00	; 1.5
val_log:	defb	0x41, 0x30, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00	; 3

setup_add:
			ld		hl, val_b
			ld		de, ARG
			ld		bc, 8
			ldir
			ld		hl, val_a
			jr		setup_dac
setup_sin:
			ld		hl, val_half
			jr		setup_dac
setup_sqr:
			ld		hl, val_two
			jr		setup_dac
setup_exp:
			ld		hl, val_exp
			jr		setup_dac
setup_log:
			ld		hl, val_log
			jr		setup_dac
setup_fout:
			ld		hl, val_a
setup_dac:
			ld		de, DAC
			ld		bc, 8
			ldir
			ld		a, 8
			ld		[VALTYP], a
setup_none:
target_none:
			ret

target_fout:
			call	FOUT
			ld		de, DAC						; check data = the string
			ld		bc, 8
			ldir
			ret

;	read 4000h of the SUB-ROM slot, 8 times
target_rdslt:
			ld		b, 8
target_rdslt_loop:
			push	bc
			ld		a, [EXBRSA]
			ld		hl, 0x4000
			call	RDSLT
			pop		bc
			djnz	target_rdslt_loop
			ld		[DAC], a
			ret

;	SUB-ROM REDCLK ( RTC block 2 register 0 ), 4 times
target_redclk:
			ld		b, 4
target_redclk_loop:
			push	bc
			ld		c, 0x20
			ld		ix, REDCLK
			call	EXTROM
			pop		bc
			djnz	target_redclk_loop
			ld		[DAC], a
			ret

;	fill VRAM 3000h-30FFh ( not used by SCREEN 0 )
target_filvrm:
			ld		hl, 0x3000
			ld		bc, 256
			xor		a, a
			jp		FILVRM

; ----------------------------------------------------------------------------
;	show_result
; ----------------------------------------------------------------------------
show_result:
			ld		hl, msg_header
			call	puts
			xor		a, a
			ld		[v_item], a
show_loop:
			call	item_address
			ld		a, [hl]
			inc		hl
			ld		h, [hl]
			ld		l, a
			call	puts
			xor		a, a
			ld		[v_mode], a
show_mode_loop:
			;	time
			call	result_address
			call	load_result
			jr		c, show_none
			ld		a, 9
			ld		e, 1
			call	print_big
			;	score
			call	calc_score
			jr		c, show_no_score
			ld		a, 6
			ld		e, 0
			call	print_big
			jr		show_check
show_none:
			ld		hl, msg_none_time
			call	puts
show_no_score:
			ld		hl, msg_none_score
			call	puts
show_check:
			call	check_mark
			call	CHPUT
			ld		hl, v_mode
			inc		[hl]
			ld		a, [hl]
			cp		a, MODES
			jr		c, show_mode_loop
			ld		hl, msg_crlf
			call	puts
			ld		hl, v_item
			inc		[hl]
			ld		a, [hl]
			cp		a, ITEM_COUNT
			jr		c, show_loop

			;	total score = average of the item scores
			ld		hl, msg_total
			call	puts
			xor		a, a
			ld		[v_mode], a
show_total_loop:
			ld		hl, big_total
			call	big_clear
			xor		a, a
			ld		[v_item], a
			ld		[v_nscore], a
show_total_item:
			call	item_address
			call	result_address
			call	load_result
			jr		c, show_total_next
			call	calc_score
			jr		c, show_total_next
			ld		hl, big_total
			ld		de, big_a
			call	big_add
			ld		hl, v_nscore
			inc		[hl]
show_total_next:
			ld		hl, v_item
			inc		[hl]
			ld		a, [hl]
			cp		a, ITEM_COUNT
			jr		c, show_total_item
			ld		hl, msg_blank_time
			call	puts
			ld		a, [v_nscore]
			or		a, a
			jr		z, show_total_none
			ld		hl, big_total
			ld		de, big_a
			call	big_copy
			ld		a, [v_nscore]
			ld		c, a
			ld		b, 0
			ld		hl, big_b
			call	big_set16
			call	big_div
			ld		a, 6
			ld		e, 0
			call	print_big
			jr		show_total_mode_next
show_total_none:
			ld		hl, msg_none_score
			call	puts
show_total_mode_next:
			ld		a, 0x20
			call	CHPUT
			ld		hl, v_mode
			inc		[hl]
			ld		a, [hl]
			cp		a, MODES
			jr		c, show_total_loop
			ld		hl, msg_crlf
			jp		puts

;	big_a = 32bit result at [HL], CF = 1 if not measured
load_result:
			ld		a, [hl]
			inc		hl
			and		a, [hl]
			inc		hl
			and		a, [hl]
			inc		hl
			and		a, [hl]
			dec		hl
			dec		hl
			dec		hl
			inc		a
			scf
			ret		z
			ld		de, big_a
			ld		bc, 4
			ldir
			xor		a, a
			ld		[de], a
			inc		de
			ld		[de], a
			ret

;	big_a = reference x 100 / result, CF = 1 if not available
calc_score:
			call	result_address
			call	load_result
			ret		c
			ld		hl, big_a
			ld		de, big_b
			call	big_copy
			ld		hl, big_b
			call	big_is_zero
			scf
			ret		z
			ld		hl, [v_ptr]
			ld		de, 8
			add		hl, de
			ld		de, big_a
			ld		bc, 4
			ldir
			xor		a, a
			ld		[de], a
			inc		de
			ld		[de], a
			ld		hl, big_a
			call	big_is_zero
			scf
			ret		z
			ld		bc, 100
			call	big_mul16
			call	big_div
			or		a, a
			ret

;	A = "!" if the check data differs from the Z80 result, otherwise " "
check_mark:
			ld		hl, [v_ptr]
			ld		de, 12
			add		hl, de
			ld		a, [hl]
			or		a, a
			jr		z, check_mark_ok
			call	result_address
			call	load_result
			jr		c, check_mark_ok			; not measured
			call	check_address
			push	hl
			ld		a, [v_mode]
			push	af
			xor		a, a
			ld		[v_mode], a
			call	check_address
			pop		af
			ld		[v_mode], a
			pop		de
			ld		b, 8
check_mark_loop:
			ld		a, [de]
			cp		a, [hl]
			jr		nz, check_mark_ng
			inc		hl
			inc		de
			djnz	check_mark_loop
check_mark_ok:
			ld		a, 0x20
			ret
check_mark_ng:
			ld		a, 0x21
			ret

; ----------------------------------------------------------------------------
;	print_big : print big_a in decimal ( big_a is broken )
;	input : A = width, E = number of decimals ( 0 or 1 )
; ----------------------------------------------------------------------------
print_big:
			ld		[v_width], a
			ld		a, e
			ld		[v_decimals], a
			xor		a, a
			ld		[v_ndigits], a
print_big_div:
			ld		bc, 10
			ld		hl, big_b
			call	big_set16
			call	big_div
			ld		a, [v_ndigits]
			ld		e, a
			ld		d, 0
			ld		hl, digits
			add		hl, de
			ld		a, [big_r]
			add		a, 0x30
			ld		[hl], a
			ld		hl, v_ndigits
			inc		[hl]
			ld		a, [v_decimals]
			cp		a, [hl]						; at least decimals + 1 digits
			jr		nc, print_big_div
			ld		hl, big_a
			call	big_is_zero
			jr		nz, print_big_div
			;	padding
			ld		a, [v_decimals]
			or		a, a
			jr		z, print_big_nodot
			ld		a, 1
print_big_nodot:
			ld		hl, v_ndigits
			add		a, [hl]
			ld		b, a
			ld		a, [v_width]
			sub		a, b
			jr		c, print_big_digits
			jr		z, print_big_digits
			ld		b, a
print_big_pad:
			ld		a, 0x20
			call	CHPUT
			djnz	print_big_pad
print_big_digits:
			ld		a, [v_ndigits]
			ld		b, a
print_big_loop:
			ld		a, [v_decimals]
			cp		a, b
			jr		nz, print_big_char
			or		a, a
			jr		z, print_big_char
			ld		a, 0x2E
			call	CHPUT
print_big_char:
			ld		e, b
			dec		e
			ld		d, 0
			ld		hl, digits
			add		hl, de
			ld		a, [hl]
			call	CHPUT
			djnz	print_big_loop
			ret

; ----------------------------------------------------------------------------
;	big number ( BIG bytes, little endian ) routines
; ----------------------------------------------------------------------------
;	[HL] = 0
big_clear:
			ld		b, BIG
			xor		a, a
big_clear_loop:
			ld		[hl], a
			inc		hl
			djnz	big_clear_loop
			ret

;	[HL] = BC
big_set16:
			push	hl
			push	bc
			call	big_clear
			pop		bc
			pop		hl
			ld		[hl], c
			inc		hl
			ld		[hl], b
			ret

;	[DE] = [HL]
big_copy:
			ld		bc, BIG
			ldir
			ret

;	Z = 1 if [HL] = 0
big_is_zero:
			ld		b, BIG
			xor		a, a
big_is_zero_loop:
			or		a, [hl]
			inc		hl
			djnz	big_is_zero_loop
			or		a, a
			ret

;	[HL] += [DE]
big_add:
			ld		b, BIG
			or		a, a
big_add_loop:
			ld		a, [de]
			adc		a, [hl]
			ld		[hl], a
			inc		hl
			inc		de
			djnz	big_add_loop
			ret

;	[DE] -= [HL], CF = borrow
big_sub:
			ld		b, BIG
			or		a, a
big_sub_loop:
			ld		a, [de]
			sbc		a, [hl]
			ld		[de], a
			inc		hl
			inc		de
			djnz	big_sub_loop
			ret

;	[HL] = [HL] x 2 + CF, CF = MSB
big_shl:
			ld		b, BIG
big_shl_loop:
			rl		[hl]
			inc		hl
			djnz	big_shl_loop
			ret

;	big_a = big_a x BC
big_mul16:
			ld		hl, big_a
;	[HL] = [HL] x BC ( HL = big_a or big_b )
big_mul16_hl:
			push	hl
			ld		de, big_t
			push	bc
			call	big_copy
			pop		bc
			pop		hl
			push	hl
			push	bc
			call	big_clear
			pop		bc
			pop		hl
			ld		a, 16
big_mul16_loop:
			push	af
			push	hl
			push	bc
			or		a, a
			call	big_shl
			pop		bc
			pop		hl
			sla		c
			rl		b
			jr		nc, big_mul16_next
			push	hl
			push	bc
			ld		de, big_t
			call	big_add
			pop		bc
			pop		hl
big_mul16_next:
			pop		af
			dec		a
			jr		nz, big_mul16_loop
			ret

;	big_a = big_a / big_b, big_r = remainder
big_div:
			ld		hl, big_r
			call	big_clear
			ld		c, BIG * 8
big_div_loop:
			ld		hl, big_a
			or		a, a
			call	big_shl
			ld		hl, big_r
			call	big_shl
			ld		de, big_r
			ld		hl, big_b
			call	big_sub
			jr		nc, big_div_one
			ld		hl, big_r
			ld		de, big_b
			call	big_add
			jr		big_div_next
big_div_one:
			ld		hl, big_a
			set		0, [hl]
big_div_next:
			dec		c
			jr		nz, big_div_loop
			ret

; ----------------------------------------------------------------------------
puts:
			ld		a, [hl]
			or		a, a
			ret		z
			call	CHPUT
			inc		hl
			jr		puts

msg_title:
			defb	"BIOS_BENCH : BIOS routine speed ( us / call, SCORE : FS-A1GT Z80 = 100 )", 0x0D, 0x0A, 0
msg_sin:
			defb	"SIN(0.5) =", 0
msg_running:
			defb	"Measuring ...", 0x0D, 0x0A, 0x0D, 0x0A, 0
msg_header:
			defb	"ITEM        Z80[us] SCORE   ROM[us] SCORE  DRAM[us] SCORE", 0x0D, 0x0A, 0
msg_total:
			defb	"TOTAL     ", 0
msg_blank_time:
			defb	"         ", 0
msg_none_time:
			defb	"        -", 0
msg_none_score:
			defb	"     -", 0
msg_end:
			defb	0x0D, 0x0A, "ROM/DRAM = R800 ( CHGCPU 81h / 82h ), ! = result mismatch", 0x0D, 0x0A, "END", 0
msg_crlf:
			defb	0x0D, 0x0A, 0
body_end:
			if body_end > WORK
				error "body overflow"
			endif
