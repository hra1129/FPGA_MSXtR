; ============================================================================
;	test_010 cart.asm : ROM disk (disk_if DRIVE=1) read on the Z80
;	  The test body is copied to page2 RAM (8000h, Serial SRAM) and runs
;	  there on the Z80 (no cache: every fetch / stack access hits SSRAM).
;	  page1 = SLOT#3-2 (disk_if), page2/3 = SLOT#3-0 (RAM).
;	  While the ROM engine is busy, the poll loop does what the disk driver
;	  does: CALL / PUSH / POP and RAM write + read back (A000h).
;	  Sectors 0..NSEC-1 are read through the DATA window into 9000h and
;	  verified (the tb preloads byte i of sector s with i + s + (i >= 256 ? 80h : 0)).
;	  F3h <- A5h pass, 5Ah data fail, 5Bh RAM read-back fail
;	  (F2h = failing sector, F1h = failing offset low)
; ============================================================================
BODY_DST	:= 0x8000
NSEC		:= 4

R_BANK		:= 0x7FF0
R_STATUS	:= 0x7FF2
R_DRIVE		:= 0x7FF3
R_MEDIA		:= 0x7FF4
R_SECTOR	:= 0x7FF5
R_IFVER		:= 0x7FFB
R_WIN		:= 0x7F00

			org		0x4000
			defb	"AB"
			defw	0, 0, 0, 0, 0, 0, 0

			org		0x4010
entry:
			di
			; page2 <- SLOT#3 (RAM)
			in		a, [0xA8]
			or		a, 0x30
			out		[0xA8], a
			ld		hl, body
			ld		de, BODY_DST
			ld		bc, body_end - body
			ldir
			jp		BODY_DST

			; position independent (JR only, CALL target is fixed below)
body:
			; page1 <- SLOT#3-2 (disk_if), page0/2/3 secondary = 0
			ld		a, 0x08
			ld		[0xFFFF], a
			in		a, [0xA8]
			and		a, 0xF3
			or		a, 0x0C
			out		[0xA8], a
			xor		a, a
			ld		[R_BANK], a
			ld		a, [R_IFVER]
			cp		a, 0x03
			jp		nz, BODY_DST + (b_fail - body)
			ld		c, 0
			ld		hl, 0x1234
b_sector:
			ld		a, 1
			ld		[R_DRIVE], a
			ld		a, 0xF8
			ld		[R_MEDIA], a
			ld		a, c
			ld		[R_SECTOR+0], a
			xor		a, a
			ld		[R_SECTOR+1], a
			ld		[R_SECTOR+2], a
			ld		[R_SECTOR+3], a
			ld		a, 1
			ld		[R_STATUS], a				; CMD = READ
			call	BODY_DST + (b_waitsub - body)
			rlca								; ERROR -> Cy
			jr		c, b_fail
			ld		de, 0x9000
b_copy:
			ld		a, [R_WIN]
			ld		[de], a
			inc		de
			ld		a, d
			cp		a, 0x92
			jr		nz, b_copy
			ld		hl, 0x9000
b_verify:
			ld		a, l
			add		a, c
			bit		0, h
			jr		z, b_low
			add		a, 0x80
b_low:
			cp		a, [hl]
			jr		nz, b_bad
			inc		hl
			ld		a, h
			cp		a, 0x92
			jr		nz, b_verify
			inc		c
			ld		a, c
			cp		a, NSEC
			jr		nz, b_sector
			ld		a, 0xA5
			out		[0xF3], a
b_pass:
			jr		b_pass
b_bad:
			ld		a, c
			out		[0xF2], a
			ld		a, l
			out		[0xF1], a
b_fail:
			ld		a, 0x5A
			out		[0xF3], a
b_stop:
			jr		b_stop
b_ramng:
			ld		a, c
			out		[0xF2], a
			ld		a, 0x5B
			out		[0xF3], a
			jr		b_stop

			; Out: A = STATUS (BUSY=0) rotated left once
b_waitsub:
			push	hl
			push	de
			push	bc
b_wait:
			inc		hl
			ld		[0xA000], hl				; RAM write while busy
			ld		de, [0xA000]				; read back
			ld		a, e
			cp		a, l
			jr		nz, b_ramng2
			ld		a, d
			cp		a, h
			jr		nz, b_ramng2
			ld		a, [R_STATUS]
			rlca
			jr		c, b_wait
			pop		bc
			pop		de
			pop		hl
			ret
b_ramng2:
			pop		bc
			jr		b_ramng
body_end:
