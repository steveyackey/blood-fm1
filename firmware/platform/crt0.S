/* Minimal start-up for an FM-1 application built from Blood.
 * Adapted from the MIT-0 start-up in pi32v2-isa examples/fm1-blink:
 * m-bootloader enters at 0x02000120 with interrupts disabled on its own
 * stack, so set up our stacks, copy .data, clear .bss and call fw_entry.
 */
	.section .entry,"ax"
	.globl _start
_start:
	goto 1f
	rts
1:	cli
	ssp = __sstack_top
	sp = __stack_top
	r1 = __data_load
	r2 = __data_start
	r3 = __data_end
2:	if (r2 >= r3) goto 3f
	r0 = [r1+0]
	[r2+0] = r0
	r1 = r1 + 4
	r2 = r2 + 4
	goto 2b
3:	r2 = __bss_start
	r3 = __bss_end
	r0 = 0
4:	if (r2 >= r3) goto 5f
	[r2+0] = r0
	r2 = r2 + 4
	goto 4b
5:	call fw_entry
6:	goto 6b
