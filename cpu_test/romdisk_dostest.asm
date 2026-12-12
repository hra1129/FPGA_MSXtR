; ============================================================================
;	ROMDTEST.COM: ROM Disk read test through MSX-DOS2 (kernel + disk driver)
;
;	Run from A: (SD) with the internal soft switch ON, right after a reset
;	and before C: is touched.  Shows the kernel's view of C: (_DPARM), then
;	reads every sector of C: with _RDABS in three ways and compares a
;	position sensitive signature of each sector with the table that
;	make_romdisk_dostest.py appends at SIG_TABLE:
;		pass 1: 1 sector per call,  DTA 8000h (page 2)
;		pass 2: 16 sectors per call, DTA 8000h (page 2)
;		pass 3: 16 sectors per call, DTA 6000h (page 1 -> 2, SECBUF/XFER)
;	Finally the root directory of C: is listed with _FFIRST/_FNEXT.
;	Before the kernel touches C:, the disk driver's GETDPB and DSKIO are
;	called directly through CALSLT (kernel bypassed) to split driver and
;	kernel problems.
;	Disk errors are recorded by a _DEFER routine, shown at once ("!xx" via
;	the BIOS) and ignored; after DEFER_LIMIT errors the call is aborted.
;	"ROMDTEST Z" switches the CPU to Z80 mode first.
; ============================================================================

RDSLT			:= 0x000C
WRSLT			:= 0x0014
CALSLT			:= 0x001C
CHPUT			:= 0x00A2
CHGCPU			:= 0x0180
GETCPU			:= 0x0183
DRVTBL			:= 0xFB21
EXPTBL			:= 0xFCC1
DOS_BANK		:= 0x7FF0			; DOS ROM bank register (the driver is in bank 0)
DRV_DSKIO		:= 0x4010
DRV_GETDPB		:= 0x4016
DEFER_LIMIT		:= 16

BDOS			:= 0x0005
_TERM0			:= 0x00
_CONOUT			:= 0x02
_SETDTA			:= 0x1A
_RDABS			:= 0x2F
_DPARM			:= 0x31
_FFIRST			:= 0x40
_FNEXT			:= 0x41
_DEFER			:= 0x64
_DOSVER			:= 0x6F

ROM_DRIVE		:= 2				; _RDABS drive number (0 = A:): C:
DPARM_DRIVE		:= 3				; _DPARM drive number (1 = A:): C:
TOTAL_SECTORS	:= 4096
MAX_REPORT		:= 8
MAX_FILES		:= 32
SIG_TABLE		:= 0x0C00			; 4096 x (S1, S2), appended by the builder

			org		0x0100
start:
			ld		hl, msg_title
			call	puts
			ld		c, _DOSVER
			call	BDOS
			ld		a, b
			cp		a, 2
			jp		c, no_dos2
			call	cpu_option

			ld		de, defer_handler
			ld		c, _DEFER
			call	BDOS

			call	drv_test
			call	show_dparm
			ld		hl, 0x8000
			ld		a, 1
			call	run_pass
			ld		hl, 0x8000
			ld		a, 16
			call	run_pass
			ld		hl, 0x6000
			ld		a, 16
			call	run_pass
			call	list_root

			ld		de, 0
			ld		c, _DEFER
			call	BDOS
			ld		hl, msg_done
			call	puts
exit:
			ld		c, _TERM0
			jp		BDOS

no_dos2:
			ld		hl, msg_no_dos2
			call	puts
			jr		exit

; ----------------------------------------------------------------------------
;	_DEFER routine: record the error and ignore it.
;	In: A = error, C = flags, DE = sector.
; ----------------------------------------------------------------------------
defer_handler:
			ld		[defer_error], a
			ld		a, c
			ld		[defer_flags], a
			ld		[defer_sector], de
			ld		hl, defer_count
			inc		[hl]
			push	ix
			push	iy
			ld		a, '!'
			call	bios_putc
			ld		a, [defer_error]
			call	bios_hex8
			ld		a, 0x0D
			call	bios_putc
			ld		a, 0x0A
			call	bios_putc
			pop		iy
			pop		ix
			ld		a, [defer_count]
			cp		a, DEFER_LIMIT
			ld		a, 3				; ignore
			ret		c
			ld		a, 1				; abort: stops an endless error loop
			ret

