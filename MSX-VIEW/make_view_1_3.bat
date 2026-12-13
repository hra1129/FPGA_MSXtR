@echo off
rem MSX-View v1.3 (no SLOT#3-3, V9968 high speed mode)
rem   a1gt_view -> patched
setlocal
set VIEW_ROOT=%~dp0
if not "%~1"=="" (
	echo Usage: make_view_1_3.bat
	exit /b 2
)
python "%VIEW_ROOT%tools\make_view13.py" "%VIEW_ROOT%a1gt_view" "%VIEW_ROOT%patched"
if errorlevel 1 (
	echo FAILED.
	exit /b 1
)
echo Done.
exit /b 0
