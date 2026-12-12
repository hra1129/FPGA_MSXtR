"""Assemble driver.asm and splice it into the DOS ROM.

usage: python build_dos_rom.py [--trace] [rom]
    rom: DOS ROM to update in place
         (default: ../bios/gt_diskrom_fat16_v25.rom)
    --trace: debug build (DEBUG_TRACE=1): the DOS2 copy prints the
         ROM disk (C:) DSKIO/DSKCHG/GETDPB calls on the screen.
         Use it on a copy of the ROM, not on the release ROM.

The driver regions (bank 0 = DOS2 copy, bank 3 = DOS1 copy) are
completely replaced by the assembled binaries, so the result does
not depend on the driver version already in the ROM.  The output
ROM is a GT ROM derivative: keep it local.
"""
import hashlib
import shutil
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ARGS = [a for a in sys.argv[1:] if a != "--trace"]
TRACE = len(ARGS) != len(sys.argv) - 1
ROM = Path(ARGS[0]) if ARGS else HERE.parent / "bios" / "gt_diskrom_fat16_v25.rom"
A_END = 0x7FD0
DATA_WINDOW = 0x7F00		# disk_if DATA window 7F00h-7F3Fh (banks 0, 1, 3)

VARIANTS = [
	{
		"name": "dos2",
		"bank": 0,
		"defines": {
			"A_REGION": 0x6F59, "A_DEFDPB": 0x73DA, "A_DSKIO": 0x7459,
			"A_INIHRD": 0x76F1, "A_MTROFF": 0x7713, "A_DRIVES": 0x7747,
			"A_INIENV": 0x7771, "A_TIMER": 0x7789, "A_DSKCHG": 0x779D,
			"A_GETDPB": 0x77F9, "A_CHOICE": 0x781A, "A_STUB": 0x785D,
			"A_DSKFMT": 0x7C52,
			"WA_HELPER": 0x4DD8, "REG_HELPER": 0x4E09, "REG_ADDR": 0x7FD4,
			"IS_DOS1": 0,
		},
	},
	{
		"name": "dos1",
		"bank": 3,
		"defines": {
			"A_REGION": 0x7405, "A_DEFDPB": 0x7416, "A_DSKIO": 0x7495,
			"A_INIHRD": 0x7725, "A_MTROFF": 0x7747, "A_DRIVES": 0x777B,
			"A_INIENV": 0x77A2, "A_TIMER": 0x77B7, "A_DSKCHG": 0x77CB,
			"A_GETDPB": 0x780B, "A_CHOICE": 0x7826, "A_STUB": 0x7863,
			"A_DSKFMT": 0x7C58,
			"WA_HELPER": 0x5FC2, "REG_HELPER": 0x5FF6, "REG_ADDR": 0x77B7,
			"IS_DOS1": 1,
		},
	},
]


def assemble(variant):
	defines = dict(variant["defines"])
	defines["A_END"] = A_END
	defines["DEBUG_TRACE"] = 1 if TRACE and variant["defines"]["IS_DOS1"] == 0 else 0
	# zma parses -D values as decimal
	args = [str(HERE / "zma.exe")] + [f"-D{k}={v}" for k, v in defines.items()]
	args += ["driver.asm", f"driver_{variant['name']}.bin"]
	proc = subprocess.run(args, cwd=HERE, capture_output=True, text=True)
	out = proc.stdout + proc.stderr
	if "Success" not in out:
		print(out)
		sys.exit(f"zma failed: {variant['name']}")
	shutil.copy(HERE / "zma.sym", HERE / f"driver_{variant['name']}.sym")
	data = (HERE / f"driver_{variant['name']}.bin").read_bytes()
	size = A_END - defines["A_REGION"]
	if len(data) != size:
		sys.exit(f"{variant['name']}: binary size {len(data)} != region {size} (a block overflowed)")
	code_end = symbol(variant, "CODE_END")
	if code_end > DATA_WINDOW:
		sys.exit(f"{variant['name']}: code ends at {code_end:04X}h, overlapping the DATA window {DATA_WINDOW:04X}h")
	return data


def symbol(variant, name):
	for line in (HERE / f"driver_{variant['name']}.sym").read_text().splitlines():
		f = line.split()
		if len(f) == 3 and f[0].upper() == name and f[1].lower() == "equ":
			return int(f[2].rstrip("hH"), 16)
	sys.exit(f"{variant['name']}: symbol {name} not found")


