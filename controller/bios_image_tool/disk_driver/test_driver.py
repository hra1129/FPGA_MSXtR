"""Run the disk_if driver of the DOS ROM on a Z80 model (pip install z80).

usage: python test_driver.py <rom> <2dd.dsk> <dos2|dos1> [romdisk.rom]
    Run build_dos_rom.py first: the driver_<variant>.sym files are used.
    DSKIO/DSKCHG/GETDPB are called directly with a disk_if model that
    serves the 720KB image (DRIVE 0) and the ROM disk image (DRIVE 1,
    IFVER 03h; default ../romdisk.rom); kernel helpers (WA_HELPER,
    RDSLT, XFER), CHPUT via CALSLT (build_dos_rom.py --trace) and
    S1990 R#5 (internal soft switch) are emulated.
"""
import os
import re
import sys
import z80

ROM, DSK, VAR = sys.argv[1], sys.argv[2], sys.argv[3]
ROMDISK = sys.argv[4] if len(sys.argv) > 4 else os.path.join(
    os.path.dirname(os.path.abspath(__file__)), "..", "romdisk.rom")
SYMBASE = "driver"
BANK = 0 if VAR == "dos2" else 3
WA_HELPER = 0x4DD8 if VAR == "dos2" else 0x5FC2
REG_HELPER = 0x4E09 if VAR == "dos2" else 0x5FF6
RDSLT = 0x000C
CALSLT = 0x001C
SENT = 0x0100
WA = 0xF100
SECBUF = 0xE000
DPB = 0xE800


def load_sym(path):
    s = {}
    for line in open(path):
        m = re.match(r"(\w+) equ 0*([0-9a-fA-F]+)h", line)
        if m:
            s[m.group(1)] = int(m.group(2), 16)
    return s


SYM = load_sym(os.path.join(os.path.dirname(os.path.abspath(__file__)), f"{SYMBASE}_{VAR}.sym"))


