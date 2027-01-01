# mac-setup

Sets up a Mac to match the main one. Entry point: `install.sh`.

## Where things are

- `packages/*.Brewfile`: what gets installed. Valid Brewfiles, one entry per line. The comment after `#` is shown on screen. A comment that starts with ★ puts the line in the minimal setup.
- `dotfiles/links.conf`: which config files go where. `link` stays in sync with the repo, `copy` is placed once.
- `macos/defaults.conf`: macOS preferences.
- `install.sh`: options, order of steps, plan and summary.
- `lib/ui.sh`: everything drawn on screen. `lib/packages.sh`: reads and installs the lists. `lib/steps.sh`: GitHub, shell, runtimes, config files, macOS, App Store.

## Common changes

- Add a package: add a line to the matching Brewfile. For an app, start the comment with its bundle name (`# Zed.app · Code editor`, after the ★ if there is one), so that a copy installed without Homebrew is recognized. For a third-party tap, use the full name and `trusted: true`.
- Change the minimal setup: add or remove the ★. A section with no ★ is left out of it. Anything a ★ line needs, such as Go for the `go` lines, needs one as well.
- Add a step: add it to `ALL_STEPS` and `run_step` in `install.sh`. If it depends on a package, check `left_out <name>` first, so that it stays quiet when that package was not chosen.

## Check your work

```bash
test/run.sh
```

```bash
shellcheck -x -e SC2015,SC2016,SC2034,SC2317,SC2329 install.sh lib/*.sh test/run.sh
```

`test/run.sh` runs everything against a pretend Mac and installs nothing. `./install.sh --dry-run` is safe on a real one. Never run `./install.sh --yes` to test: it installs for real.

## Rules that are easy to break

- Bash 3.2 only (`/bin/bash` on macOS): no associative arrays, `mapfile` or `${var,,}`.
- This repo is public. Never commit secrets or anything personal: names, emails, employers, server or network names, private repos, home folder paths. They belong in `~/.zshrc.local`, `~/.npmrc` and `~/.gitconfig.local`. The only exception is the GitHub name in the install command.
- `install.sh` also runs straight from `curl`, with no files next to it. The block at its top has to work alone.
- `.gitconfig` is linked after the Homebrew steps, and GitHub URLs go over SSH only once SSH works. Otherwise Homebrew taps cannot be cloned on a new Mac.
- `XDG_CONFIG_HOME` is `~/.config` in both `install.sh` and `.zshrc`. `gh` and Homebrew's trust list depend on the two agreeing. Macs with an older `.zshrc` have these folders in the home folder, and `move_old_config` moves them.
- Homebrew ends the sudo session each time it runs. Installers that need a password go in `password.Brewfile`.
- `ghost-complete install` replaces a linked `.zshrc`. `install_ghost_complete_files` works around that.
