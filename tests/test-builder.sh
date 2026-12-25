#!/usr/bin/env bash
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
cleanup() {
  rm -f -- "$tmp/bin/guix" "$tmp/bin/git" "$tmp/bin/sleep" "$tmp/home/.config/guix/current/bin/guix" \
    "$tmp/channels.scm" "$tmp/system.scm" "$tmp/source.tar.gz" \
    "$tmp/output image.tar.gz" "$tmp/calls" "$tmp/retried" "$tmp/image-root/etc/marker"
  rmdir -- "$tmp/home/.config/guix/current/bin" "$tmp/home/.config/guix/current" \
    "$tmp/home/.config/guix" "$tmp/home/.config" "$tmp/home" "$tmp/bin" \
    "$tmp/image-root/etc" "$tmp/image-root" "$tmp"
}
trap cleanup EXIT
mkdir -p "$tmp/bin" "$tmp/home/.config/guix/current/bin" "$tmp/image-root/etc"
export HOME="$tmp/home" PATH="$tmp/bin:$PATH" TEST_ROOT="$tmp" TEST_REPO="$repo"
printf 'channels\n' > "$tmp/channels.scm"
printf 'system\n' > "$tmp/system.scm"
printf 'image\n' > "$tmp/image-root/etc/marker"
tar -czf "$tmp/source.tar.gz" -C "$tmp/image-root" .
cat > "$tmp/bin/guix" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$TEST_ROOT/calls"
case "$1" in
  --version)
    printf 'guix (GNU Guix) %s\n' "${TEST_GUIX_VERSION:-1.5.0}"
    ;;
  describe)
    printf 'name: guix\ncommit: 230aa373f315f247852ee07dff34146e9b480aec\n'
    ;;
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
    [[ "$2" == -L && "$3" == "$TEST_REPO/modules" && "$4" == image &&
       "$5" == --verbosity=3 && "$6" == --image-type=wsl2 && "$7" == "$TEST_ROOT/system.scm" ]]
    printf '%s\n' "$TEST_ROOT/source.tar.gz"
    ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$tmp/bin/guix"
cat > "$tmp/bin/git" <<'EOF'
#!/usr/bin/env bash
[[ "$*" == 'ls-remote --tags https://git.guix.gnu.org/guix.git refs/tags/v1.5.0 refs/tags/v1.5.0^{}' ]]
printf '%s\trefs/tags/v1.5.0^{}\n' "${TEST_TAG_COMMIT:-230aa373f315f247852ee07dff34146e9b480aec}"
EOF
chmod +x "$tmp/bin/git"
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
rm -f -- "$tmp/calls"
unset TEST_TLS_ALWAYS TEST_TLS_RETRY
bash "$repo/setup-wsl.sh" --channels-file "$tmp/channels.scm" \
  --system-file "$tmp/system.scm" --image-output "$tmp/output image.tar.gz" \
  --installed-guix-version 1.5.0
tar -xOzf "$tmp/output image.tar.gz" ./etc/wsl.conf | cmp - "$repo/wsl.conf"
tar -xOzf "$tmp/output image.tar.gz" ./etc/guix-wsl-boot | cmp - "$repo/wsl-boot.sh"
tar -xOzf "$tmp/output image.tar.gz" ./etc/marker | cmp - "$tmp/image-root/etc/marker"
[[ "$(wc -l < "$tmp/calls")" -eq 3 ]]
rm -f -- "$tmp/output image.tar.gz" "$tmp/calls"
export TEST_TAG_COMMIT=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
if bash "$repo/setup-wsl.sh" --channels-file "$tmp/channels.scm" \
    --system-file "$tmp/system.scm" --image-output "$tmp/output image.tar.gz" \
    --installed-guix-version 1.5.0; then
  echo "Mismatched upstream release commit was not rejected" >&2
  exit 1
fi
[[ "$(wc -l < "$tmp/calls")" -eq 2 ]]
[[ ! -e "$tmp/output image.tar.gz" ]]
unset TEST_TAG_COMMIT
rm -f -- "$tmp/calls"
if bash "$repo/setup-wsl.sh" --channels-file "$tmp/channels.scm" \
    --system-file "$tmp/system.scm" --image-output "$tmp/output image.tar.gz" \
    --installed-guix-version 1.4.0; then
  echo "Mismatched installed Guix version was not rejected" >&2
  exit 1
fi
[[ "$(wc -l < "$tmp/calls")" -eq 1 ]]
[[ ! -e "$tmp/output image.tar.gz" ]]
echo "Builder tests passed."
