#!/usr/bin/env bash
set -Eeuo pipefail
umask 022

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
BUILD="$ROOT/build"
DIST="$ROOT/dist"
DOWNLOADS="$BUILD/downloads"
SOURCES="$BUILD/src"
KERNEL_SRC="$SOURCES/linux-6.14"
BUSYBOX_SRC="$SOURCES/busybox-1.37.0"
KERNEL_OUT="$BUILD/kernel-out"
ROOTFS="$BUILD/rootfs"
ROOTFS_IMAGE="$BUILD/rootfs.cpio.gz"
ROOTFS_FLOPPY="$BUILD/rootfs.gz"
FLOPPY="$BUILD/odna-linux-6.14-1.44M.img"
JOBS=${JOBS:-$(getconf _NPROCESSORS_ONLN)}

need() {
	if ! command -v "$1" >/dev/null 2>&1; then
		printf 'Missing build tool: %s\n' "$1" >&2
		exit 1
	fi
}

for tool in curl sha256sum tar make gcc ld flex bison bc perl python3 cpio gzip xz \
	musl-gcc find sort yes readelf syslinux mformat mcopy mdir od; do
	need "$tool"
done

mkdir -p "$DOWNLOADS" "$SOURCES" "$BUILD"

fetch_source() {
	local name=$1
	local url=$2
	local sha256=$3
	local archive="$DOWNLOADS/$name"

	if [[ ! -f "$archive" ]]; then
		curl --fail --location --retry 3 "$url" --output "$archive.part"
		mv "$archive.part" "$archive"
	fi
	if ! printf '%s  %s\n' "$sha256" "$archive" | sha256sum --check --status; then
		printf 'Checksum mismatch for %s\n' "$archive" >&2
		exit 1
	fi
}

fetch_source linux-6.14.tar.xz \
	https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.14.tar.xz \
	a294b683e7b161bb0517bb32ec7ed1d2ea7603dfbabad135170ed12d00c47670
fetch_source busybox-1.37.0.tar.bz2 \
	https://busybox.net/downloads/busybox-1.37.0.tar.bz2 \
	3311dff32e746499f4df0d5df04d7eb396382d7e108bb9250e7b519b837043a4

if [[ ! -f "$KERNEL_SRC/Makefile" ]]; then
	tar -xJf "$DOWNLOADS/linux-6.14.tar.xz" -C "$SOURCES"
fi
if [[ ! -f "$BUSYBOX_SRC/Makefile" ]]; then
	tar -xjf "$DOWNLOADS/busybox-1.37.0.tar.bz2" -C "$SOURCES"
fi

make -C "$BUSYBOX_SRC" clean
rm -f "$BUSYBOX_SRC/.config"
make -C "$BUSYBOX_SRC" allnoconfig </dev/null
while IFS= read -r setting; do
	name=${setting%%=*}
	if [[ "$setting" == *=y ]]; then
		sed -i "s/^# ${name} is not set$/${name}=y/" "$BUSYBOX_SRC/.config"
	fi
done < "$ROOT/config/busybox.config"
sed -i 's/^CONFIG_SH_IS_NONE=y$/# CONFIG_SH_IS_NONE is not set/' \
	"$BUSYBOX_SRC/.config"
(set +o pipefail; yes '' | make -C "$BUSYBOX_SRC" oldconfig)
grep -qx 'CONFIG_STATIC=y' "$BUSYBOX_SRC/.config"
grep -qx 'CONFIG_ASH=y' "$BUSYBOX_SRC/.config"
grep -qx 'CONFIG_INIT=y' "$BUSYBOX_SRC/.config"
make -C "$BUSYBOX_SRC" CC='musl-gcc -idirafter /usr/include' -j"$JOBS" busybox
mkdir -p "$ROOTFS"
make -C "$BUSYBOX_SRC" CC='musl-gcc -idirafter /usr/include' \
	CONFIG_PREFIX="$ROOTFS" install

mkdir -p "$ROOTFS"/{dev,proc,sys,tmp,root}
cat > "$ROOTFS/init" <<'INIT'
#!/bin/sh
mount -t proc proc /proc
mount -t sysfs sysfs /sys
if test ! -c /dev/console; then
	mount -t devtmpfs devtmpfs /dev
fi
echo
echo "OdnaDiskettaLinuks: Linux 6.14 + BusyBox"
echo "Type 'poweroff' to shut down."
exec /bin/sh
INIT
chmod 0755 "$ROOTFS/init"
if [[ ! -x "$ROOTFS/bin/sh" ]]; then
	printf 'BusyBox shell was not installed at /bin/sh\n' >&2
	exit 1
fi
if readelf -l "$ROOTFS/bin/busybox" | grep -q INTERP; then
	printf 'BusyBox must be statically linked\n' >&2
	exit 1
fi

