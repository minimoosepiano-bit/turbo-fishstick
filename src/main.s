; ==========================================================================
;  Aero OS — main.s
;
;  Pure-assembly desktop rendering: parses the Multiboot2 info structure
;  handed to us by GRUB, locates the linear framebuffer, and paints a
;  Windows-Aero-inspired desktop directly into video memory.
;
;  Layout:
;    - vertical sky gradient "wallpaper"
;    - a glossy centered window with a light Aero titlebar gradient and
;      an 8x8 bitmap-font title
;    - a translucent-looking "glass" taskbar at the bottom
;    - a circular blue Start orb with a white specular highlight
;
;  Protected-mode 32-bit, no paging, no interrupts.  We never return.
;
;  Calling convention for all helpers: plain cdecl, callee preserves
;  ebx/esi/edi/ebp; arguments are dword-pushed right-to-left.
; ==========================================================================

bits 32

; --- Multiboot2 info tag constants ----------------------------------------
MB2_TAG_END            equ 0
MB2_TAG_FRAMEBUFFER    equ 8

; --- Aero palette (0x00RRGGBB) --------------------------------------------
CLR_SKY_TOP            equ 0x006AB6EE
CLR_SKY_BOTTOM         equ 0x000B3B6E

CLR_TASKBAR_TOP_HI     equ 0x00BCD7EE
CLR_TASKBAR_TOP        equ 0x004A7FB8
CLR_TASKBAR_MID        equ 0x00153562
CLR_TASKBAR_BOTTOM     equ 0x00060E20

CLR_TITLEBAR_TOP       equ 0x00E6F2FC
CLR_TITLEBAR_MID       equ 0x00A9CFEF
CLR_TITLEBAR_BOTTOM    equ 0x007CACDA

CLR_WINDOW_BODY_TOP    equ 0x00F6FAFD
CLR_WINDOW_BODY_BOT    equ 0x00D1E1F1
CLR_WINDOW_BORDER      equ 0x002F6AA8
CLR_WINDOW_INNER_EDGE  equ 0x00FFFFFF

CLR_ORB_RING           equ 0x000A3A80
CLR_ORB_OUTER          equ 0x00174EA8
CLR_ORB_INNER          equ 0x003A8EEA
CLR_ORB_HIGHLIGHT      equ 0x00E6F2FF

CLR_TEXT_DARK          equ 0x001F3A5C
CLR_TEXT_LIGHT         equ 0x00F0F7FF

; --- Layout ---------------------------------------------------------------
TASKBAR_HEIGHT         equ 48
ORB_RADIUS             equ 22
TITLEBAR_HEIGHT        equ 30
GLYPH_SCALE            equ 2


section .data
global fb_addr, fb_pitch, fb_width, fb_height, fb_bpp
fb_addr:    dd 0
fb_pitch:   dd 0
fb_width:   dd 0
fb_height:  dd 0
fb_bpp:     dd 0


section .rodata
; ---- Tiny 8x8 bitmap font ------------------------------------------------
;
; Each glyph is 8 bytes; bit 7 (MSB) of each byte is the leftmost pixel.
; We include just the letters we need ("AERO S") plus a space glyph.
; --------------------------------------------------------------------------
align 4

font_SPACE:
    times 8 db 0x00

font_A:
    db 00011000b
    db 00111100b
    db 01100110b
    db 01100110b
    db 01111110b
    db 01100110b
    db 01100110b
    db 00000000b

font_E:
    db 01111110b
    db 01100000b
    db 01100000b
    db 01111100b
    db 01100000b
    db 01100000b
    db 01111110b
    db 00000000b

font_R:
    db 01111100b
    db 01100110b
    db 01100110b
    db 01111100b
    db 01111000b
    db 01101100b
    db 01100110b
    db 00000000b

font_O:
    db 00111100b
    db 01100110b
    db 01100110b
    db 01100110b
    db 01100110b
    db 01100110b
    db 00111100b
    db 00000000b

font_S:
    db 00111110b
    db 01100000b
    db 01100000b
    db 00111100b
    db 00000110b
    db 00000110b
    db 01111100b
    db 00000000b

font_X:
    db 01000010b
    db 01100110b
    db 00111100b
    db 00011000b
    db 00111100b
    db 01100110b
    db 01000010b
    db 00000000b

; Title string: rendered left-to-right with GLYPH_SCALE pixels per font bit
title_glyphs:
    dd font_A, font_E, font_R, font_O, font_SPACE, font_O, font_S
