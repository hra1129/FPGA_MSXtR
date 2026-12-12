@echo off
rem ===========================================================================
rem  Build ROMDTEST.COM (ROM Disk read test through MSX-DOS2).
rem ===========================================================================
cd /d %~dp0
zma.exe romdisk_dostest.asm romdisk_dostest.bin
if errorlevel 1 goto error
python make_romdisk_dostest.py
if errorlevel 1 goto error
del romdisk_dostest.bin
echo Build completed: ROMDTEST.COM
exit /b 0
:error
echo Build failed.
exit /b 1
