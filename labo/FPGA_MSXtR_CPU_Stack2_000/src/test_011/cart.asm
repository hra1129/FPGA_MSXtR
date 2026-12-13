; ============================================================================
;	test_011 cart.asm : S1990 DRAM mode (R#6 bit6 = 0)
;	  In DRAM mode the top 4 segments of MapperRAM (FCh-FFh) replace
;	    SLOT#0-0 page0/1 (MAIN-ROM) and SLOT#3-1 page0/1 (SUB-ROM, KANJI driver)
;	  and that 64KB is write protected.
;	  5FFFh of the cartridge selects the CPU (0 = Z80, else R800).
;	  The test body is copied to page3 RAM (D000h, SLOT#3-0) and runs there.
;	  F3h <- A5h pass, 5Ah fail (F4h = failing check number)
; ============================================================================
CHGCPU		:= 0x0180
BODY_DST	:= 0xD000

			org		0x4000
			defb	"AB"
			defw	0, 0, 0, 0, 0, 0, 0

			org		0x4010
entry:
			di
			ld		a, [0x5FFF]
			or		a, a
			jr		z, e_copy
			ld		a, 0x81
			call	CHGCPU
			di
e_copy:
			ld		hl, body
			ld		de, BODY_DST
			ld		bc, body_end - body
			ldir
			jp		BODY_DST

			; copied to BODY_DST: absolute targets are BODY_DST + (label - body)
body:
			; page0 = SLOT#0, page1 = SLOT#1, page2/3 = SLOT#3-0
			ld		a, 0xF4
			out		[0xA8], a
			xor		a, a
			ld		[0xFFFF], a
			; ROM mode: fill the first / last byte of segments FCh-FFh through page2
			ld		a, 0xFC
			out		[0xFE], a
			ld		a, 0x11
			ld		[0x8000], a
			ld		a, 0x12
			ld		[0xBFFF], a
			ld		a, 0xFD
			out		[0xFE], a
			ld		a, 0x21
			ld		[0x8000], a
			ld		a, 0x22
			ld		[0xBFFF], a
			ld		a, 0xFE
			out		[0xFE], a
			ld		a, 0x31
			ld		[0x8000], a
			ld		a, 0x32
			ld		[0xBFFF], a
			ld		a, 0xFF
			out		[0xFE], a
			ld		a, 0x41
			ld		[0x8000], a
			ld		a, 0x42
			ld		[0xBFFF], a
			; 1: segment FCh is writable in ROM mode
			ld		a, 0xFC
			out		[0xFE], a
			ld		hl, 0x8000
			ld		bc, 0x1101
			call	BODY_DST + (check - body)

			; DRAM mode (keep the CPU select bit)
			ld		a, 6
			out		[0xE4], a
			in		a, [0xE5]
			and		a, 0xBF
			out		[0xE5], a
			; 2: R#6 bit6 reads back 0
			ld		a, 6
			out		[0xE4], a
			in		a, [0xE5]
			and		a, 0x40
			ld		c, 2
			jp		nz, BODY_DST + (fail - body)

			; SLOT#0-0 page0/1 = segments FCh/FDh (3..6)
			ld		a, 0xF0
			out		[0xA8], a
			ld		hl, 0x0000
			ld		bc, 0x1103
			call	BODY_DST + (check - body)
			ld		hl, 0x3FFF
			ld		bc, 0x1204
			call	BODY_DST + (check - body)
			ld		hl, 0x4000
			ld		bc, 0x2105
			call	BODY_DST + (check - body)
			ld		hl, 0x7FFF
			ld		bc, 0x2206
			call	BODY_DST + (check - body)

			; SLOT#3-1 page0/1 = segments FEh/FFh (7..10)
			ld		a, 0x05
			ld		[0xFFFF], a
			ld		a, 0xFF
			out		[0xA8], a
			ld		hl, 0x0000
			ld		bc, 0x3107
			call	BODY_DST + (check - body)
			ld		hl, 0x3FFF
			ld		bc, 0x3208
			call	BODY_DST + (check - body)
			ld		hl, 0x4000
			ld		bc, 0x4109
			call	BODY_DST + (check - body)
			ld		hl, 0x7FFF
			ld		bc, 0x420A
			call	BODY_DST + (check - body)

			; 11, 12: writes to the ROM pages are ignored
			ld		a, 0x99
			ld		[0x0000], a
			ld		[0x4000], a
			ld		hl, 0x0000
			ld		bc, 0x310B
			call	BODY_DST + (check - body)
			ld		hl, 0x4000
			ld		bc, 0x410C
			call	BODY_DST + (check - body)

			; 13, 14: writes to segments FCh-FFh through the mapper are ignored
			ld		a, 0xFC
			out		[0xFE], a
			ld		a, 0x99
			ld		[0x8000], a
			ld		hl, 0x8000
			ld		bc, 0x110D
			call	BODY_DST + (check - body)
			ld		a, 0xFF
			out		[0xFE], a
			ld		a, 0x99
			ld		[0xBFFF], a
			ld		hl, 0xBFFF
			ld		bc, 0x420E
			call	BODY_DST + (check - body)

			; 15: other segments stay writable
			ld		a, 0x10
			out		[0xFE], a
			ld		a, 0x77
			ld		[0x8000], a
			ld		hl, 0x8000
			ld		bc, 0x770F
			call	BODY_DST + (check - body)

			; back to ROM mode
			ld		a, 6
			out		[0xE4], a
			in		a, [0xE5]
			or		a, 0x40
			out		[0xE5], a
			; 16, 17: SLOT#0-0 page0 = MAIN-ROM (rom0.asm: DI / LD SP,nn)
			ld		a, 0xF0
			out		[0xA8], a
			ld		hl, 0x0000
			ld		bc, 0xF310
			call	BODY_DST + (check - body)
			ld		hl, 0x0001
			ld		bc, 0x3111
			call	BODY_DST + (check - body)
			; 18, 19: segment FCh kept its data and is writable again
			ld		a, 0xFC
			out		[0xFE], a
			ld		hl, 0x8000
			ld		bc, 0x1112
			call	BODY_DST + (check - body)
			ld		a, 0x55
			ld		[0x8000], a
			ld		bc, 0x5513
			call	BODY_DST + (check - body)

			ld		a, 0xA5
			out		[0xF3], a
pass:
			jr		pass

			; In: HL = address, B = expected, C = check number
check:
			ld		a, [hl]
			cp		a, b
			ret		z
			pop		hl
fail:
			ld		a, c
			out		[0xF4], a
			ld		a, 0x5A
			out		[0xF3], a
stop:
			jr		stop
body_end:
