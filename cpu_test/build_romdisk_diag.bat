@echo off
rem ===========================================================================
rem  Build the 16KB ROM Disk direct-read diagnostic cartridge.
rem ===========================================================================
cd /d %~dp0
zma.exe romdisk_diag.asm romdisk_diag_main.bin
if errorlevel 1 goto error
zma.exe romdisk_diag_body.asm romdisk_diag_body.bin
if errorlevel 1 goto error
python make_romdisk_diag.py
if errorlevel 1 goto error
echo Build completed: romdisk_diag.rom
exit /b 0
:error
echo Build failed.
exit /b 1
