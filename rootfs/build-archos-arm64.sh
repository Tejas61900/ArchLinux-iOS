#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
# ArchOS-iOS v0.2.0-alpha — Automated Arch Linux ARM (aarch64) Image Builder ("Ultimate Desktop Vibes")
set -euo pipefail

OUT_QCOW2="${1:-dist/ArchOS-ARM64.qcow2}"
IMG_RAW="dist/ArchOS-ARM64.raw"
TARBALL="${ARCH_TARBALL_PATH:-ArchLinuxARM-aarch64-latest.tar.gz}"
ALARM_URL="http://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz"
MNT="/mnt/archos"
DISK_SIZE="16G"

if [ -x /usr/bin/qemu-aarch64-static ]; then
  QEMU_USER_BIN="/usr/bin/qemu-aarch64-static"
elif [ -x /usr/bin/qemu-aarch64 ]; then
  QEMU_USER_BIN="/usr/bin/qemu-aarch64"
else
  echo "ERROR: Neither /usr/bin/qemu-aarch64-static nor /usr/bin/qemu-aarch64 found" >&2
  exit 1
fi
QEMU_USER_NAME="$(basename "${QEMU_USER_BIN}")"

mkdir -p "$(dirname "${OUT_QCOW2}")" dist "${MNT}"

if [ ! -f "${TARBALL}" ]; then
  echo "[1/8] Downloading Arch Linux ARM aarch64 rootfs + MD5..."
  curl -fL -o "${TARBALL}" "${ALARM_URL}"
  curl -fL -o "${TARBALL}.md5" "${ALARM_URL}.md5"
  (cd "$(dirname "${TARBALL}")" && md5sum -c "$(basename "${TARBALL}").md5")
else
  echo "[1/8] Using cached Arch Linux ARM tarball: ${TARBALL}"
fi

echo "[2/8] Creating sparse ${DISK_SIZE} GPT disk (512 MiB FAT32 ESP + ext4 root)..."
truncate -s "${DISK_SIZE}" "${IMG_RAW}"
parted -s "${IMG_RAW}" mklabel gpt
parted -s "${IMG_RAW}" mkpart ESP fat32 1MiB 513MiB
parted -s "${IMG_RAW}" set 1 esp on
parted -s "${IMG_RAW}" mkpart root ext4 513MiB 100%

LOOP=$(losetup --find --show --partscan "${IMG_RAW}")
cleanup() {
  set +e
  for p in dev/pts dev proc sys run boot ""; do
    mountpoint -q "${MNT}/${p}" && umount -lf "${MNT}/${p}"
  done
  losetup -d "${LOOP}" 2>/dev/null || true
}
trap cleanup EXIT

mkfs.vfat -F32 -n EFI "${LOOP}p1"
mkfs.ext4 -F -L archos -O ^metadata_csum_seed "${LOOP}p2"

mount "${LOOP}p2" "${MNT}"
mkdir -p "${MNT}/boot"
mount "${LOOP}p1" "${MNT}/boot"

echo "[3/8] Extracting Arch Linux ARM rootfs with bsdtar..."
bsdtar -xpf "${TARBALL}" -C "${MNT}"
sync

echo "[4/8] Preparing QEMU user chroot (${QEMU_USER_BIN})..."
cp "${QEMU_USER_BIN}" "${MNT}/usr/bin/${QEMU_USER_NAME}"
mount --bind /dev "${MNT}/dev"
mount --bind /dev/pts "${MNT}/dev/pts"
mount -t proc proc "${MNT}/proc"
mount -t sysfs sysfs "${MNT}/sys"
mount -t tmpfs tmpfs "${MNT}/run"
rm -f "${MNT}/etc/resolv.conf"
echo "nameserver 1.1.1.1" > "${MNT}/etc/resolv.conf"

cat > "${MNT}/etc/fstab" <<'EOF'
LABEL=archos  /      ext4  defaults,noatime,discard  0 1
LABEL=EFI     /boot  vfat  defaults,noatime,umask=0077  0 2
EOF