class DiskIf:
    def __init__(self, img):
        self.img = bytearray(img)
        self.buf = bytearray(512)
        self.ptr = 0
        self.busy = 0
        self.err = 0
        self.changed = 1
        self.ready = 1
        self.wprot = 0
        self.errcode = 0
        self.drive = 0
        self.media = 0
        self.sector = [0, 0, 0, 0]
        self.pend = None
        self.log = []
        self.direct = False
        self.ifver = 0x03
        self.rom = open(ROMDISK, "rb").read()

    # Pico model of the DSKFMT request (image mode only)
    FORMATS = {
        1: (1440, 0xF9, 2, 112, 3),
        2: (2880, 0xF0, 1, 224, 9),
        3: (65384, 0xF8, 16, 240, 12),
    }

    def format(self, kind, magic=b"MSXtRFMT"):
        if self.direct or kind not in self.FORMATS:
            self.err, self.errcode = 1, 12
            return
        total, media, spc, root, fatsz = self.FORMATS[kind]
        img = bytearray(total * 512)
        img[0:3] = b"\xEB\xFE\x90"
        img[11:13] = (512).to_bytes(2, "little")
        img[13] = spc
        img[14:16] = (1).to_bytes(2, "little")
        img[16] = 2
        img[17:19] = root.to_bytes(2, "little")
        img[19:21] = total.to_bytes(2, "little")
        img[21] = media
        img[22:24] = fatsz.to_bytes(2, "little")
        img[510:512] = b"\x55\xAA"
        for f in range(2):
            o = (1 + f * fatsz) * 512
            img[o:o + 3] = bytes([media, 0xFF, 0xFF])
        self.img = img
        self.changed = 1
        self.err = 0
        self.log.append(("FMT", kind, magic))

    def status(self):
        if self.busy:
            self.busy -= 1
            if self.busy == 0:
                self.complete()
                return self.status()
            return 0x80 | (self.err << 6) | (self.changed << 5) | (self.ready << 4) | (self.wprot << 3)
        return (self.err << 6) | (self.changed << 5) | (self.ready << 4) | (self.wprot << 3)

    def complete(self):
        cmd = self.pend
        lba = self.sector[0] | self.sector[1] << 8 | self.sector[2] << 16 | self.sector[3] << 24
        nsec = len(self.img) // 512
        self.ptr = 0
        if self.drive == 1 and self.ifver == 0x03:
            if cmd == 2:
                self.err, self.errcode = 1, 0
            elif lba >= 4096:
                self.err, self.errcode = 1, 8
            else:
                self.buf[:] = self.rom[lba * 512:(lba + 1) * 512]
                self.err = 0
                self.log.append(("ROM", lba))
            return
        if not self.ready or self.drive != 0:
            self.err, self.errcode = 1, 2
            return
        if cmd == 2 and self.wprot:
            self.err, self.errcode = 1, 0
            return
        if cmd == 2 and lba >= 0xFFFFFF00 and self.buf[:8] in (b"MSXtRFMT", b"MSXtRFM1"):
            self.format(lba & 0xFF, bytes(self.buf[:8]))
            return
        if lba >= nsec:
            self.err, self.errcode = 1, 8
            self.buf[:] = b"\xff" * 512
            return
        if cmd == 1:
            self.buf[:] = self.img[lba * 512:(lba + 1) * 512]
            self.err = 0
        else:
            if self.wprot:
                self.err, self.errcode = 1, 0
                return
            self.img[lba * 512:(lba + 1) * 512] = self.buf
            self.err = 0
        self.log.append(("RD" if cmd == 1 else "WR", lba))

    def read(self, a):
        if a == 0x7FF2:
            return self.status()
        if a == 0x7FF3:
            return self.drive
        if a == 0x7FF4:
            return self.media
        if 0x7FF5 <= a <= 0x7FF8:
            return self.sector[a - 0x7FF5]
        if a == 0x7FF9:
            if self.busy:
                return 0xFF
            v = self.buf[self.ptr]
            self.ptr = (self.ptr + 1) & 511
            return v
        if a == 0x7FFA:
            return self.errcode
        if a == 0x7FFB:
            return self.ifver
        return 0xFF

    def write(self, a, v):
        if a == 0x7FF2:
            if self.busy:
                if v == 0x80:
                    self.busy, self.err, self.errcode, self.ptr = 0, 1, 2, 0
                return
            self.ptr = 0
            if v in (1, 2):
                self.pend, self.busy, self.err = v, 5, 0
            elif v == 0x10:
                self.changed = 0
            return
        if self.busy:
            return
        if a == 0x7FF3:
            self.drive = v
        elif a == 0x7FF4:
            self.media = v
        elif 0x7FF5 <= a <= 0x7FF8:
            self.sector[a - 0x7FF5] = v
        elif a == 0x7FF9:
            self.buf[self.ptr] = v
            self.ptr = (self.ptr + 1) & 511


