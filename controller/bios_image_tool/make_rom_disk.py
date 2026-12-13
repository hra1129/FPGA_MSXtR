"""Build the SLOT#3-3 ROM Disk image (FAT12, 2MB) from a directory.

usage: python make_rom_disk.py [src_dir] [output]
    src_dir: files to store (default: rom_disk_image)
    output : image file    (default: romdisk.rom)

The image is placed at bank 100h-1FFh of the SLOT#3-3 panasonic mapper
ROM (slot33.rom offset 200000h).  Sector N is at image offset N * 512.

Format: 512 bytes/sector, 4096 sectors, 2 sectors/cluster, 1 reserved
sector, 2 FATs, 112 root entries, media F8h, MSX-DOS2 boot sector
(VOL_ID).  Unused data area is filled with FFh.
File names are converted to upper case and must fit 8.3.  Kanji and
half-width katakana are stored as Shift_JIS (2 / 1 bytes per character).

The disk ROM driver (disk_driver/driver.asm, rom_dpb) has this geometry
hard-coded as the DPB of drive C:.  Change both together.
"""
import datetime
import struct
import sys
import zlib
from pathlib import Path

HERE = Path(__file__).resolve().parent
SRC = Path(sys.argv[1]) if len(sys.argv) > 1 else HERE / "rom_disk_image"
OUT = Path(sys.argv[2]) if len(sys.argv) > 2 else HERE / "romdisk.rom"

SECTOR_SIZE = 512
TOTAL_SECTORS = 4096
SECTORS_PER_CLUSTER = 2
RESERVED_SECTORS = 1
NUM_FATS = 2
ROOT_ENTRIES = 112
MEDIA = 0xF8
SECTORS_PER_TRACK = 32
HEADS = 2
VOLUME_LABEL = "ROMDISK"
FILL = 0xFF

CLUSTER_SIZE = SECTOR_SIZE * SECTORS_PER_CLUSTER
ROOT_SECTORS = ROOT_ENTRIES * 32 // SECTOR_SIZE
VALID_CHARS = set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!#$%&'()-@^_`{}~")

ATTR_VOLUME = 0x08
ATTR_DIRECTORY = 0x10
ATTR_ARCHIVE = 0x20


def fat_sectors_needed():
	fat_sectors = 1
	while True:
		data_sectors = TOTAL_SECTORS - RESERVED_SECTORS - NUM_FATS * fat_sectors - ROOT_SECTORS
		clusters = data_sectors // SECTORS_PER_CLUSTER
		if ( clusters + 2 ) * 3 // 2 + 1 <= fat_sectors * SECTOR_SIZE:
			return fat_sectors, clusters
		fat_sectors += 1


FAT_SECTORS, CLUSTERS = fat_sectors_needed()
DATA_START = RESERVED_SECTORS + NUM_FATS * FAT_SECTORS + ROOT_SECTORS
assert CLUSTERS < 4085, "too many clusters for FAT12"


class DiskFull( Exception ):
	pass


def encode_part( part, name ):
	"""ASCII (upper case), half-width katakana and kanji -> Shift_JIS bytes."""
	encoded = b""
	for ch in part:
		if ch.isascii():
			ch = ch.upper()
			if ch not in VALID_CHARS:
				raise ValueError( f"invalid 8.3 file name: {name}" )
			encoded += ch.encode( "ascii" )
			continue
		try:
			code = ch.encode( "cp932" )
		except UnicodeEncodeError:
			raise ValueError( f"no Shift_JIS code for '{ch}': {name}" ) from None
		if len( code ) == 1 and not 0xA1 <= code[ 0 ] <= 0xDF:
			raise ValueError( f"invalid 8.3 file name: {name}" )
		encoded += code
	return encoded


def short_name( name ):
	if "." in name:
		base, ext = name.rsplit( ".", 1 )
	else:
		base, ext = name, ""
	base = encode_part( base, name )
	ext = encode_part( ext, name )
	if not base or len( base ) > 8 or len( ext ) > 3:
		raise ValueError( f"invalid 8.3 file name: {name}" )
	name11 = base.ljust( 8 ) + ext.ljust( 3 )
	if name11[ 0 ] == 0xE5:
		name11 = b"\x05" + name11[ 1: ]				# E5h means a deleted entry
	return name11