bios_hex8:
			push	af
			rrca
			rrca
			rrca
			rrca
			call	bios_hex_digit
			pop		af
bios_hex_digit:
			and		a, 0x0F
			cp		a, 10
			jr		c, bios_hex_number
			add		a, 7
bios_hex_number:
			add		a, 0x30
bios_putc:
			ld		iy, [EXPTBL - 1]
			ld		ix, CHPUT
			jp		CALSLT

; ----------------------------------------------------------------------------
;	cpu_option: "Z" in the command line selects Z80 mode.  Shows the CPU.
; ----------------------------------------------------------------------------
cpu_option:
			ld		hl, 0x0080
			ld		b, [hl]
			inc		b
			jr		co_next
co_scan:
			inc		hl
			ld		a, [hl]
			and		a, 0xDF
			cp		a, 'Z'
			jr		z, co_z80
co_next:
			djnz	co_scan
			jr		co_show
co_z80:
			ld		a, 0x80				; Z80, LED on
			ld		iy, [EXPTBL - 1]
			ld		ix, CHGCPU
			call	CALSLT
			ei
co_show:
			ld		hl, msg_cpu
			call	puts
			ld		iy, [EXPTBL - 1]
			ld		ix, GETCPU
			call	CALSLT
			ei
			call	put_hex8
			jp		put_crlf

; ----------------------------------------------------------------------------
;	drv_test: call the disk driver of C: directly (no kernel).
;	GETDPB, then DSKIO reads into page 2 and page 1 (SECBUF/XFER path).
;	Each step prints its name before the call: a hang stops right there.
; ----------------------------------------------------------------------------
drv_test:
			ld		hl, msg_drv
			call	puts
			ld		hl, DRVTBL
			ld		c, ROM_DRIVE
			ld		b, 4
dt_find:
			ld		a, [hl]
			or		a, a
			jr		z, dt_none
			ld		d, a
			ld		a, c
			cp		a, d
			jr		c, dt_found
			sub		a, d
			ld		c, a
			inc		hl
			inc		hl
			djnz	dt_find
dt_none:
			ld		hl, msg_no_drive
			jp		puts

dt_found:
			inc		hl
			ld		a, [hl]
			ld		[drv_slot], a
			ld		a, c
			ld		[drv_local], a
			ld		hl, msg_slot
			call	puts
			ld		a, [drv_slot]
			call	put_hex8
			ld		hl, msg_local
			call	puts
			ld		a, [drv_local]
			call	put_hex8
			call	put_crlf

			ld		hl, msg_getdpb
			call	puts
			call	drv_bank0
			ld		hl, dpb_work
			ld		b, 19
			xor		a, a
dt_clear:
			ld		[hl], a
			inc		hl
			djnz	dt_clear
			ld		a, [drv_local]
			ld		bc, 0xF8F8			; B = FAT ID, C = media
			ld		hl, dpb_work
			ld		ix, DRV_GETDPB
			call	drv_call
			call	show_result
			ld		hl, dpb_work + 1
			ld		b, 18
dt_dump:
			ld		a, [hl]
			push	bc
			push	hl
			call	put_hex8
			pop		hl
			pop		bc
			inc		hl
			djnz	dt_dump
			ld		hl, dpb_work + 1
			ld		de, dpb_expected
			ld		b, 18
dt_cmp:
			ld		a, [de]
			cp		a, [hl]
			jr		nz, dt_dpb_ng
			inc		hl
			inc		de
			djnz	dt_cmp
			ld		hl, msg_ok
			call	puts
			jr		dt_read
dt_dpb_ng:
			ld		hl, msg_ng
			call	puts

dt_read:
			ld		hl, 0x0000
			ld		bc, 0x0100
			ld		de, 0x8000
			call	drv_read
			ld		hl, 0x0040
			ld		bc, 0x1000
			ld		de, 0x8000
			call	drv_read
			ld		hl, 0x0000
			ld		bc, 0x0100
			ld		de, 0x6000
			call	drv_read
			ld		hl, 0x0040
			ld		bc, 0x1000
			ld		de, 0x6000
			jp		drv_read

;	Select DOS ROM bank 0 (the driver bank) in the interface slot.
drv_bank0:
			ld		a, [drv_slot]
			ld		hl, DOS_BANK
			ld		e, 0
			call	WRSLT
			ei
			ret

