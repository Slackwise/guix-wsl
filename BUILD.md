# Building the Guix WSL2 image

## Windows: disposable local builder

Requirements: x86-64 Windows with WSL2 enabled, internet access, and sufficient
free disk space for Ubuntu, Guix, and the image. From PowerShell:

```powershell
git clone https://github.com/Slackwise/guix-wsl2.git
Set-Location guix-wsl2
.\build.ps1 -ImageOutput "$PWD\guix-wsl2.tar.gz"
```

The script downloads and SHA-256-checks Ubuntu Base 24.04.4, imports it under a
unique temporary WSL name, enables systemd, installs Guix using its upstream
installer, and builds the image. It unregisters only the temporary builder
it created. Existing WSL distributions are not modified. Temporary files left
behind are reported by the script. It refuses to overwrite an existing image.
The Guix installer downloads and verifies Guix's signed binary archive.

To supply your own operating system or channels:

```powershell
.\build.ps1 -SystemFile C:\path\system.scm `
  -ChannelsFile C:\path\channels.scm `
  -ImageOutput "$PWD\custom-guix-wsl2.tar.gz"
```

The system file must evaluate to a Guix `operating-system` suitable for WSL2.
Install a successfully built image using the import steps in [README.md](README.md).

## Linux builder

On a disposable Ubuntu 24.04 system with systemd running:

```bash
sudo bash bootstrap-builder.sh
sudo bash setup-wsl.sh --image-output /path/to/guix-wsl2.tar.gz
```

`setup-wsl.sh` accepts `--system-file` and `--channels-file`. It uses
`guix pull --channels` without replacing the builder's channel configuration.
`bootstrap-builder.sh` installs system packages and Guix as root; do not run it
on a system whose configuration you want to preserve.

## GitHub Actions and releases

The workflow uses an `ubuntu-24.04` runner and the same bootstrap and image
build scripts. The runner is a full GitHub-hosted Ubuntu image, not Ubuntu Base;
the operating-system release and build steps match the local builder.
Pushes to `main` or `dev`, pull requests, and manual runs upload an image and `SHA256SUMS`
as workflow artifacts. A successful build for a pushed `v*` tag also publishes
both files as a GitHub Release. Creating a tag is a separate maintainer action.
The checksum is not a signature.

Builds resolve current channel revisions; they are not pinned or guaranteed to
be reproducible across runs. Record or pin revisions in a custom channels file
when reproducibility matters.
