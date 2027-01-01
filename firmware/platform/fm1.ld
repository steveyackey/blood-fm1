/* Linker script for a Blood-built FM-1 application.
 * Code runs in place from the flash window at 0x02000120 (where the
 * bootloader enters); data, bss and stacks live in RAM from 0x01C40000,
 * clear of the bootloader, download-mode slots and retained area.
 * Adapted from the MIT-0 script in pi32v2-isa examples/fm1-blink.
 */
ENTRY(_start)
MEMORY {
  flash (rx) : ORIGIN = 0x02000120, LENGTH = 0x8EEE0
  ram (rwx) : ORIGIN = 0x01C40000, LENGTH = 0x3C000
}
SECTIONS {
  .entry : { KEEP(*(.entry)) } > flash
  .text : { *(.text*) *(.rodata*) . = ALIGN(4); } > flash
  .data : ALIGN(4) { __data_start = .; *(.data*) . = ALIGN(4); __data_end = .; } > ram AT> flash
  __data_load = LOADADDR(.data);
  .bss (NOLOAD) : ALIGN(4) { __bss_start = .; *(.bss*) *(COMMON) . = ALIGN(4); __bss_end = .; } > ram
  __sstack_top = ORIGIN(ram) + LENGTH(ram) - 0x2000;
  __stack_top = ORIGIN(ram) + LENGTH(ram);
  __heap_start = __bss_end;
  __heap_end = __sstack_top - 0x1000;
  ASSERT(__heap_start <= __heap_end, "no RAM left for the heap")
}