;	CALSLT to IX in the interface slot.  AF (incl. Cy), BC, DE, HL pass through.
drv_call:
			ld		iy, [drv_slot - 1]
			call	CALSLT
			push	af
			ei
			pop		af
			ret

;	Print " CY=c A=aa B=bb " for the AF/B returned by the driver.
show_result:
			push	af
			push	bc
			ld		hl, msg_cy
			call	puts
			pop		bc
			pop		af
			push	bc
			push	af
			ld		a, '0'
			adc		a, 0
			call	putc
			ld		hl, msg_a
			call	puts
			pop		af
			call	put_hex8
			ld		hl, msg_b
			call	puts
			pop		bc
			ld		a, b
			call	put_hex8
			ld		a, ' '
			jp		putc

;	DSKIO read of B sectors from LBA HL to DE, then verify the signatures.
;	In: HL = LBA, B = sectors, DE = destination.
drv_read:
			ld		[rd_lba], hl
			ld		a, b
			ld		[rd_n], a
			ld		[rd_dst], de
			ld		hl, msg_dskio
			call	puts
			ld		hl, [rd_lba]
			call	put_hex16
			ld		hl, msg_n
			call	puts
			ld		a, [rd_n]
			call	put_hex8
			ld		hl, msg_dst
			call	puts
			ld		hl, [rd_dst]
			call	put_hex16
			call	put_crlf
			call	drv_bank0
			ld		a, [rd_n]
			ld		b, a
			ld		c, 0xF8
			ld		de, [rd_lba]
			ld		hl, [rd_dst]
			ld		a, [drv_local]
			or		a, a				; Cy = 0: read
			ld		ix, DRV_DSKIO
			call	drv_call
			call	show_result

			ld		hl, [rd_dst]
			ld		[cur_buf], hl
			ld		hl, [rd_lba]
			ld		[cur_lba], hl
			add		hl, hl
			add		hl, hl
			ld		de, SIG_TABLE
			add		hl, de
			ld		[sig_ptr], hl
			ld		a, [rd_n]
			ld		[cur_left], a
			xor		a, a
			ld		[rd_bad], a
rv_loop:
			ld		hl, [cur_buf]
			call	signature
			ld		[cur_buf], hl
			ld		hl, [sig_ptr]
			ld		de, got_sig
			ld		bc, 0x0400
rv_cmp:
			ld		a, [de]
			cp		a, [hl]
			jr		z, rv_same
			inc		c
rv_same:
			inc		hl
			inc		de
			djnz	rv_cmp
			ld		[sig_ptr], hl
			ld		a, c
			or		a, a
			jr		z, rv_next
			ld		hl, rd_bad
			inc		[hl]
rv_next:
			ld		hl, [cur_lba]
			inc		hl
			ld		[cur_lba], hl
			ld		hl, cur_left
			dec		[hl]
			jr		nz, rv_loop
			ld		a, [rd_bad]
			or		a, a
			ld		hl, msg_ok
			jp		z, puts
			ld		hl, msg_sig_ng
			call	puts
			ld		a, [rd_bad]
			call	put_hex8
			jp		put_crlf

; ----------------------------------------------------------------------------
;	show_dparm: the kernel's disk parameters of C:
; ----------------------------------------------------------------------------
show_dparm:
			ld		hl, msg_dparm
			call	puts
			ld		de, dparm_buf
			ld		l, DPARM_DRIVE
			ld		c, _DPARM
			call	BDOS
			or		a, a
			jr		z, sd_ok
			push	af
			ld		hl, msg_err
			call	puts
			pop		af
			call	put_hex8
			call	put_crlf
			jp		check_defer

