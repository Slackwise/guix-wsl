#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
channels_file="$script_dir/channels.scm"
system_file="$script_dir/system.scm"
image_output="$PWD/guix-wsl2.tar.gz"

usage() {
  echo "Usage: $0 [--channels-file FILE] [--system-file FILE] [--image-output FILE]"
}

while (( $# )); do
  case "$1" in
    --channels-file|--system-file|--image-output)
      (( $# >= 2 )) || { usage >&2; exit 2; }
      case "$1" in
        --channels-file) channels_file="$2" ;;
        --system-file) system_file="$2" ;;
        --image-output) image_output="$2" ;;
      esac
      shift 2
      ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done

[[ -f "$channels_file" ]] || { echo "Channels file not found: $channels_file" >&2; exit 1; }
[[ -f "$system_file" ]] || { echo "System file not found: $system_file" >&2; exit 1; }
[[ ! -e "$image_output" ]] || { echo "Image output already exists: $image_output" >&2; exit 1; }
command -v guix >/dev/null || { echo "Guix is not installed in the builder." >&2; exit 1; }

if [[ -f /etc/ssl/certs/ca-certificates.crt ]]; then
  export SSL_CERT_FILE="${SSL_CERT_FILE:-/etc/ssl/certs/ca-certificates.crt}"
  export SSL_CERT_DIR="${SSL_CERT_DIR:-/etc/ssl/certs}"
  export GIT_SSL_CAINFO="${GIT_SSL_CAINFO:-$SSL_CERT_FILE}"
fi

pull_log="$(mktemp)"
trap 'rm -f -- "$pull_log"' EXIT
for attempt in 1 2 3; do
  set +e
  guix pull --channels="$channels_file" 2>&1 | tee "$pull_log"
  statuses=("${PIPESTATUS[@]}")
  set -e
  (( statuses[1] == 0 )) || { echo "Could not write Guix pull log." >&2; exit 1; }
  (( statuses[0] != 0 )) || break
  if (( attempt == 3 )) || ! grep -Fq 'Git error: SSL error: unknown error' "$pull_log"; then
    exit "${statuses[0]}"
  fi
  echo "Guix Git TLS request failed; retrying with certificate verification enabled ($attempt/3)." >&2
  sleep 5
done

guix="$HOME/.config/guix/current/bin/guix"
[[ -x "$guix" ]] || { echo "Updated Guix profile not found: $guix" >&2; exit 1; }

image_path="$("$guix" system image --image-type=wsl2 "$system_file")"
[[ -f "$image_path" ]] || { echo "Guix did not produce an image: $image_path" >&2; exit 1; }
mkdir -p "$(dirname "$image_output")"
cp -- "$image_path" "$image_output"
sha256sum "$image_output"