# DOS2 kernel (bank 0) patch: 51A9h "CALL 5243h" checks for "VOL_ID" at
# boot sector +20h and otherwise switches to Z80 + DOS1 mode.  A PC
# formatted FAT16 volume has TotSec32 there, so it always ended up in
# Disk BASIC 1.0.  The hook (in the unused C9 fill after "VOL_ID") also
# accepts "FAT16" at +36h; then it returns straight to 4AEBh without
# running the (absent) boot code, and 4B0Dh loads \MSXDOS2.SYS by itself.
KERNEL_HOOK = 0x5260
KERNEL_PATCHES = [
	(0x51A9, bytes.fromhex("cd4352"), bytes.fromhex("cd6052")),
	(KERNEL_HOOK, bytes([0xC9] * 27), bytes.fromhex(
		"cd4352"		# CALL 5243h       ; "VOL_ID" ?
		"c8"			# RET  Z
		"2136c0"		# LD   HL,0C036h
		"117552"		# LD   DE,5275h
		"0605"			# LD   B,5
		"1a"			# LD   A,(DE)
		"be"			# CP   (HL)
		"c0"			# RET  NZ          ; -> DOS1 mode
		"23"			# INC  HL
		"13"			# INC  DE
		"10f9"			# DJNZ $-5
		"e1"			# POP  HL          ; drop 51ACh
		"c9"			# RET              ; -> 4AEBh
	) + b"FAT16" + bytes([0xC9])),
]


# DOS2 kernel (bank 2) patch: the FAT16 patch reused the space of _FORMAT
# and turned BDOS 67h into an invalid call (dispatch entry 0D39h ->
# 029Ch), so CALL FORMAT always said "Aborted".  Bank 2 4100h-7FFFh is
# the kernel code copied to RAM 0000h-3EFFh; 0062h-007Fh there is unused
# (zero), so a trampoline to kfmt_body (driver, bank 0) goes there and
# the 67h entry (RAM 0370h = ROM 4470h) is pointed at it.
KFMT_TRAMPOLINE = 0x0062		# kernel RAM address (ROM bank 2 4162h)
KFMT_TRAMPOLINE_MAX = 0x0080 - KFMT_TRAMPOLINE
KFMT_DISPATCH = 0x0370			# 02A2h + 2 * 67h


def kfmt_patches(kfmt_body):
	code = bytes.fromhex(
		"dde5"			# PUSH IX
		"fde5"			# PUSH IY
		"4f"			# LD   C,A          ; C = choice
		"fd2a47f3"		# LD   IY,(0F347h)  ; IYH = master slot
		"dd21") + kfmt_body.to_bytes(2, "little") + bytes.fromhex(	# LD IX,kfmt_body
		"cd1c00"		# CALL 001Ch        ; CALSLT
		"fde1"			# POP  IY
		"dde1"			# POP  IX
		"c9"			# RET
	)
	assert len(code) <= KFMT_TRAMPOLINE_MAX
	bank2 = 2 * 0x4000 + 0x100		# file offset of kernel RAM address 0
	return [
		(bank2 + KFMT_TRAMPOLINE, bytes(len(code)), code),
		(bank2 + KFMT_DISPATCH, bytes.fromhex("9c02"), KFMT_TRAMPOLINE.to_bytes(2, "little")),
	]


def patch_kernel(rom, kfmt_body):
	patches = [(addr - 0x4000, orig, new) for addr, orig, new in KERNEL_PATCHES]
	patches += kfmt_patches(kfmt_body)
	for offset, orig, new in patches:
		cur = bytes(rom[offset:offset + len(orig)])
		if cur == new:
			continue
		if cur != orig:
			sys.exit(f"kernel patch at file offset {offset:05X}h: unexpected bytes {cur.hex()}")
		rom[offset:offset + len(new)] = new
	print(f"kernel: FAT16 boot patch and _FORMAT trampoline (-> {kfmt_body:04X}h) applied")

def main():
	rom = bytearray(ROM.read_bytes())
	if len(rom) != 0x10000:
		sys.exit(f"{ROM}: size {len(rom)} != 65536")
	for variant in VARIANTS:
		data = assemble(variant)
		offset = variant["bank"] * 0x4000 + variant["defines"]["A_REGION"] - 0x4000
		rom[offset:offset + len(data)] = data
		print(f"{variant['name']}: {len(data)} bytes at file offset {offset:#07x}")
	patch_kernel(rom, symbol(VARIANTS[0], "KFMT_BODY"))
	ROM.write_bytes(rom)
	print(f"wrote {ROM} (md5 {hashlib.md5(rom).hexdigest()})")


if __name__ == "__main__":
	main()
