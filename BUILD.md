# Building the Guix WSL2 image

## Windows: disposable local builder

Requirements: x86-64 Windows with WSL2 enabled, internet access, and sufficient
free disk space for Ubuntu, Guix, and the image. From PowerShell:

```powershell
git clone https://github.com/Slackwise/guix-wsl.git
Set-Location guix-wsl
.\build.ps1
```

The script downloads and SHA-256-checks Ubuntu Base 24.04.4, imports it under a
unique temporary WSL name, enables systemd, installs Guix using its upstream
installer, and builds the image. The builder is stopped but retained after
success or failure, along with `build.log` and the downloaded Ubuntu archive;
the script prints its name and directory. Inspect it using
`wsl.exe -d <builder-name> -u root`, and remove it when finished using
`.\clean-wsl.ps1` or the **Guix WSL: Clean** VS Code task. Cleanup previews
the files and temporary distributions and requires confirmation. You can also
remove the distribution with `wsl.exe --unregister <builder-name>` and delete
its reported directory yourself.
Cleanup skips links, recent unfinished temporary directories, running
unfinished distributions, and directories with unexpected contents.
Existing WSL distributions are not modified. It refuses to overwrite an existing image.
The Guix installer downloads and verifies Guix's signed binary archive. By
default the build targets Guix 1.5.0 and produces
`guix-wsl2-x86_64.tar.gz` and its `.build.json` manifest in the current
directory. Pass `-ReleaseVersion` to select an upstream release.

Install the built image without overwriting an existing distribution:

```powershell
.\install.ps1
```

For an interactive choice when the local image is missing, use
`.\install-wsl.ps1` or the **Guix WSL: Install** VS Code task. It offers to
build, download and checksum-verify the latest release, or cancel. An existing
image in the current directory is used as-is. The VS Code Build and Install
tasks instead share an image in the temporary directory. The checksum detects
corruption, not authenticity.

Open this repository directly in VS Code to use the **Guix WSL: Build**,
**Install**, **Clean**, and **Publish** tasks. The publish task requires GitHub
CLI authentication; it does not depend on a personal password manager.

To supply your own operating system or channels:

```powershell
.\build.ps1 -SystemFile C:\path\system.scm `
  -ChannelsFile C:\path\channels.scm `
  -ImageOutput "$PWD\custom-guix-wsl2.tar.gz"
```

Specifying a custom system or channels file selects a rolling, non-release
build by default. The system file must evaluate to a Guix `operating-system` suitable for WSL2.
Install a successfully built image using the import steps in [README.md](README.md).

`import-wsl.ps1` can also build a custom image and import it in one step:

```powershell
.\import-wsl.ps1 -Configuration Custom -ChannelsFile C:\path\channels.scm `
  -SystemFile C:\path\system.scm -DistributionName GuixCustom
```

The importer refuses to overwrite an image, distribution, or install directory.
`clean-extra-wsl.ps1` can pass additional workspace image paths to the normal
cleanup script; it retains the same preview and `CLEAN` confirmation.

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

## Build and publish a release locally

Release builds use the upstream Guix release's WSL system definition, without
`guix pull`. The installed Guix version must exactly match `-ReleaseVersion`;
the installer currently selects the latest upstream binary release. Unlike a
normal build, release builds do not accept custom system or channel files.
The builder checks that the installed Guix channel revision matches the
corresponding upstream release tag before assembling the image.
The Guix 1.5.0 release build uses `wsl-os` and starts interactive WSL sessions
as the upstream `guest` account. This account initially has an empty password;
run `passwd` after logging in. The image sets its Guix service to
`current-guix`, so it uses the builder's Guix revision
instead of the older default package. Guix may fetch that release's channel
source to resolve `current-guix`. The system does not start X11 or Wayland
desktop services.
In the tested 1.5.0 image, `guix --version` reports the upstream release commit
`230aa373f315f247852ee07dff34146e9b480aec` rather than the string `1.5.0`.
The release image adds a WSL boot command and startup guard to keep Guix
services available across login sessions without starting Shepherd twice. For
reconfiguration, it detects the mounted root filesystem, supplies a WSL-safe
bootloader and generation helper, and provides an editable `/etc/config.scm`.
It also adds common administrative tools, replacing `nvi` with Vim.

From a clean checkout of `main`, with Git and the GitHub CLI installed and
authenticated (`gh auth login`, or `GH_TOKEN` in the environment):

```powershell
$version = "1.5.0" # Match the upstream Guix release.
$image = "$env:TEMP\guix-wsl2-x86_64.tar.gz"
git push origin main
.\build.ps1 -ReleaseVersion $version -ImageOutput $image
.\tests\test-wsl-start.ps1 -ImagePath $image
.\publish-release.ps1 -ImagePath $image
```

The integration test imports a disposable distribution and exercises startup,
the bundled tools, reconfiguration, generation switching, `guix pull`, user
profiles, and persistence across a restart. Reconfiguration and package
installation can take considerable time and require network access.

The build writes a `.build.json` manifest next to the image. Keep the two files
together. The publisher checks the image hash, source revision, clean source
state, and `origin/main`, then creates or validates the matching local and
remote version tag and publishes the image, installer, and `SHA256SUMS`. If a
release for that Guix version already exists, it asks for `RE-RELEASE` before
replacing the assets and moving the tag to the new source revision. It first
backs up the existing assets and release metadata; if replacement fails, the
backup path and original tag are retained for recovery. A tag pointing to a
different revision is not replaced when no matching release exists. The
publisher verifies GitHub's uploaded asset digests. The checksum is not a
signature. GitHub CLI manages authentication; no token is stored in this repo.

For optional 1Password authentication, `release-wsl.ps1` reads the concealed
credential from the item `Guix WSL2 Release API Token` and invokes the
publisher. It requires 1Password CLI as well as Git and GitHub CLI. Copy
`.env.example` to `.env` and set `GUIX_WSL_OP_ACCOUNT` to an account email,
UUID, or sign-in URL; set `GUIX_WSL_OP_VAULT` to the vault name (default
`Private`). Environment variables override the file. If no account is
configured and multiple accounts exist, the script prompts for one. The local
`.env` is ignored and contains settings, not the token.

```powershell
.\release-wsl.ps1 -ImagePath "$env:TEMP\guix-wsl2-x86_64.tar.gz"
```

Normal custom builds still resolve channel revisions and are not guaranteed to
be reproducible across runs. Record or pin revisions when that matters.
