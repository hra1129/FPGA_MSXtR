if exist work (
	rmdir /S /Q work
)
vlib work

vlog ..\ssram.v ..\ssram_copy_writer.v ..\ssram_test_model.v tb.sv
if errorlevel 1 (
	pause
	exit
)
vsim -c -t 1ps -do run.do tb
move /Y transcript log.txt
