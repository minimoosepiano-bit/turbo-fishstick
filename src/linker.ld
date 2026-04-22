/* Aero OS kernel linker script.
 * Loads the kernel at the conventional 1 MiB mark and keeps the
 * Multiboot2 header in the first 32 KiB of the ELF image so GRUB
 * can find it.
 */
ENTRY(_start)

SECTIONS
{
    . = 1M;

    .multiboot_header : ALIGN(8)
    {
        KEEP(*(.multiboot_header))
    }

    .text : ALIGN(4K)
    {
        *(.text)
    }

    .rodata : ALIGN(4K)
    {
        *(.rodata)
        *(.rodata.*)
    }

    .data : ALIGN(4K)
    {
        *(.data)
    }

    .bss : ALIGN(4K)
    {
        *(COMMON)
        *(.bss)
    }
}
