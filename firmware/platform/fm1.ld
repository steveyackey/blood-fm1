/* Linker script for a Blood-built FM-1 application.
 * Code runs in place from the flash window at 0x02000120 (where the
 * bootloader enters); data, bss, heap and stacks live in RAM from 0x01C40000,
 * clear of the bootloader, download-mode slots and retained area.
 * The 0x01C50000..0x01C70000 DMA/scratch window is reserved (screen
 * framebuffer/audio at 0x01C50000, status words at 0x01C6F000) and the heap
 * stops below it, so the two never overlap.  fw.blood's generated
 * fw_memory_size returns this window's page count (453 = 0x1C5 pages).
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
  __dma_start = 0x01C50000;
  __dma_end = 0x01C70000;
  /* Fixed trap mailbox (last 16 bytes of the DMA window): __blood_last_trap
     stores { kind, expr_id, fn_id/ptr, len } so the emulator can name a Blood
     trap without needing ELF symbols. */
  __blood_trap_mailbox = 0x01C6FFF0;
  .blood_trap 0x01C6FFF0 (NOLOAD) : { KEEP(*(.blood_trap)) } > ram
  __sstack_top = ORIGIN(ram) + LENGTH(ram) - 0x2000;
  __stack_top = ORIGIN(ram) + LENGTH(ram);
  __heap_start = __bss_end;
  __heap_end = __dma_start;
  __heap_base = __heap_start;
  ASSERT(__bss_end <= __dma_start, "data/bss overlaps the DMA/scratch region")
  ASSERT(__heap_start <= __heap_end, "no RAM left for the heap")
  ASSERT(__dma_end <= __sstack_top, "DMA/scratch region overlaps the stacks")
  ASSERT(__heap_end == 0x01C50000, "fw.blood fw_memory_size (453 pages) must match __heap_end = 0x01C50000")
}