def fat_time( path ):
	t = datetime.datetime.fromtimestamp( path.stat().st_mtime )
	year = min( max( t.year, 1980 ), 2107 )
	date = ( ( year - 1980 ) << 9 ) | ( t.month << 5 ) | t.day
	time = ( t.hour << 11 ) | ( t.minute << 5 ) | ( t.second // 2 )
	return time, date


def dir_entry( name11, attr, cluster, size, time, date ):
	return struct.pack( "<11sB10sHHHI", name11, attr, bytes( 10 ), time, date, cluster, size )


class Builder:
	def __init__( self ):
		self.fat = [ 0 ] * ( CLUSTERS + 2 )
		self.fat[ 0 ] = 0xF00 | MEDIA
		self.fat[ 1 ] = 0xFFF
		self.next_cluster = 2
		self.data = bytearray( [ FILL ] * ( CLUSTERS * CLUSTER_SIZE ) )

	def allocate( self, length ):
		count = max( 1, ( length + CLUSTER_SIZE - 1 ) // CLUSTER_SIZE )
		first = self.next_cluster
		if first + count > CLUSTERS + 2:
			raise DiskFull( f"ROM disk is full ({CLUSTERS * CLUSTER_SIZE} bytes)" )
		for c in range( first, first + count - 1 ):
			self.fat[ c ] = c + 1
		self.fat[ first + count - 1 ] = 0xFFF
		self.next_cluster = first + count
		return first, count

	def store( self, cluster, payload ):
		offset = ( cluster - 2 ) * CLUSTER_SIZE
		self.data[ offset:offset + len( payload ) ] = payload

	def add_directory( self, path, self_cluster, parent_cluster ):
		"""Store the contents of path, return the list of 32-byte entries."""
		entries = []
		if self_cluster is not None:
			time, date = fat_time( path )
			entries.append( dir_entry( b".          ", ATTR_DIRECTORY, self_cluster, 0, time, date ) )
			entries.append( dir_entry( b"..         ", ATTR_DIRECTORY, parent_cluster, 0, time, date ) )
		children = sorted( path.iterdir(), key=lambda p: ( p.is_dir(), p.name.upper() ) )
		names = set()
		for child in children:
			name11 = short_name( child.name )
			if name11 in names:
				raise ValueError( f"duplicate file name: {child}" )
			names.add( name11 )
			time, date = fat_time( child )
			if child.is_dir():
				sub_count = 2 + sum( 1 for _ in child.iterdir() )
				first, count = self.allocate( sub_count * 32 )
				sub_entries = self.add_directory( child, first, self_cluster or 0 )
				block = bytearray( count * CLUSTER_SIZE )
				block[ :len( sub_entries ) * 32 ] = b"".join( sub_entries )
				self.store( first, block )
				entries.append( dir_entry( name11, ATTR_DIRECTORY, first, 0, time, date ) )
			else:
				payload = child.read_bytes()
				if payload:
					first, _ = self.allocate( len( payload ) )
					self.store( first, payload )
				else:
					first = 0
				entries.append( dir_entry( name11, ATTR_ARCHIVE, first, len( payload ), time, date ) )
		return entries

	def fat_bytes( self ):
		fat = bytearray( FAT_SECTORS * SECTOR_SIZE )
		for i in range( 0, len( self.fat ), 2 ):
			a = self.fat[ i ]
			b = self.fat[ i + 1 ] if i + 1 < len( self.fat ) else 0
			fat[ i * 3 // 2:i * 3 // 2 + 3 ] = bytes( ( a & 0xFF, ( ( a >> 8 ) & 0x0F ) | ( ( b & 0x0F ) << 4 ), b >> 4 ) )
		return fat


def boot_sector( serial ):
	boot = bytearray( SECTOR_SIZE )
	boot[ 0x00:0x0B ] = b"\xEB\xFE\x90" b"MSXtR   "
	struct.pack_into( "<HBHBHHBHHH", boot, 0x0B, SECTOR_SIZE, SECTORS_PER_CLUSTER, RESERVED_SECTORS,
		NUM_FATS, ROOT_ENTRIES, TOTAL_SECTORS, MEDIA, FAT_SECTORS, SECTORS_PER_TRACK, HEADS )
	boot[ 0x1E ] = 0xC9								# no boot program (RET)
	boot[ 0x20:0x26 ] = b"VOL_ID"					# MSX-DOS2 disk
	struct.pack_into( "<I", boot, 0x27, serial )
	boot[ 0x1FE:0x200 ] = b"\x55\xAA"
	return boot


def main():
	if not SRC.is_dir():
		sys.exit( f"source directory not found: {SRC}" )
	builder = Builder()
	try:
		root = builder.add_directory( SRC, None, 0 )
	except ( ValueError, DiskFull ) as e:
		sys.exit( f"error: {e}" )
	if VOLUME_LABEL:
		time, date = fat_time( SRC )
		root.insert( 0, dir_entry( VOLUME_LABEL.ljust( 11 ).encode( "ascii" ), ATTR_VOLUME, 0, 0, time, date ) )
	if len( root ) > ROOT_ENTRIES:
		sys.exit( f"error: too many entries in the root directory ({len( root )} > {ROOT_ENTRIES})" )

	root_area = bytearray( ROOT_SECTORS * SECTOR_SIZE )
	root_area[ :len( root ) * 32 ] = b"".join( root )
	fat = builder.fat_bytes()
	body = fat + root_area + builder.data
	image = boot_sector( zlib.crc32( body ) ) + fat * ( NUM_FATS - 1 ) + body
	image += bytes( [ FILL ] ) * ( TOTAL_SECTORS * SECTOR_SIZE - len( image ) )
	assert len( image ) == TOTAL_SECTORS * SECTOR_SIZE
	OUT.write_bytes( image )

	used = ( builder.next_cluster - 2 ) * CLUSTER_SIZE
	print( f"{OUT.name}: {len( image )} bytes, {used} / {CLUSTERS * CLUSTER_SIZE} bytes of data area used" )


if __name__ == "__main__":
	main()
