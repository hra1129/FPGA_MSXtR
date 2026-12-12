; ============================================================================
;	ROM Disk direct-read diagnostic (16KB cartridge ROM)
;	The copied body is linked at 8000h and stored at ROM address 6000h.
; ============================================================================

CHPUT			:= 0x00A2
INITXT			:= 0x006C
CHGCPU			:= 0x0180
LINL40			:= 0xF3AE

BODY_SRC		:= 0x6000
BODY_DST		:= 0x8000
BODY_SIZE		:= 0x1000

			org		0x4000
			defb	0x41, 0x42
			defw	entry
			defw	0, 0, 0, 0, 0, 0

entry:
			ld		sp, 0xF000
			ld		a, 40
			ld		[LINL40], a
			call	INITXT
			ld		hl, msg_title
			call	puts_rom

			;	Run in R800 ROM mode, as on the target machine.
			ld		a, 0x81
			call	CHGCPU
			di

			;	Copy code linked for 8000h into page-2 main RAM.
			ld		hl, BODY_SRC
			ld		de, BODY_DST
			ld		bc, BODY_SIZE
			ldir
			jp		BODY_DST

puts_rom:
			ld		a, [hl]
			or		a, a
			ret		z
			call	CHPUT
			inc		hl
			jr		puts_rom

msg_title:
			defb	"ROM DISK DIRECT TEST V2", 0x0D, 0x0A
			defb	"NO DOS / NO SD REQUIRED", 0x0D, 0x0A, 0
