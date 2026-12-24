#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
channels_file="$script_dir/channels.scm"
system_file="$script_dir/system.scm"
image_output="${TMPDIR:-/tmp}/guix-wsl2.tar"

usage() {
  cat <<EOF
Usage: $0 [--channels-file FILE] [--system-file FILE] [--image-output FILE]
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --channels-file)
      [[ $# -ge 2 ]] || { usage >&2; exit 2; }
      channels_file="$2"
      shift 2
      ;;
    --system-file)
      [[ $# -ge 2 ]] || { usage >&2; exit 2; }
      system_file="$2"
      shift 2
      ;;
    --image-output)
      [[ $# -ge 2 ]] || { usage >&2; exit 2; }
      image_output="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      usage >&2
      exit 2
      ;;
  esac
done

as_root() {
  if [[ "$(id -u)" -eq 0 ]]; then
    "$@"
  elif command -v sudo >/dev/null 2>&1; then
    sudo "$@"
  else
    echo "Root or sudo is required." >&2
    exit 1
  fi
}

if ! command -v guix >/dev/null 2>&1; then
  if command -v apt-get >/dev/null 2>&1; then
    as_root apt-get update
    as_root apt-get install -y curl ca-certificates xz-utils
  fi

  curl -fsSL https://git.savannah.gnu.org/cgit/guix.git/plain/etc/guix-install.sh |
    as_root bash
fi

if ! command -v guix >/dev/null 2>&1; then
  if [[ -x /var/guix/profiles/per-user/root/current-guix/bin/guix ]]; then
    guix=/var/guix/profiles/per-user/root/current-guix/bin/guix
  else
    echo "Guix was installed but is not on PATH." >&2
    exit 1
  fi
else
  guix="$(command -v guix)"
fi

[[ -f "$channels_file" ]] || { echo "Channels file not found: $channels_file" >&2; exit 1; }
[[ -f "$system_file" ]] || { echo "System file not found: $system_file" >&2; exit 1; }

mkdir -p "$HOME/.config/guix"
cp "$channels_file" "$HOME/.config/guix/channels.scm"
"$guix" pull

mkdir -p "$(dirname "$image_output")"
image_path="$("$guix" system image --image-type=wsl2 "$system_file" | tail -n1)"
cp "$image_path" "$image_output"
echo "Guix WSL2 image: $image_output"