echo "[5/8] Provisioning verified aarch64 packages & ArchGlass Desktop Vibes..."
chroot "${MNT}" "/usr/bin/${QEMU_USER_NAME}" /bin/bash -euxo pipefail -c '
  sed -i "s/^CheckSpace/#CheckSpace/" /etc/pacman.conf
  sed -i "s/^#ParallelDownloads.*/ParallelDownloads = 4/" /etc/pacman.conf
  sed -i "s/^DownloadUser/#DownloadUser/" /etc/pacman.conf
  grep -q "^DisableSandbox" /etc/pacman.conf || sed -i "/^\[options\]/a DisableSandbox" /etc/pacman.conf
  echo "Server = http://mirror.archlinuxarm.org/\$arch/\$repo" > /etc/pacman.d/mirrorlist

  pacman-key --init
  pacman-key --populate archlinuxarm
  pacman -Syu --noconfirm

  # 100% official Arch Linux ARM aarch64 packages (zero AUR!)
  pacman -S --noconfirm --needed \
    base sudo openssh curl unzip jq git ca-certificates \
    zram-generator \
    xorg-xinit xorg-xrandr xorg-xrdb xorg-xsetroot dbus \
    xfce4-session xfwm4 thunar xfce4-terminal xfce4-notifyd \
    polybar plank rofi picom feh librsvg tigervnc xclip \
    netsurf btop neovim \
    papirus-icon-theme ttf-jetbrains-mono-nerd \
    zsh starship fastfetch \
    pipewire pipewire-pulse wireplumber pamixer \
    rclone fuse3

  # Prune extra font weights (232 MiB -> ~18 MiB)
  find /usr/share/fonts/TTF -name "JetBrainsMonoNerdFont*" \
    ! -name "*Regular*" ! -name "*Bold*" ! -name "*Italic*" -delete || true
  find /usr/share/fonts/TTF -name "JetBrainsMonoNLNerdFont*" -delete || true
  fc-cache -f || true

  # Install Catppuccin Mocha GTK3 theme directly from GitHub Releases (AUR-free)
  mkdir -p /usr/share/themes
  curl -fsSL -o /tmp/catppuccin-mocha.zip \
    "https://github.com/catppuccin/gtk/releases/download/v1.0.3/catppuccin-mocha-sky-standard+default.zip"
  unzip -q /tmp/catppuccin-mocha.zip -d /usr/share/themes/
  rm -f /tmp/catppuccin-mocha.zip

  # Force VirtIO kernel modules into initramfs for QEMU virt machine
  sed -i "s/^MODULES=.*/MODULES=(virtio virtio_blk virtio_pci virtio_net virtio_scsi)/" /etc/mkinitcpio.conf
  mkinitcpio -P

  # UEFI systemd-boot fallback binary
  mkdir -p /boot/EFI/BOOT /boot/loader/entries
  cp /usr/lib/systemd/boot/efi/systemd-bootaa64.efi /boot/EFI/BOOT/BOOTAA64.EFI

  cat > /boot/loader/loader.conf <<LOADER
default archos.conf
timeout 0
console-mode keep
editor no
LOADER

  cat > /boot/loader/entries/archos.conf <<ENTRY
title   ArchOS-iOS (aarch64)
linux   /Image
initrd  /initramfs-linux.img
options root=LABEL=archos rw rootwait zswap.enabled=0 earlycon=pl011,0x09000000 console=ttyAMA0,115200
ENTRY

  echo "en_US.UTF-8 UTF-8" > /etc/locale.gen
  locale-gen
  echo "LANG=en_US.UTF-8" > /etc/locale.conf
  echo "archos" > /etc/hostname
  ln -sf /usr/share/zoneinfo/UTC /etc/localtime

  id alarm >/dev/null 2>&1 && userdel -r alarm
  useradd -m -G wheel,audio,video -s /usr/bin/zsh arch
  mkdir -p /var/lib/systemd/linger && touch /var/lib/systemd/linger/arch
  passwd -l root
  passwd -d arch
  echo "%wheel ALL=(ALL:ALL) ALL" > /etc/sudoers.d/10-wheel
  chmod 0440 /etc/sudoers.d/10-wheel

  cat > /etc/systemd/zram-generator.conf <<ZRAM
[zram0]
zram-size = min(ram, 3072)
compression-algorithm = zstd
swap-priority = 100
ZRAM

  echo "vm.page-cluster = 0" > /etc/sysctl.d/99-archos-zram.conf

  systemctl disable haveged.service 2>/dev/null || true
  systemctl disable sshd.service 2>/dev/null || true
  systemctl mask systemd-networkd-wait-online.service
  systemctl enable systemd-networkd.service systemd-resolved.service

  rm -rf /var/cache/pacman/pkg/* /usr/share/man/* /usr/share/doc/*
'

echo "[6/8] Installing ArchGlass dotfiles, Plank dock, Rofi power menu, and rendering wallpaper PNG..."
cp -a rootfs/overlay/* "${MNT}/"
ln -sf /run/systemd/resolve/stub-resolv.conf "${MNT}/etc/resolv.conf"
chmod +x "${MNT}/home/arch/.vnc/xstartup" \
  "${MNT}/usr/local/bin/archos-powermenu" \
  "${MNT}/usr/local/bin/archos-open-ios-files"

chroot "${MNT}" "/usr/bin/${QEMU_USER_NAME}" /bin/bash -euxo pipefail -c '
  mkdir -p /usr/share/backgrounds
  rsvg-convert -w 1920 -h 1080 /home/arch/.config/archglass/wallpaper.svg \
    -o /usr/share/backgrounds/archglass.png
  chown -R arch:arch /home/arch
  systemctl enable archglass-vnc.service
'

echo "[7/8] Cleaning up chroot helper and zeroing free blocks..."
rm -f "${MNT}/usr/bin/${QEMU_USER_NAME}"
dd if=/dev/zero of="${MNT}/zero.fill" bs=1M status=none || true
rm -f "${MNT}/zero.fill"
sync

echo "[8/8] Converting raw disk to thin qcow2 (${OUT_QCOW2})..."
cleanup
trap - EXIT
qemu-img convert -f raw -O qcow2 -o preallocation=off "${IMG_RAW}" "${OUT_QCOW2}"
rm -f "${IMG_RAW}"
ls -lh "${OUT_QCOW2}"
