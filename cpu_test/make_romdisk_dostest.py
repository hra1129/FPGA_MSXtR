#!/usr/bin/env python3
"""Build ROMDTEST.COM: append the per-sector signature table of romdisk.rom."""

from pathlib import Path

COM_ORG = 0x0100
SIG_TABLE = 0x0C00  # SIG_TABLE in romdisk_dostest.asm
SECTOR_SIZE = 512
TOTAL_SECTORS = 4096


def signature( sector ):
	s1 = 0
	s2 = 0
	for value in sector:
		s1 = ( s1 + value ) & 0xFFFF
		s2 = ( s2 + s1 ) & 0xFFFF
	return s1.to_bytes( 2, "little" ) + s2.to_bytes( 2, "little" )


def main():
	base = Path( __file__ ).resolve().parent
	code = ( base / "romdisk_dostest.bin" ).read_bytes()
	rom_disk = ( base.parent / "controller" / "bios_image_tool" / "romdisk.rom" ).read_bytes()
	if len( code ) != SIG_TABLE - COM_ORG:
		raise SystemExit( f"code size {len( code )} != {SIG_TABLE - COM_ORG} (code overflowed SIG_TABLE?)" )
	if len( rom_disk ) != SECTOR_SIZE * TOTAL_SECTORS:
		raise SystemExit( "romdisk.rom must be 2MB" )

	table = bytearray()
	for lba in range( TOTAL_SECTORS ):
		table += signature( rom_disk[lba * SECTOR_SIZE:( lba + 1 ) * SECTOR_SIZE] )
	( base / "ROMDTEST.COM" ).write_bytes( code + table )
	print( f"ROMDTEST.COM: {len( code ) + len( table )} bytes, LBA 0 signature {table[0:4].hex()}" )


if __name__ == "__main__":
	main()
