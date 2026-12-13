"""Build MSX-View v1.3 (no SLOT#3-3, V9968 high speed mode) from the
FS-A1GT MSX-View files.

usage: python make_view13.py <a1gt_view folder> <output folder>

  1. Checks the SHA-256 of msxview.mv.
  2. Patches msxview.mv:
       - kernel work area 9844h-9FFFh -> CF44h-D6FFh (view13_reloc.txt)
       - bank switching by the Panasonic mapper -> PUT_P2 / GET_P2
       - VDP restore at exit, version 1.30
       - glyph adaptive 12x12 font reduction and its proportional
         margins (font12.asm)
  3. Assembles view_loader.asm (new VIEW.COM) with zma.exe.
  4. Copies the whole folder to the output and replaces
     view/msxview.mv and utils/view.com.
"""
import hashlib
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ZMA = HERE / 'zma.exe'
KERNEL_SHA256 = 'bf1433b05dc4608ce6164f07a56a2c618740692ea5cd54ad9f393aa8724202c0'
KERNEL_SIZE = 89857
BANK_SIZE = 0x2000
WORK_LO = 0x9844
WORK_HI = 0x9FFF
WORK_MOVE = 0x3700
EXIT_ROUTINE = 0x9844
FONT12 = 0x9900

PUT_P2 = 'CD 00 CF'
GET_P2 = 'CD 03 CF'


def nop(n):
	return ' 00' * n


# (file, address, original bytes, new bytes)
PATCHES = [
	# file0: bank switching routine (A = idx) -> PUT_P2 [8002h + idx]
	(0, 0x80B0,
		'FE 0E D0 F5 E5 D5 21 FF FF 1E 3C F3 73 16 00 5F 21 02 80 19 7E 32 00 78 21 FF FF 3E 30 77 FB D1 E1 F1 C9',
		'FE 0E D0 F5 E5 D5 5F 16 00 21 02 80 19 7E F3 ' + PUT_P2 + ' FB D1 E1 F1 C9' + nop(12)),
	# file0: read from idx9 (system data)
	(0, 0x86C9, '3E 3C F3 32 FF FF 3A F5 7F 57 3A 0B 80 32 00 78',
		'F3 ' + GET_P2 + ' 57 3A 0B 80 ' + PUT_P2 + nop(5)),
	(0, 0x86DB, '7A 32 00 78 3E 30 32 FF FF', '7A ' + PUT_P2 + nop(5)),
	(0, 0x86F2, '3E 3C 32 FF FF 3A F5 7F 57 3A 0B 80 32 00 78',
		GET_P2 + ' 57 3A 0B 80 ' + PUT_P2 + nop(5)),
	(0, 0x8705, '7A 32 00 78 3E 30 32 FF FF', '7A ' + PUT_P2 + nop(5)),
	# file0: BDOS call: page 2 <- TPA segment (idx13), saved to C037h
	(0, 0x8722,
		'3E 0C 32 FF FF 3A F4 7F 32 37 C0 3A F5 7F 32 38 C0 3A F8 7F E6 CF 32 F8 7F 3E 00 32 FF FF',
		GET_P2 + ' 32 37 C0 3A 0F 80 ' + PUT_P2 + nop(18)),
	(0, 0x87EE,
		'3E 0C 32 FF FF 3A F8 7F F6 30 32 F8 7F 3A 37 C0 32 00 70 3A 38 C0 32 00 78 3E 30 32 FF FF',
		'3A 37 C0 ' + PUT_P2 + nop(24)),
	# file0: key repeat variables 95C3h/95C4h -> CF40h/CF41h
	(0, 0x9586, 'C3 95', '40 CF'),
	(0, 0x958E, 'C4 95', '41 CF'),
	(0, 0x9598, 'C4 95', '41 CF'),
	(0, 0x959D, 'C4 95', '41 CF'),
	(0, 0x95B0, 'C3 95', '40 CF'),
	# file3: no built-in font ROM, use the standard kanji ROM
	(3, 0xA692, '21 21 00 11', 'AF C3 AE A6'),
	(3, 0xB098, 'CD A0 B2', 'C3 3E B1'),
	# file3: 16x16 -> 12x12 font reduction -> font12.asm (glyph adaptive)
	(3, 0xAD43, '21 AC CA', 'C3 %02X %02X' % (FONT12 & 0xFF, FONT12 >> 8)),
	# file3: proportional margins 16 -> 12 dots, kept for font12.asm
	(3, 0xAC40, 'C4 5F AC', 'C4 %02X %02X' % ((FONT12 + 3) & 0xFF, (FONT12 + 3) >> 8)),
	# file6: kernel version (function 0173h) 0122h -> 0131h.
	# VSHELL shows (returned value - 1), so the dialog reads "1.30".
	(6, 0xA181, '22', '31'),
	# file6: hook "JP 987Ah" -> "JP CF7Ah"
	(6, 0xAF32, '98', 'CF'),
	# file7: exit code (runs at 0100h)
	(7, 0xA5F6, '01', '0D'),
	(7, 0xA602, '2A 06 00 2E 00 2B F9', '31 00 C0' + nop(4)),
	(7, 0xA609, '3E 8F 21 F8 7F 1E 00 CD 14 00', 'CD %02X %02X' % (EXIT_ROUTINE & 0xFF, EXIT_ROUTINE >> 8) + nop(7)),
	(7, 0xA659, 'C2', 'C3'),
]

