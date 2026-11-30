#!/usr/bin/env bash
set -Eeuo pipefail

# LumenOS: Debian Stable ARM64, console-only, low-overhead build.
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK="$ROOT_DIR/work"
ROOTFS="$WORK/rootfs"
OUT="$ROOT_DIR/out"
SUITE="stable"
ARCH="arm64"
MIRROR="https://deb.debian.org/debian"

[ "$(id -u)" -eq 0 ] || { echo 'Execute como root: sudo ./build-lumenos-debian.sh' >&2; exit 1; }
command -v debootstrap >/dev/null || { echo 'Falta debootstrap. Instale: apt-get update && apt-get install -y debootstrap' >&2; exit 1; }

mkdir -p "$WORK" "$OUT"
rm -rf "$ROOTFS"
mkdir -p "$ROOTFS"

echo '[1/7] Criando base Debian Stable ARM64...'
debootstrap --arch="$ARCH" --variant=minbase \
  --include=apt,ca-certificates,locales,passwd,adduser,iproute2,iputils-ping,procps,util-linux,systemd-sysv \
  "$SUITE" "$ROOTFS" "$MIRROR"

cp -L /etc/resolv.conf "$ROOTFS/etc/resolv.conf" || true
cat > "$ROOTFS/etc/apt/sources.list" <<EOF
 deb $MIRROR $SUITE main contrib non-free-firmware
 deb $MIRROR $SUITE-updates main contrib non-free-firmware
 deb http://security.debian.org/debian-security ${SUITE}-security main contrib non-free-firmware
EOF
sed -i 's/^ //' "$ROOTFS/etc/apt/sources.list"
cat > "$ROOTFS/etc/hostname" <<'EOF'
lumenos
EOF
cat > "$ROOTFS/etc/motd" <<'EOF'
LumenOS - Debian Stable ARM64
Console-only, low-overhead system.
Wine is installed and available from the shell.
EOF

mount -t proc proc "$ROOTFS/proc"
mount -t sysfs sys "$ROOTFS/sys"
mount --rbind /dev "$ROOTFS/dev"
mount --make-rslave "$ROOTFS/dev"
cleanup() {
  umount -R "$ROOTFS/dev" 2>/dev/null || true
  umount "$ROOTFS/sys" 2>/dev/null || true
  umount "$ROOTFS/proc" 2>/dev/null || true
}
trap cleanup EXIT

cat > "$ROOTFS/etc/apt/apt.conf.d/99lumenos" <<'EOF'
APT::Install-Recommends "false";
APT::Install-Suggests "false";
Acquire::Languages "none";
Dpkg::Use-Pty "0";
EOF

export DEBIAN_FRONTEND=noninteractive
echo '[2/7] Instalando kernel, Wine e ferramentas essenciais...'
chroot "$ROOTFS" apt-get update
chroot "$ROOTFS" apt-get install -y --no-install-recommends \
  linux-image-arm64 systemd-sysv dbus \
  wine64 wine64-preloader \
  bash-completion curl nano htop less openssh-client

# Console-only init: no display manager, no desktop environment, no daemons.
cat > "$ROOTFS/etc/systemd/system/lumenos-console.target" <<'EOF'
[Unit]
Description=LumenOS console-only target
Requires=getty.target
After=getty.target
AllowIsolate=yes
EOF
mkdir -p "$ROOTFS/etc/systemd/system/getty.target.wants"
ln -sf /lib/systemd/system/getty@.service "$ROOTFS/etc/systemd/system/getty.target.wants/getty@tty1.service"

cat > "$ROOTFS/etc/profile.d/lumenos.sh" <<'EOF'
export LANG=C.UTF-8
export LC_ALL=C.UTF-8
export WINEARCH=win64
export WINEPREFIX="${WINEPREFIX:-$HOME/.wine64}"
alias wine='/usr/lib/wine/wine64'
alias ll='ls -alF'
EOF

