#!/usr/bin/env bash
set -euo pipefail

case "${1-}:$#" in
  roll-back:1) specification=-1 ;;
  switch-generation:2) specification="$2" ;;
  *)
    echo "Usage: guix-wsl-system roll-back | switch-generation GENERATION" >&2
    exit 2
    ;;
esac

if [[ "$(id -u)" != 0 ]]; then
  echo "Run guix-wsl-system as root." >&2
  exit 1
fi

selection="$(guix repl -q -- /dev/stdin "$specification" <<'EOF'
(use-modules (guix profiles))
(let ((number (relative-generation-spec->number
               "/var/guix/profiles/system" (cadr (command-line)))))
  (unless number
    (error "No matching system generation" (cadr (command-line))))
  (format #t "~a:~a~%" number (effective-version)))
EOF
)"
number="${selection%%:*}"
guile_version="${selection#*:}"
export GUIX_NEW_SYSTEM="/var/guix/profiles/system-$number-link"
exec guix system -L "/run/current-system/profile/share/guile/site/$guile_version" "$@"