# Slot / mapper register accesses left after patching (not reached or
# not hardware): 03 = kanji cartridge banks and the Panasonic font path,
# 07 = R800 DRAM restore at exit (skipped by A659h), others = constants.
EXPECTED_HW = {
	(3, 0xB047), (3, 0xB059), (3, 0xB06C), (3, 0xB087), (3, 0xB10F),
	(3, 0xB112), (3, 0xB116), (3, 0xB121), (3, 0xB12C), (3, 0xB132),
	(3, 0xB137), (3, 0xB1EE), (3, 0xB200), (3, 0xB213),
	(6, 0xA8C9), (6, 0xA95B), (6, 0xAB82), (6, 0xAE19), (6, 0xAF19),
	(7, 0xA671), (7, 0xA67A), (7, 0xA6C8), (7, 0xA6D2), (7, 0xA704),
	(7, 0xA70E), (7, 0xAD7B), (7, 0xAD81), (7, 0xAF5F), (7, 0xB25D),
	(7, 0xB2BC),
	(8, 0xA7AE), (8, 0xB32E), (8, 0xB343), (8, 0xB3D8), (8, 0xB3ED),
	(9, 0xB02C),
}
HW_ADDRESSES = {0xFFFF, 0x6000, 0x6400, 0x6800, 0x6C00, 0x7000, 0x7400, 0x7800, 0x7C00}


def fail(msg):
	sys.exit('ERROR: ' + msg)


def org(f):
	return 0x8000 if f == 0 else 0xA000


def offset(f, a):
	o = a - org(f)
	if not (0 <= o < BANK_SIZE):
		fail('address %02d:%04X is out of the bank' % (f, a))
	return f * BANK_SIZE + o


def assemble(name, out):
	with tempfile.TemporaryDirectory() as tmp:
		for src in (name, 'v9968.asm'):
			shutil.copy(HERE / src, tmp)
		proc = subprocess.run([str(ZMA), name, out], cwd=tmp, capture_output=True, text=True)
		path = Path(tmp) / out
		if proc.returncode != 0 or 'Success.' not in proc.stdout or not path.exists():
			print(proc.stdout)
			fail('zma failed: ' + name)
		return path.read_bytes()


def load_reloc():
	words = []
	for line in (HERE / 'view13_reloc.txt').read_text(encoding='ascii').splitlines():
		line = line.strip()
		if not line or line.startswith('#'):
			continue
		f, a = line.split(':')
		words.append((int(f), int(a, 16)))
	return words