class Machine:
    def __init__(self, img=None):
        self.m = z80.Z80Machine()
        rom = open(ROM, "rb").read()
        self.m.set_memory_block(0x4000, rom[BANK * 0x4000:(BANK + 1) * 0x4000])
        self.dif = DiskIf(img if img is not None else open(DSK, "rb").read())
        mem = self.m.memory
        mem[0xF34D] = SECBUF & 0xFF
        mem[0xF34E] = SECBUF >> 8
        mem[0xFCC1] = 0x80
        self.a8 = 0xFC
        self.xfer = 0
        self.ldi = 0
        self.ssw = 0
        self.s1990_idx = 0
        self.trace = []
        self.m.set_input_callback(self.io_in)
        self.m.set_output_callback(self.io_out)

    def io_in(self, port):
        port &= 0xFF
        if port == 0xA8:
            return self.a8
        if port == 0xE5:
            return 0x40 if self.s1990_idx == 5 and self.ssw else 0x00
        return 0x00

    def io_out(self, port, v):
        if port & 0xFF == 0xA8:
            self.a8 = v
        if port & 0xFF == 0xE4:
            self.s1990_idx = v

    def ret(self):
        m = self.m
        m.pc = m.memory[m.sp] | m.memory[m.sp + 1] << 8
        m.sp += 2

    def call(self, entry, a=0, f=0, bc=0, de=0, hl=0, limit=3000000):
        m = self.m
        m.sp = 0xF000
        m.sp -= 2
        m.memory[m.sp] = SENT & 0xFF
        m.memory[m.sp + 1] = SENT >> 8
        m.pc = entry
        m.af = a << 8 | f
        m.bc, m.de, m.hl = bc, de, hl
        m.ix = 0x1234
        steps = 0
        while True:
            pc = m.pc
            if pc == SENT:
                return m
            if pc == WA_HELPER:
                m.ix = WA
                m.hl = WA
                m.bc = 0x001B
                m.a = 0x5A
                self.ret()
                continue
            if pc == REG_HELPER:
                self.ret()
                continue
            if pc == RDSLT:
                m.a = 0x98
                self.ret()
                continue
            if pc == CALSLT and m.ix == 0x00A2:     # CHPUT (DEBUG_TRACE build)
                self.trace.append(chr(m.a))
                m.af = m.af ^ 0x5AFF                # CHPUT may destroy AF
                m.bc, m.de, m.hl, m.ix, m.iy = 0x1111, 0x2222, 0x3333, 0x4444, 0x5555
                self.ret()
                continue
            if pc == 0xF36E:
                n = m.bc
                blk = bytes(m.memory[m.hl:m.hl + n])
                m.set_memory_block(m.de, blk)
                m.hl, m.de, m.bc = m.hl + n, m.de + n, 0
                self.xfer += 1
                self.ret()
                continue
            mem = m.memory
            op = mem[pc]
            # 7F00h-7F3Fh is the DATA window: code there is fetched from the FPGA buffer
            assert not (0x7F00 <= pc + 3 and pc <= 0x7F3F), "code fetch in DATA window at %04X" % pc
            ad = mem[pc + 1] | mem[pc + 2] << 8
            if op == 0x3A and 0x7FF2 <= ad <= 0x7FFB:
                m.a = self.dif.read(ad)
                m.pc = pc + 3
            elif op == 0x32 and 0x7FF2 <= ad <= 0x7FFB:
                self.dif.write(ad, m.a)
                m.pc = pc + 3
            elif op == 0xED and mem[pc + 1] == 0xA0:
                # LDI: 7F00h-7F3Fh is the DATA window (same as 7FF9h)
                src, dst = m.hl, m.de
                if 0x7F00 <= src <= 0x7F3F:
                    v = self.dif.read(0x7FF9)
                else:
                    v = mem[src]
                if 0x7F00 <= dst <= 0x7F3F:
                    self.dif.write(0x7FF9, v)
                else:
                    assert not (0x4000 <= dst < 0x8000), "LDI into page 1"
                    mem[dst] = v
                m.hl, m.de, m.bc = (src + 1) & 0xFFFF, (dst + 1) & 0xFFFF, (m.bc - 1) & 0xFFFF
                m.f = (m.f & 0xC1) | (0x04 if m.bc else 0)
                self.ldi += 1
                m.pc = pc + 2
            else:
                if 0x4000 <= pc < 0x8000:
                    assert not (op == 0x7E and 0x7FF2 <= m.hl <= 0x7FFB), "indirect reg access"
                m.ticks_to_stop = 1
                m.run()
            steps += 1
            if steps > limit:
                raise RuntimeError("runaway at %04X" % m.pc)


def cy(m):
    return m.f & 1


fails = []


def check(name, cond):
    print(("  ok   " if cond else "  FAIL ") + name)
    if not cond:
        fails.append(name)


mc = Machine()
m = mc.m
img = bytes(mc.dif.img)
sec = lambda n: img[n * 512:(n + 1) * 512]

print("INIENV")
mc.call(SYM["INIENV_BODY"])
check("IFPRESENT set", m.memory[WA] & 1 == 1)

print("DRIVES")
mc.call(SYM["DRIVES_BODY"], f=0x00)
check("L=2", m.l == 2)

print("DSKCHG (changed)")
mc.call(SYM["DSKCHG_BODY"], a=0, bc=0x00F9, hl=DPB)
check("Cy=0", not cy(m))
check("B=FFh", m.b == 0xFF)
check("C kept", m.c == 0xF9)
check("HL kept", m.hl == DPB)
check("CHANGED cleared", mc.dif.changed == 0)

