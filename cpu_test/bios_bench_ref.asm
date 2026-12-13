; ============================================================================
;	bios_bench_ref.asm : reference times ( us x 10 ) for the SCORE
;	FS-A1GT Z80 mode ( SCORE = 100 ). 0 = no reference.
;	measured on openMSX ( Panasonic_FS-A1GT ). To use the values of a real
;	FS-A1GT, replace them with its Z80[us] x 10.
; ============================================================================
REF_DECADD		:= 3784
REF_DECMUL		:= 71143
REF_DECDIV		:= 192396
REF_SIN			:= 877724
REF_SQR			:= 942541
REF_EXP			:= 915252
REF_LOG			:= 532639
REF_FOUT		:= 10978
REF_RDSLT		:= 32084
REF_REDCLK		:= 25158
REF_FILVRM		:= 22303
