# mac-setup

Sets up a new Mac with one command: apps, command-line tools, languages, shell, editors and settings.

![The plan, shown before anything is installed](docs/plan.svg)

## Set up a new Mac

Sign in to the App Store, open Terminal, and paste this:

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/susyabashti/mac-setup/main/install.sh)"
```

It downloads the repo to `~/.mac-setup` and starts the installer. On a Mac without git, it installs Homebrew first.

This is one person's setup. To make your own, fork it, change the lists, and put your GitHub name in the command above and in `install.sh`.

The installer asks its questions first, shows the plan, and waits for your OK. Installers that need your password go first. After that you can walk away until the App Store apps at the end, which need it once more.

If something fails, it carries on, tells you what failed, and offers to try again. You can stop with Ctrl-C and run it again at any time: whatever is already there is skipped.

![Installing](docs/running.svg)

## Run it again

```bash
~/.mac-setup/install.sh
```

| Option | What it does |
| --- | --- |
| `--dry-run` | Shows the exact commands and changes nothing |
| `--only cli,shell` | Runs only those steps |
| `--list` | Lists the steps |
| `--yes` | Takes the default answer to every question |

To bring a Mac up to date with the repo:

```bash
git -C ~/.mac-setup pull && ~/.mac-setup/install.sh
```

## Change what gets installed

Add or remove a line in [`packages/`](packages). They are ordinary Brewfiles:

```ruby
brew "ripgrep"  # Fast recursive search
cask "zed"      # Zed.app · Code editor
```

Config files live in [`dotfiles/`](dotfiles). Most are linked into place, so editing `~/.zshrc` edits the repo. Commit and push to share the change with your other Macs. macOS preferences are in [`macos/defaults.conf`](macos/defaults.conf).

Keep secrets, personal aliases and settings for a single Mac in `~/.zshrc.local`. It loads last and is not in the repo.

Tools keep their settings in `~/.config`. If a Mac still has them in the home folder (`~/gh`, `~/nvim`, `~/k9s`), the installer moves them.

Your old config files are moved to `~/.mac-setup-backups`, and logs are in `~/Library/Logs/mac-setup`.

## What it leaves out

**Secrets and personal settings.** SSH keys, tokens, sign-ins, private servers and your git name and email are never in the repo. Each Mac gets its own SSH key for GitHub, and the installer asks for your name and email.

**Settings that apps write to.** Zed and VS Code settings are copied once instead of linked, so servers and accounts you add later stay on that Mac.

**Apps without a Homebrew package.** Those need a manual download.