print("GETDPB")
mc.call(SYM["GETDPB_BODY"], a=0, bc=0xF9F9, hl=DPB)
check("Cy=0", not cy(m))
dpb = bytes(m.memory[DPB + 1:DPB + 19])
print("  DPB+1:", dpb.hex(" "))
want = bytes([0xF9, 0x00, 0x02, 0x0F, 0x04, 0x01, 0x02, 0x01, 0x00, 0x02,
              0x70, 0x0E, 0x00, 0xCA, 0x02, 0x03, 0x07, 0x00])
check("DPB = standard 2DD", dpb == want)

print("DSKIO read 4 sectors (0..3) -> 9000h")
mc.dif.log.clear()
mc.ldi = 0
mc.call(SYM["DSKIO_BODY"], a=0, f=0, bc=0x04F9, de=0, hl=0x9000)
check("Cy=0", not cy(m))
check("data", bytes(m.memory[0x9000:0x9000 + 4 * 512]) == img[0:4 * 512])
check("log 0..3", mc.dif.log == [("RD", i) for i in range(4)])
check("LDI window used for all bytes", mc.ldi == 4 * 512)
check("work area intact", m.memory[WA] & 3 == 3)

print("DSKIO read 3 sectors (5..7) -> 5000h (page 1 via SECBUF)")
mc.dif.log.clear()
mc.call(SYM["DSKIO_BODY"], a=0, f=0, bc=0x03F9, de=5, hl=0x5000)
check("Cy=0", not cy(m))
check("data", bytes(m.memory[0x5000:0x5000 + 3 * 512]) == img[5 * 512:8 * 512])
check("log 5..7", mc.dif.log == [("RD", i) for i in range(5, 8)])
check("XFER used 3 times", mc.xfer == 3)

print("DSKIO write 2 sectors (30,31) <- 6000h (page 1 via SECBUF)")
pat1 = bytes((i * 13 + 5) & 0xFF for i in range(1024))
m.set_memory_block(0x6000, pat1)
mc.dif.log.clear()
mc.call(SYM["DSKIO_BODY"], a=0, f=1, bc=0x02F9, de=30, hl=0x6000)
check("Cy=0", not cy(m))
check("image updated", bytes(mc.dif.img[30 * 512:32 * 512]) == pat1)
check("log", mc.dif.log == [("WR", 30), ("WR", 31)])

print("DSKIO write 2 sectors (20,21) <- A000h")
pat = bytes((i * 7 + 3) & 0xFF for i in range(1024))
m.set_memory_block(0xA000, pat)
mc.dif.log.clear()
mc.call(SYM["DSKIO_BODY"], a=0, f=1, bc=0x02F9, de=20, hl=0xA000)
check("Cy=0", not cy(m))
check("image updated", bytes(mc.dif.img[20 * 512:22 * 512]) == pat)
check("log", mc.dif.log == [("WR", 20), ("WR", 21)])

print("GETDPB again (media already valid)")
m.set_memory_block(DPB, bytes(20))
mc.call(SYM["GETDPB_BODY"], a=1, bc=0xF9F9, hl=DPB)
check("Cy=0", not cy(m))
check("DPB = standard 2DD", bytes(m.memory[DPB + 1:DPB + 19]) == want)

print("DSKIO read beyond end (1439, 1440)")
mc.call(SYM["DSKIO_BODY"], a=0, f=0, bc=0x02F9, de=1439, hl=0x9000)
check("Cy=1", cy(m) == 1)
check("A=8", m.a == 8)
check("B=1 remaining", m.b == 1)

print("DSKCHG (unchanged)")
mc.call(SYM["DSKCHG_BODY"], a=0, bc=0x00F9, hl=DPB)
check("B=01h", m.b == 0x01 and not cy(m))

