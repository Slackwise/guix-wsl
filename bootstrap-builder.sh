#!/usr/bin/env bash
set -euo pipefail

if [[ "$(id -u)" -ne 0 ]]; then
  echo "Run this script as root inside a disposable Ubuntu 24.04 builder." >&2
  exit 1
fi

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends \
  ca-certificates curl dbus git gnupg netbase systemd systemd-sysv uidmap wget xz-utils

if command -v guix >/dev/null; then
  echo "Guix is already installed in this builder."
  exit 0
fi

installer="$(mktemp)"
trap 'rm -f -- "$installer"' EXIT
curl -fsSL --retry 3 https://codeberg.org/guix/guix/raw/branch/master/etc/guix-install.sh -o "$installer"
# The upstream installer documents newlines as its noninteractive input.
set +o pipefail
yes '' | bash "$installer"
status=${PIPESTATUS[1]}
set -o pipefail
(( status == 0 )) || exit "$status"
command -v guix >/dev/null || { echo "Guix installation did not provide guix." >&2; exit 1; }
systemctl is-active --quiet guix-daemon || { echo "Guix daemon is not active." >&2; exit 1; }
