"""Generate view13_reloc.txt: the operand words of msxview.mv that point
into the kernel work area 9844h-9FFFh (moved to page 3 by +3700h).

Analysis tool only (needs `pip install z80dis`); the build uses the
generated table.  Method:
  1. Trace the code from init, the fixed entries, the API table (file7)
     and the RST 10h tables of every bank.
  2. Collect the 16-bit operands in 9844h-9FFFh of the traced code.
  3. Add the words that the tracer cannot reach (indirect jumps), checked
     by hand with a linear disassembly (EXTRA_WORDS).
  4. Drop the words that are known to be data (DROP_WORDS).

usage: python gen_reloc.py msxview.mv view13_reloc.txt
"""
import collections
import sys

from z80dis import z80

LO = 0x9844
HI = 0x9FFF
IDX2FILE = {0: 0, 1: 2, 2: 3, 3: 4, 4: 5, 5: 6, 6: 7, 7: 8, 8: 9, 12: 10, 13: 1}
R16 = {'BC', 'DE', 'HL', 'SP', 'IX', 'IY'}
API_COUNT = 417

# Untraced operands (file, word address).  Each one is the nn operand of
# an instruction found by the linear disassembly.
EXTRA_WORDS = [
	(5, 0xA003),
	(6, 0xA98E), (6, 0xA997), (6, 0xA99D), (6, 0xA9A0), (6, 0xA9A3),
	(6, 0xAF9A), (6, 0xAFB3), (6, 0xAFBA), (6, 0xAFCF), (6, 0xAFDE),
	(6, 0xAFEC), (6, 0xAFEF), (6, 0xAFF6), (6, 0xAFFC), (6, 0xB002),
	(6, 0xB00A), (6, 0xB00D), (6, 0xB018),
	(6, 0xB830), (6, 0xB9CA), (6, 0xB9CE), (6, 0xB9D8), (6, 0xBA15),
	(6, 0xBA1E), (6, 0xBA23), (6, 0xBA26), (6, 0xBA4A), (6, 0xBA5E),
	(6, 0xBA6B), (6, 0xBA74), (6, 0xBA90), (6, 0xBAA1), (6, 0xBAA5),
	(6, 0xBAB6), (6, 0xBADD),
	(7, 0xA5E0), (7, 0xA5E6), (7, 0xA6F6),
	(7, 0xB91A), (7, 0xB928), (7, 0xB956), (7, 0xB959), (7, 0xB95C),
	(7, 0xB964), (7, 0xB97A), (7, 0xB97E), (7, 0xB986), (7, 0xB98E),
	(7, 0xB992), (7, 0xB9D1), (7, 0xB9D9), (7, 0xB9EA), (7, 0xB9F8),
	(7, 0xB9FB),
	(8, 0xA141), (8, 0xA1A8), (8, 0xA1B1), (8, 0xA209), (8, 0xA20D),
	(8, 0xA225), (8, 0xA22B), (8, 0xA231), (8, 0xA234), (8, 0xA237),
	(8, 0xA23B), (8, 0xA25A), (8, 0xA2BA), (8, 0xA2E0), (8, 0xA2E9),
	(8, 0xA2F4), (8, 0xA32D), (8, 0xA339), (8, 0xA345), (8, 0xA351),
	(8, 0xA359), (8, 0xA35F), (8, 0xA362), (8, 0xA36A), (8, 0xA373),
	(8, 0xA377), (8, 0xA37A), (8, 0xA37E), (8, 0xA382), (8, 0xA386),
	(8, 0xA38E), (8, 0xA392), (8, 0xA3DF), (8, 0xA3E5), (8, 0xA3E9),
	(8, 0xA430), (8, 0xA434), (8, 0xA441), (8, 0xA45A), (8, 0xA460),
	(8, 0xA463), (8, 0xA480), (8, 0xA484), (8, 0xA48E), (8, 0xA491),
	(8, 0xA49A), (8, 0xA4A9), (8, 0xA7C2), (8, 0xA7CA), (8, 0xA7D1),
	(8, 0xA7DB), (8, 0xA7DE), (8, 0xA7E5), (8, 0xA7E8), (8, 0xA7EC),
	(8, 0xA80A),
	# Pointer templates copied into the work area.
	(6, 0xB074), (7, 0xB635), (9, 0xB5F5),
]

# Traced by mistake: 09:ACE9 "JP nz,98D3" overlaps the OUT (98h),A at ACEA.
DROP_INSNS = [(9, 0xACE9)]


def load(path):
	data = open(path, 'rb').read()
	return [data[i * 0x2000:(i + 1) * 0x2000].ljust(0x2000, b'\0') for i in range(11)]


