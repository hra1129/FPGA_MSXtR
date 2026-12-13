; MSX-View v1.3: glyph adaptive 16x16 -> 12x12 font reduction.
; Placed in the free area of file0 (after the exit routine), which every
; page-2 segment of the kernel has.  file3 AD43h jumps here instead of
; the fixed Bresenham OR reduction.
;
; Each axis drops lines by merging (OR) adjacent lines.  For every
; adjacent pair the cost is
;   8 * (pixels that would touch a neighbour line)
; + 2 * (differing pixels, when both lines have pixels)
; + 1 (unless the merge is at a position of the fixed reduction)
; and the first pair of the lowest cost is merged, one by one.
;
; Rows: 16 -> 12.  Columns: in proportional mode the kernel trims the blank
; margins converted by the fixed reduction (AC5Fh, also used to measure
; text widths without the glyph), so the ink columns E .. 15-D of the 16
; dot glyph are reduced into the columns L .. 11-R that the kernel shows.

SRC_W		:= 0xC977
SRC_H		:= 0xC978
DST_W		:= 0xC97A
DST_H		:= 0xC97B
STRIDE		:= 0xC995
GLYPH		:= 0xC9B0
MARGIN_R	:= 0xC96E			; 12 dot margins of the glyph being drawn
MARGIN_L	:= 0xC96F
PITCH		:= 0xC9AF			; bit 3: fixed pitch (no margins)
ORG_SCALE	:= 0xAD46			; original code after "ld hl, 0CAACh"
ORG_TMP		:= 0xCAAC
ORG_MARGIN	:= 0xAC5F			; original margin conversion

			org		0x9900

			jp		font12
			jp		margin12

font12:
			ld		a, [SRC_W]
			cp		a, 16
			jr		nz, font12_original
			ld		a, [SRC_H]
			cp		a, 16
			jr		nz, font12_original
			ld		a, [DST_W]
			cp		a, 12
			jr		nz, font12_original
			ld		a, [DST_H]
			cp		a, 12
			jr		nz, font12_original
			ld		a, [STRIDE]
			cp		a, 2
			jr		z, font12_adaptive
font12_original:
			ld		hl, ORG_TMP
			jp		ORG_SCALE

; file3 AC40h: E = left, D = right blank columns of the 16 dot glyph.
; They are kept for font12 and converted by the original AC5Fh.
margin12:
			push	af
			ld		a, e
			ld		[src_l], a
			ld		a, d
			ld		[src_r], a
			pop		af
			jp		ORG_MARGIN

font12_adaptive:
			push	ix
			push	iy
			; rows
			ld		hl, GLYPH
			ld		de, plan_g
			ld		bc, 32
			ldir
			ld		a, 16
			ld		[plan_n], a
			ld		a, 4
			ld		[plan_k], a
			xor		a, a
			ld		[plan_off], a
			call	plan
			ld		hl, plan_map
			ld		de, map_y
			ld		bc, 16
			ldir
			call	font12_span
			; columns: transpose (row r -> bit r)
			ld		hl, plan_g
			ld		b, 32
font12_clear_g:
			ld		[hl], 0
			inc		hl
			djnz	font12_clear_g
			ld		iy, GLYPH
			ld		d, 16
			ld		c, 1
			ld		e, 0
font12_col_row:
			ld		hl, plan_g
			push	de
			ld		d, 0
			add		hl, de
			pop		de
			ld		a, [iy + 0]
			call	font12_col8
			ld		a, [iy + 1]
			call	font12_col8
			inc		iy
			inc		iy
			rlc		c
			jr		nc, font12_col_next
			inc		e
font12_col_next:
			dec		d
			jr		nz, font12_col_row
			; g[0 ..] = columns E .. 15-D
			ld		a, [span_e]
			ld		[plan_off], a
			add		a, a
			ld		c, a
			ld		b, 0
			ld		hl, plan_g
			add		hl, bc
			ld		de, plan_g
			ld		a, [span_n]
			ld		[plan_n], a
			add		a, a
			ld		c, a
			ldir
			ld		a, [span_k]
			ld		[plan_k], a
			call	plan
			; map_x: 0 .. E-1 -> L, E .. 15-D -> L + plan_map, 16-D .. 15 -> 11-R
			ld		hl, map_x
			ld		a, [span_l]
			ld		c, a
			ld		a, [span_e]
			or		a, a
			jr		z, font12_map_mid
			ld		b, a
