# Guix on WSL2

A general-purpose setup for GNU Guix on Windows 11 WSL2.

## From Windows 11

Clone this repository in Windows or WSL, open PowerShell, and run:

```powershell
git clone https://github.com/Slackwise/guix-wsl2.git
Set-Location guix-wsl2
.\setup.ps1
```

Choose another installed distribution with:

```powershell
.\setup.ps1 -Distro Ubuntu-24.04
```

The setup script:

1. Enables WSL systemd.
2. Restarts the selected WSL distribution.
3. Installs Guix when it is missing.
4. Copies `channels.scm` to `~/.config/guix/channels.scm`.
5. Runs `guix pull`.
6. Creates `~/.guix-extra-profiles/wsl/wsl` from `manifest.scm`.
7. Adds the profile to `~/.bashrc`.

## From inside WSL

```bash
bash setup-wsl.sh
```

Re-run the script after changing `channels.scm` or `manifest.scm`.

## Default profile

The default manifest includes Git, GnuPG, Node.js, NSS certificates, OpenSSH,
and Vim. The default channels include Guix's standard channels and Nonguix.

## Custom configuration

Both setup entry points accept custom channel and manifest files:

```bash
bash setup-wsl.sh \
  --channels-file /path/to/channels.scm \
  --manifest-file /path/to/manifest.scm
```

```powershell
.\setup.ps1 `
  -ChannelsFile C:\path\to\channels.scm `
  -ManifestFile C:\path\to\manifest.scm
```

## Requirements

- Windows 11 with WSL2.
- An Ubuntu/Debian-style WSL distribution.
- Internet access.
- `sudo` for Guix installation and `/etc/wsl.conf`.

Guix setup is for a user profile; this repository does not perform a full
`guix system reconfigure` or replace the WSL distribution's init system.
