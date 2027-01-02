/* Linker script for an m-bootloader RAM app (SPEC section 11.8).
 *
 * Flat image loaded at 0x01C30000, entry at its first byte, at most 0x4FD80
 * bytes including the 8-byte APP1 trailer added by `fm1 fw build --ram-app`.
 *
 * Layout:
 *   0x01C30000  .entry: startup stub (first byte is the entry)
 *   0x01C30000..0x01C3D200  stack region (grows down; uses the low RAM gap
 *                           below the slot per SPEC 11.8 because the app never
 *                           returns: peak fits from 0x01C001xx up, with the
 *                           fixed-window/static areas clear)
 *   0x01C3D200..0x01C50000  low static: .text (code), .data and 4 KiB tables
 *   0x01C50000..0x01C5C100  fixed DMA/scratch window (reserved; no sections)
 *   0x01C5C100..0x01C7C100  large read-only tables (.rodata.ram_big*)
 *   0x01C7C100..0x01C7FD40  tail: small .rodata and .bss (no heap)
 *   0x01C7FD40..0x01C7FD70  RAM-build retained safe state (48 bytes)
 *   0x01C7FD70..0x01C7FD80  relocated Blood trap mailbox (16 bytes)
 *   0x01C7FD80              retained area (m-bootloader SPEC 6.1)
 *
 * The trailer is appended after the last PROGBITS byte (normally the tail
 * rodata), so the file ends well below 0x01C7FD80.  The fixed windows are
 * the addresses used by fw/audio, fw/screen, fw/midi and fw/usb.
 */
ENTRY(_start)
MEMORY {
  entry (rx)  : ORIGIN = 0x01C30000, LENGTH = 0x100
  low   (rwx) : ORIGIN = 0x01C3D200, LENGTH = 0x12E00
  big   (rwx) : ORIGIN = 0x01C5C100, LENGTH = 0x20000
  tail  (rw)  : ORIGIN = 0x01C7C100, LENGTH = 0x3C80
}
SECTIONS {
  .entry : { KEEP(*(.entry)) . = ALIGN(4); } > entry

  /* Large constant tables (fw.blood marks RAM-mode constants >= 16 KiB as
   * ".rodata.ram_big" and >= 1 KiB as ".rodata.ram_mid").  Listed before the
   * wildcards elsewhere so those do not claim them. */
  .ram_big : { KEEP(*(.rodata.ram_big*)) . = ALIGN(4); } > big

  .text : {
    *(.text*) *(.data*)
    . = ALIGN(4);
  } > low

  .ram_mid : { KEEP(*(.rodata.ram_mid*)) . = ALIGN(4); } > low
  __data_start = ADDR(.text) + SIZEOF(.text);
  __data_end = __data_start;
  __data_load = __data_start;

  .rodata : {
    *(.rodata*)
    . = ALIGN(4);
  } > tail

  .bss (NOLOAD) : ALIGN(4) {
    __bss_start = .;
    *(.bss*) *(COMMON)
    . = ALIGN(4);
    __bss_end = .;
  } > tail

  __dma_start = 0x01C50000;
  __dma_end = 0x01C5C100;
  __blood_trap_mailbox = 0x01C7FD70;
  .blood_trap 0x01C7FD70 (NOLOAD) : { KEEP(*(.blood_trap)) } > tail

  /* Main stack starts at the bottom of low static and grows down through the
   * low RAM gap (SPEC 11.8: allowed when the app resets, never returns).
   * System stack is not separately reserved; traps reset/abort. */
  __stack_top = ORIGIN(low);
  __sstack_top = ORIGIN(low);
  __stack_bottom = 0x01C00000;
  /* No heap in the RAM app: the runtime's fixed pages end at 0x01C50000 and
   * any allocation fails cleanly (lofi allocates nothing after startup). */
  __heap_start = 0x01C50000;
  __heap_end = 0x01C50000;
  __heap_base = 0x01C50000;

  ASSERT(ADDR(.text) + SIZEOF(.text) + SIZEOF(.ram_mid) <= __dma_start,
         "RAM app code/data overlaps the fixed DMA/scratch window")
  ASSERT(ADDR(.ram_big) + SIZEOF(.ram_big) <= ADDR(.rodata),
         "large read-only tables overlap the tail region")
  ASSERT(ADDR(.rodata) + SIZEOF(.rodata) + SIZEOF(.bss) <= 0x01C7FD40,
         "tail rodata/bss overlaps the retained safe state")
  ASSERT(__heap_start <= __heap_end, "no RAM left for the heap")
}