font12_map_left:
			ld		[hl], c
			inc		hl
			djnz	font12_map_left
font12_map_mid:
			ld		de, plan_map
			ld		a, [span_n]
			ld		b, a
font12_map_mid_loop:
			ld		a, [de]
			add		a, c
			ld		[hl], a
			inc		hl
			inc		de
			djnz	font12_map_mid_loop
			ld		a, [span_d]
			or		a, a
			jr		z, font12_map_done
			ld		b, a
			ld		a, [span_r]
			ld		c, a
			ld		a, 11
			sub		a, c
font12_map_right:
			ld		[hl], a
			inc		hl
			djnz	font12_map_right
font12_map_done:
			; scale
			ld		hl, out_rows
			ld		b, 32
font12_clear_out:
			ld		[hl], 0
			inc		hl
			djnz	font12_clear_out
			ld		iy, GLYPH
			ld		ix, map_y
			ld		b, 16
font12_out_row:
			push	bc
			ld		de, 0
			ld		hl, map_x
			ld		a, [iy + 0]
			call	font12_row8
			ld		a, [iy + 1]
			call	font12_row8
			ld		a, [ix + 0]
			add		a, a
			ld		c, a
			ld		b, 0
			ld		hl, out_rows
			add		hl, bc
			ld		a, [hl]
			or		a, d
			ld		[hl], a
			inc		hl
			ld		a, [hl]
			or		a, e
			ld		[hl], a
			inc		iy
			inc		iy
			inc		ix
			pop		bc
			djnz	font12_out_row
			ld		hl, out_rows
			ld		de, GLYPH
			ld		bc, 32
			ldir
			pop		iy
			pop		ix
			ret

; span_e/d (16 dot margins), span_l/r (12 dot margins), span_n (16 - E - D)
; and span_k (columns to drop in the span).  The whole glyph (0, 0, 0, 0)
; for fixed pitch or when the margins do not fit.
font12_span:
			xor		a, a
			ld		[span_e], a
			ld		[span_d], a
			ld		[span_l], a
			ld		[span_r], a
			ld		a, 16
			ld		[span_n], a
			ld		a, 4
			ld		[span_k], a
			ld		a, [PITCH]
			and		a, 8
			ret		nz
			ld		a, [src_l]
			ld		e, a
			ld		a, [src_r]
			ld		d, a
			ld		a, [MARGIN_L]
			ld		l, a
			ld		a, [MARGIN_R]
			ld		h, a
			; k = 4 - (E - L) - (D - R) >= 0, E >= L, D >= R, E + D < 16
			ld		a, e
			sub		a, l
			ret		c
			ld		c, a
			ld		a, d
			sub		a, h
			ret		c
			add		a, c
			ld		c, a
			ld		a, 4
			sub		a, c
			ret		c
			ld		b, a
			ld		a, e
			add		a, d
			cp		a, 16
			ret		nc
			neg
			add		a, 16
			ld		[span_n], a
			ld		a, b
			ld		[span_k], a
			ld		a, e
			ld		[span_e], a
			ld		a, d
			ld		[span_d], a
			ld		a, l
			ld		[span_l], a
			ld		a, h
			ld		[span_r], a
			ret

; A = 8 pixels (MSB first), HL = column words, C = row bit, HL += 16
font12_col8:
			ld		b, 8
font12_col8_loop:
			add		a, a
			jr		nc, font12_col8_next
			push	af
			ld		a, [hl]
			or		a, c
			ld		[hl], a
			pop		af
font12_col8_next:
			inc		hl
			inc		hl
			djnz	font12_col8_loop
			ret

; A = 8 pixels (MSB first), HL = map_x entries, DE |= destination pixels
font12_row8:
			ld		b, 8
font12_row8_loop:
			add		a, a
			jr		nc, font12_row8_next
			push	af
			push	hl
			ld		a, [hl]
			add		a, a
			ld		c, a
			ld		hl, dst_mask
			ld		a, l
			add		a, c
			ld		l, a
			ld		a, h
			adc		a, 0
			ld		h, a
			ld		a, [hl]
			or		a, d
			ld		d, a
			inc		hl
			ld		a, [hl]
			or		a, e
			ld		e, a
			pop		hl
			pop		af
font12_row8_next:
			inc		hl
			djnz	font12_row8_loop
			ret