def scan_hw(data):
	hits = set()
	for f in range(len(data) // BANK_SIZE + 1):
		b = data[f * BANK_SIZE:(f + 1) * BANK_SIZE]
		for i in range(len(b) - 2):
			v = b[i + 1] | b[i + 2] << 8
			if b[i] in (0x21, 0x22, 0x2A, 0x32, 0x3A) and (v in HW_ADDRESSES or 0x7FF0 <= v <= 0x7FFF):
				hits.add((f, org(f) + i))
	return hits


def patch_kernel(src):
	data = bytearray(src)
	touched = set()

	for f, a, old, new in PATCHES:
		old = bytes.fromhex(old)
		new = bytes.fromhex(new)
		if len(old) != len(new):
			fail('patch size mismatch at %02d:%04X' % (f, a))
		o = offset(f, a)
		if data[o:o + len(old)] != old:
			fail('unexpected original bytes at %02d:%04X' % (f, a))
		data[o:o + len(new)] = new
		touched.update(range(o, o + len(new)))

	words = load_reloc()
	for f, a in words:
		if f == 0:
			fail('file0 must not be in the relocation table')
		o = offset(f, a)
		if o in touched or o + 1 in touched:
			fail('relocation %02d:%04X overlaps a patch' % (f, a))
		v = data[o] | data[o + 1] << 8
		if not (WORK_LO <= v <= WORK_HI):
			fail('relocation %02d:%04X = %04X is not in the work area' % (f, a, v))
		v += WORK_MOVE
		data[o] = v & 0xFF
		data[o + 1] = v >> 8
		touched.update((o, o + 1))

	exit_code = assemble('view_exit.asm', 'view_exit.bin')
	o = offset(0, EXIT_ROUTINE)
	if len(exit_code) > WORK_HI + 1 - EXIT_ROUTINE or any(data[o:o + len(exit_code)]):
		fail('no room for the exit routine in file0')
	data[o:o + len(exit_code)] = exit_code

	font12 = assemble('font12.asm', 'font12.bin')
	o = offset(0, FONT12)
	if EXIT_ROUTINE + len(exit_code) > FONT12 or len(font12) > WORK_HI + 1 - FONT12 or any(data[o:o + len(font12)]):
		fail('no room for the font routine in file0')
	data[o:o + len(font12)] = font12

	hits = scan_hw(data)
	if hits != EXPECTED_HW:
		for f, a in sorted(hits ^ EXPECTED_HW):
			print('  %02d:%04X' % (f, a))
		fail('unexpected slot / mapper register access')
	return bytes(data), len(words)


def main():
	if len(sys.argv) != 3:
		fail('usage: make_view13.py <a1gt_view> <output>')
	src_dir = Path(sys.argv[1])
	dst_dir = Path(sys.argv[2])
	kernel_path = src_dir / 'view' / 'msxview.mv'
	if not kernel_path.exists() or not (src_dir / 'utils' / 'view.com').exists():
		fail('%s does not have view/msxview.mv and utils/view.com' % src_dir)

	kernel = kernel_path.read_bytes()
	if len(kernel) != KERNEL_SIZE or hashlib.sha256(kernel).hexdigest() != KERNEL_SHA256:
		fail('msxview.mv is not the FS-A1GT MSX-View v1.22 kernel')

	new_kernel, reloc_count = patch_kernel(kernel)
	loader = assemble('view_loader.asm', 'view.com')

	if dst_dir.exists():
		shutil.rmtree(dst_dir)
	shutil.copytree(src_dir, dst_dir)
	(dst_dir / 'view' / 'msxview.mv').write_bytes(new_kernel)
	(dst_dir / 'utils' / 'view.com').write_bytes(loader)

	print('msxview.mv: %d words relocated, %d patches' % (reloc_count, len(PATCHES)))
	print('  sha256 %s' % hashlib.sha256(new_kernel).hexdigest())
	print('view.com  : %d bytes' % len(loader))
	print('  sha256 %s' % hashlib.sha256(loader).hexdigest())
	print('output    : %s' % dst_dir)


if __name__ == '__main__':
	main()
