/* Memory of the chip as a C program sees it. Instructions and data have separate buses, so both start at address 0.
   The boot loader copies the last 4 KB of EXT_MEM into IMEM. Constants and the start values of variables stay in EXT_MEM. */
OUTPUT_ARCH(riscv)
ENTRY(_start)
MEMORY
{
    IMEM (rx)  : ORIGIN = 0x00000000, LENGTH = 4K
    DMEM (rw)  : ORIGIN = 0x00000010, LENGTH = 4K - 16     /* 0x0: result for the testbench, so NULL is never a variable */
    EXT  (rw)  : ORIGIN = 0x10000000, LENGTH = 12K
    BOOT (r)   : ORIGIN = 0x10003000, LENGTH = 4K
}
SECTIONS
{
    .text : { KEEP(*(.init)) *(.text .text.*) . = ALIGN(4); } > IMEM AT > BOOT
    .rodata : { LONG(0x43494D31)  /* always one word at the start of EXT_MEM, because the image file begins with the first section */
                *(.ext_image) *(.rodata .rodata.*) *(.srodata .srodata.*) . = ALIGN(4); } > EXT
    .data : { _data = .; *(.data .data.*) *(.sdata .sdata.*) . = ALIGN(4); _edata = .; } > DMEM AT > EXT
    _data_from = LOADADDR(.data);
    .bss (NOLOAD) : { _bss = .; *(.sbss .sbss.*) *(.bss .bss.*) *(COMMON) . = ALIGN(4); _ebss = .; } > DMEM
    .ext_bss (NOLOAD) : { . = ALIGN(4); *(.ext_bss) } > EXT     /* big buffers, not cleared */
    _stack = 0x1000;
    ASSERT(_stack - _ebss >= 512, "less than 512 bytes left for the stack")
    /DISCARD/ : { *(.comment) *(.riscv.attributes) *(.eh_frame*) *(.note*) }
}