; plan_g[0 .. n-1] = 16-bit line vectors, n = plan_n, merge plan_k times
; -> plan_map[0 .. n-1] = destination line
plan:
			ld		a, [plan_n]
			add		a, a
			ld		e, a
			ld		d, 0
			ld		hl, plan_g
			add		hl, de
			ld		de, 0
			dec		de				; FFFFh
			ld		[hl], e
			inc		hl
			ld		[hl], d
			ld		[plan_g - 2], de
			ld		hl, plan_s
			ld		a, [plan_n]
			ld		[plan_len], a
			inc		a
			ld		b, a
			xor		a, a
plan_init_s:
			ld		[hl], a
			inc		hl
			inc		a
			djnz	plan_init_s
			ld		a, [plan_k]
			or		a, a
			jp		z, plan_make_map
plan_merge:
			push	af
			ld		hl, 0
			dec		hl				; FFFFh
			ld		[plan_best], hl
			xor		a, a
			ld		[plan_bi], a
			ld		ix, plan_g
			ld		iy, plan_s
			ld		a, [plan_n]
			dec		a
			ld		b, a
			ld		c, 0
plan_pair:
			push	bc
			; L & B & ~A
			ld		a, [ix + 0]
			cpl
			and		a, [ix + 2]
			and		a, [ix - 2]
			ld		e, a
			ld		a, [ix + 1]
			cpl
			and		a, [ix + 3]
			and		a, [ix - 1]
			ld		d, a
			call	popcount
			ld		c, a
			; R & A & ~B
			ld		a, [ix + 2]
			cpl
			and		a, [ix + 0]
			and		a, [ix + 4]
			ld		e, a
			ld		a, [ix + 3]
			cpl
			and		a, [ix + 1]
			and		a, [ix + 5]
			ld		d, a
			call	popcount
			add		a, c
			add		a, a
			add		a, a
			ld		c, a
			; A ^ B when both are not empty
			ld		a, [ix + 0]
			or		a, [ix + 1]
			jr		z, plan_cost
			ld		a, [ix + 2]
			or		a, [ix + 3]
			jr		z, plan_cost
			ld		a, [ix + 0]
			xor		a, [ix + 2]
			ld		e, a
			ld		a, [ix + 1]
			xor		a, [ix + 3]
			ld		d, a
			call	popcount
			add		a, c
			ld		c, a
plan_cost:
			ld		l, c
			ld		h, 0
			add		hl, hl
			ld		a, [plan_off]
			add		a, [iy + 1]
			ld		e, a
			ld		d, 0
			push	hl
			ld		hl, plan_penalty
			add		hl, de
			ld		a, [hl]
			pop		hl
			or		a, l
			ld		l, a
			ld		de, [plan_best]
			or		a, a
			sbc		hl, de
			jr		nc, plan_next
			add		hl, de
			ld		[plan_best], hl
			pop		bc
			push	bc
			ld		a, c
			ld		[plan_bi], a
plan_next:
			pop		bc
			inc		ix
			inc		ix
			inc		iy
			inc		c
			dec		b
			jp		nz, plan_pair
			; g[bi] |= g[bi + 1]
			ld		a, [plan_bi]
			ld		e, a
			ld		d, 0
			ld		hl, plan_g
			add		hl, de
			add		hl, de
			ld		a, [hl]
			inc		hl
			inc		hl
			or		a, [hl]
			dec		hl
			dec		hl
			ld		[hl], a
			inc		hl
			ld		a, [hl]
			inc		hl
			inc		hl
			or		a, [hl]
			dec		hl
			dec		hl
			ld		[hl], a
			; delete g[bi + 1] (g[n] is the sentinel)
			inc		hl
			ld		d, h
			ld		e, l
			inc		hl
			inc		hl
			call	plan_count
			add		a, a
			ld		c, a
			ld		b, 0
			ldir
			; delete s[bi + 1] (s[n] is the sentinel)
			ld		a, [plan_bi]
			ld		e, a
			ld		d, 0
			ld		hl, plan_s + 1
			add		hl, de
			ld		d, h
			ld		e, l
			inc		hl
			call	plan_count
			ld		c, a
			ld		b, 0
			ldir
			ld		hl, plan_n
			dec		[hl]
			pop		af
			dec		a
			jp		nz, plan_merge
plan_make_map:
			; source line x -> group j where s[j] <= x < s[j + 1]
			ld		hl, plan_map
			ld		ix, plan_s + 1
			ld		c, 0
			ld		b, 0
