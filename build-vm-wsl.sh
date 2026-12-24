#!/usr/bin/env bash
set -euo pipefail

export PATH="/var/guix/profiles/system-1-link/profile/bin:/var/guix/profiles/system-1-link/profile/sbin"
[[ $# -eq 2 ]] || { echo "Usage: $0 SYSTEM_FILE IMAGE_OUTPUT" >&2; exit 2; }
[[ "$(id -u)" -eq 0 ]] || { echo "Run inside the temporary VM-derived guest as root." >&2; exit 1; }
system_file="$1"
output="$2"
[[ -f "$system_file" ]] || { echo "System file not found: $system_file" >&2; exit 1; }
[[ ! -e "$output" ]] || { echo "Image output already exists: $output" >&2; exit 1; }

system="$(readlink -f /var/guix/profiles/system)"
export PATH="$system/profile/bin:$system/profile/sbin"
guix_executable="$(readlink -f "$system/profile/bin/guix")"
guix_directory="${guix_executable%/bin/guix}"
certificates=(/gnu/store/*-nss-certs-*/etc/ssl/certs)
[[ ${#certificates[@]} -eq 1 && -d "${certificates[0]}" ]] ||
  { echo "Expected one VM CA certificate store." >&2; exit 1; }
bundle="$(mktemp)"
daemon_log="$(mktemp)"
daemon_pid=""
cleanup() {
  if [[ -n "$daemon_pid" ]]; then
    kill "$daemon_pid" 2>/dev/null || true
    wait "$daemon_pid" 2>/dev/null || true
  fi
  rm -f -- "$bundle" "$daemon_log"
}
trap cleanup EXIT
cat "${certificates[0]}"/*.pem > "$bundle"
export SSL_CERT_FILE="$bundle" SSL_CERT_DIR="${certificates[0]}"
mkdir -p /etc/guix
[[ ! -e /var/guix/daemon-socket/socket && ! -S /var/guix/daemon-socket/socket ]] ||
  { echo "Guix daemon socket already exists in the temporary guest." >&2; exit 1; }
guix-daemon --build-users-group=guixbuild > "$daemon_log" 2>&1 &
daemon_pid=$!
for _ in {1..30}; do
  [[ -S /var/guix/daemon-socket/socket ]] && break
  if ! kill -0 "$daemon_pid" 2>/dev/null; then
    cat "$daemon_log" >&2
    exit 1
  fi
  sleep 1
done
[[ -S /var/guix/daemon-socket/socket ]] ||
  { cat "$daemon_log" >&2; echo "Guix daemon did not start." >&2; exit 1; }
guix archive --authorize < "$guix_directory/share/guix/ci.guix.gnu.org.pub"
guix archive --authorize < "$guix_directory/share/guix/bordeaux.guix.gnu.org.pub"
image="$(guix system image --image-type=wsl2 "$system_file")"
[[ -f "$image" ]] || { echo "Guix did not produce an image: $image" >&2; exit 1; }
if ! (set -o noclobber; cat -- "$image" > "$output"); then
  echo "Could not write $output; inspect any partial file before retrying." >&2
  exit 1
fi
echo "Built VM-derived WSL image: $output"
