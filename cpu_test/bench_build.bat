@echo off
rem ===========================================================================
rem  bench_build.bat : build CPU_BENCH.ROM
rem ===========================================================================
cd /d %~dp0
python make_bench.py
if errorlevel 1 goto error
zma.exe bench_kernels_ram.asm bench_kernels_ram.bin
if errorlevel 1 goto error
zma.exe cpu_bench.asm CPU_BENCH.ROM
if errorlevel 1 goto error
echo Build completed.
exit /b 0
:error
echo Build failed.
exit /b 1