plan_map_loop:
			ld		a, [ix + 0]
			cp		a, b
			jr		nz, plan_map_set
			inc		c
			inc		ix
plan_map_set:
			ld		[hl], c
			inc		hl
			inc		b
			ld		a, [plan_len]
			cp		a, b
			jr		nz, plan_map_loop
			ret

; A = n - 1 - bi
plan_count:
			ld		a, [plan_bi]
			ld		c, a
			ld		a, [plan_n]
			dec		a
			sub		a, c
			ret

; A = popcount( DE )
popcount:
			push	hl
			ld		hl, popcount_table
			ld		a, l
			add		a, e
			ld		l, a
			ld		a, h
			adc		a, 0
			ld		h, a
			ld		a, [hl]
			ld		hl, popcount_table
			push	af
			ld		a, l
			add		a, d
			ld		l, a
			ld		a, h
			adc		a, 0
			ld		h, a
			pop		af
			add		a, [hl]
			pop		hl
			ret

plan_penalty:
			db		1, 1, 1, 0, 1, 1, 0, 1, 1, 1, 0, 1, 1, 1, 0, 1

dst_mask:
			db		0x80, 0x00, 0x40, 0x00, 0x20, 0x00, 0x10, 0x00
			db		0x08, 0x00, 0x04, 0x00, 0x02, 0x00, 0x01, 0x00
			db		0x00, 0x80, 0x00, 0x40, 0x00, 0x20, 0x00, 0x10

popcount_table:
			db		0, 1, 1, 2, 1, 2, 2, 3, 1, 2, 2, 3, 2, 3, 3, 4
			db		1, 2, 2, 3, 2, 3, 3, 4, 2, 3, 3, 4, 3, 4, 4, 5
			db		1, 2, 2, 3, 2, 3, 3, 4, 2, 3, 3, 4, 3, 4, 4, 5
			db		2, 3, 3, 4, 3, 4, 4, 5, 3, 4, 4, 5, 4, 5, 5, 6
			db		1, 2, 2, 3, 2, 3, 3, 4, 2, 3, 3, 4, 3, 4, 4, 5
			db		2, 3, 3, 4, 3, 4, 4, 5, 3, 4, 4, 5, 4, 5, 5, 6
			db		2, 3, 3, 4, 3, 4, 4, 5, 3, 4, 4, 5, 4, 5, 5, 6
			db		3, 4, 4, 5, 4, 5, 5, 6, 4, 5, 5, 6, 5, 6, 6, 7
			db		1, 2, 2, 3, 2, 3, 3, 4, 2, 3, 3, 4, 3, 4, 4, 5
			db		2, 3, 3, 4, 3, 4, 4, 5, 3, 4, 4, 5, 4, 5, 5, 6
			db		2, 3, 3, 4, 3, 4, 4, 5, 3, 4, 4, 5, 4, 5, 5, 6
			db		3, 4, 4, 5, 4, 5, 5, 6, 4, 5, 5, 6, 5, 6, 6, 7
			db		2, 3, 3, 4, 3, 4, 4, 5, 3, 4, 4, 5, 4, 5, 5, 6
			db		3, 4, 4, 5, 4, 5, 5, 6, 4, 5, 5, 6, 5, 6, 6, 7
			db		3, 4, 4, 5, 4, 5, 5, 6, 4, 5, 5, 6, 5, 6, 6, 7
			db		4, 5, 5, 6, 5, 6, 6, 7, 5, 6, 6, 7, 6, 7, 7, 8

; work area (zero in the kernel image)
plan_n:
			space	1, 0
plan_k:
			space	1, 0
plan_len:
			space	1, 0
plan_off:
			space	1, 0
src_l:
			space	1, 0
src_r:
			space	1, 0
span_e:
			space	1, 0
span_d:
			space	1, 0
span_l:
			space	1, 0
span_r:
			space	1, 0
span_n:
			space	1, 0
span_k:
			space	1, 0
plan_bi:
			space	1, 0
plan_best:
			space	2, 0
plan_gm1:
			space	2, 0			; g[-1] = FFFFh
plan_g:
			space	34, 0			; g[0..15], g[16] = FFFFh
plan_s:
			space	17, 0			; s[0..15], s[16] = 16
plan_map:
			space	16, 0
map_x:
			space	16, 0
map_y:
			space	16, 0
out_rows:
			space	32, 0