if VAR == "dos2":
    # FAT16 kernel: C bit7 = 0 carries sector bits 16-23 (helper 3055h)
    POFF, TOT = 135, 100000
    fimg = bytearray((POFF + TOT) * 512)
    pe = 0x1BE
    fimg[pe + 4] = 0x06
    fimg[pe + 8:pe + 12] = POFF.to_bytes(4, "little")
    fimg[pe + 12:pe + 16] = TOT.to_bytes(4, "little")
    fimg[510:512] = b"\x55\xAA"
    bs = POFF * 512
    fimg[bs:bs + 3] = b"\xEB\x3C\x90"
    fimg[bs + 11:bs + 13] = (512).to_bytes(2, "little")
    fimg[bs + 13] = 4
    fimg[bs + 14:bs + 16] = (1).to_bytes(2, "little")
    fimg[bs + 16] = 2
    fimg[bs + 17:bs + 19] = (512).to_bytes(2, "little")
    fimg[bs + 21] = 0xF8
    fimg[bs + 22:bs + 24] = (98).to_bytes(2, "little")
    fimg[bs + 32:bs + 36] = TOT.to_bytes(4, "little")
    fimg[bs + 54:bs + 62] = b"FAT16   "
    fimg[bs + 510:bs + 512] = b"\x55\xAA"
    for n in (0xFFFF, 0x10000, 0x10005):
        o = (POFF + n) * 512
        fimg[o:o + 512] = bytes(((n >> 8) + i) & 0xFF for i in range(512))
    mc = Machine(bytes(fimg))
    m = mc.m
    mc.call(SYM["INIENV_BODY"])
    mc.call(SYM["DRIVES_BODY"], f=0x00)
    phys = lambda n: bytes(mc.dif.img[(POFF + n) * 512:(POFF + n + 1) * 512])

    print("FAT16: DSKIO read C=01h DE=0005h (sector 10005h)")
    mc.dif.log.clear()
    mc.call(SYM["DSKIO_BODY"], a=0, f=0, bc=0x0101, de=0x0005, hl=0x9000)
    check("Cy=0", not cy(m))
    check("FAT16 flag", m.memory[WA] & 4 == 4)
    check("log", mc.dif.log[-1:] == [("RD", POFF + 0x10005)])
    check("data", bytes(m.memory[0x9000:0x9200]) == phys(0x10005))
    check("MEDIA = cached F8h", mc.dif.media == 0xF8)

    print("FAT16: DSKIO read 2 sectors C=00h DE=FFFFh (crosses 64K)")
    mc.dif.log.clear()
    mc.call(SYM["DSKIO_BODY"], a=0, f=0, bc=0x0200, de=0xFFFF, hl=0x9000)
    check("Cy=0", not cy(m))
    check("log", mc.dif.log == [("RD", POFF + 0xFFFF), ("RD", POFF + 0x10000)])
    check("data", bytes(m.memory[0x9000:0x9400]) == phys(0xFFFF) + phys(0x10000))

    print("FAT16: DSKIO write C=01h DE=0005h")
    m.set_memory_block(0xA000, pat[:512])
    mc.dif.log.clear()
    mc.call(SYM["DSKIO_BODY"], a=0, f=1, bc=0x0101, de=0x0005, hl=0xA000)
    check("Cy=0", not cy(m))
    check("log", mc.dif.log == [("WR", POFF + 0x10005)])
    check("image updated", phys(0x10005) == pat[:512])
    check("sector 5 untouched", phys(5) == bytes(512))

    print("FAT16: DSKIO read C=F8h (media ID form) DE=0000h")
    mc.dif.log.clear()
    mc.call(SYM["DSKIO_BODY"], a=0, f=0, bc=0x01F8, de=0, hl=0x9000)
    check("Cy=0", not cy(m))
    check("log", mc.dif.log == [("RD", POFF)])
    check("MEDIA = F8h", mc.dif.media == 0xF8)

    # 2GB FAT16 partition (Windows format): 64KB clusters, TOT32 = 00400000h
    # (bytes 32 and 35 are 0).  Only the MBR and boot sector are stored.
    POFF, TOT, SPC, FATSZ = 2048, 0x00400000, 128, 128
    fimg = bytearray((POFF + 1) * 512)
    fimg[pe + 4] = 0x0E
    fimg[pe + 8:pe + 12] = POFF.to_bytes(4, "little")
    fimg[pe + 12:pe + 16] = TOT.to_bytes(4, "little")
    fimg[510:512] = b"\x55\xAA"
    bs = POFF * 512
    fimg[bs:bs + 3] = b"\xEB\x3C\x90"
    fimg[bs + 11:bs + 13] = (512).to_bytes(2, "little")
    fimg[bs + 13] = SPC
    fimg[bs + 14:bs + 16] = (8).to_bytes(2, "little")
    fimg[bs + 16] = 2
    fimg[bs + 17:bs + 19] = (512).to_bytes(2, "little")
    fimg[bs + 21] = 0xF8
    fimg[bs + 22:bs + 24] = FATSZ.to_bytes(2, "little")
    fimg[bs + 32:bs + 36] = TOT.to_bytes(4, "little")
    fimg[bs + 54:bs + 62] = b"FAT16   "
    fimg[bs + 510:bs + 512] = b"\x55\xAA"
    mc = Machine(bytes(fimg))
    m = mc.m
    mc.call(SYM["INIENV_BODY"])
    mc.call(SYM["DRIVES_BODY"], f=0x00)

    print("FAT16 2GB (SPC=128, TOT32=00400000h): GETDPB")
    m.set_memory_block(DPB, bytes(20))
    mc.call(SYM["GETDPB_BODY"], a=0, bc=0xF8F8, hl=DPB)
    check("Cy=0", not cy(m))
    check("FAT16 flag", m.memory[WA] & 4 == 4)
    dpb = bytes(m.memory[DPB + 1:DPB + 19])
    print("  DPB+1:", dpb.hex(" "))
    data_start = 8 + 2 * FATSZ + 512 // 16
    max_cluster = (TOT - data_start) // SPC + 1
    check("cluster mask 7Fh", dpb[5] == 0x7F)
    check("cluster shift 8", dpb[6] == 8)
    check("first data sector", dpb[11] | dpb[12] << 8 == data_start)
    check("max cluster", dpb[13] | dpb[14] << 8 == max_cluster)

    print("FAT16 2GB: DSKIO read C=F8h DE=0000h")
    mc.dif.log.clear()
    mc.call(SYM["DSKIO_BODY"], a=0, f=0, bc=0x01F8, de=0, hl=0x9000)
    check("Cy=0", not cy(m))
    check("log", mc.dif.log == [("RD", POFF)])