sd_ok:
			ld		hl, msg_med
			call	puts
			ld		a, [dparm_buf + 11]
			call	put_hex8
			ld		hl, msg_spc
			call	puts
			ld		a, [dparm_buf + 3]
			call	put_hex8
			ld		hl, msg_res
			call	puts
			ld		hl, [dparm_buf + 4]
			call	put_hex16
			ld		hl, msg_fat
			call	puts
			ld		a, [dparm_buf + 6]
			call	put_hex8
			ld		a, '*'
			call	putc
			ld		a, [dparm_buf + 12]
			call	put_hex8
			call	put_crlf

			ld		hl, msg_dir
			call	puts
			ld		hl, [dparm_buf + 7]
			call	put_hex16
			ld		hl, msg_tot
			call	puts
			ld		hl, [dparm_buf + 9]
			call	put_hex16
			ld		hl, msg_r1
			call	puts
			ld		hl, [dparm_buf + 13]
			call	put_hex16
			ld		hl, msg_d1
			call	puts
			ld		hl, [dparm_buf + 15]
			call	put_hex16
			call	put_crlf

			ld		hl, msg_maxc
			call	puts
			ld		hl, [dparm_buf + 17]
			call	put_hex16
			ld		hl, msg_vol
			call	puts
			ld		hl, [dparm_buf + 22]
			call	put_hex16
			ld		hl, [dparm_buf + 20]
			call	put_hex16
			call	put_crlf
			jp		check_defer

; ----------------------------------------------------------------------------
;	run_pass: read sectors 0..4095 of C: with _RDABS and verify them.
;	In: HL = DTA, A = sectors per call (4096 must be a multiple).
; ----------------------------------------------------------------------------
run_pass:
			ld		[pass_buf], hl
			ld		[pass_count], a
			ld		hl, msg_pass
			call	puts
			ld		hl, [pass_buf]
			call	put_hex16
			ld		hl, msg_n
			call	puts
			ld		a, [pass_count]
			call	put_hex8
			call	put_crlf
			ld		hl, 0
			ld		[pass_lba], hl
			ld		[pass_bad], hl
			ld		hl, SIG_TABLE
			ld		[sig_ptr], hl

rp_chunk:
			ld		a, [pass_lba]
			and		a, 0x0F
			call	z, show_progress
			ld		de, [pass_buf]
			ld		c, _SETDTA
			call	BDOS
			ld		de, [pass_lba]
			ld		a, [pass_count]
			ld		h, a
			ld		l, ROM_DRIVE
			ld		c, _RDABS
			call	BDOS
			push	af
			call	check_defer
			pop		af
			or		a, a
			jr		z, rp_verify

			;	_RDABS failed: report it and skip the signatures of the chunk.
			push	af
			ld		hl, msg_cr_lba
			call	puts
			ld		hl, [pass_lba]
			call	put_hex16
			ld		hl, msg_rdabs_err
			call	puts
			pop		af
			call	put_hex8
			call	put_crlf
			call	count_bad
			ld		a, [pass_count]
			ld		b, a
			ld		hl, [sig_ptr]
			ld		de, 4
rp_skip:
			add		hl, de
			djnz	rp_skip
			ld		[sig_ptr], hl
			jr		rp_next

rp_verify:
			ld		hl, [pass_buf]
			ld		[cur_buf], hl
			ld		hl, [pass_lba]
			ld		[cur_lba], hl
			ld		a, [pass_count]
			ld		[cur_left], a
rp_sector:
			ld		hl, [cur_buf]
			call	signature
			ld		[cur_buf], hl
			ld		hl, [sig_ptr]
			ld		de, got_sig
			ld		bc, 0x0400			; B = 4 bytes, C = differences
rp_compare:
			ld		a, [de]
			cp		a, [hl]
			jr		z, rp_same
			inc		c
rp_same:
			inc		hl
			inc		de
			djnz	rp_compare
			ld		[sig_ptr], hl
			ld		a, c
			or		a, a
			call	nz, report_mismatch
			ld		hl, [cur_lba]
			inc		hl
			ld		[cur_lba], hl
			ld		hl, cur_left
			dec		[hl]
			jr		nz, rp_sector

rp_next:
			ld		a, [pass_count]
			ld		e, a
			ld		d, 0
			ld		hl, [pass_lba]
			add		hl, de
			ld		[pass_lba], hl
			ld		a, h
			cp		a, TOTAL_SECTORS / 256
			jp		c, rp_chunk

			ld		hl, msg_cr_bad
			call	puts
			ld		hl, [pass_bad]
			call	put_hex16
			ld		a, h
			or		a, l
			ld		hl, msg_ok
			jr		z, rp_result
			ld		hl, msg_ng
rp_result:
			call	puts
			ret

show_progress:
			ld		hl, msg_cr_lba
			call	puts
			ld		hl, [pass_lba]
			jp		put_hex16