find "$ROOTFS" -exec touch -h -d '@0' {} +
(
	cd "$ROOTFS"
	find . -print0 | LC_ALL=C sort -z |
		cpio --null --create --format=newc --owner=0:0 --quiet |
		gzip -9n
) > "$ROOTFS_IMAGE"
gzip --test "$ROOTFS_IMAGE"
cpio --list --quiet < <(gzip --decompress --stdout "$ROOTFS_IMAGE") >/dev/null
cp "$ROOTFS_IMAGE" "$ROOTFS_FLOPPY"

make -C "$KERNEL_SRC" O="$KERNEL_OUT" ARCH=x86 tinyconfig
CONFIG="$KERNEL_OUT/.config"
"$KERNEL_SRC/scripts/config" --file "$CONFIG" \
	--enable 64BIT \
	--disable MODULES \
	--enable BLK_DEV_INITRD \
	--enable RD_GZIP \
	--enable BINFMT_ELF \
	--enable BINFMT_SCRIPT \
	--enable DEVTMPFS \
	--enable DEVTMPFS_MOUNT \
	--enable PROC_FS \
	--enable SYSFS \
	--enable TMPFS \
	--enable TTY \
	--enable VT \
	--enable VT_CONSOLE \
	--enable VGA_CONSOLE \
	--enable INPUT \
	--enable INPUT_KEYBOARD \
	--enable KEYBOARD_ATKBD \
	--enable SERIAL_8250 \
	--enable SERIAL_8250_CONSOLE \
	--enable BLK_DEV_FD \
	--enable FAT_FS \
	--enable MSDOS_FS \
	--set-str DEFAULT_HOSTNAME OdnaDisketta
make -C "$KERNEL_SRC" O="$KERNEL_OUT" ARCH=x86 olddefconfig
grep -qx 'CONFIG_64BIT=y' "$CONFIG"
grep -qx 'CONFIG_BLK_DEV_INITRD=y' "$CONFIG"
make -C "$KERNEL_SRC" O="$KERNEL_OUT" ARCH=x86 -j"$JOBS" bzImage

KERNEL_ARGS='console=ttyS0,115200n8 console=tty0 rdinit=/init panic=10'
make -C "$KERNEL_SRC" O="$KERNEL_OUT" ARCH=x86 \
	FDARGS="$KERNEL_ARGS" FDINITRD="$ROOTFS_FLOPPY" fdimage144
cp "$KERNEL_OUT/arch/x86/boot/fdimage" "$FLOPPY"

cat > "$BUILD/syslinux.cfg" <<'SYSLINUX'
DEFAULT linux
PROMPT 0
TIMEOUT 30
LABEL linux
	KERNEL linux
	APPEND console=ttyS0,115200n8 console=tty0 rdinit=/init panic=10 initrd=rootfs.gz
SYSLINUX
mcopy -o -i "$FLOPPY" "$BUILD/syslinux.cfg" ::/syslinux.cfg

size=$(stat -c '%s' "$FLOPPY")
if [[ "$size" -ne 1474560 ]]; then
	printf 'Floppy image is %s bytes; expected 1474560\n' "$size" >&2
	exit 1
fi
boot_signature=$(od -An -tx1 -j510 -N2 "$FLOPPY" | tr -d '[:space:]')
if [[ "$boot_signature" != 55aa ]]; then
	printf 'Invalid boot sector signature: %s\n' "$boot_signature" >&2
	exit 1
fi
mdir -i "$FLOPPY" :: > "$BUILD/floppy-contents.txt"
mkdir -p "$BUILD/verify"
mcopy -i "$FLOPPY" ::/linux "$BUILD/verify/linux"
mcopy -i "$FLOPPY" ::/rootfs.gz "$BUILD/verify/rootfs.gz"
mcopy -i "$FLOPPY" ::/syslinux.cfg "$BUILD/verify/syslinux.cfg"
cmp "$KERNEL_OUT/arch/x86/boot/bzImage" "$BUILD/verify/linux"
cmp "$ROOTFS_FLOPPY" "$BUILD/verify/rootfs.gz"
cmp "$BUILD/syslinux.cfg" "$BUILD/verify/syslinux.cfg"
rm -f "$BUILD/verify/linux" "$BUILD/verify/rootfs.gz" \
	"$BUILD/verify/syslinux.cfg"
rmdir "$BUILD/verify"

printf '\nCreated %s (%s bytes)\n' "$FLOPPY" "$size"
printf 'Rootfs: %s (%s bytes)\n' "$ROOTFS_IMAGE" "$(stat -c '%s' "$ROOTFS_IMAGE")"
cat "$BUILD/floppy-contents.txt"

mkdir -p "$DIST"
cp "$FLOPPY" "$DIST/odna-linux-6.14-1.44M.img"
cp "$ROOTFS_IMAGE" "$DIST/rootfs.cpio.gz"
cp "$KERNEL_OUT/arch/x86/boot/bzImage" "$DIST/bzImage"
cp "$BUSYBOX_SRC/busybox" "$DIST/busybox"
cp "$CONFIG" "$DIST/kernel.config"
cp "$ROOT/config/busybox.config" "$DIST/busybox.config"
cp "$BUILD/syslinux.cfg" "$DIST/syslinux.cfg"
printf '\nRepository artifacts saved in %s\n' "$DIST"
