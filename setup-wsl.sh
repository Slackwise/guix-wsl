#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
channels_file="$script_dir/channels.scm"
system_file="$script_dir/system.scm"
image_output="$PWD/guix-wsl2.tar.gz"
installed_guix_version=""

usage() {
  echo "Usage: $0 [--channels-file FILE] [--system-file FILE] [--image-output FILE] [--installed-guix-version VERSION]"
}

while (( $# )); do
  case "$1" in
    --channels-file|--system-file|--image-output|--installed-guix-version)
      (( $# >= 2 )) || { usage >&2; exit 2; }
      case "$1" in
        --channels-file) channels_file="$2" ;;
        --system-file) system_file="$2" ;;
        --image-output) image_output="$2" ;;
        --installed-guix-version) installed_guix_version="$2" ;;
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

if [[ -n "$installed_guix_version" ]]; then
  [[ "$installed_guix_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] ||
    { echo "Invalid Guix release version: $installed_guix_version" >&2; exit 1; }
  guix_version="$(guix --version)"
  if [[ "${guix_version%%$'\n'*}" != "guix (GNU Guix) $installed_guix_version" ]]; then
    echo "Installed Guix does not match release version $installed_guix_version: ${guix_version%%$'\n'*}" >&2
    exit 1
  fi
  description="$(guix describe --format=recutils)" ||
    { echo "Could not determine the installed Guix channel revision." >&2; exit 1; }
  guix_commit="$(awk '$1 == "name:" { guix = ($2 == "guix") }
    guix && $1 == "commit:" { print $2 }' <<< "$description")"
  [[ "$guix_commit" =~ ^[0-9a-f]{40}$ ]] ||
    { echo "Installed Guix does not identify a single channel revision." >&2; exit 1; }
  tag="refs/tags/v$installed_guix_version"
  refs="$(git ls-remote --tags https://git.guix.gnu.org/guix.git "$tag" "$tag^{}")" ||
    { echo "Could not look up the upstream Guix release tag." >&2; exit 1; }
  release_commit="$(awk -v tag="$tag" '$2 == tag { plain = $1 }
    $2 == tag "^{}" { peeled = $1 } END { print peeled ? peeled : plain }' <<< "$refs")"
  if [[ "$release_commit" != "$guix_commit" ]]; then
    echo "Installed Guix revision $guix_commit does not match upstream $tag ($release_commit)." >&2
    exit 1
  fi
  echo "Building Guix $installed_guix_version at upstream revision $guix_commit." >&2
  guix="$(command -v guix)"
else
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
fi

image_path="$("$guix" system -L "$script_dir/modules" image --verbosity=3 --image-type=wsl2 "$system_file")"
[[ -f "$image_path" ]] || { echo "Guix did not produce an image: $image_path" >&2; exit 1; }
mkdir -p "$(dirname "$image_output")"
if [[ -n "$installed_guix_version" ]]; then
  image_tar="$(mktemp)"
  trap 'rm -f -- "$image_tar" "${image_listing:-}"' EXIT
  image_listing="$(mktemp)"
  gzip -dc -- "$image_path" > "$image_tar"
  tar -tf "$image_tar" > "$image_listing"
  if grep -E '^(\./)?etc/(wsl\.conf|guix-wsl-boot)$' "$image_listing" >/dev/null; then
    echo "The image already contains a WSL boot configuration." >&2
    exit 1
  fi
  tar --append --file="$image_tar" --directory="$script_dir" \
    --owner=0 --group=0 --mode=0644 \
    --transform='s|^wsl.conf$|./etc/wsl.conf|;s|^wsl-boot.sh$|./etc/guix-wsl-boot|' \
    wsl.conf wsl-boot.sh
  if ! gzip -c -- "$image_tar" > "$image_output"; then
    rm -f -- "$image_output"
    exit 1
  fi
else
  cp -- "$image_path" "$image_output"
fi
sha256sum "$image_output"