;	got_sig differs from the table entry just before sig_ptr.
report_mismatch:
			call	count_bad
			ret		nc
			ld		hl, msg_cr_lba
			call	puts
			ld		hl, [cur_lba]
			call	put_hex16
			ld		hl, msg_got
			call	puts
			ld		hl, [got_sig]
			call	put_hex16
			ld		a, '/'
			call	putc
			ld		hl, [got_sig + 2]
			call	put_hex16
			ld		hl, msg_exp
			call	puts
			ld		hl, [sig_ptr]
			ld		de, 0xFFFC
			add		hl, de
			ld		e, [hl]
			inc		hl
			ld		d, [hl]
			inc		hl
			push	hl
			ex		de, hl
			call	put_hex16
			ld		a, '/'
			call	putc
			pop		hl
			ld		e, [hl]
			inc		hl
			ld		d, [hl]
			ex		de, hl
			call	put_hex16
			jp		put_crlf

;	pass_bad++.  Cy=1 while the report limit is not reached.
count_bad:
			ld		hl, [pass_bad]
			inc		hl
			ld		[pass_bad], hl
			ld		de, MAX_REPORT + 1
			or		a, a
			sbc		hl, de
			ret

;	Report the errors recorded by defer_handler since the last call.
check_defer:
			ld		a, [defer_count]
			ld		hl, defer_seen
			cp		a, [hl]
			ret		z
			ld		[hl], a
			ld		hl, msg_defer
			call	puts
			ld		a, [defer_error]
			call	put_hex8
			ld		hl, msg_flags
			call	puts
			ld		a, [defer_flags]
			call	put_hex8
			ld		hl, msg_sec
			call	puts
			ld		hl, [defer_sector]
			call	put_hex16
			ld		hl, msg_cnt
			call	puts
			ld		a, [defer_count]
			call	put_hex8
			jp		put_crlf

; ----------------------------------------------------------------------------
;	signature: S1 = 16-bit sum of the 512 bytes, S2 = 16-bit sum of the
;	running S1 values (position sensitive).
;	In: HL = data.  Out: got_sig = S1, S2; HL += 512.
; ----------------------------------------------------------------------------
signature:
			ld		de, 0
			ld		ix, 0
			ld		c, 2
sg_outer:
			ld		b, 0
sg_loop:
			ld		a, e
			add		a, [hl]
			ld		e, a
			jr		nc, sg_nc
			inc		d
sg_nc:
			add		ix, de
			inc		hl
			djnz	sg_loop
			dec		c
			jr		nz, sg_outer
			ld		[got_sig], de
			ld		[got_sig + 2], ix
			ret

; ----------------------------------------------------------------------------
;	list_root: list C:\ with _FFIRST/_FNEXT.
; ----------------------------------------------------------------------------
list_root:
			ld		hl, msg_root
			call	puts
			ld		de, root_path
			ld		b, 0x16				; hidden, system, directories
			ld		ix, fib
			ld		c, _FFIRST
			call	BDOS
			ld		b, MAX_FILES
lr_loop:
			push	af
			push	bc
			call	check_defer
			pop		bc
			pop		af
			or		a, a
			jr		nz, lr_end
			push	bc
			ld		a, ' '
			call	putc
			ld		hl, fib + 1
			call	puts
			ld		a, ' '
			call	putc
			ld		hl, [fib + 23]
			call	put_hex16
			ld		hl, [fib + 21]
			call	put_hex16
			call	put_crlf
			ld		ix, fib
			ld		c, _FNEXT
			call	BDOS
			pop		bc
			djnz	lr_loop
			xor		a, a
lr_end:
			push	af
			ld		hl, msg_end
			call	puts
			pop		af
			call	put_hex8
			jp		put_crlf

; ----------------------------------------------------------------------------
;	console output
; ----------------------------------------------------------------------------
puts:
			ld		a, [hl]
			or		a, a
			ret		z
			push	hl
			call	putc
			pop		hl
			inc		hl
			jr		puts

putc:
			push	bc
			push	de
			push	hl
			push	ix
			ld		e, a
			ld		c, _CONOUT
			call	BDOS
			pop		ix
			pop		hl
			pop		de
			pop		bc
			ret

put_crlf:
			ld		a, 0x0D
			call	putc
			ld		a, 0x0A
			jp		putc

