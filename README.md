# Guix System on WSL2

Run GNU Guix System as a WSL2 distribution, separate from your other Linux
distributions. The published image targets x86-64 Windows and does not start a
desktop session by default.

## Install a release

1. Install WSL2 and download `guix-wsl2-x86_64.tar.gz` and `SHA256SUMS` from
   the [latest release](https://github.com/Slackwise/guix-wsl2/releases/latest).
2. In PowerShell, from the download directory, verify the checksum and import:

   ```powershell
   $expected = ((Get-Content .\SHA256SUMS) -split '\s+')[0]
   if ((Get-FileHash .\guix-wsl2-x86_64.tar.gz -Algorithm SHA256).Hash -ne $expected) {
       throw "Image checksum mismatch"
   }
   New-Item -ItemType Directory -Path "$env:LOCALAPPDATA\WSL\Guix" -Force
   wsl --import Guix "$env:LOCALAPPDATA\WSL\Guix" .\guix-wsl2-x86_64.tar.gz --version 2
   wsl -d Guix
   ```

Use a different distribution name and empty install directory if `Guix`
already exists. A checksum detects corruption; it does not independently
authenticate the release.

The upstream default account is `guest`. Set a password with `passwd` after
the first login. The initial boot may print WSL `getpwuid(0)` errors and locale
warnings before Guix starts its services and opens the login shell.

## Build an image

See [BUILD.md](BUILD.md) for the disposable local builder, custom systems,
and local release process.

## License

This repository is licensed under GPL-3.0-or-later; see [LICENSE](LICENSE).
The image contains other software under its respective licenses.
