; ============================================================================
;	test_008 cart.asm : R800 instruction timing on RAM (CPU_BENCH kernels)
;	  bank0 4400h- : bench_kernels_ram.bin (org 8000h), copied to page2 RAM
;	  F3h <- kernel index before each kernel, A5h at the end
; ============================================================================
CHGCPU		:= 0x0180
KERNELS		:= 32
KM_SRC		:= 0x4400
KM_DST		:= 0x8000
KM_SIZE		:= 0x1C00

			org		0x4000
			defb	"AB"
			defw	0, 0, 0, 0, 0, 0, 0

			org		0x4010
entry:
			ld		a, 0x81
			call	CHGCPU
			di
			; page2 <- SLOT#3 (RAM)
			in		a, [0xA8]
			or		a, 0x30
			out		[0xA8], a
			ld		hl, KM_SRC
			ld		de, KM_DST
			ld		bc, KM_SIZE
			ldir
			ld		ix, KM_DST
			ld		c, 0
kernel_loop:
			ld		a, c
			out		[0xF3], a
			ld		l, [ix + 0]
			ld		h, [ix + 1]
			push	bc
			push	ix
			call	call_hl
			pop		ix
			pop		bc
			inc		ix
			inc		ix
			inc		c
			ld		a, c
			cp		a, KERNELS
			jr		c, kernel_loop
			ld		a, 0x40
			out		[0xF3], a
			ld		a, 0xA5
			out		[0xF3], a
pass_loop:
			jr		pass_loop

call_hl:
			jp		hl