# Conservative defaults: no swap activity preference, less logging, and no GUI boot.
cat > "$ROOTFS/etc/sysctl.d/90-lumenos.conf" <<'EOF'
vm.swappiness=10
kernel.nmi_watchdog=0
EOF
mkdir -p "$ROOTFS/etc/systemd/system.conf.d"
cat > "$ROOTFS/etc/systemd/system.conf.d/10-lumenos.conf" <<'EOF'
[Manager]
DefaultTimeoutStartSec=15s
DefaultTimeoutStopSec=15s
DefaultLimitNOFILE=4096
EOF

# Disable services that are not needed in a console test OS.
chroot "$ROOTFS" systemctl disable systemd-timesyncd.service 2>/dev/null || true
chroot "$ROOTFS" systemctl mask getty@tty2.service getty@tty3.service getty@tty4.service getty@tty5.service getty@tty6.service 2>/dev/null || true

# Create a non-root test account. Change these credentials before network exposure.
chroot "$ROOTFS" useradd -m -s /bin/bash tester 2>/dev/null || true
printf 'root:lumenos\ntester:lumenos\n' | chroot "$ROOTFS" chpasswd

# Remove caches, translations and documentation while retaining runtime libraries.
echo '[3/7] Reduzindo o tamanho instalado...'
rm -rf "$ROOTFS/var/lib/apt/lists/"* "$ROOTFS/var/cache/apt/archives/"* \
       "$ROOTFS/usr/share/doc" "$ROOTFS/usr/share/man" "$ROOTFS/usr/share/info" \
       "$ROOTFS/usr/share/locale"/*
find "$ROOTFS" -type f -name '*.a' -delete

# Unmount before packaging: never include host-backed /proc, /sys or /dev.
sync
cleanup
trap - EXIT

rm -f "$OUT"/lumenos-debian-stable-arm64-rootfs.tar.zst "$OUT"/lumenos-debian-stable-arm64-rootfs.tar.gz
echo '[4/7] Empacotando rootfs...'
if command -v zstd >/dev/null; then
  tar -C "$ROOTFS" --numeric-owner -cf - . | zstd -T0 -19 -o "$OUT/lumenos-debian-stable-arm64-rootfs.tar.zst"
else
  tar -C "$ROOTFS" --numeric-owner -czf "$OUT/lumenos-debian-stable-arm64-rootfs.tar.gz" .
fi

echo '[5/7] Validando conteúdo...'
NTDLL_SO="$(find "$ROOTFS/usr/lib" "$ROOTFS/lib" -type f -name ntdll.so -print -quit 2>/dev/null || true)"
if [ -z "$NTDLL_SO" ]; then
  echo 'ERRO: ntdll.so não foi instalado pelo pacote libwine.' >&2
  exit 1
fi
WINE_DLL_DIR="/${NTDLL_SO#"$ROOTFS/"}"
WINE_DLL_DIR="$(dirname "$WINE_DLL_DIR")"
printf 'Wine ntdll.so: %s\n' "$WINE_DLL_DIR" | tee "$OUT/wine-runtime-path.txt"
# Debian ARM64 may place the Unix Wine DLLs outside the loader's default path.
# Passing WINEDLLPATH makes the runtime deterministic in a minimal chroot.
WINEARCH=win64 WINEPREFIX=/root/.wine64 WINEDLLPATH="$WINE_DLL_DIR" \
  chroot "$ROOTFS" /usr/lib/wine/wine64 --version | tee "$OUT/wine-version.txt"
du -sh "$ROOTFS" | tee "$OUT/installed-size.txt"

echo '[6/7] Criando manifesto...'
cat > "$OUT/README.txt" <<EOF
LumenOS Debian Stable ARM64

Base: Debian Stable (${ARCH}), modo console, sem desktop.
Wine: instalado via pacotes Debian stable, sem recomendações extras.

Artefato principal: o arquivo rootfs desta pasta.
Credenciais de teste: root/lumenos e tester/lumenos. Altere antes de expor à rede.

O rootfs pode ser usado em uma VM ARM64, container, chroot ou instalado em um
filesystem de dispositivo. A meta de baixo consumo vale para repouso, e depende
do kernel, hardware e processos em execução; não é possível garantir CPU fixa
em 1% durante cargas arbitrárias.
EOF

echo '[7/7] Concluído:'
ls -lh "$OUT"