class tracer:
	def __init__(self, bank):
		self.bank = bank
		self.code = {}
		self.work = collections.deque()

	def rd(self, f, a):
		if 0x8000 <= a < 0xA000:
			return self.bank[0][a - 0x8000]
		return self.bank[f][a - 0xA000]

	def where(self, f, a):
		if 0x8000 <= a < 0xA000:
			return (0, a)
		if 0xA000 <= a < 0xC000 and f != 0:
			return (f, a)
		return None

	def seed(self, f, a):
		w = self.where(f, a)
		if w is not None:
			self.work.append(w)

	def decode(self, f, a):
		bs = bytes(self.rd(f, a + i) if a + i < 0xC000 else 0 for i in range(4))
		return z80.decode(bs, a)

	@staticmethod
	def operand_nn(d):
		ops = d.operands
		name = d.op.name
		for t, v in ops:
			if t.name == 'ADDR_DEREF':
				return v
		if name in ('JP', 'CALL'):
			for t, v in ops:
				if t.name == 'ADDR':
					return v
		if name == 'LD' and len(ops) == 2 and ops[0][0].name == 'REG' and ops[0][1].name in R16 and ops[1][0].name == 'IMM':
			return ops[1][1]
		return None

	def run(self):
		while self.work:
			f, a = self.work.popleft()
			while 0x8000 <= a < 0xC000:
				key = (f if a >= 0xA000 else 0, a)
				if key in self.code:
					break
				d = self.decode(f, a)
				n = d.len or 1
				self.code[key] = (n, self.operand_nn(d))
				name = d.op.name
				nxt = a + n
				if name == 'RST':
					v = d.operands[0][1]
					if v == 0x08:
						self.code[key] = (3, None)
						nxt = a + 3
					elif v == 0x10:
						idx = self.rd(f, a + 1)
						c = self.rd(f, a + 2)
						self.code[key] = (3, None)
						if idx in IDX2FILE:
							tf = IDX2FILE[idx]
							ta = 0xA001 + 2 * c
							self.seed(tf, self.rd(tf, ta) | self.rd(tf, ta + 1) << 8)
						nxt = a + 3
					elif v == 0x30:
						self.code[key] = (4, None)
						nxt = a + 4
					elif v in (0x00, 0x38):
						break
				if name in ('JP', 'JR', 'CALL', 'DJNZ'):
					tgt = [v for t, v in d.operands if t.name == 'ADDR']
					if tgt:
						if name == 'CALL' and tgt[0] == 0x8023:
							idx = self.rd(f, a + 3)
							ta = self.rd(f, a + 4) | self.rd(f, a + 5) << 8
							self.code[key] = (6, None)
							if idx in IDX2FILE:
								self.seed(IDX2FILE[idx], ta)
							nxt = a + 6
						else:
							self.seed(f, tgt[0])
					elif any(t.name == 'REG_DEREF' for t, v in d.operands):
						break
					cond = any(t.name == 'COND' for t, v in d.operands)
					if name in ('JP', 'JR') and not cond:
						break
				if name in ('RET', 'RETI', 'RETN') and not d.operands:
					break
				a = nxt


def main():
	bank = load(sys.argv[1])
	t = tracer(bank)
	t.seed(0, bank[0][0x12] | bank[0][0x13] << 8)
	for a in (0x8020, 0x8023, 0x8026, 0x8090, 0x80B0, 0x9299, 0x91D9, 0x9194, 0x87E7, 0x87E9):
		t.seed(0, a)
	api = bank[7]
	for i in range(API_COUNT):
		o = 1 + 3 * i
		if api[o] in IDX2FILE:
			t.seed(IDX2FILE[api[o]], api[o + 1] | api[o + 2] << 8)
	for f in range(1, 11):
		if f == 7:
			continue
		b = bank[f]
		lim = 0x2000
		i = 1
		while i + 1 < lim:
			v = b[i] | b[i + 1] << 8
			if not (0xA000 <= v < 0xC000):
				break
			lim = min(lim, v - 0xA000)
			t.seed(f, v)
			i += 2
	t.run()

	words = set()
	for (f, a), (n, nn) in t.code.items():
		if nn is None or not (LO <= nn <= HI) or (f, a) in DROP_INSNS:
			continue
		if f == 0:
			sys.exit('unexpected work area reference in file0 at %04X' % a)
		ins = bytes(t.rd(f, a + i) for i in range(n))
		pos = [i for i in range(1, n - 1) if ins[i] | ins[i + 1] << 8 == nn]
		if len(pos) != 1:
			sys.exit('operand not found at %02d:%04X' % (f, a))
		words.add((f, a + pos[0]))
	for f, a in EXTRA_WORDS:
		v = bank[f][a - 0xA000] | bank[f][a - 0xA000 + 1] << 8
		if not (LO <= v <= HI):
			sys.exit('extra word %02d:%04X = %04X is out of range' % (f, a, v))
		words.add((f, a))

	with open(sys.argv[2], 'w', encoding='ascii', newline='\n') as fo:
		fo.write('# msxview.mv words to relocate by +3700h (9844h-9FFFh -> CF44h-D6FFh)\n')
		fo.write('# file:address (file = 8KB block number, address = A000h-BFFFh)\n')
		fo.write('# generated by gen_reloc.py\n')
		for f, a in sorted(words):
			fo.write('%02d:%04X\n' % (f, a))
	print('%d words' % len(words))


if __name__ == '__main__':
	main()
