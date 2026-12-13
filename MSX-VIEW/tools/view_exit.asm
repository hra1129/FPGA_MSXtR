; MSX-View v1.3: VDP restore routine called by the exit code (file7 A609h).
; Placed in the free area of file0 (9844h-), which every page-2 segment
; of the kernel has.  Leaves the VDP in the V9958 compatible mode.

RDSLT		:= 0x000C
EXPTBL		:= 0xFCC1

			org		0x9844

view_exit_vdp:
			ld		a, [EXPTBL]
			ld		hl, 0x0007
			call	RDSLT			; A = VDP port (98h)
			ld		c, a
			inc		c
			jp		v9968_leave

			include	"v9968.asm"
