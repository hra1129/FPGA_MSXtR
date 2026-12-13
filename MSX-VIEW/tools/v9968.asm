; V9968 command high speed mode
;   R#20 bit0 = HS  (VDP command high speed mode)
;   R#21 bit0 = V58 (1 = V9958 compatible mode)
;   Port base+4 bit7 = lock of R#20/R#21 (1 = locked, default after reset)
; Enter: unlock -> V58 = 0 (V9968 mode) -> HS = 1 -> lock
; Leave: unlock -> HS = 0 -> V58 = 1 (V9958 compatible mode) -> lock
;
; C = VDP control port (99h).  Preserves registers and interrupt state.
; The caller must not be in the middle of a two-byte VDP control write.

v9968_enter:
			push	af
			push	bc
			ld		a, i
			push	af
			di
			call	v9968_unlock
			xor		a
			out		[c], a
			ld		a, 0x80 | 21
			out		[c], a			; V58 = 0
			ld		a, 1
			out		[c], a
			ld		a, 0x80 | 20
			out		[c], a			; HS = 1
			jr		v9968_lock

v9968_leave:
			push	af
			push	bc
			ld		a, i
			push	af
			di
			call	v9968_unlock
			xor		a
			out		[c], a
			ld		a, 0x80 | 20
			out		[c], a			; HS = 0
			ld		a, 1
			out		[c], a
			ld		a, 0x80 | 21
			out		[c], a			; V58 = 1

v9968_lock:
			inc		c
			inc		c
			inc		c
			ld		a, 0x80
			out		[c], a			; Lock (bit0-2 = 0: interrupt flags are kept)
			pop		af
			jp		po, v9968_return_disabled
			pop		bc
			pop		af
			ei
			ret

v9968_return_disabled:
			pop		bc
			pop		af
			ret

v9968_unlock:
			inc		c
			inc		c
			inc		c
			xor		a
			out		[c], a			; Unlock (bit0-2 = 0: interrupt flags are kept)
			dec		c
			dec		c
			dec		c
			ret