put_hex16:
			push	hl
			ld		a, h
			call	put_hex8
			pop		hl
			ld		a, l
put_hex8:
			push	af
			rrca
			rrca
			rrca
			rrca
			call	put_hex_digit
			pop		af
put_hex_digit:
			and		a, 0x0F
			cp		a, 10
			jr		c, put_hex_number
			add		a, 7
put_hex_number:
			add		a, 0x30
			jp		putc

msg_title:
			defb	"ROM DISK DOS2 READ TEST V2", 0x0D, 0x0A, 0
msg_cpu:
			defb	"CPU=", 0
msg_drv:
			defb	"DRIVER C: (NO KERNEL)", 0x0D, 0x0A, 0
msg_no_drive:
			defb	"NO DRIVE C: IN DRVTBL", 0x0D, 0x0A, 0
msg_slot:
			defb	"SLOT=", 0
msg_local:
			defb	" LOCAL=", 0
msg_getdpb:
			defb	"GETDPB...", 0
msg_dskio:
			defb	"DSKIO LBA=", 0
msg_dst:
			defb	" DST=", 0
msg_cy:
			defb	" CY=", 0
msg_a:
			defb	" A=", 0
msg_b:
			defb	" B=", 0
msg_sig_ng:
			defb	"SIG NG=", 0
msg_no_dos2:
			defb	"MSX-DOS2 REQUIRED", 0x0D, 0x0A, 0
msg_dparm:
			defb	"DPARM C: ", 0
msg_err:
			defb	"ERR=", 0
msg_med:
			defb	0x0D, 0x0A, "MED=", 0
msg_spc:
			defb	" SPC=", 0
msg_res:
			defb	" RES=", 0
msg_fat:
			defb	" FAT=", 0
msg_dir:
			defb	"DIR=", 0
msg_tot:
			defb	" TOT=", 0
msg_r1:
			defb	" R1=", 0
msg_d1:
			defb	" D1=", 0
msg_maxc:
			defb	"MAXC=", 0
msg_vol:
			defb	" VOL=", 0
msg_pass:
			defb	"PASS DTA=", 0
msg_n:
			defb	" N=", 0
msg_cr_lba:
			defb	0x0D, "LBA ", 0
msg_rdabs_err:
			defb	" RDABS ERR=", 0
msg_got:
			defb	" G=", 0
msg_exp:
			defb	" E=", 0
msg_cr_bad:
			defb	0x0D, "BAD=", 0
msg_ok:
			defb	" OK      ", 0x0D, 0x0A, 0
msg_ng:
			defb	" NG      ", 0x0D, 0x0A, 0
msg_defer:
			defb	0x0D, "DEFER ERR=", 0
msg_flags:
			defb	" F=", 0
msg_sec:
			defb	" SEC=", 0
msg_cnt:
			defb	" N=", 0
msg_root:
			defb	"ROOT C:", 0x0D, 0x0A, 0
msg_end:
			defb	"END=", 0
msg_done:
			defb	"DONE", 0x0D, 0x0A, 0
root_path:
			defb	"C:", 0x5C, "*.*", 0

defer_count:
			defb	0
defer_seen:
			defb	0
defer_error:
			defb	0
defer_flags:
			defb	0
defer_sector:
			defw	0
pass_buf:
			defw	0
pass_count:
			defb	0
pass_lba:
			defw	0
pass_bad:
			defw	0
sig_ptr:
			defw	0
cur_buf:
			defw	0
cur_lba:
			defw	0
cur_left:
			defb	0
got_sig:
			space	4, 0
dparm_buf:
			space	32, 0
fib:
			space	64, 0
			defb	0					; IYL filler for drv_call
drv_slot:
			defb	0
drv_local:
			defb	0
rd_lba:
			defw	0
rd_n:
			defb	0
rd_dst:
			defw	0
rd_bad:
			defb	0
dpb_work:
			space	19, 0
;	DPB +1..+18 of the ROM disk (rom_dpb in driver.asm)
dpb_expected:
			defb	0xF8, 0x00, 0x02, 0x0F, 0x04, 0x01, 0x02, 0x01, 0x00
			defb	0x02, 0x70, 0x14, 0x00, 0xF7, 0x07, 0x06, 0x0D, 0x00

			space	(SIG_TABLE - $), 0
