; ============================================================================
;	ROM Disk diagnostic body, linked for execution from page-2 RAM at 8000h.
; ============================================================================

CHPUT			:= 0x00A2
BODY_DST		:= 0x8000
SECTOR_TABLE	:= 0x8400			; LBA (word), 512 reference bytes; FFFFh ends the table
DATA_DST		:= 0x9000

R_BANK			:= 0x7FF0
R_STATUS		:= 0x7FF2
R_DRIVE			:= 0x7FF3
R_MEDIA			:= 0x7FF4
R_SECTOR		:= 0x7FF5
R_ERRCODE		:= 0x7FFA
R_IFVER			:= 0x7FFB
R_WIN			:= 0x7F00

			org		BODY_DST
body_start:
			ei
			ld		hl, msg_setup
			call	puts

			;	Page 1 = primary slot 3, secondary slot 2 (disk_if).
			di
			ld		a, 0x08
			ld		[0xFFFF], a
			in		a, [0xA8]
			and		a, 0xF3
			or		a, 0x0C
			out		[0xA8], a
			ei

			;	Use disk_if's 512-byte data buffer (DOS mapper bank 0).
			xor		a, a
			ld		[R_BANK], a
			ld		a, [R_IFVER]
			ld		[ifver_value], a
			ld		hl, msg_ifver
			call	puts
			ld		a, [ifver_value]
			call	put_hex8
			call	put_crlf
			ld		a, [ifver_value]
			cp		a, 0x03
			jp		nz, fail_ifver

			ld		hl, SECTOR_TABLE
next_sector:
			ld		e, [hl]
			inc		hl
			ld		d, [hl]
			inc		hl
			ld		a, d
			and		a, e
			cp		a, 0xFF
			jp		z, all_pass
			push	hl
			push	de
			ld		hl, msg_lba
			call	puts
			pop		hl
			push	hl
			call	put_hex16
			ld		hl, msg_read
			call	puts
			pop		hl

			ld		a, 0x01
			ld		[R_DRIVE], a
			ld		a, 0xF8
			ld		[R_MEDIA], a
			ld		a, l
			ld		[R_SECTOR + 0], a
			ld		a, h
			ld		[R_SECTOR + 1], a
			xor		a, a
			ld		[R_SECTOR + 2], a
			ld		[R_SECTOR + 3], a
			ld		a, 0x01
			ld		[R_STATUS], a

			;	Bound the wait so a stuck BUSY is reported on screen.
			ld		de, 0x0000
wait_busy:
			ld		a, [R_STATUS]
			bit		7, a
			jr		z, read_complete
			dec		de
			ld		a, d
			or		a, e
			jr		nz, wait_busy
			ld		hl, msg_timeout
			call	puts
			ld		a, [R_STATUS]
			call	put_hex8
			call	put_crlf
			jp		stop

read_complete:
			ld		a, [R_STATUS]
			bit		6, a
			jr		nz, disk_error
			ld		hl, msg_data
			call	puts

			;	Read all 512 bytes through the 64-byte DATA window.
			ld		de, DATA_DST
			ld		a, 8
copy_block:
			ld		hl, R_WIN
			ld		bc, 64
copy_byte:
			ldi
			jp		pe, copy_byte
			dec		a
			jr		nz, copy_block

			pop		de
			ld		hl, DATA_DST
			ld		bc, 512
compare_byte:
			ld		a, [de]
			cp		a, [hl]
			jr		nz, mismatch
			inc		hl
			inc		de
			dec		bc
			ld		a, b
			or		a, c
			jr		nz, compare_byte
			push	de
			ld		hl, msg_ok
			call	puts
			pop		hl
			jp		next_sector

all_pass:
			ld		hl, msg_pass
			call	puts
			jr		stop

disk_error:
			ld		hl, msg_disk_error
			call	puts
			ld		a, [R_ERRCODE]
			call	put_hex8
			call	put_crlf
			jr		stop

fail_ifver:
			ld		hl, msg_ifver_error
			call	puts
			ld		a, [ifver_value]
			call	put_hex8
			call	put_crlf
			jr		stop

mismatch:
			ld		b, a
			ld		c, [hl]
			push	bc
			ld		de, DATA_DST
			or		a, a
			sbc		hl, de
			push	hl
			ld		hl, msg_mismatch
			call	puts
			pop		hl
			call	put_hex16
			ld		hl, msg_expected
			call	puts
			pop		bc
			push	bc
			ld		a, b
			call	put_hex8
			ld		hl, msg_actual
			call	puts
			pop		bc
			ld		a, c
			call	put_hex8
			call	put_crlf

stop:
			jr		stop

puts:
			ld		a, [hl]
			or		a, a
			ret		z
			call	CHPUT
			inc		hl
			jr		puts

put_crlf:
			ld		a, 0x0D
			call	CHPUT
			ld		a, 0x0A
			jp		CHPUT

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
			jp		CHPUT

msg_setup:
			defb	"MAP SLOT 3-2", 0x0D, 0x0A, 0
msg_ifver:
			defb	"IFVER=", 0
msg_lba:
			defb	"LBA ", 0
msg_read:
			defb	"h: READ...", 0x0D, 0x0A, 0
msg_timeout:
			defb	"BUSY TIMEOUT STATUS=", 0
msg_data:
			defb	"  DATA...", 0x0D, 0x0A, 0
msg_ok:
			defb	"  OK", 0x0D, 0x0A, 0
msg_pass:
			defb	"PASS: ALL SECTORS MATCH", 0x0D, 0x0A, 0
msg_disk_error:
			defb	"DISK ERROR CODE=", 0
msg_ifver_error:
			defb	"BAD IFVER=", 0
msg_mismatch:
			defb	"  MISMATCH +", 0
msg_expected:
			defb	"h E=", 0
msg_actual:
			defb	" G=", 0

ifver_value:
			defb	0
