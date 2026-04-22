#!/usr/bin/env bash
# Boot the built Aero OS ISO headlessly under QEMU, give it a moment to
# draw its desktop, then save a screenshot as aero.png.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ISO="$ROOT/build/aero.iso"
OUT="${1:-$ROOT/aero.png}"

if [[ ! -f "$ISO" ]]; then
    echo "Building ISO first..." >&2
    make -C "$ROOT" iso
fi

MON=$(mktemp -u)
qemu-system-i386 -cdrom "$ISO" -m 256M -vga std \
    -display none -monitor unix:"$MON",server,nowait &
QPID=$!
trap 'kill $QPID 2>/dev/null || true; rm -f "$MON"' EXIT

sleep 4

TMP=$(mktemp --suffix=.ppm)
printf 'screendump %s\n' "$TMP" | socat - UNIX-CONNECT:"$MON" >/dev/null
sleep 1
convert "$TMP" "$OUT"
rm -f "$TMP"
echo "Wrote $OUT"
