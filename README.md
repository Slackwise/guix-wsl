# Guix System on WSL2

Run GNU Guix System as a WSL2 distribution, separate from your other Linux
distributions. The published image targets x86-64 Windows and does not start a
desktop session by default.

## Install a release

1. Install WSL2 and download `guix-wsl2-x86_64.tar.gz`, `SHA256SUMS`, and
   `install.ps1` from the
   [latest release](https://github.com/Slackwise/guix-wsl2/releases/latest).
2. In PowerShell, from the download directory, verify the image and install it:

   ```powershell
   $expected = ((Get-Content .\SHA256SUMS) -split '\s+')[0]
   if ((Get-FileHash .\guix-wsl2-x86_64.tar.gz -Algorithm SHA256).Hash -ne $expected) {
       throw "Image checksum mismatch"
   }
   .\install.ps1 -ImagePath .\guix-wsl2-x86_64.tar.gz
   ```

The installer refuses to overwrite an existing distribution or directory and
does not change your default WSL distribution. Use
`.\install.ps1 -DistributionName GuixTest` to choose another name. If Windows
blocks the downloaded script, review it and run `Unblock-File .\install.ps1`.
A checksum detects corruption; it does not independently authenticate the
release or the installer.

The published v1.5.0 release starts as `guest`, as does upstream Guix's WSL
image. Builds from the current source start as `root` and retain the `guest`
account. Set passwords with `passwd` as needed. The initial boot may print WSL
`getpwuid(0)` errors and locale warnings before Guix starts its services.

## Configure a source-built system

These instructions apply to images built from the current source, not the
published v1.5.0 image. The editable system declaration is `/etc/config.scm`.
The image includes common tools such as `curl`, `vim`, `git`, `jq`, `ping`,
`netstat`, `dig`, `ssh`, `strace`, and `tcpdump`, alongside the standard Guix
system utilities.

To add a user, edit `/etc/config.scm` as root. For example, replace its
`users` field with the following, changing `alice` to the desired name:

```scheme
(users
 (cons (user-account
         (name "alice")
         (group "users")
         (supplementary-groups '("wheel")))
       (map (lambda (account)
              (if (string=? (user-account-name account) "root")
                  (user-account (inherit account) (shell root-shell))
                  account))
            (operating-system-users wsl-os))))
```

Apply the declaration, set the new user's password, and switch users:

```sh
guix system reconfigure --no-bootloader --no-kexec /etc/config.scm
passwd alice
su - alice
```

These options skip bootloader installation and kexec because WSL supplies the
kernel.
Declare account changes in the configuration: accounts added only with
`useradd` are not a durable system configuration. `guix install` and
`guix pull` operate on the current user's profile. Reconfiguration and package
operations may need network access and can take time on their first run.

For system generation changes, run the WSL helper as root:

```sh
guix system list-generations
guix-wsl-system roll-back
guix-wsl-system switch-generation 2  # Replace 2 with the desired generation.
```

Use the helper rather than `guix system roll-back` or `guix system
switch-generation`: Guix 1.5.0 needs an explicit activation target under WSL.
The helper supplies it and loads the WSL bootloader module. It also accepts
relative generation specifications such as `-1` and `+1`. After switching,
terminate the distribution with `wsl.exe --terminate Guix` in PowerShell
(substitute its name if different) and reopen it to restart its services.

WSL starts Guix services using the boot command in `/etc/wsl.conf`; retain it
when customizing WSL settings. Launch WSL as root and use `su - alice` to
switch accounts rather than changing the WSL default user.

## Build an image

See [BUILD.md](BUILD.md) for the disposable local builder, custom systems,
and local release process.

## License

This repository is licensed under GPL-3.0-or-later; see [LICENSE](LICENSE).
The image contains other software under its respective licenses.
