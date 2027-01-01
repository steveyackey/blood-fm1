/* Volatile MMIO access shim for Blood firmware.
 * Blood has no volatile pointer operation, so hardware register reads and
 * writes go through these tiny C functions (compiled with -ffreestanding by
 * the pi32v2 toolchain and called from Blood via an extern service).
 */
typedef unsigned int u32;
typedef unsigned short u16;
typedef unsigned char u8;

u32 fw_read32(u32 addr) { return *(volatile u32 *)addr; }
void fw_write32(u32 addr, u32 value) { *(volatile u32 *)addr = value; }
u16 fw_read16(u32 addr) { return *(volatile u16 *)addr; }
void fw_write16(u32 addr, u16 value) { *(volatile u16 *)addr = value; }
u8 fw_read8(u32 addr) { return *(volatile u8 *)addr; }
void fw_write8(u32 addr, u8 value) { *(volatile u8 *)addr = value; }

/* Compiler barrier: keeps Blood/C accesses on opposite sides ordered. */
void fw_barrier(void) { __asm__ volatile("" ::: "memory"); }

/* Minimal bare-metal runtime hooks emitted by Blood's C-export context. */
unsigned char __blood_rt_tls[512] __attribute__((aligned(16)));
void *__blood_arena_base;
void *__blood_arena_drops;
unsigned long long __blood_arena_wm;

void __blood_export_enter(void *frame, void *owned, unsigned long long wm) {
    (void)frame; (void)owned; (void)wm;
}
void __blood_export_leave(void *frame) { (void)frame; }
