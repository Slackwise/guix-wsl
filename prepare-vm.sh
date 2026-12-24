#!/usr/bin/env bash
set -euo pipefail

[[ $# -eq 2 ]] || { echo "Usage: $0 VM_IMAGE_OR_EMPTY BOOTSTRAP_TAR" >&2; exit 2; }
[[ "$(id -u)" -eq 0 ]] || { echo "Run inside a disposable builder as root." >&2; exit 1; }
vm_image="$1"
archive="$2"
[[ ! -e "$archive" ]] || { echo "Bootstrap archive already exists: $archive" >&2; exit 1; }

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends ca-certificates gnupg parted qemu-utils wget

work="$(mktemp -d)"
mounted=false
cleanup() {
  if "$mounted"; then umount "$work/root"; fi
}
trap cleanup EXIT
mkdir -p "$work/root" "$work/overlay/bin" "$work/overlay/etc" "$work/overlay/root" "$work/gnupg"
chmod 700 "$work/gnupg"
export GNUPGHOME="$work/gnupg"
base='https://ftp.gnu.org/gnu/guix/guix-system-vm-image-1.5.0.x86_64-linux.qcow2'
if [[ "$vm_image" == "-" ]]; then
  vm_image="$work/image.qcow2"
  wget --quiet --show-progress --continue --tries=10 --timeout=30 -O "$vm_image" "$base"
fi
[[ -f "$vm_image" ]] || { echo "VM image not found: $vm_image" >&2; exit 1; }
wget --quiet --tries=3 --timeout=30 -O "$work/image.sig" "$base.sig"
wget --quiet --tries=3 --timeout=30 -O "$work/key.gpg" 'https://codeberg.org/efraim.gpg'
fingerprint="$(gpg --batch --with-colons --import-options show-only --import "$work/key.gpg" |
  awk -F: '$1 == "pub" { count++ } $1 == "fpr" && !seen { print $10; seen=1 } END { if (count != 1) exit 1 }')"
[[ "$fingerprint" == A28BF40C3E551372662D14F741AAE7DCCA3D8351 ]] ||
  { echo "Unexpected Guix release signing key." >&2; exit 1; }
gpg --batch --import "$work/key.gpg"
gpg --batch --verify "$work/image.sig" "$vm_image"

qemu-img convert -f qcow2 -O raw "$vm_image" "$work/disk.raw"
mapfile -t offsets < <(parted -m "$work/disk.raw" unit B print |
  awk -F: '$5 == "ext4" { sub(/B$/, "", $2); print $2 }')
[[ ${#offsets[@]} -eq 1 && "${offsets[0]}" =~ ^[0-9]+$ ]] ||
  { echo "Expected exactly one ext4 VM partition." >&2; exit 1; }
mount -o "loop,ro,offset=${offsets[0]}" "$work/disk.raw" "$work/root"
mounted=true
system="$(readlink "$work/root/var/guix/profiles/system-1-link")"
[[ "$system" == /gnu/store/*-system && -d "$work/root$system" ]] ||
  { echo "VM system profile is missing or invalid." >&2; exit 1; }
ln -s "$system/profile/bin/bash" "$work/overlay/bin/sh"
ln -s "$system/profile/bin/mount" "$work/overlay/bin/mount"
ln -s "$system/etc/services" "$work/overlay/etc/services"
ln -s "$system/etc/protocols" "$work/overlay/etc/protocols"
printf 'root:x:0:0:root:/root:/bin/sh\n' > "$work/overlay/etc/passwd"
printf 'root:x:0:\n' > "$work/overlay/etc/group"
members=""
for i in {1..10}; do
  name="$(printf 'guixbuilder%02d' "$i")"
  printf '%s:x:%d:30000:Guix build user:/var/empty:/bin/sh\n' "$name" "$((30000+i))" >> "$work/overlay/etc/passwd"
  members="${members:+$members,}$name"
done
printf 'guixbuild:x:30000:%s\n' "$members" >> "$work/overlay/etc/group"
tar --numeric-owner --xattrs --acls --exclude=./lost+found -cf "$archive" \
  -C "$work/root" . -C "$work/overlay" bin/sh bin/mount etc/passwd etc/group etc/services etc/protocols root