title_glyphs_end:
TITLE_GLYPH_COUNT equ (title_glyphs_end - title_glyphs) / 4


section .text

; ==========================================================================
;  kernel_main(uint32_t magic, uint32_t* mb2_info)
; ==========================================================================
global kernel_main

kernel_main:
    push    ebp
    mov     ebp, esp
    push    ebx
    push    esi
    push    edi

    mov     ebx, [ebp + 12]         ; mb2 info pointer
    call    parse_mb2_info

    cmp     dword [fb_addr], 0
    je      .forever

    call    draw_wallpaper
    call    draw_window
    call    draw_taskbar
    call    draw_start_orb

.forever:
    pop     edi
    pop     esi
    pop     ebx
    pop     ebp
.hang:
    cli
    hlt
    jmp     .hang


; ==========================================================================
;  parse_mb2_info(ebx = info_ptr)
;
;  Scans the Multiboot2 info tags looking for the framebuffer tag.
; ==========================================================================
parse_mb2_info:
    push    esi
    mov     esi, ebx
    add     esi, 8                  ; skip total_size + reserved
.next_tag:
    mov     eax, [esi]
    cmp     eax, MB2_TAG_END
    je      .done
    cmp     eax, MB2_TAG_FRAMEBUFFER
    jne     .advance

    mov     eax, [esi + 8]
    mov     [fb_addr],   eax
    mov     eax, [esi + 16]
    mov     [fb_pitch],  eax
    mov     eax, [esi + 20]
    mov     [fb_width],  eax
    mov     eax, [esi + 24]
    mov     [fb_height], eax
    movzx   eax, byte [esi + 28]
    mov     [fb_bpp],    eax

.advance:
    mov     eax, [esi + 4]
    add     eax, 7
    and     eax, ~7
    add     esi, eax
    jmp     .next_tag
.done:
    pop     esi
    ret


; ==========================================================================
;  draw_pixel(eax=x, edx=y, ecx=color)
;
;  32bpp write with clipping.  Preserves all GP regs except flags.
; ==========================================================================
draw_pixel:
    cmp     eax, [fb_width]
    jae     .out
    cmp     edx, [fb_height]
    jae     .out
    push    ebx
    mov     ebx, [fb_pitch]
    imul    ebx, edx
    lea     ebx, [ebx + eax*4]
    add     ebx, [fb_addr]
    mov     [ebx], ecx
    pop     ebx
.out:
    ret


; ==========================================================================
;  fill_rect(x, y, w, h, color)
; ==========================================================================
fill_rect:
    push    ebp
    mov     ebp, esp
    push    ebx
    push    esi
    push    edi

    mov     edi, [ebp + 12]         ; y
    mov     ebx, [ebp + 20]
    add     ebx, edi                ; y_end
    mov     ecx, [ebp + 24]         ; color

.row:
    cmp     edi, ebx
    jge     .done
    mov     eax, [ebp + 8]          ; x
    mov     esi, [ebp + 16]
    add     esi, eax                ; x_end
.col:
    cmp     eax, esi
    jge     .next
    mov     edx, edi
    call    draw_pixel
    inc     eax
    jmp     .col
.next:
    inc     edi
    jmp     .row

.done:
    pop     edi
    pop     esi
    pop     ebx
    pop     ebp
    ret


; ==========================================================================
;  lerp_channel(num=EAX, den=EBX, cA=ECX, cB=EDX, shift=ESI) -> EAX
;
;  Computes (cA + (cB-cA) * num / den) & 0xFF, then shifts into position.
;  Internal helper for color interpolation.  Clobbers EAX,EDX.
;  Requires den != 0.
; ==========================================================================
; (not exported; inlined in gradient_rect_v via direct math)


; ==========================================================================
;  gradient_rect_v(x, y, w, h, color_top, color_bottom)
;
;  Vertical per-channel linear interpolation.  We compute the blended row
;  color once per y, then call fill_rect for a single-pixel-tall bar.
; ==========================================================================
gradient_rect_v:
    push    ebp
    mov     ebp, esp
    push    ebx
    push    esi
    push    edi
    sub     esp, 16                 ; local slots

    ; Locals (relative to ebp):
    ;   [ebp - 16] = i (current row index)
    ;   [ebp - 20] = denominator (h-1, min 1)

    mov     eax, [ebp + 20]         ; h
    test    eax, eax
    je      .done
    dec     eax
    jnz     .den_ok
    mov     eax, 1
