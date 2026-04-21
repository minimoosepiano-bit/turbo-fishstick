; ==========================================================================
;  Aero OS — boot.s
;
;  Multiboot2 header + entry stub for a tiny assembly-only "desktop" kernel
;  loaded by GRUB (the Linux bootloader).
;
;  The Multiboot2 header asks the bootloader for a 32bpp linear framebuffer
;  at 1024x768.  On entry, ebx points to the Multiboot2 info structure.  We
;  set up a stack and jump into the asm `main` routine in main.s.
; ==========================================================================

bits 32

; --- Multiboot2 constants --------------------------------------------------
MB2_MAGIC          equ 0xE85250D6
MB2_ARCH_I386      equ 0
MB2_TAG_FB         equ 5
MB2_TAG_END        equ 0

FB_WIDTH           equ 1024
FB_HEIGHT          equ 768
FB_DEPTH           equ 32

; --- Multiboot2 header -----------------------------------------------------
;
; The header must live within the first 32 KiB of the final ELF and be
; 8-byte aligned.  The linker script places this section first.
; ==========================================================================
section .multiboot_header
align 8
mb2_header_start:
    dd  MB2_MAGIC
    dd  MB2_ARCH_I386
    dd  mb2_header_end - mb2_header_start
    dd  0x100000000 - (MB2_MAGIC + MB2_ARCH_I386 + (mb2_header_end - mb2_header_start))

align 8
mb2_tag_fb_start:
    dw  MB2_TAG_FB
    dw  0
    dd  mb2_tag_fb_end - mb2_tag_fb_start
    dd  FB_WIDTH
    dd  FB_HEIGHT
    dd  FB_DEPTH
mb2_tag_fb_end:

align 8
    dw  MB2_TAG_END
    dw  0
    dd  8
mb2_header_end:

; --- Stack -----------------------------------------------------------------
section .bss
align 16
stack_bottom:
    resb 65536
stack_top:

; --- Entry point -----------------------------------------------------------
section .text
global _start
extern kernel_main

_start:
    cli
    mov     esp, stack_top

    ; kernel_main(mb2_magic_in_eax, mb2_info_ptr_in_ebx)
    push    ebx
    push    eax
    call    kernel_main

.hang:
    cli
    hlt
    jmp     .hang
