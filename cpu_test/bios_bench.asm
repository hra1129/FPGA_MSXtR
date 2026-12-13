; ============================================================================
;	bios_bench.asm  ( BIOS_BENCH.ROM : 16KB ROM at 4000h )
;	BIOS ( MAIN-ROM / SUB-ROM ) speed benchmark : Z80 / R800 ROM / R800 DRAM
;
;	build : bios_bench_build.bat
;	The benchmark body ( bios_bench_ram.asm, org C000h ) is copied to RAM and
;	executed there, so the cartridge slot speed does not affect the result.
; ============================================================================
BODY_ADDR		:= 0xC000

			org		0x4000
			defb	0x41, 0x42
			defw	entry
			defw	0, 0, 0
			space	6, 0

entry:
			di
			ld		hl, body
			ld		de, BODY_ADDR
			ld		bc, body_end - body
			ldir
			jp		BODY_ADDR

body:
			binary_link	"bios_bench_ram.bin"
body_end:
rom_end:
			if rom_end > 0x8000
				error "ROM overflow"
			endif
			space	0x8000 - rom_end, 0xFF
