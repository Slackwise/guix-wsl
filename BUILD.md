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

## Experimental VM-based build

On Windows, `.\build-vm.ps1 -ImageOutput "$PWD\guix-wsl2-vm.tar.gz"` uses
the signed official x86-64 Guix 1.5.0 VM image as a source of Guix and store
items. It downloads Ubuntu Base and the 1.5 GB VM image, verifies the VM
signature against the pinned Guix release signer, and uses temporary WSL
distributions for conversion and building. You may reuse a previously
downloaded official VM image with `-VmImagePath C:\path\image.qcow2`; its
signature is still verified. The process needs substantial temporary disk
space for the expanded disk, bootstrap archive, and Guix store.

This builds the upstream stock `wsl-os` image from the VM's store; it does not
directly import the VM filesystem or preserve its desktop configuration or
all desktop packages. No desktop services start in the resulting image.
It uses the official Guix substitute servers and may download additional
items or build missing ones. It does not create release-publishing metadata.
Temporary distributions are unregistered after the build, and the output is
never overwritten. Install the resulting image using [README.md](README.md).

## Build and publish a release locally

Release builds use the upstream Guix release's WSL system definition, without
`guix pull`. The installed Guix version must exactly match `-ReleaseVersion`;
the installer currently selects the latest upstream binary release. Unlike a
normal build, release builds do not accept custom system or channel files.
The builder checks that the installed Guix channel revision matches the
corresponding upstream release tag before assembling the image.
The Guix 1.5.0 release uses `wsl-os` with its Guix service set to
`current-guix`, so the image uses the builder's Guix revision instead of the
older default package. Guix may fetch that release's channel source to resolve
`current-guix`. The system does not start X11 or Wayland desktop services.
In the tested 1.5.0 image, `guix --version` reports the upstream release commit
`230aa373f315f247852ee07dff34146e9b480aec` rather than the string `1.5.0`.

From a clean checkout of the commit to release, with Git and the GitHub CLI
installed and authenticated (`gh auth login`):

```powershell
$version = "1.5.0" # Match the upstream Guix release.
$image = "$env:TEMP\guix-wsl2-x86_64.tar.gz"
.\build.ps1 -ReleaseVersion $version -ImageOutput $image
# Import and test the image using the README, with a temporary WSL name.
git tag "v$version"
git push origin "v$version"
.\publish-release.ps1 -ImagePath $image
```

The build writes a `.build.json` manifest next to the image. Keep the two files
together. The publisher checks the image hash, source revision, clean source
state, and remote tag before creating a GitHub Release with the image and
`SHA256SUMS`. Existing releases are not replaced. The checksum is not a
signature. GitHub CLI manages authentication; no token is stored in this repo.

Normal custom builds still resolve channel revisions and are not guaranteed to
be reproducible across runs. Record or pin revisions when that matters.
