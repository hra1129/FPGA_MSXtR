@echo off
setlocal

cd /d "%~dp0"

del /q msx1.rom msx2p.rom msxtr.rom kanji.rom romdisk.rom slot33.rom 2>nul

copy /b ^
    bios\msx1bios.rom + ^
    ff_fill.bin + ff_fill.bin + ff_fill.bin + ^
    ff_fill.bin + ^
    ff_fill.bin + ^
    ff_fill.bin + ^
    ff_fill.bin + ^
    ff_fill.bin + ff_fill.bin + ^
    ff_fill.bin + ^
    ff_fill.bin + ff_fill.bin + ff_fill.bin + ff_fill.bin + ^
    ff_fill.bin + ff_fill.bin + ff_fill.bin + ff_fill.bin + ^
    ff_fill.bin + ff_fill.bin + ff_fill.bin + ff_fill.bin + ^
    ff_fill.bin + ff_fill.bin + ff_fill.bin + ff_fill.bin + ^
    ff_fill.bin + ff_fill.bin + ff_fill.bin + ff_fill.bin ^
    msx1.rom

copy /b ^
    bios\msx2pbios.rom + ^
    ff_fill.bin + ff_fill.bin + ff_fill.bin + ^
    bios\msx2pmus.rom + ^
    ff_fill.bin + ^
    ff_fill.bin + ^
    bios\msx2pext.rom + ^
    bios\msx2pkdr.rom + ^
    ff_fill.bin + ^
    ff_fill.bin + ff_fill.bin + ff_fill.bin + ff_fill.bin + ^
    ff_fill.bin + ff_fill.bin + ff_fill.bin + ff_fill.bin + ^
    ff_fill.bin + ff_fill.bin + ff_fill.bin + ff_fill.bin + ^
    ff_fill.bin + ff_fill.bin + ff_fill.bin + ff_fill.bin + ^
    ff_fill.bin + ff_fill.bin + ff_fill.bin + ff_fill.bin ^
    msx2p.rom

copy /b ^
    bios\a1stbios.rom + ^
    ff_fill.bin + ff_fill.bin + ff_fill.bin + ^
    bios\a1stmus.rom + ^
    ff_fill.bin + ^
    bios\a1stopt.rom + ^
    bios\a1stext.rom + ^
    bios\a1stkdr.rom + ^
    ff_fill.bin + ^
    bios\gt_diskrom_fat16_v25.rom + ^
    ff_fill.bin + ff_fill.bin + ff_fill.bin + ff_fill.bin + ^
    ff_fill.bin + ff_fill.bin + ff_fill.bin + ff_fill.bin + ^
    ff_fill.bin + ff_fill.bin + ff_fill.bin + ff_fill.bin + ^
    ff_fill.bin + ff_fill.bin + ff_fill.bin + ff_fill.bin ^
    msxtr.rom

copy /b ^
    bios\a1stkfn.rom ^
    kanji.rom

rem SLOT#3-3 panasonic mapper ROM (4MB)
rem   bank 000h-0FFh : FreeJE (2MB, bank 0F0h-0FFh is RAM)
rem   bank 100h-1FFh : ROM Disk (2MB, made from rom_disk_image)
python make_rom_disk.py rom_disk_image romdisk.rom
if errorlevel 1 goto error

copy /b ^
    bios\freeje_pna.rom + ^
    romdisk.rom ^
    slot33.rom

for %%F in (slot33.rom) do if not "%%~zF"=="4194304" (
    echo slot33.rom size is not 4194304 bytes.
    goto error
)

endlocal
exit /b 0

:error
endlocal
exit /b 1