.den_ok:
    mov     [ebp - 20], eax

    mov     dword [ebp - 16], 0

    mov     esi, [ebp + 12]         ; y
    mov     edi, [ebp + 20]
    add     edi, esi                ; y_end

.row:
    cmp     esi, edi
    jge     .done

    ; ---- R channel ---------------------------------------------------
    mov     eax, [ebp + 28]         ; bot
    shr     eax, 16
    and     eax, 0xFF               ; bR
    mov     edx, [ebp + 24]         ; top
    shr     edx, 16
    and     edx, 0xFF               ; tR
    mov     ecx, edx                ; save tR
    sub     eax, edx                ; bR - tR
    imul    eax, [ebp - 16]         ; * i
    cdq
    idiv    dword [ebp - 20]        ; / den -> EAX
    add     eax, ecx                ; + tR
    and     eax, 0xFF
    shl     eax, 16
    mov     [ebp - 4], eax          ; accumulate

    ; ---- G channel ---------------------------------------------------
    mov     eax, [ebp + 28]
    shr     eax, 8
    and     eax, 0xFF
    mov     edx, [ebp + 24]
    shr     edx, 8
    and     edx, 0xFF
    mov     ecx, edx
    sub     eax, edx
    imul    eax, [ebp - 16]
    cdq
    idiv    dword [ebp - 20]
    add     eax, ecx
    and     eax, 0xFF
    shl     eax, 8
    or      [ebp - 4], eax

    ; ---- B channel ---------------------------------------------------
    mov     eax, [ebp + 28]
    and     eax, 0xFF
    mov     edx, [ebp + 24]
    and     edx, 0xFF
    mov     ecx, edx
    sub     eax, edx
    imul    eax, [ebp - 16]
    cdq
    idiv    dword [ebp - 20]
    add     eax, ecx
    and     eax, 0xFF
    or      [ebp - 4], eax

    push    dword [ebp - 4]         ; color
    push    dword 1                 ; h = 1
    push    dword [ebp + 16]        ; w
    push    esi                     ; y
    push    dword [ebp + 8]         ; x
    call    fill_rect
    add     esp, 20

    inc     esi
    inc     dword [ebp - 16]
    jmp     .row

.done:
    add     esp, 16
    pop     edi
    pop     esi
    pop     ebx
    pop     ebp
    ret


; ==========================================================================
;  draw_glyph_scaled(x, y, glyph_ptr, scale, color)
;
;  Renders an 8x8 monochrome glyph with integer nearest-neighbor scaling.
; ==========================================================================
draw_glyph_scaled:
    push    ebp
    mov     ebp, esp
    push    ebx
    push    esi
    push    edi
    sub     esp, 8                   ; [ebp-16]=row, [ebp-20]=scale

    mov     eax, [ebp + 20]
    mov     [ebp - 20], eax

    xor     esi, esi                 ; row = 0
.row:
    cmp     esi, 8
    jge     .done

    mov     ebx, [ebp + 16]          ; glyph_ptr
    movzx   ebx, byte [ebx + esi]    ; row bits

    xor     edi, edi                 ; col = 0
.col:
    cmp     edi, 8
    jge     .row_end

    push    ecx
    mov     ecx, 7
    sub     ecx, edi                 ; bit index (MSB-first) in cl
    mov     eax, ebx
    shr     eax, cl
    pop     ecx
    test    eax, 1
    jz      .skip

    ; draw a scale x scale pixel block
    push    dword [ebp + 24]         ; color
    push    dword [ebp - 20]         ; h
    push    dword [ebp - 20]         ; w
    mov     eax, esi
    imul    eax, [ebp - 20]
    add     eax, [ebp + 12]          ; y + row*scale
    push    eax
    mov     eax, edi
    imul    eax, [ebp - 20]
    add     eax, [ebp + 8]
    push    eax
    call    fill_rect
    add     esp, 20

.skip:
    inc     edi
    jmp     .col
.row_end:
    inc     esi
    jmp     .row
.done:
    add     esp, 8
    pop     edi
    pop     esi
    pop     ebx
    pop     ebp
    ret


; ==========================================================================
;  draw_title_string(x, y, color)
;
;  Renders the global title string at (x,y) in the given color, using
;  GLYPH_SCALE-sized pixels.
; ==========================================================================
draw_title_string:
    push    ebp
    mov     ebp, esp
    push    ebx
    push    esi
    push    edi

    xor     edi, edi                 ; index
    mov     esi, [ebp + 8]           ; pen x

