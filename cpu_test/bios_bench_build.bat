@echo off
rem ===========================================================================
rem  bios_bench_build.bat : build BIOS_BENCH.ROM
rem ===========================================================================
cd /d %~dp0
zma.exe bios_bench_ram.asm bios_bench_ram.bin
if errorlevel 1 goto error
zma.exe bios_bench.asm BIOS_BENCH.ROM
if errorlevel 1 goto error
echo Build completed.
exit /b 0
:error
echo Build failed.
exit /b 1