print("IFVER 02h (no ROM disk engine) is still accepted")
mc2 = Machine()
mc2.dif.ifver = 0x02
mc2.ssw = 1
mc2.call(SYM["INIENV_BODY"])
check("IFPRESENT set, ROMDISK clear", mc2.m.memory[WA] & 0x11 == 0x01)
mc2.call(SYM["DRIVES_BODY"], f=0x00)
check("L=2", mc2.m.l == 2)

print("IFVER FFh (no interface): L=0")
mc2 = Machine()
mc2.dif.ifver = 0xFF
mc2.ssw = 1
mc2.call(SYM["INIENV_BODY"])
check("IFPRESENT clear", mc2.m.memory[WA] & 0x11 == 0)
mc2.call(SYM["DRIVES_BODY"], f=0x00)
check("L=0", mc2.m.l == 0)

print("ROM disk: internal soft switch OFF")
mc2 = Machine()
mc2.call(SYM["INIENV_BODY"])
check("ROMDISK clear", mc2.m.memory[WA] & 0x10 == 0)
mc2.call(SYM["DRIVES_BODY"], f=0x00)
check("L=2", mc2.m.l == 2)
if VAR == "dos2":
    mc2.call(SYM["DSKIO_BODY"], a=2, f=0, bc=0x01F8, de=0, hl=0x9000)
    check("DSKIO drive 2: A=2", cy(mc2.m) == 1 and mc2.m.a == 2 and mc2.dif.log == [])

print("ROM disk: internal soft switch ON")
mc2 = Machine()
m2 = mc2.m
mc2.ssw = 1
mc2.call(SYM["INIENV_BODY"])
mc2.call(SYM["DRIVES_BODY"], f=0x00)
if VAR == "dos1":
    check("DOS1: ROMDISK clear", m2.memory[WA] & 0x10 == 0)
    check("DOS1: L=2", m2.l == 2)
