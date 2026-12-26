/* Code, stack and small data in on-chip memory; .xmem (large data) in external
   memory. Uses Athena's startup.S. */
ENTRY(_start)
MEMORY
{
    RAM  (rwx) : ORIGIN = 0x00000000, LENGTH = 64K
    XRAM (rw)  : ORIGIN = 0x80000000, LENGTH = 256K
}
SECTIONS
{
    .text : { KEEP(*(.text.startup)) *(.text .text.*) *(.rodata .rodata.*) . = ALIGN(4); } > RAM
    .data : { *(.data .data.* .sdata .sdata.*) . = ALIGN(4); } > RAM
    .bss (NOLOAD) :
    {
        __bss_start = .;
        *(.sbss .sbss.* .bss .bss.* COMMON)
        . = ALIGN(16);
        __bss_end = .;
    } > RAM
    __stack_top = ORIGIN(RAM) + LENGTH(RAM);
    ASSERT(__stack_top - __bss_end >= 2048, "less than 2 KB left for the stack")
    .xmem : { LONG(0) . = ALIGN(32); *(.xmem .xmem.*) . = ALIGN(4); } > XRAM
    /DISCARD/ : { *(.comment) *(.note*) *(.eh_frame*) *(.riscv.attributes) }
}
