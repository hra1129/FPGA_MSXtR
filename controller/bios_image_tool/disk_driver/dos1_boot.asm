; =====================================================================
; dos1_boot.asm: boot program of the MSX-DOS1 style boot sector that
; the Pico writes when FORMAT is run on the DOS1 kernel ("MSXtRFM1").
; No VOL_ID: a turbo R boots such a disk in DOS1 / Z80 mode.
;
; Build: zma dos1_boot.asm dos1_boot.bin
; The bytes are embedded in s_dos1_boot[] of
; controller\FPGA_MSXtR_Stack_Controller_002\disk_emu.c (offset 1Eh).
;
; The boot sector is loaded at C000h and the kernel calls C01Eh:
;   Cy=0: early call, nothing to do.
;   Cy=1: A  = 0 if MSX-DOS cannot be started (go to BASIC instead),
;         HL = disk-error vector (pointer to the handler address),
;         DE = standard disk-error handler.
; Loads MSXDOS.SYS at 0100h and jumps to it.
; =====================================================================
BDOS      := 0xF37D
BOOT_SP   := 0xF51F
BASIC     := 0x4022
F_OPEN    := 0x0F
F_SETDTA  := 0x1A
F_RDBLK   := 0x27
F_STROUT  := 0x09
F_INNOE   := 0x08

        org     0xC01E

boot:
        ret     nc
        ld      [dos_ok], a
        ld      [err_std + 1], de
        ld      de, err_vector
        ld      [hl], e
        inc     hl
        ld      [hl], d
load:
        ld      sp, BOOT_SP
        ld      de, fcb
        ld      c, F_OPEN
        call    BDOS
        or      a, a
        jr      nz, no_dos
        ld      de, 0x0100
        ld      c, F_SETDTA
        call    BDOS
        ld      hl, 1
        ld      [fcb + 14], hl          ; record size = 1
        ld      hl, 0x3F00              ; read up to 3F00h bytes
        ld      de, fcb
        ld      c, F_RDBLK
        call    BDOS
        jp      0x0100

err_vector:
        dw      err_handler

; Disk error while booting: ask "Abort, Retry, Ignore" with the standard
; handler.  Retry / ignore go back to the kernel; abort gives up.
err_handler:
err_std:
        call    0
        ld      a, c
        cp      a, 2
        ret     c
no_dos:
        ld      a, [dos_ok]
        or      a, a
        jp      z, BASIC
        ld      de, msg
        ld      c, F_STROUT
        call    BDOS
        ld      c, F_INNOE
        call    BDOS
        jr      load

msg:
        db      "Boot error", 0x0D, 0x0A
        db      "Press any key for retry", 0x0D, 0x0A, "$"
dos_ok:
        db      0
fcb:
        db      0, "MSXDOS  SYS"
        space   25, 0
boot_end:
