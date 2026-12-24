# Guix on WSL2

A general-purpose setup for GNU Guix on Windows 11 WSL2.

## From Windows 11

Clone this repository in Windows or WSL, open PowerShell, and run:

```powershell
git clone https://github.com/Slackwise/guix-wsl2.git
Set-Location guix-wsl2
.\setup.ps1
```

Choose another installed Linux builder with:

```powershell
.\setup.ps1 -BuilderDistro Ubuntu-24.04
```

Choose another imported Guix distro name or install directory:

```powershell
.\setup.ps1 -DistroName Guix -InstallLocation C:\WSL\Guix
```

The setup script:

1. Uses an existing Linux WSL distribution as the Guix build host.
2. Installs Guix in that builder when needed.
3. Optionally copies a channel configuration and custom system declaration.
4. Builds a Guix System WSL2 root image.
5. Imports that image as a real WSL distribution with `wsl --import`.

## From inside WSL

```bash
bash setup-wsl.sh --image-output ./guix-wsl2.tar
```

Re-run the script after changing `channels.scm` or `system.scm`.

## Custom configuration

Both setup entry points accept custom channel and system files:

```bash
bash setup-wsl.sh \
  --channels-file /path/to/channels.scm \
  --system-file /path/to/system.scm \
  --image-output ./guix-wsl2.tar
```

```powershell
.\setup.ps1 `
  -ChannelsFile C:\path\to\channels.scm `
  -SystemFile C:\path\to\system.scm
```

## Requirements

- Windows 11 with WSL2.
- An Ubuntu/Debian-style WSL distribution for building the image.
- Internet access.
- `sudo` for installing Guix in the builder.

This repository builds and imports a complete Guix System WSL2 root image.
The Linux distro used for building remains separate and is not replaced.