else:
    rom = mc2.dif.rom
    check("ROMDISK set", m2.memory[WA] & 0x11 == 0x11)
    check("L=3", m2.l == 3)
    mc2.call(SYM["DRIVES_BODY"], f=0x40)
    check("L=3 with CONTROL", m2.l == 3)
    mc2.ssw = 0
    mc2.call(SYM["DSKCHG_BODY"], a=2, bc=0x00F8, hl=DPB)
    check("DSKCHG 1st: B=FFh", m2.b == 0xFF and not cy(m2) and m2.hl == DPB)
    mc2.call(SYM["DSKCHG_BODY"], a=2, bc=0x00F8, hl=DPB)
    check("DSKCHG 2nd: B=01h", m2.b == 0x01 and not cy(m2))
    m2.set_memory_block(DPB, bytes(20))
    mc2.call(SYM["GETDPB_BODY"], a=2, bc=0xF8F8, hl=DPB)
    check("GETDPB Cy=0", not cy(m2))
    dpb = bytes(m2.memory[DPB + 1:DPB + 19])
    print("  DPB+1:", dpb.hex(" "))
    spc, res, nf, rootn, tot, media, fsz = rom[13], rom[14] | rom[15] << 8, rom[16], \
        rom[17] | rom[18] << 8, rom[19] | rom[20] << 8, rom[21], rom[22] | rom[23] << 8
    root = res + nf * fsz
    data = root + rootn // 16
    want = bytes([media, 0x00, 0x02, 0x0F, 0x04, spc - 1, spc.bit_length(), res & 0xFF, res >> 8,
                  nf, rootn, data & 0xFF, data >> 8]) + ((tot - data) // spc + 1).to_bytes(2, "little") + \
        bytes([fsz, root & 0xFF, root >> 8])
    check("DPB = romdisk.rom BPB", dpb == want)
    check("DPB address only", m2.memory[DPB] == 0 and m2.memory[DPB + 19] == 0)
    print("ROM disk: DSKIO read 4 sectors (0..3) -> 9000h")
    mc2.dif.log.clear()
    m2.set_memory_block(0x9000, bytes(2048))
    mc2.call(SYM["DSKIO_BODY"], a=2, f=0, bc=0x04F8, de=0, hl=0x9000)
    check("Cy=0", not cy(m2))
    check("data", bytes(m2.memory[0x9000:0x9800]) == rom[0:2048])
    check("log", mc2.dif.log == [("ROM", i) for i in range(4)])
    check("DRIVE=1", mc2.dif.drive == 1)
    print("ROM disk: DSKIO read 2 sectors (4094,4095) -> 5000h (page 1)")
    mc2.dif.log.clear()
    mc2.call(SYM["DSKIO_BODY"], a=2, f=0, bc=0x02F8, de=4094, hl=0x5000)
    check("Cy=0", not cy(m2))
    check("data", bytes(m2.memory[0x5000:0x5400]) == rom[4094 * 512:4096 * 512])
    print("ROM disk: DSKIO read beyond end (4095, 4096)")
    mc2.call(SYM["DSKIO_BODY"], a=2, f=0, bc=0x02F8, de=4095, hl=0x9000)
    check("A=8, B=1", cy(m2) == 1 and m2.a == 8 and m2.b == 1)
    print("ROM disk: DSKIO write")
    mc2.dif.log.clear()
    mc2.call(SYM["DSKIO_BODY"], a=2, f=1, bc=0x01F8, de=10, hl=0x9000)
    check("A=0 (write protected)", cy(m2) == 1 and m2.a == 0 and mc2.dif.log == [])
    print("ROM disk: DSKFMT drive 2")
    mc2.call(SYM["A_DSKFMT"], a=1, de=0x0200, hl=0xC000, bc=0x2000)
    check("A=0 (write protected)", cy(m2) == 1 and m2.a == 0 and mc2.dif.log == [])
    print("SD drive still works with the ROM disk")
    mc2.dif.log.clear()
    mc2.call(SYM["DSKIO_BODY"], a=0, f=0, bc=0x01F9, de=2, hl=0x9000)
    check("Cy=0", not cy(m2))
    check("log", mc2.dif.log[-1:] == [("RD", 2)])
    check("data", bytes(m2.memory[0x9000:0x9200]) == bytes(mc2.dif.img[1024:1536]))
    if mc2.trace:
        print("  trace:", "".join(mc2.trace))

def fmt_machine():
    mc = Machine()
    mc.call(SYM["INIENV_BODY"])
    mc.call(SYM["DRIVES_BODY"], f=0x00)
    mc.call(SYM["DSKCHG_BODY"], a=0, bc=0x00F9, hl=DPB)
    mc.call(SYM["GETDPB_BODY"], a=0, bc=0xF9F9, hl=DPB)
    return mc


def dskfmt(mc, kind):
    mc.dif.log.clear()
    mc.call(SYM["A_DSKFMT"], a=kind, de=0x0000, hl=0xC000, bc=0x2000)
    return mc.m


print("CHOICE")
mc = fmt_machine()
m = mc.m
mc.call(SYM["A_CHOICE"])
choice = bytes(m.memory[m.hl:m.hl + 100]).split(b"\0")[0]
print("  ", choice)
check("choices", choice.count(b" - ") == (3 if VAR == "dos2" else 1))

# kind: (media, cluster mask, cluster shift, root entries, first data, max cluster, FAT size, first root)
FMT_DPB = {
    1: (0xF9, 0x01, 2, 112, 14, 714, 3, 7),
    2: (0xF0, 0x00, 1, 224, 33, 2848, 9, 19),
    3: (0xF8, 0x0F, 5, 240, 40, 4085, 12, 25),
}
for kind in ((1, 2, 3) if VAR == "dos2" else (1,)):
    print(f"DSKFMT {kind}")
    mc = fmt_machine()
    m = dskfmt(mc, kind)
    check("Cy=0", not cy(m))
    check("format request", mc.dif.log == [("FMT", kind, b"MSXtRFMT" if VAR == "dos2" else b"MSXtRFM1")])
    check("MEDVALID cleared", m.memory[WA] & 2 == 0)
    mc.call(SYM["DSKCHG_BODY"], a=0, bc=0x00F9, hl=DPB)
    check("DSKCHG: changed", m.b == 0xFF and not cy(m))
    media, cmask, cshift, rootn, data, maxc, fatsz, rootst = FMT_DPB[kind]
    m.set_memory_block(DPB, bytes(20))
    mc.call(SYM["GETDPB_BODY"], a=0, bc=media << 8 | media, hl=DPB)
    check("GETDPB Cy=0", not cy(m))
    dpb = bytes(m.memory[DPB + 1:DPB + 19])
    print("  DPB+1:", dpb.hex(" "))
    check("DPB", (dpb[0], dpb[5], dpb[6], dpb[10], dpb[11] | dpb[12] << 8, dpb[13] | dpb[14] << 8,
                  dpb[15], dpb[16] | dpb[17] << 8) == FMT_DPB[kind])

print("DSKFMT bad choice (0, 4" + (", 2" if VAR == "dos1" else "") + ")")
for kind in ((0, 4) if VAR == "dos2" else (0, 4, 2)):
    mc = fmt_machine()
    m = dskfmt(mc, kind)
    check(f"{kind}: A=12", cy(m) == 1 and m.a == 12 and mc.dif.log == [])

print("DSKFMT write protected")
mc = fmt_machine()
mc.dif.wprot = 1
m = dskfmt(mc, 1)
check("A=0", cy(m) == 1 and m.a == 0 and mc.dif.log == [])

print("DSKFMT in SD direct mode (Pico rejects)")
mc = fmt_machine()
mc.dif.direct = True
m = dskfmt(mc, 1)
check("A=12", cy(m) == 1 and m.a == 12)

if VAR == "dos1":
    print("DOS1: 2HD (FAT 9 sectors) is hidden")
    mc = fmt_machine()
    m = mc.m
    mc.dif.format(2)
    m.set_memory_block(DPB, bytes(20))
    mc.call(SYM["GETDPB_BODY"], a=0, bc=0xF0F0, hl=DPB)
    check("GETDPB Cy=1", cy(m) == 1)
    mc.call(SYM["DSKIO_BODY"], a=0, f=0, bc=0x01F0, de=0, hl=0x9000)
    check("DSKIO A=2", cy(m) == 1 and m.a == 2)

print("RESULT:", "PASS" if not fails else f"FAIL ({len(fails)})")
