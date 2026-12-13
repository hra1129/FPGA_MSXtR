; MSX-View v1.3 loader (VIEW.COM)
;
; Loads msxview.mv into memory mapper segments of the RAM slot instead of
; the SLOT#3-3 Panasonic mapper of FS-A1GT.
;
;   Page 2 segment layout (every segment has file0' at 8000h):
;     idx0  : [file0' | file0']        idx1-8 : [file0' | file2-9]
;     idx9  : [file0' | system data]   idx12  : [file0' | file10]
;     idx13 : TPA page 2 segment [file0' | file1]
;     idx10 : slot of the MSX-View kanji cartridge (0 = none)
;   Kernel work area 9844h-9FFFh is moved to CF44h-D6FFh (page 3).
;   CF00h: JP PUT_P2 / CF03h: JP GET_P2 / CF40h-CF41h: file0 variables

BDOS		:= 0x0005
RDSLT		:= 0x000C
CALSLT		:= 0x001C
ENASLT		:= 0x0024
TPA_TOP		:= 0x0006
CMD_LINE	:= 0x0081

RAMAD1		:= 0xF342
RAMAD2		:= 0xF343
SCRMOD		:= 0xFCAF
EXPTBL		:= 0xFCC1
EXTBIO		:= 0xFFCA

GETCPU		:= 0x0183
CHGCPU		:= 0x0180

_DIRIO		:= 0x06
_STROUT		:= 0x09
_CURDRV		:= 0x19
_FFIRST		:= 0x40
_OPEN		:= 0x43
_CLOSE		:= 0x45
_READ		:= 0x48
_FORK		:= 0x60
_JOIN		:= 0x61
_TERM		:= 0x62
_GENV		:= 0x6B
_DOSVER		:= 0x6F

K_SLOT		:= 0xC000
K_SCRMOD	:= 0xC029
K_KMODE		:= 0xC02A
K_CPU		:= 0xC02B
K_PROC		:= 0xC02C
K_TABLE		:= 0x8002
K_ENTRY		:= 0x8012
K_SYS_A		:= 0xBBAF
K_SYS_B		:= 0xBCF5
K_PREF		:= 0xBB00
K_PREF_SIZE	:= 0x0500

WORK_TOP	:= 0xCF00
WORK_END	:= 0xD700
STUB_PUT_P2	:= 0xCF00
STUB_GET_P2	:= 0xCF03

; The stack stays where MSX-DOS put it (just below the TPA top, page 3):
; CALSLT and the mapper support routines switch page 0.  It must not
; overlap WORK_TOP-WORK_END, which setup_kernel clears.
STACK_SIZE	:= 0x0100
TPA_NEED	:= WORK_END + STACK_SIZE

STAGE0		:= 0x4000		; file0'
STAGE1		:= 0x6000		; file1
BANK_SIZE	:= 0x2000
SEG_COUNT	:= 11			; idx1-8, idx9, idx12, idx0

; mapper support routines (EXTBIO D=04h E=02h)
ALL_SEG		:= map_jt + 0x00
PUT_P2		:= map_jt + 0x24
GET_P2		:= map_jt + 0x27

			org		0x0100

start:
			call	parse_args
			push	bc
			push	de
			push	hl
			call	check_system
			call	find_kanji
			call	alloc_segments
			call	load_kernel
			call	check_z_key
			call	setup_kernel
			pop		hl
			pop		de
			pop		bc
			ld		ix, [K_ENTRY]
			jp		ix

;---------------------------------------------------------------------
; Command line: HL = 1st argument, DE = 2nd argument, BC = 1 when the
; 2nd argument exists (0 = none).
;---------------------------------------------------------------------
parse_args:
			ld		hl, CMD_LINE
			call	skip_blank
			or		a
			jr		z, pa_none
			push	hl
			pop		ix
			call	skip_word
			ld		[hl], 0
			or		a
			jr		z, pa_one
			inc		hl
			call	skip_blank
			push	hl
			pop		iy
			call	skip_word
			ld		[hl], 0
			push	ix
			pop		hl
			push	iy
			pop		de
			ld		bc, 1
			ret
pa_none:
			ld		ix, 0
pa_one:
			push	ix
			pop		hl
			ld		de, 0
			ld		bc, 0
			ret

skip_blank:
			dec		hl
sb_loop:
			inc		hl
			ld		a, [hl]
			or		a
			ret		z
			cp		0x21
			jr		c, sb_loop
			ret

skip_word:
			dec		hl
sw_loop:
			inc		hl
			ld		a, [hl]
			cp		0x21
			jr		nc, sw_loop
			ret

;---------------------------------------------------------------------
check_system:
			ld		c, _DOSVER
			call	BDOS
			and		a
			scf
			jr		nz, cs_dos_ng
			ld		a, b
			cp		2
cs_dos_ng:
			jr		nc, cs_dos_ok
			ld		de, msg_dos2
			ld		c, _STROUT
			call	BDOS
			jp		0x0000
cs_dos_ok:
			xor		a
			ld		de, 0x1100
			call	EXTBIO
			ld		[kanji_mode], a
			or		a
			ld		a, 0
			ld		de, 0x1101
			call	nz, EXTBIO

			ld		a, [EXPTBL]
			ld		hl, 0x002D
			call	RDSLT
			cp		3
			ld		de, msg_turbo_r
			jp		c, fatal

			ld		hl, [TPA_TOP]
			ld		de, TPA_NEED
			and		a
			sbc		hl, de
			jp		c, tpa_error

			ld		ix, GETCPU
			call	call_main
			ld		[cpu_mode], a
			ret

tpa_error:
			ld		hl, [TPA_TOP]
			ld		de, msg_tpa_value
			ld		a, h
			call	put_hex
			ld		a, l
			call	put_hex
			ld		de, msg_tpa
			jp		fatal

put_hex:
			push	af
			rrca
			rrca
			rrca
			rrca
			call	put_hex1
			pop		af
put_hex1:
			and		0x0F
			add		a, 0x90
			daa
			adc		a, 0x40
			daa
			ld		[de], a
			inc		de
			ret

call_main:
			ld		iy, [EXPTBL - 1]
			jp		CALSLT

;---------------------------------------------------------------------
; MSX-View kanji cartridge: "MSXViewKROM" at 4010h of slot 1 or 2.
;---------------------------------------------------------------------
find_kanji:
			ld		a, 1
			call	kj_primary
			jr		nc, kj_found
			ld		a, 2
			call	kj_primary
			jr		nc, kj_found
			xor		a
kj_found:
			ld		[kanji_slot], a
			ld		a, [RAMAD1]
			ld		h, 0x40
			jp		ENASLT

kj_primary:
			ld		c, a
			ld		b, 0
			ld		hl, EXPTBL
			add		hl, bc
			ld		a, [hl]
			and		0x80
			or		c
			jp		p, kj_check
			ld		b, 4
kj_sub:
			push	af
			push	bc
			call	kj_check
			pop		bc
			jr		nc, kj_hit
			pop		af
			add		a, 4
			djnz	kj_sub
			scf
			ret
kj_hit:
			pop		af
			or		a
			ret

kj_check:
			push	af
			ld		h, 0x40
			call	ENASLT
			ld		hl, str_kanji_id
			ld		de, 0x4010
			ld		b, 11
kc_loop:
			ld		a, [de]
			cp		[hl]
			jr		nz, kc_ng
			inc		hl
			inc		de
			djnz	kc_loop
			pop		af
			or		a
			ret
kc_ng:
			pop		af
			scf
			ret

;---------------------------------------------------------------------
alloc_segments:
			xor		a
			ld		de, 0x0402
			call	EXTBIO
			ld		[mapper_tbl], hl
			ld		a, c
			cp		SEG_COUNT
			ld		de, msg_seg
			jp		c, fatal
			ld		de, map_jt
			ld		bc, 0x30
			ldir
			call	GET_P2
			ld		[tpa_seg], a

			ld		c, _FORK
			call	BDOS
			or		a
			ld		de, msg_fork
			jp		nz, fatal
			ld		a, b
			ld		[proc_id], a

			ld		hl, segs
			ld		b, SEG_COUNT
as_loop:
			push	bc
			push	hl
			xor		a
			ld		b, 0
			call	ALL_SEG
			pop		hl
			pop		bc
			ld		de, msg_alloc
			jp		c, fatal
			ld		[hl], a
			inc		hl
			djnz	as_loop
			ret

;---------------------------------------------------------------------
load_kernel:
			ld		hl, str_env_view
			ld		de, env_view
			ld		b, 0x40
			ld		c, _GENV
			call	BDOS
			ld		a, [env_view]
			or		a
			jr		nz, lk_have_path
			ld		c, _CURDRV
			call	BDOS
			add		a, 'A'
			ld		[str_root], a
			ld		hl, env_view
			ld		de, str_root
			call	str_copy
lk_have_path:
			ld		hl, env_view
			call	add_backslash
			ld		hl, work_path
			ld		de, env_view
			call	str_copy
			ld		de, str_kernel
			call	str_cat
			ld		de, work_path
			call	open_file

			ld		de, STAGE0
			call	read_bank
			call	fill_table
			ld		de, STAGE1
			call	read_bank

			ld		a, [tpa_seg]			; idx13: file0', file1
			call	select_segment
			ld		hl, STAGE1
			ld		de, 0xA000
			ld		bc, BANK_SIZE
			ldir

			ld		hl, segs				; idx1-8: file2-9
			ld		b, 8
lk_loop:
			push	bc
			push	hl
			ld		a, [hl]
			call	select_segment
			ld		de, 0xA000
			call	read_bank
			pop		hl
			inc		hl
			pop		bc
			djnz	lk_loop

			ld		a, [segs + 9]			; idx12: file10
			call	select_segment
			call	clear_bank
			ld		de, 0xA000
			call	read_bank
			call	close_file

			ld		a, [segs + 10]			; idx0: file0'
			call	select_segment
			ld		hl, STAGE0
			ld		de, 0xA000
			ld		bc, BANK_SIZE
			ldir

			ld		a, [segs + 8]			; idx9: system data
			call	select_segment
			call	clear_bank
			ld		a, 1
			ld		[K_SYS_A], a
			ld		[K_SYS_B], a
			jp		load_pref

; PREF.MV: the first one found in the VIEWDATA (or VIEW) path list.
load_pref:
			ld		hl, str_env_data
			ld		de, env_data
			ld		b, 0x40
			ld		c, _GENV
			call	BDOS
			ld		a, [env_data]
			or		a
			jr		nz, lp_list
			ld		hl, env_data
			ld		de, env_view
			call	str_copy
lp_list:
			ld		de, env_data
lp_next:
			ld		a, e
			or		d
			ret		z
			ld		hl, work_path
			call	next_token
			push	de
			call	add_backslash
			ld		de, str_pref
			call	str_cat
			ld		de, work_path
			ld		b, 0
			ld		ix, fib
			ld		c, _FFIRST
			call	BDOS
			pop		de
			or		a
			jr		nz, lp_next
			ld		de, work_path
			call	open_file
			ld		de, K_PREF
			ld		hl, K_PREF_SIZE
			call	read_file
			jp		close_file

; idx 0-13 -> segment (kept in every copy of file0')
fill_table:
			ld		a, [segs + 10]
			ld		[STAGE0 + 2 + 0], a
			ld		hl, segs
			ld		de, STAGE0 + 2 + 1
			ld		bc, 8
			ldir
			ld		a, [segs + 8]
			ld		[STAGE0 + 2 + 9], a
			ld		a, [kanji_slot]
			ld		[STAGE0 + 2 + 10], a
			ld		a, [tpa_seg]
			ld		[STAGE0 + 2 + 11], a
			ld		[STAGE0 + 2 + 13], a
			ld		a, [segs + 9]
			ld		[STAGE0 + 2 + 12], a
			ret

; A = segment: page 2 <- segment, 8000h <- file0'
select_segment:
			call	PUT_P2
			ld		hl, STAGE0
			ld		de, 0x8000
			ld		bc, BANK_SIZE
			ldir
			ret

clear_bank:
			ld		hl, 0xA000
			ld		de, 0xA001
			ld		bc, BANK_SIZE - 1
			ld		[hl], 0
			ldir
			ret

;---------------------------------------------------------------------
; DE = path
open_file:
			ld		a, 1
			ld		c, _OPEN
			call	BDOS
			ld		de, msg_open
			or		a
			jp		nz, fatal
			ld		a, b
			ld		[file_handle], a
			ret

; DE = buffer (8KB)
read_bank:
			ld		hl, BANK_SIZE
; DE = buffer, HL = size
read_file:
			ld		a, [file_handle]
			ld		b, a
			ld		c, _READ
			call	BDOS
			or		a
			ret		z
			cp		0xC7				; .EOF
			ret		z
			ld		de, msg_read
			jp		fatal

close_file:
			ld		a, [file_handle]
			ld		b, a
			ld		c, _CLOSE
			call	BDOS
			or		a
			ret		z
			ld		de, msg_close
			jp		fatal

;---------------------------------------------------------------------
; 'z' key at start: Z80 mode
check_z_key:
			ld		e, 0xFF
			ld		c, _DIRIO
			call	BDOS
			cp		'z'
			ret		nz
			ld		a, 0x80
			ld		ix, CHGCPU
			jp		call_main

;---------------------------------------------------------------------
setup_kernel:
			di
			ld		a, [tpa_seg]
			call	PUT_P2
			ld		a, [RAMAD2]
			ld		[K_SLOT], a
			ld		a, [SCRMOD]
			ld		[K_SCRMOD], a
			ld		a, [kanji_mode]
			ld		[K_KMODE], a
			ld		a, [cpu_mode]
			ld		[K_CPU], a
			ld		a, [proc_id]
			ld		[K_PROC], a

			ld		hl, WORK_TOP
			ld		de, WORK_TOP + 1
			ld		bc, WORK_END - WORK_TOP - 1
			ld		[hl], 0
			ldir
			ld		hl, [mapper_tbl]
			ld		de, 0x24
			add		hl, de
			ld		a, 0xC3
			ld		[STUB_PUT_P2], a
			ld		[STUB_PUT_P2 + 1], hl
			inc		hl
			inc		hl
			inc		hl
			ld		[STUB_GET_P2], a
			ld		[STUB_GET_P2 + 1], hl

			ld		a, [EXPTBL]
			ld		hl, 0x0007
			call	RDSLT				; A = VDP port (98h)
			ld		c, a
			inc		c
			call	v9968_enter
			ei
			ret

;---------------------------------------------------------------------
; HL = string: append '\' unless it is empty or already ends with '\'
; (Shift_JIS aware).  HL is kept.
add_backslash:
			push	hl
			ld		a, [hl]
			or		a
			jr		z, ab_end
			ld		c, 0
ab_loop:
			ld		a, [hl]
			or		a
			jr		z, ab_tail
			call	is_sjis_lead
			jr		nc, ab_single
			inc		hl
			ld		a, [hl]
			or		a
			jr		z, ab_cut
			inc		hl
			ld		c, 0
			jr		ab_loop
ab_single:
			ld		c, 0
			cp		0x5C
			jr		nz, ab_next
			inc		c
ab_next:
			inc		hl
			jr		ab_loop
ab_cut:
			dec		hl					; drop a lead byte without trail byte
ab_put:
			ld		[hl], 0x5C
			inc		hl
			ld		[hl], 0
			jr		ab_end
ab_tail:
			ld		a, c
			or		a
			jr		z, ab_put
ab_end:
			pop		hl
			ret

; Cy = 1: A is a Shift_JIS lead byte (81h-9Fh, E0h-FCh)
is_sjis_lead:
			cp		0x81
			jr		c, il_no
			cp		0xA0
			ret		c
			cp		0xE0
			jr		c, il_no
			cp		0xFD
			ret
il_no:
			or		a
			ret

; DE = list "a;b c,..." -> HL = next item.  DE = rest (0 = end).  HL is kept.
next_token:
			push	hl
			call	skip_space
			dec		de
			dec		hl
nt_loop:
			inc		de
			inc		hl
			ld		a, [de]
			ld		[hl], a
			or		a
			jr		z, nt_end
			call	is_separator
			jr		nz, nt_loop
			inc		de
			ld		[hl], 0
nt_end:
			call	skip_space
			ld		a, [de]
			or		a
			jr		nz, nt_ret
			ld		de, 0
nt_ret:
			pop		hl
			ret

is_separator:
			cp		' '
			ret		z
			cp		0x09
			ret		z
			cp		';'
			ret		z
			cp		'='
			ret		z
			cp		','
			ret

skip_space:
			ld		a, [de]
			cp		' '
			ret		nz
			inc		de
			jr		skip_space

; HL = destination, DE = source.  HL is kept.
str_cat:
			push	hl
			xor		a
			ld		b, a
			ld		c, a
			cpir
			dec		hl
			jr		sc_copy
str_copy:
			push	hl
sc_copy:
			ld		a, [de]
			ld		[hl], a
			inc		hl
			inc		de
			or		a
			jr		nz, sc_copy
			pop		hl
			ret

;---------------------------------------------------------------------
; DE = message
fatal:
			push	de
			ld		a, [proc_id]
			or		a
			ld		b, a
			ld		c, _JOIN
			call	nz, BDOS
			ld		a, [kanji_mode]
			or		a
			ld		de, 0x1101
			call	nz, EXTBIO
			pop		de
			ld		c, _STROUT
			call	BDOS
			ld		bc, _TERM
			jp		BDOS

			include	"v9968.asm"

;---------------------------------------------------------------------
msg_dos2:
			db		"This software requires MSX-DOS version 2 or later.$"
msg_turbo_r:
			db		"This software requires [MSX turbo R] or later.$"
msg_tpa:
			db		"Cannot get enough WorkArea.", 0x0D, 0x0A
			db		"TPA top is "
msg_tpa_value:
			db		"0000h (D800h or more is required).$"
msg_seg:
			db		"Cannot get enough memory mapper segments.$"
msg_alloc:
			db		"Error occurred at allocation mapper segments.$"
msg_open:
			db		"Error occurred at file opening.$"
msg_read:
			db		"Error occurred at file reading.$"
msg_close:
			db		"Error occurred at file closing.$"
msg_fork:
			db		"Cannot fork a process.$"
str_env_view:
			db		"VIEW", 0
str_env_data:
			db		"VIEWDATA", 0
str_root:
			db		"A:", 0x5C, 0
str_kernel:
			db		"MSXVIEW.MV", 0
str_pref:
			db		"PREF.MV", 0
str_kanji_id:
			db		"MSXViewKROM"

kanji_mode:
			db		0
cpu_mode:
			db		0
proc_id:
			db		0
kanji_slot:
			db		0
tpa_seg:
			db		0
file_handle:
			db		0
mapper_tbl:
			dw		0
segs:
			space	SEG_COUNT, 0
map_jt:
			space	0x30, 0
env_view:
			space	0x40, 0
env_data:
			space	0x40, 0
work_path:
			space	0x80, 0
fib:
			space	0x40, 0
loader_end:
