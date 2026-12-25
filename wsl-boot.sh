#!/bin/sh
set -eu

root_shell=$(/var/guix/profiles/system/profile/bin/awk -F: \
  '$1 == "root" { print $7; exit }' /etc/passwd)
if [ -z "$root_shell" ]; then
  echo "Could not determine root's shell for Guix startup." >&2
  exit 1
fi

GUIX_WSL_BOOT=1
export GUIX_WSL_BOOT
exec "$root_shell" -c 'exec /var/guix/profiles/system/profile/bin/sleep infinity'
