/* Minimal start-up for an FM-1 RAM app (m-bootloader SPEC section 11.8).
 * The flat image is linked at 0x01C30000 and its first byte is the entry.
 * Startup moves to its own stacks, handles the M-Flasher run-ram entry
 * contract (USB down, ROM 48 MHz -> CPU 96 MHz / LSB 48 MHz), clears .bss
 * itself (nothing clears it for a RAM app) and calls fw_entry.  .data is
 * loaded in place in the flat RAM image; there is no copy from flash.
 */
	.section .entry,"ax",@progbits
	.globl _start
_start:
	goto 1f
	rts
1:	cli
	ssp = __sstack_top
	sp = __stack_top
	/* From run-ram (SPEC 11.8) r0 is a pointer to the ROM's three words
	 * (>= 0x01000000), not the LSB clock (60 from the bootloader/MIDI mode). */
	r4 = 0x01000000
	if (r0 < r4) goto 2f
	/* Take USB down so the host stops waiting for the jump's answer. */
	r4 = 0x00011800
	r5 = 0
	[r4+0] = r5
	r4 = 0x00051000
	r5 = 0x0c
	[r4+0] = r5
	/* hal_clock_b (SPEC 10.4): ROM PLL 192/4 = 48 MHz with LSB 48 MHz.
	 * Raise CPU/HSB to 96 MHz while keeping LSB at 48 MHz. */
	r4 = 0x00010014
	r5 = [r4+0]
	r6 = 0xFF
	r7 = r5 & r6
	r8 = 0x80
	if (r7 != r8) goto 2f
	r4 = 0x00010008
	r5 = [r4+0]
	r6 = 0x00030700
	r7 = r5 & r6
	if (r7 != 0) goto 2f
	r6 = 0x100
	r5 = r5 | r6
	[r4+0] = r5
	csync
	r4 = 0x00010014
	r5 = [r4+0]
	r6 = 0xFFFFFF00
	r5 = r5 & r6
	r6 = 0x40
	r5 = r5 | r6
	[r4+0] = r5
	csync
2:	/* Clear .bss (word loop; __bss_start/__bss_end are 4-byte aligned). */
	r2 = __bss_start
	r3 = __bss_end
	r0 = 0
3:	if (r2 >= r3) goto 4f
	[r2+0] = r0
	r2 = r2 + 4
	goto 3b
4:	call fw_entry
5:	goto 5b
