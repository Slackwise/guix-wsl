#!/usr/bin/env bash
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
cleanup() {
  rm -f -- "$tmp/bin/guix" "$tmp/bin/sleep" "$tmp/home/.config/guix/current/bin/guix" \
    "$tmp/channels.scm" "$tmp/system.scm" "$tmp/source.tar.gz" \
    "$tmp/output image.tar.gz" "$tmp/calls" "$tmp/retried"
  rmdir -- "$tmp/home/.config/guix/current/bin" "$tmp/home/.config/guix/current" \
    "$tmp/home/.config/guix" "$tmp/home/.config" "$tmp/home" "$tmp/bin" "$tmp"
}
trap cleanup EXIT
mkdir -p "$tmp/bin" "$tmp/home/.config/guix/current/bin"
export HOME="$tmp/home" PATH="$tmp/bin:$PATH" TEST_ROOT="$tmp"
printf 'channels\n' > "$tmp/channels.scm"
printf 'system\n' > "$tmp/system.scm"
printf 'image\n' > "$tmp/source.tar.gz"
cat > "$tmp/bin/guix" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$TEST_ROOT/calls"
case "$1" in
  pull)
    [[ "$2" == "--channels=$TEST_ROOT/channels.scm" ]]
    if [[ "${TEST_TLS_ALWAYS:-}" == yes ]]; then
      echo "guix pull: error: Git error: SSL error: unknown error" >&2
      exit 1
    fi
    if [[ "${TEST_TLS_RETRY:-}" == yes && ! -f "$TEST_ROOT/retried" ]]; then
      touch "$TEST_ROOT/retried"
      echo "guix pull: error: Git error: SSL error: unknown error" >&2
      exit 1
    fi
    cp "$0" "$HOME/.config/guix/current/bin/guix"
    ;;
  system)
    [[ "$2" == image && "$3" == --image-type=wsl2 && "$4" == "$TEST_ROOT/system.scm" ]]
    printf '%s\n' "$TEST_ROOT/source.tar.gz"
    ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$tmp/bin/guix"
printf '#!/usr/bin/env bash\nexit 0\n' > "$tmp/bin/sleep"
chmod +x "$tmp/bin/sleep"

bash "$repo/setup-wsl.sh" --channels-file "$tmp/channels.scm" \
  --system-file "$tmp/system.scm" --image-output "$tmp/output image.tar.gz"
cmp "$tmp/source.tar.gz" "$tmp/output image.tar.gz"
if bash "$repo/setup-wsl.sh" --channels-file "$tmp/channels.scm" \
    --system-file "$tmp/system.scm" --image-output "$tmp/output image.tar.gz"; then
  echo "Existing output was not rejected" >&2
  exit 1
fi
if bash "$repo/setup-wsl.sh" --channels-file "$tmp/missing.scm" \
    --system-file "$tmp/system.scm" --image-output "$tmp/unused.tar.gz"; then
  echo "Missing channels were not rejected" >&2
  exit 1
fi
[[ "$(wc -l < "$tmp/calls")" -eq 2 ]]
rm -f -- "$tmp/output image.tar.gz" "$tmp/calls"
export TEST_TLS_RETRY=yes
bash "$repo/setup-wsl.sh" --channels-file "$tmp/channels.scm" \
  --system-file "$tmp/system.scm" --image-output "$tmp/output image.tar.gz"
cmp "$tmp/source.tar.gz" "$tmp/output image.tar.gz"
[[ "$(wc -l < "$tmp/calls")" -eq 3 ]]
rm -f -- "$tmp/output image.tar.gz" "$tmp/calls"
export TEST_TLS_ALWAYS=yes
if bash "$repo/setup-wsl.sh" --channels-file "$tmp/channels.scm" \
    --system-file "$tmp/system.scm" --image-output "$tmp/output image.tar.gz"; then
  echo "Persistent TLS errors were not rejected" >&2
  exit 1
fi
[[ "$(wc -l < "$tmp/calls")" -eq 3 ]]
[[ ! -e "$tmp/output image.tar.gz" ]]
echo "Builder tests passed."
