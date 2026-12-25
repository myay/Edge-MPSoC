	.section .text
	.global _start

_start:
	/* Initialize Stack Pointer to the top of the 16 KiB Exec SRAM */
	li sp, 0x4000

	/* Jump to the C main function */
	call main

_end:
	j _end
