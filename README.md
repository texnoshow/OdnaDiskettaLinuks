# OdnaDiskettaLinuks

Минимальная BIOS-дискета x86_64: Linux 6.14, Syslinux и статический BusyBox
с интерактивной оболочкой. Образ FAT12 имеет точный размер 1 474 560 байт
(1,44 MB); сжатый rootfs хранится на дискете отдельным initramfs.

## Сборка

На Ubuntu/Debian установите инструменты:

```sh
sudo apt install build-essential bc bison flex cpio libelf-dev mtools syslinux musl-tools curl xz-utils perl python3
```

Затем из каталога проекта запустите:

```sh
make image
```

Исходники Linux 6.14 и BusyBox 1.37.0 загрузятся автоматически и будут
проверены по SHA-256. Готовые файлы сохраняются в `dist/`:

- `odna-linux-6.14-1.44M.img` — загрузочный образ дискеты;
- `rootfs.cpio.gz` — сжатый rootfs/initramfs;
- `bzImage` — ядро;
- `busybox` — статический shell и утилиты;
- `kernel.config`, `busybox.config`, `syslinux.cfg` — конфигурации сборки.

В образе отключены модули и лишние подсистемы; оставлены VGA/PS/2-консоль,
последовательная консоль, FAT12 и драйвер дисковода. После загрузки откроется
оболочка BusyBox; остановить систему можно командой `poweroff`.

Образ предназначен для 64-битного x86-компьютера с legacy BIOS или эмулятора
с BIOS-дисководом. Пример запуска в QEMU:

```sh
qemu-system-x86_64 -fda dist/odna-linux-6.14-1.44M.img
```
