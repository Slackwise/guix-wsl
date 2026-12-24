# Agent instructions

## Scope

This is a public, general-purpose repository for setting up GNU Guix in WSL2.

- Keep the default setup usable without Slackwise dotfiles or personal accounts.
- Do not add usernames, hostnames, machine-specific packages, or private
  channels to the default configuration.
- Build a Guix System WSL2 root image for users to import with `wsl --import`.
- Keep user installation instructions separate from builder instructions.
- Preserve support for custom channel and operating-system declaration files.
- Preserve existing user configuration and make setup idempotent.
- Use Bash for WSL/Linux setup and PowerShell for Windows setup.
- Validate Bash with `bash -n` and PowerShell with the parser.

## Branches

- `main` is the public default branch.
- Development changes belong on `dev` and should be tested before promotion
  to `main`.
