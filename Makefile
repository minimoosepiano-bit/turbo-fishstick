# ===========================================================================
#  Aero OS — build system
#
#  Targets:
#     make            -> build the kernel ELF
#     make iso        -> produce a bootable GRUB ISO (aero.iso)
#     make run        -> boot the ISO in QEMU with a VBE framebuffer
#     make run-kernel -> boot the ELF directly with qemu-kernel (no ISO)
#     make clean
#
#  Requirements (Debian/Ubuntu names):
#     nasm, ld (binutils), grub-common, grub-pc-bin, xorriso, mtools,
#     qemu-system-i386
# ===========================================================================

AS      := nasm
LD      := ld
ASFLAGS := -f elf32
LDFLAGS := -m elf_i386 -n -T src/linker.ld

BUILD   := build
KERNEL  := $(BUILD)/aero.kernel
ISO     := $(BUILD)/aero.iso
ISODIR  := $(BUILD)/iso

OBJS    := $(BUILD)/boot.o $(BUILD)/main.o

.PHONY: all iso run run-kernel clean

all: $(KERNEL)

$(BUILD):
	mkdir -p $(BUILD)

$(BUILD)/%.o: src/%.s | $(BUILD)
	$(AS) $(ASFLAGS) $< -o $@

$(KERNEL): $(OBJS) src/linker.ld
	$(LD) $(LDFLAGS) -o $@ $(OBJS)

iso: $(ISO)

$(ISO): $(KERNEL) iso/boot/grub/grub.cfg
	rm -rf $(ISODIR)
	mkdir -p $(ISODIR)/boot/grub
	cp $(KERNEL) $(ISODIR)/boot/aero.kernel
	cp iso/boot/grub/grub.cfg $(ISODIR)/boot/grub/grub.cfg
	grub-mkrescue -o $(ISO) $(ISODIR) 2>/dev/null

run: $(ISO)
	qemu-system-i386 -cdrom $(ISO) -m 256M -vga std

run-kernel: $(KERNEL)
	qemu-system-i386 -kernel $(KERNEL) -m 256M -vga std

clean:
	rm -rf $(BUILD)
