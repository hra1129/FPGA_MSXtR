#!/usr/bin/env python3
# ============================================================================
#	bench.py : R800 clocks per unit from log_.txt of test_008
#	  ( kernel clk - base kernel clk ) / 14000 units / 6 ( 42.95MHz -> 7.16MHz )
# ============================================================================
import re
import sys

sys.path.insert( 0, '../../../../cpu_test' )
import make_bench

def main():
	log = sys.argv[1] if len( sys.argv ) > 1 else 'log_.txt'
	clk = {}
	for line in open( log ):
		m = re.search( r'\[KERNEL\] (\d+) (\d+) clk', line )
		if m:
			clk[ int( m.group( 1 ) ) ] = int( m.group( 2 ) )
	kernels, base_index = make_bench.build_kernels()
	for i, t in enumerate( make_bench.TESTS ):
		if i not in clk or base_index[ i ] not in clk:
			print( '%-16s  -' % t[0] )
			continue
		units = make_bench.TOTAL_UNITS
		print( '%-16s %7.3f' % ( t[0], ( clk[ i ] - clk[ base_index[ i ] ] ) / units / 6.0 ) )

if __name__ == '__main__':
	main()
