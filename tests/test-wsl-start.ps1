param(
    [Parameter(Mandatory = $true)]
    [string]$ImagePath
)

$ErrorActionPreference = "Stop"
if (-not (Test-Path -LiteralPath $ImagePath -PathType Leaf)) {
    throw "Image not found: $ImagePath"
}
$name = "guix-root-test-$([guid]::NewGuid().ToString('N'))"
$installPath = Join-Path ([IO.Path]::GetTempPath()) $name
$created = $false

function Invoke-GuestScript {
    param(
        [string]$Script,
        [int]$TimeoutSeconds = 180,
        [switch]$Root
    )

    $process = [Diagnostics.Process]::new()
    $process.StartInfo.FileName = (Get-Command wsl.exe).Source
    $process.StartInfo.Arguments = if ($Root) {
        "-d $name -u root --exec /var/guix/profiles/system/profile/bin/bash -l"
    } else { "-d $name" }
    $process.StartInfo.UseShellExecute = $false
    $process.StartInfo.RedirectStandardInput = $true
    $process.StartInfo.RedirectStandardOutput = $true
    $process.StartInfo.RedirectStandardError = $true
    if (-not $process.Start()) { throw "Could not start the temporary guest." }
    $stdoutTask = $process.StandardOutput.ReadToEndAsync()
    $stderrTask = $process.StandardError.ReadToEndAsync()
    $process.StandardInput.Write($Script.Replace("`r`n", "`n") + "`n")
    $process.StandardInput.Close()
    if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
        Stop-Process -Id $process.Id
        throw "Temporary guest did not complete its check within $TimeoutSeconds seconds."
    }
    $stdout = $stdoutTask.GetAwaiter().GetResult()
    $stderr = $stderrTask.GetAwaiter().GetResult()
    if ($process.ExitCode -ne 0) {
        throw "Temporary guest check failed (exit code $($process.ExitCode)).`n$stdout`n$stderr"
    }
    if ($stderr.Trim()) { Write-Warning "Guest diagnostics: $stderr" }
    return $stdout
}

function Test-Login {
    $command = @'
set -e
printf 'LOGIN_USER=%s\n' "$(id -un)"
id -u guest >/dev/null
id -nG | grep -qw wheel
id -u guixbuilder01 >/dev/null
guix --version | head -n 1
test -f /etc/config.scm
for tool in curl vim git jq ping netstat dig nslookup host ip ss ssh scp \
  wget nano zip unzip file strace tcpdump htop lsof; do
  path=$(readlink -f "$(command -v "$tool")")
  case "$path" in
    /gnu/store/*|/run/privileged/*) ;;
    *) echo "Unexpected command path for $tool: $path" >&2; exit 1 ;;
  esac
done
curl --version >/dev/null
git --version >/dev/null
jq -n -e '1 + 1 == 2' >/dev/null
dig -v >/dev/null
netstat -rn >/dev/null
ping -c 1 -W 2 127.0.0.1 >/dev/null
ready=
for attempt in $(seq 1 30); do
  if timeout 5 guix gc --references "$(readlink -f /run/current-system)" >/dev/null 2>&1; then
    ready=1
    break
  fi
  sleep 1
done
test "$ready" = 1 || { echo "Guix daemon did not become ready." >&2; exit 1; }
test "$(ps -e -o comm= | grep -c '^shepherd$')" = 1
if ps -e -o comm= | grep -Eiq '^(xorg|xwayland|wayland|sway|weston|slim|gdm)$'; then
  echo "Desktop process unexpectedly started." >&2
  exit 1
fi
echo HEADLESS_OK
'@
    $stdout = Invoke-GuestScript -Script $command
    if ($stdout -notmatch 'LOGIN_USER=guest' -or $stdout -notmatch 'guix \(GNU Guix\)' -or
        $stdout -notmatch 'HEADLESS_OK') {
        Write-Output $stdout
        throw "Guest login check did not produce the expected results."
    }
}

function Test-Reconfiguration {
    $command = @'
set -eu
cp /etc/config.scm /etc/wsl-base.scm
cat > /etc/config.scm <<'EOF'
(use-modules (gnu))
(define base (load "/etc/wsl-base.scm"))
(operating-system
  (inherit base)
  (users (cons (user-account
                 (name "wsltest")
                 (group "users")
                 (supplementary-groups '("wheel")))
               (operating-system-users base))))
EOF
sha256sum /etc/config.scm > /root/wsl-config.sha256
guix system reconfigure --no-bootloader --no-kexec /etc/config.scm
sha256sum -c /root/wsl-config.sha256
id -u wsltest >/dev/null
id -u guest >/dev/null
id -u guixbuilder01 >/dev/null
generation=$(readlink /var/guix/profiles/system)
generation=${generation##*/}
generation=${generation#system-}
generation=${generation%-link}
new_system=$(readlink -f /var/guix/profiles/system)
test -c /dev/null
guix-wsl-system roll-back
test "$(readlink -f /var/guix/profiles/system)" != "$new_system"
test "$(readlink -f /run/current-system)" = "$(readlink -f /var/guix/profiles/system)"
test -c /dev/null
test -f /boot/guix-wsl/boot.cfg
sha256sum -c /root/wsl-config.sha256
guix-wsl-system switch-generation "$generation"
test "$(readlink -f /var/guix/profiles/system)" = "$new_system"
test "$(readlink -f /run/current-system)" = "$new_system"
test -c /dev/null
sha256sum -c /root/wsl-config.sha256
id -u wsltest >/dev/null
password=$(cat /proc/sys/kernel/random/uuid)
printf '%s\n%s\n' "$password" "$password" | passwd wsltest
unset password
printf '%s\n%s\n' 'wsl-test-password' 'wsl-test-password' | passwd guest
awk -F: '$1 == "wsltest" { print $2 }' /etc/shadow > /root/wsl-password-hash
chmod 600 /root/wsl-password-hash
case "$(cat /root/wsl-password-hash)" in
  ''|'!'|'*') echo "Test user password was not set." >&2; exit 1 ;;
