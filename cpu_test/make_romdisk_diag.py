#!/usr/bin/env python3
"""Build a 16KB diagnostic cartridge with reference sectors from romdisk.rom."""

from pathlib import Path
from struct import unpack_from

ROM_SIZE = 0x4000
BODY_OFFSET = 0x2000
BODY_SIZE = 0x1000
TABLE_OFFSET = 0x0400  # 8400h in RAM (SECTOR_TABLE in romdisk_diag_body.asm)
SECTOR_SIZE = 512
MAX_SECTORS = 4096


def reference_lbas( rom_disk ):
	if len( rom_disk ) < SECTOR_SIZE or rom_disk[510:512] != b"\x55\xAA":
		raise SystemExit( "romdisk.rom has no valid boot sector signature" )

	bps, spc, reserved, fats, entries, total, _, fat_size = unpack_from( "<HBHBHHBH", rom_disk, 0x0B )
	root = reserved + fats * fat_size
	data = root + ( entries * 32 + SECTOR_SIZE - 1 ) // SECTOR_SIZE
	if ( bps != SECTOR_SIZE or not all( ( spc, reserved, fats, entries, fat_size ) )
			or not data < total <= MAX_SECTORS or total * SECTOR_SIZE != len( rom_disk ) ):
		raise SystemExit( "romdisk.rom has invalid BPB geometry" )

	root_start = root * SECTOR_SIZE
	for offset in range( root_start, root_start + entries * 32, 32 ):
		if rom_disk[offset] == 0:
			break
		if rom_disk[offset:offset + 11] == b"MSXDOS2 SYS" and ( rom_disk[offset + 11] & 0x18 ) == 0:
			cluster, size = unpack_from( "<HI", rom_disk, offset + 26 )
			first = data + ( cluster - 2 ) * spc
			if not size or not 2 <= cluster < 0xFF0 or first >= total:
				raise SystemExit( "romdisk.rom has an invalid MSXDOS2.SYS entry" )
			return 0, reserved, root, first
	raise SystemExit( "romdisk.rom has no MSXDOS2.SYS in its root directory" )


def main():
	base = Path( __file__ ).resolve().parent
	main = ( base / "romdisk_diag_main.bin" ).read_bytes()
	body = ( base / "romdisk_diag_body.bin" ).read_bytes()
	rom_disk = ( base.parent / "controller" / "bios_image_tool" / "romdisk.rom" ).read_bytes()
	if len( main ) > BODY_OFFSET:
		raise SystemExit( "ROM entry overlaps the RAM-linked diagnostic body" )
	if len( body ) > TABLE_OFFSET:
		raise SystemExit( "Diagnostic body overlaps the reference sector table" )

	lbas = reference_lbas( rom_disk )
	table = bytearray()
	for lba in lbas:
		offset = lba * SECTOR_SIZE
		table += lba.to_bytes( 2, "little" ) + rom_disk[offset:offset + SECTOR_SIZE]
	table += b"\xFF\xFF"
	if TABLE_OFFSET + len( table ) > BODY_SIZE:
		raise SystemExit( "Reference sector table exceeds the 4KB RAM copy area" )

	image = bytearray( b"\xFF" * ROM_SIZE )
	image[:len( main )] = main
	image[BODY_OFFSET:BODY_OFFSET + len( body )] = body
	table_pos = BODY_OFFSET + TABLE_OFFSET
	image[table_pos:table_pos + len( table )] = table
	( base / "romdisk_diag.rom" ).write_bytes( image )
	print( "Reference LBAs (boot / FAT / root / MSXDOS2.SYS):", ", ".join( f"{lba:04X}h" for lba in lbas ) )


if __name__ == "__main__":
	main()