.loop:
    cmp     edi, TITLE_GLYPH_COUNT
    jge     .done

    mov     ebx, [title_glyphs + edi*4]

    push    dword [ebp + 16]         ; color
    push    dword GLYPH_SCALE
    push    ebx                      ; glyph_ptr
    push    dword [ebp + 12]         ; y
    push    esi                      ; x
    call    draw_glyph_scaled
    add     esp, 20

    add     esi, 8 * GLYPH_SCALE + 2 ; advance pen (8 px glyph + 2 gap)
    inc     edi
    jmp     .loop
.done:
    pop     edi
    pop     esi
    pop     ebx
    pop     ebp
    ret


; ==========================================================================
;  draw_wallpaper()
; ==========================================================================
draw_wallpaper:
    push    dword CLR_SKY_BOTTOM
    push    dword CLR_SKY_TOP
    push    dword [fb_height]
    push    dword [fb_width]
    push    dword 0
    push    dword 0
    call    gradient_rect_v
    add     esp, 24
    ret


; ==========================================================================
;  draw_window()
;
;  A centered 640x360-ish window with:
;    - outer dark blue border
;    - inner white edge (Aero's glossy inner stroke)
;    - titlebar with 3-stop light-blue gradient
;    - body with a subtle top-to-bottom off-white gradient
;    - title text rendered in the titlebar
; ==========================================================================
WIN_W      equ 640
WIN_H      equ 360

draw_window:
    push    ebp
    mov     ebp, esp
    push    ebx
    push    esi
    push    edi
    sub     esp, 8                   ; [ebp-16]=win_x, [ebp-20]=win_y

    ; center the window
    mov     eax, [fb_width]
    sub     eax, WIN_W
    sar     eax, 1
    mov     [ebp - 16], eax          ; win_x

    mov     eax, [fb_height]
    sub     eax, WIN_H
    sub     eax, TASKBAR_HEIGHT
    sar     eax, 1
    mov     [ebp - 20], eax          ; win_y

    ; --- drop shadow: a soft 4-row band tucked under the window ------
    ; We draw 4 progressively lighter rows, each 2 px shorter on each end
    ; to give a fake "blur" falloff.
    mov     edi, 0                   ; i = 0
.shadow_loop:
    cmp     edi, 4
    jge     .shadow_done

    ; color = darker for small i, lighter for larger i
    mov     eax, edi
    shl     eax, 3                   ; i * 8
    mov     ebx, 0x00091E36
    add     ebx, eax                 ; slightly brighten per row

    push    ebx                      ; color
    push    dword 1                  ; h
    mov     eax, WIN_W
    sub     eax, edi
    sub     eax, edi                 ; w -= 2*i
    push    eax
    mov     eax, [ebp - 20]
    add     eax, WIN_H
    add     eax, edi
    push    eax                      ; y = win_y + WIN_H + i
    mov     eax, [ebp - 16]
    add     eax, edi                 ; x = win_x + i
    push    eax
    call    fill_rect
    add     esp, 20

    inc     edi
    jmp     .shadow_loop
.shadow_done:

    ; --- outer dark border (2 px) ---
    push    dword CLR_WINDOW_BORDER
    push    dword WIN_H
    push    dword WIN_W
    push    dword [ebp - 20]
    push    dword [ebp - 16]
    call    fill_rect
    add     esp, 20

    ; --- inner white stroke (1 px inset) ---
    push    dword CLR_WINDOW_INNER_EDGE
    push    dword (WIN_H - 2)
    push    dword (WIN_W - 2)
    mov     eax, [ebp - 20]
    inc     eax
    push    eax
    mov     eax, [ebp - 16]
    inc     eax
    push    eax
    call    fill_rect
    add     esp, 20

    ; --- titlebar gradient (top half light -> mid) ---
    push    dword CLR_TITLEBAR_MID
    push    dword CLR_TITLEBAR_TOP
    push    dword (TITLEBAR_HEIGHT / 2)
    push    dword (WIN_W - 4)
    mov     eax, [ebp - 20]
    add     eax, 2
    push    eax
    mov     eax, [ebp - 16]
    add     eax, 2
    push    eax
    call    gradient_rect_v
    add     esp, 24

    ; --- titlebar gradient (bottom half mid -> bottom) ---
    push    dword CLR_TITLEBAR_BOTTOM
    push    dword CLR_TITLEBAR_MID
    push    dword (TITLEBAR_HEIGHT - TITLEBAR_HEIGHT/2)
    push    dword (WIN_W - 4)
    mov     eax, [ebp - 20]
    add     eax, 2 + TITLEBAR_HEIGHT/2
    push    eax
    mov     eax, [ebp - 16]
    add     eax, 2
    push    eax
    call    gradient_rect_v
    add     esp, 24

    ; --- body gradient (below titlebar) ---
    push    dword CLR_WINDOW_BODY_BOT
    push    dword CLR_WINDOW_BODY_TOP
    push    dword (WIN_H - TITLEBAR_HEIGHT - 4)
    push    dword (WIN_W - 4)
    mov     eax, [ebp - 20]
    add     eax, 2 + TITLEBAR_HEIGHT
    push    eax
    mov     eax, [ebp - 16]
    add     eax, 2
    push    eax
    call    gradient_rect_v
    add     esp, 24

    ; --- title text ---
    push    dword CLR_TEXT_DARK
    mov     eax, [ebp - 20]
    add     eax, (TITLEBAR_HEIGHT - 8*GLYPH_SCALE) / 2 + 2
    push    eax
    mov     eax, [ebp - 16]
    add     eax, 14
    push    eax
    call    draw_title_string
    add     esp, 12

    ; --- close-button pill on titlebar right ---
    push    dword 0x00C0392B
    push    dword (TITLEBAR_HEIGHT - 10)
    push    dword 44
    mov     eax, [ebp - 20]
    add     eax, 5
    push    eax
    mov     eax, [ebp - 16]
    add     eax, WIN_W
    sub     eax, 52
    push    eax
    call    fill_rect
    add     esp, 20

    ; White X glyph (scale 2) centered on the close pill
    push    dword 0x00FFFFFF
    push    dword 2                  ; GLYPH_SCALE
    push    dword font_X
    mov     eax, [ebp - 20]
    add     eax, (TITLEBAR_HEIGHT - 8*2) / 2 + 3
    push    eax
    mov     eax, [ebp - 16]
    add     eax, WIN_W
    sub     eax, 38
    push    eax
    call    draw_glyph_scaled
    add     esp, 20

    add     esp, 8
    pop     edi
    pop     esi
    pop     ebx
    pop     ebp
    ret


; ==========================================================================
;  draw_taskbar()
;
;  Bottom 48px "glass" bar: bright 2-px rim at the top, then two vertical
;  gradient sections (top -> mid, mid -> bottom) for a Vista-style glossy
;  look.
; ==========================================================================
draw_taskbar:
    push    ebx
    mov     ebx, [fb_height]
    sub     ebx, TASKBAR_HEIGHT

    push    dword CLR_TASKBAR_TOP_HI
    push    dword 2
    push    dword [fb_width]
    push    ebx
    push    dword 0
    call    fill_rect
    add     esp, 20

    push    dword CLR_TASKBAR_MID
    push    dword CLR_TASKBAR_TOP
    push    dword 18
    push    dword [fb_width]
    mov     eax, ebx
    add     eax, 2
    push    eax
    push    dword 0
    call    gradient_rect_v
    add     esp, 24

    push    dword CLR_TASKBAR_BOTTOM
    push    dword CLR_TASKBAR_MID
    push    dword (TASKBAR_HEIGHT - 20)
    push    dword [fb_width]
    mov     eax, ebx
    add     eax, 20
    push    eax
    push    dword 0
    call    gradient_rect_v
    add     esp, 24

    pop     ebx
    ret


; ==========================================================================
;  draw_start_orb()
;
;  Circular Start button:  outer dark ring, radial-ish blue body, and a
;  small off-center specular highlight.  Works in pixel space within the
;  bounding box [cx-R, cy-R] .. [cx+R, cy+R].
;
;  We use stack locals to avoid the register-pressure maze of the earlier
;  draft.  Pixel test uses squared distances to stay integer.
; ==========================================================================
draw_start_orb:
    push    ebp
    mov     ebp, esp
    push    ebx
    push    esi
    push    edi
    sub     esp, 24
    ; [ebp - 16] = cx
    ; [ebp - 20] = cy
    ; [ebp - 24] = x
    ; [ebp - 28] = y
    ; [ebp - 32] = dist2
    ; [ebp - 36] = highlight_cx
    ; [ebp - 40] = highlight_cy

    mov     eax, 14 + ORB_RADIUS
    mov     [ebp - 16], eax          ; cx

    mov     eax, [fb_height]
    sub     eax, (TASKBAR_HEIGHT / 2)
    mov     [ebp - 20], eax          ; cy

    mov     eax, [ebp - 16]
    sub     eax, 6
    mov     [ebp - 36], eax          ; hx
    mov     eax, [ebp - 20]
    sub     eax, 6
    mov     [ebp - 40], eax          ; hy

    ; y = cy - R
    mov     eax, [ebp - 20]
    sub     eax, ORB_RADIUS
    mov     [ebp - 28], eax

.y_loop:
    mov     eax, [ebp - 28]
    mov     ebx, [ebp - 20]
    add     ebx, ORB_RADIUS
    cmp     eax, ebx
    jg      .done

    ; x = cx - R
    mov     eax, [ebp - 16]
    sub     eax, ORB_RADIUS
    mov     [ebp - 24], eax

.x_loop:
    mov     eax, [ebp - 24]
    mov     ebx, [ebp - 16]
    add     ebx, ORB_RADIUS
    cmp     eax, ebx
    jg      .row_end

    ; dist2 = (x-cx)^2 + (y-cy)^2
    mov     eax, [ebp - 24]
    sub     eax, [ebp - 16]
    imul    eax, eax
    mov     ebx, [ebp - 28]
    sub     ebx, [ebp - 20]
    imul    ebx, ebx
    add     eax, ebx
    mov     [ebp - 32], eax

    cmp     eax, ORB_RADIUS * ORB_RADIUS
    jg      .skip

    cmp     eax, (ORB_RADIUS - 2) * (ORB_RADIUS - 2)
    jg      .ring

    ; Highlight test: dist from (hx,hy) squared <= 40
    mov     eax, [ebp - 24]
    sub     eax, [ebp - 36]
    imul    eax, eax
    mov     ebx, [ebp - 28]
    sub     ebx, [ebp - 40]
    imul    ebx, ebx
    add     eax, ebx
    cmp     eax, 40
    jle     .highlight

    ; Body: linear interp inner -> outer by t = dist2 / (R-2)^2   in [0,255]
    mov     eax, [ebp - 32]
    shl     eax, 8
    xor     edx, edx
    mov     ebx, (ORB_RADIUS - 2) * (ORB_RADIUS - 2)
    div     ebx
    cmp     eax, 255
    jbe     .t_ok
    mov     eax, 255
.t_ok:
    mov     esi, eax                 ; esi = t (0..255)

    ; -- Red --
    mov     eax, CLR_ORB_OUTER
    shr     eax, 16
    and     eax, 0xFF
    mov     ebx, CLR_ORB_INNER
    shr     ebx, 16
    and     ebx, 0xFF
    sub     eax, ebx
    imul    eax, esi
    sar     eax, 8
    add     eax, ebx
    and     eax, 0xFF
    shl     eax, 16
    mov     edi, eax

    ; -- Green --
    mov     eax, CLR_ORB_OUTER
    shr     eax, 8
    and     eax, 0xFF
    mov     ebx, CLR_ORB_INNER
    shr     ebx, 8
    and     ebx, 0xFF
    sub     eax, ebx
    imul    eax, esi
    sar     eax, 8
    add     eax, ebx
    and     eax, 0xFF
    shl     eax, 8
    or      edi, eax

    ; -- Blue --
    mov     eax, CLR_ORB_OUTER
    and     eax, 0xFF
    mov     ebx, CLR_ORB_INNER
    and     ebx, 0xFF
    sub     eax, ebx
    imul    eax, esi
    sar     eax, 8
    add     eax, ebx
    and     eax, 0xFF
    or      edi, eax

    mov     ecx, edi
    jmp     .emit

.highlight:
    mov     ecx, CLR_ORB_HIGHLIGHT
    jmp     .emit

.ring:
    mov     ecx, CLR_ORB_RING

.emit:
    mov     eax, [ebp - 24]
    mov     edx, [ebp - 28]
    call    draw_pixel

.skip:
    inc     dword [ebp - 24]
    jmp     .x_loop

.row_end:
    inc     dword [ebp - 28]
    jmp     .y_loop

.done:
    add     esp, 24
    pop     edi
    pop     esi
    pop     ebx
    pop     ebp
    ret