esac
guix install hello
"$HOME/.guix-profile/bin/hello" >/dev/null
su - wsltest -c 'guix install hello && "$HOME/.guix-profile/bin/hello" >/dev/null && ping -c 1 -W 2 127.0.0.1 >/dev/null && echo persistent > "$HOME/wsl-test-data"'
commit=$(guix describe --format=recutils | awk '$1 == "name:" { guix = ($2 == "guix") } guix && $1 == "commit:" { print $2; exit }')
test -n "$commit"
guix pull -q --commit="$commit"
"$HOME/.config/guix/current/bin/guix" gc --references "$(readlink -f /run/current-system)" >/dev/null
echo RECONFIGURATION_OK
'@
    $stdout = Invoke-GuestScript -Script $command -TimeoutSeconds 2700 -Root
    if ($stdout -notmatch 'RECONFIGURATION_OK') {
        Write-Output $stdout
        throw "System reconfiguration check did not finish."
    }
}

function Test-ReconfigurationPersistence {
    $command = @'
set -eu
test "$(id -un)" = root
sha256sum -c /root/wsl-config.sha256
id -u guest >/dev/null
id -u guixbuilder01 >/dev/null
test "$(awk -F: '$1 == "wsltest" { print $2 }' /etc/shadow)" = "$(cat /root/wsl-password-hash)"
su - wsltest -c 'test "$(cat "$HOME/wsl-test-data")" = persistent && "$HOME/.guix-profile/bin/hello" >/dev/null'
"$HOME/.guix-profile/bin/hello" >/dev/null
timeout 20 guix gc --references "$(readlink -f /run/current-system)" >/dev/null
echo PERSISTENCE_OK
'@
    $stdout = Invoke-GuestScript -Script $command -Root
    if ($stdout -notmatch 'PERSISTENCE_OK') {
        Write-Output $stdout
        throw "Reconfiguration persistence check did not finish."
    }
}

try {
    New-Item -ItemType Directory -Path $installPath -ErrorAction Stop | Out-Null
    Write-Host "Testing disposable WSL distribution: $name"
    & wsl.exe --import $name $installPath $ImagePath --version 2
    if ($LASTEXITCODE -ne 0) { throw "Temporary image import failed." }
    $created = $true
    Test-Login
    Test-Login
    & wsl.exe --terminate $name
    if ($LASTEXITCODE -ne 0) { throw "Could not stop the temporary guest for the restart check." }
    Test-Login
    Test-Reconfiguration
    & wsl.exe --terminate $name
    if ($LASTEXITCODE -ne 0) { throw "Could not stop the reconfigured guest for the restart check." }
    Test-Login
    Test-ReconfigurationPersistence
    $sudo = Invoke-GuestScript -Script "printf '%s\n' 'wsl-test-password' | sudo -S -p '' id -u"
    if ($sudo.Trim() -ne "0") { throw "Guest sudo check failed: $sudo" }
    Invoke-GuestScript -Script "printf '%s\n' 'wsl-test-password' | sudo -S -p '' guix system list-generations" | Out-Null
    Write-Host "Guest startup, sudo, tools, reconfiguration, generation switching, user profiles, and persistence checks passed."
}
finally {
    if ($created) {
        & wsl.exe --unregister $name
        if ($LASTEXITCODE -ne 0) { Write-Warning "Could not unregister temporary guest '$name'." }
    }
    if ((Test-Path -LiteralPath $installPath -PathType Container) -and
        @(Get-ChildItem -LiteralPath $installPath -Force).Count -eq 0) {
        Remove-Item -LiteralPath $installPath
    }
}
