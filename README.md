# Aero OS

A tiny "desktop operating system" written almost entirely in x86 assembly,
booted by GRUB (the standard Linux bootloader) via Multiboot2, and
rendering a Windows-Aero-inspired desktop directly into a 32bpp linear
framebuffer.

![Aero OS screenshot](aero.png)

## What's in the box

- **`src/boot.s`** — Multiboot2 header and 32-bit entry stub. Asks the
  bootloader for a 1024x768x32 linear framebuffer, sets up a stack, and
  calls into the kernel.
- **`src/main.s`** — All the "desktop" rendering, in assembly:
  - Multiboot2 tag walker to locate the framebuffer the bootloader gave us.
  - `draw_pixel` / `fill_rect` / `gradient_rect_v` primitives with
    per-channel integer linear interpolation.
  - An 8x8 bitmap font (just the glyphs we need) with a scalable glyph
    blitter (`draw_glyph_scaled`).
  - `draw_wallpaper`, `draw_window`, `draw_taskbar`, `draw_start_orb`.
- **`src/linker.ld`** — Places the Multiboot2 header first, loads at 1 MiB.
- **`iso/boot/grub/grub.cfg`** — GRUB menu entry that boots the kernel
  with `multiboot2`.
- **`Makefile`** — `make`, `make iso`, `make run`, `make run-kernel`.

## The Aero-style look

- Vertical sky-to-ocean gradient wallpaper.
- Centered glossy window with:
  - outer dark-blue border + inner white edge stroke,
  - a two-stop light-blue titlebar gradient,
  - a subtle body gradient (near-white at the top to pale blue at the
    bottom),
  - soft stepped drop shadow,
  - pixel-font title "AERO OS",
  - a red close button with a white X.
- A "glass" taskbar across the bottom: bright 2-px specular rim, then a
  dark top-to-bottom gradient.
- A circular blue Start orb on the taskbar with a bright upper-left
  specular highlight.

It's all hand-drawn at 1024x768, 32bpp, in assembly — no graphics library,
no C runtime, no libc.

## Build requirements

On Debian/Ubuntu:

```bash
sudo apt-get install -y nasm binutils grub-common grub-pc-bin \
    xorriso mtools qemu-system-x86
```

## Build & run

```bash
make            # builds build/aero.kernel (Multiboot2 ELF)
make iso        # builds build/aero.iso via grub-mkrescue
make run        # boots the ISO in QEMU
make run-kernel # boots the ELF directly via QEMU -kernel
```

The `run` target uses `-vga std` so QEMU advertises the VBE LFB that
Aero OS draws into.

## How it boots

1. BIOS/OVMF loads GRUB from the ISO.
2. GRUB parses the Multiboot2 header in the kernel ELF, sees the
   framebuffer request tag, and allocates a 1024x768x32 LFB.
3. GRUB jumps to `_start` with `eax = MB2_MAGIC` and
   `ebx = info_ptr`.
4. `_start` sets up a stack and calls `kernel_main`.
5. `kernel_main` walks the MB2 tag list, finds the framebuffer tag
   (type=8), caches its address/pitch/dimensions, then paints the
   desktop.
6. We halt (`cli; hlt`) once the frame is drawn.

## Taking a screenshot

The `scripts/screenshot.sh` helper runs the ISO headlessly, waits a
moment, and uses QEMU's monitor `screendump` command to produce a PNG.

```bash
./scripts/screenshot.sh aero.png
```

## Notes & caveats

- There is no input handling, no scheduler, no memory management — this
  is a static-frame "desktop" demo, deliberately so. It is designed to
  show what a Linux-stack-bootable OS image entirely in assembly can
  look like visually.
- The Multiboot2 info parser only reads the low 32 bits of the FB
  address because we run in 32-bit protected mode and the framebuffer
  GRUB allocates always lives below 4 GiB for PC BIOS boots.
- `grub-file --is-x86-multiboot2 build/aero.kernel` is a quick sanity
  check for header correctness.
