#!/bin/bash
# Runs install.sh against a pretend Mac: a temporary home folder and stand-ins
# for brew, mas, defaults and the rest. Installs nothing.
#
#   test/run.sh            run the tests
#   test/run.sh --shell    print the settings for trying the pretend Mac by hand

set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
FAKE=$(mktemp -d) FAKE=$(cd "$FAKE" && pwd -P)
[[ "${1:-}" == --shell ]] || trap 'rm -rf "$FAKE"' EXIT
mkdir -p "$FAKE"/{home,bin,avail,state,apps,prefix/opt/nvm}
: >"$FAKE/state/calls"

stub() { cat >"$FAKE/$1"; chmod +x "$FAKE/$1"; }

stub bin/brew <<'STUB'
#!/bin/bash
echo "brew $*" >>"$FAKE/state/calls"
[[ "$1" == install && " ${FAKE_SLOW_FOR:-} " == *" ${3##*/} "* ]] && { echo "==> Downloading $3"; sleep 0.4; echo "==> Pouring $3"; sleep 0.4; }
case "$1" in
  shellenv) echo "export HOMEBREW_PREFIX='$FAKE/prefix'" ;;
  list) cat "$FAKE/state/${2#--}" 2>/dev/null ;;
  install)
    name=${3##*/}
    if [[ " ${FAKE_FAIL:-} " == *" $name "* ]]; then echo "Error: $name: the download failed (404)" >&2; exit 1; fi
    echo "$name" >>"$FAKE/state/${2#--}"
    [[ "$name" == rust ]] && name=cargo
    [[ "$name" == nvm ]] && cp "$FAKE/avail/nvm.sh" "$FAKE/prefix/opt/nvm/nvm.sh"
    [[ -f "$FAKE/avail/$name" ]] && cp "$FAKE/avail/$name" "$FAKE/bin/$name"
    exit 0 ;;
esac
STUB
for tool in gh gum mas uv cargo go helm pyenv; do
  stub "avail/$tool" <<'STUB'
#!/bin/bash
me=$(basename "$0"); echo "$me $*" >>"$FAKE/state/calls"
case "$me $1" in
  'uv tool') if [[ "$2" == install ]]; then echo "$3 v1.0" >>"$FAKE/state/uv"; else cat "$FAKE/state/uv" 2>/dev/null; fi ;;
  'mas install') echo "$2" >>"$FAKE/state/mas" ;;
  'go install') p=${2%@latest}; [[ "$p" =~ /v[0-9]+$ ]] && p=${p%/*}; mkdir -p "$HOME/go/bin"; touch "$HOME/go/bin/${p##*/}"; chmod +x "$HOME/go/bin/${p##*/}" ;;
  'cargo install') mkdir -p "$HOME/.cargo/bin"; touch "$HOME/.cargo/bin/${!#}"; chmod +x "$HOME/.cargo/bin/${!#}" ;;
  'pyenv install') mkdir -p "$HOME/.pyenv/versions/$3" ;;
  'helm repo') if [[ "$2" == add ]]; then echo "$3 $4" >>"$FAKE/state/helm"; else cat "$FAKE/state/helm" 2>/dev/null; fi ;;
esac
STUB
done
stub avail/ghost-complete <<'STUB'
#!/bin/bash
mkdir -p "$HOME/.config/ghost-complete/shell"
echo '# init' >"$HOME/.config/ghost-complete/shell/init.zsh"
echo 'clobbered by ghost-complete' >"$HOME/.zshrc"
STUB
cat >"$FAKE/avail/nvm.sh" <<'STUB'
nvm() { echo "nvm $*" >>"$FAKE/state/calls"; [ "$1" = install ] && mkdir -p "$NVM_DIR/versions/node/v26.1.0"; return 0; }
npm() { echo "npm $*" >>"$FAKE/state/calls"
  if [ "$1" = install ]; then echo "$3" >>"$FAKE/state/npm"; else sed 's#^#/x/node_modules/#' "$FAKE/state/npm" 2>/dev/null; fi; }
STUB
stub bin/ssh <<'STUB'
#!/bin/bash
[[ -f "$FAKE/state/ssh-works" ]] && { echo "Hi you! You've successfully authenticated, but GitHub does not provide shell access." >&2; exit 1; }
echo 'git@github.com: Permission denied (publickey).' >&2; exit 255
STUB
stub bin/git <<'STUB'
#!/bin/bash
if [[ "$1" == clone ]]; then
  echo "git $*" >>"$FAKE/state/calls"; dest=${!#}; mkdir -p "$dest"
  [[ "$dest" == */.oh-my-zsh ]] && touch "$dest/oh-my-zsh.sh"
  [[ "$dest" == */.mac-setup ]] && cp -R "$FAKE_REPO/." "$dest"
  exit 0
fi
exec /usr/bin/git "$@"
STUB
stub bin/defaults <<'STUB'
#!/bin/bash
f="$FAKE/state/defaults-$2-$3"
case "$1" in
  read) cat "$f" 2>/dev/null ;;
  write) v=$5; [[ "$4" == -bool ]] && { [[ "$v" == true ]] && v=1 || v=0; }; echo "$v" >"$f" ;;
esac
STUB
for tool in killall osascript sudo ssh-add xcode-select; do printf '#!/bin/bash\nexit 0\n' | stub "bin/$tool"; done

export FAKE_REPO="$ROOT"
export FAKE HOME="$FAKE/home" PATH="$FAKE/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export MAC_SETUP_BREW="$FAKE/bin/brew" MAC_SETUP_APPS_DIR="$FAKE/apps" MAC_SETUP_FONTS_DIR="$FAKE/fonts" SHELL_SESSIONS_DISABLE=1
unset XDG_CONFIG_HOME NVM_DIR HOMEBREW_PREFIX

if [[ "${1:-}" == --shell ]]; then
  for v in FAKE HOME PATH MAC_SETUP_BREW MAC_SETUP_APPS_DIR MAC_SETUP_FONTS_DIR; do printf 'export %s=%q\n' "$v" "${!v}"; done
  exit 0
fi

PASS=0 FAILS=0
check() { # check <what> <command>...
  local what=$1; shift
  if "$@" >/dev/null 2>&1; then PASS=$(( PASS + 1 )); echo "  ok    $what"
  else FAILS=$(( FAILS + 1 )); echo "  FAIL  $what"; fi
}
not() { ! "$@"; }
equals() { [[ "$1" == "$2" ]]; }
setup() { "$ROOT/install.sh" "$@" >"$FAKE/out" 2>&1 </dev/null; }
called() { grep -Fq -- "$1" "$FAKE/state/calls"; }
listed() { cat "$ROOT"/packages/*.Brewfile | grep -cE "^$1 .*${2:-}"; } # listed <type> [★]
# Back to a Mac with nothing on it.
new_mac() {
  local f
  for f in "$FAKE"/avail/*; do rm -f "$FAKE/bin/${f##*/}"; done
  rm -rf "${FAKE:?}"/{home,state,apps,prefix}
  mkdir -p "$FAKE"/{home,state,apps,prefix/opt/nvm}
  : >"$FAKE/state/calls"
}
changes() { grep -cE '^(brew (install|tap|trust)|mas install|go install|npm install|cargo install|uv tool install|git clone|nvm install|pyenv install|helm repo add)' "$FAKE/state/calls"; }

echo 'A dry run'
before=$(find "$HOME" | sort)
setup --dry-run; rc=$?
check 'succeeds' equals "$rc" 0
check 'leaves the home folder alone' equals "$(find "$HOME" | sort)" "$before"
check 'installs nothing' equals "$(changes)" 0
check 'shows the real commands' grep -Fq 'brew install --formula ripgrep' "$FAKE/out"

echo 'The minimal setup'
setup --minimal --dry-run; rc=$?
check 'a dry run shows only the essentials' equals "$rc $(grep -c 'install --formula ripgrep' "$FAKE/out") $(grep -cE 'awscli|pyenv|App Store|★' "$FAKE/out") $(changes)" '0 1 0 0'
setup --minimal --yes; rc=$?
check 'succeeds, and skips nothing for lack of a tool' equals "$rc $(grep -c 'skipped:' "$FAKE/out")" '0 1'
check 'the one thing it skips is the GitHub sign-in' grep -q 'SSH to GitHub *skipped' "$FAKE/out"
check 'installs the essential formulas' equals "$(sort -u "$FAKE/state/formula" | wc -l | tr -d ' ')" "$(listed brew ★)"
check 'installs the essential casks' equals "$(wc -l <"$FAKE/state/cask" | tr -d ' ')" "$(listed cask ★)"
check 'installs the essential Go tools' equals "$(find "$HOME/go/bin" -type f | wc -l | tr -d ' ')" "$(listed go ★)"
check 'installs Node, and no Python through pyenv' equals "$(grep -c 'nvm install --lts' "$FAKE/state/calls") $(grep -c '^pyenv' "$FAKE/state/calls")" '1 0'
check 'installs nothing from the App Store' test ! -e "$FAKE/state/mas"
check 'sets up the shell and config files' equals "$(readlink "$HOME/.zshrc") $(ls "$HOME/.config/ghost-complete/shell")" "$ROOT/dotfiles/zshrc init.zsh"
: >"$FAKE/state/calls"
setup --minimal --yes; rc=$?
check 'changes nothing the second time' equals "$rc $(changes)" '0 0'
setup --minimal --yes --only apps,app-store; rc=$?
check 'works with --only' equals "$rc $(changes) $(grep -c 'App Store' "$FAKE/out")" '0 0 0'
setup --yes; rc=$?
check 'the full setup adds the rest later' equals "$rc $(sort -u "$FAKE/state/formula" | grep -vc '^mas$') $(wc -l <"$FAKE/state/cask" | tr -d ' ')" "0 $(listed brew) $(listed cask)"

echo 'A new Mac, with one download that fails'
new_mac
echo 'my old zshrc' >"$HOME/.zshrc"
FAKE_FAIL=figma setup --yes; rc=$?
check 'reports the failure in its exit code' equals "$rc" 1
check 'names what failed' grep -Eq '✗ figma +Developer apps' "$FAKE/out"
check 'installs every other cask' equals "$(wc -l <"$FAKE/state/cask" | tr -d ' ')" "$(( $(listed cask) - 1 ))"
check 'installs every formula' equals "$(sort -u "$FAKE/state/formula" | grep -vc '^mas$')" "$(listed brew)"
check 'installs every App Store app' equals "$(wc -l <"$FAKE/state/mas" | tr -d ' ')" "$(listed mas)"
check 'installs every Go tool' equals "$(find "$HOME/go/bin" -type f | wc -l | tr -d ' ')" "$(listed go)"
check 'installs the npm tools' equals "$(wc -l <"$FAKE/state/npm" | tr -d ' ')" "$(listed npm)"
check 'trusts third-party packages one by one' called 'brew trust --cask crmne/tap/zapfast'
check 'never trusts a whole tap' not called 'brew trust --tap'
check 'uses the right address for the outl tap' called 'brew tap outlmd/outl https://github.com/outlmd/outl'
check 'installs Node' called 'nvm install --lts'
check 'links .zshrc into the repo' equals "$(readlink "$HOME/.zshrc")" "$ROOT/dotfiles/zshrc"
check 'keeps the old .zshrc' grep -rq 'my old zshrc' "$HOME/.mac-setup-backups"
check 'does not let ghost-complete replace .zshrc' not grep -q clobbered "$HOME/.zshrc"
check 'installs the ghost-complete files' test -f "$HOME/.config/ghost-complete/shell/init.zsh"
check 'does not force SSH while SSH does not work' not grep -q insteadOf "$HOME/.gitconfig.local"
check 'signs git in through gh instead' grep -q 'gh auth git-credential' "$HOME/.gitconfig.local"
check 'changes macOS preferences' equals "$(cat "$FAKE/state/defaults-com.apple.dock-tilesize")" 78

echo 'Running it again'
: >"$FAKE/state/calls"
while IFS= read -r app; do mkdir -p "$FAKE/apps/$app.app"; done < <(sed -nE 's/^mas "([^"]+)".*/\1/p' "$ROOT/packages/app-store.Brewfile")
touch "$FAKE/state/ssh-works"
setup --yes; rc=$?
check 'succeeds' equals "$rc" 0
check 'installs only what failed before' equals "$(changes) $(grep -c 'install --cask figma' "$FAKE/state/calls")" '1 1'
check 'moves GitHub to SSH once it works' equals "$(/usr/bin/git config --global --includes 'url.ssh://git@github.com/.insteadOf')" 'https://github.com/'

echo 'And once more'
: >"$FAKE/state/calls"
setup --yes; rc=$?
check 'succeeds and changes nothing' equals "$rc $(changes)" '0 0'

echo 'A Mac that keeps tool settings in the home folder'
export HOME="$FAKE/old-home"
mkdir -p "$HOME"/{gh,nvim,helm,opencode,containers/podman/machine/libkrun,.config/opencode}
echo 'export XDG_CONFIG_HOME="$HOME"' >"$HOME/.zshrc"
echo login >"$HOME/gh/hosts.yml"; echo mine >"$HOME/nvim/init.lua"; echo chart >"$HOME/helm/Chart.yaml"
echo used >"$HOME/opencode/service.json"; echo unused >"$HOME/.config/opencode/service.json"; echo only-here >"$HOME/.config/opencode/opencode.jsonc"
echo '{}' >"$HOME/containers/podman-connections.json"
echo "{\"Source\":\"$HOME/containers\",\"Image\":\"$HOME/.local/share/containers/x\"}" >"$HOME/containers/podman/machine/libkrun/m.json"
before=$(find "$HOME" | sort)
XDG_CONFIG_HOME="$HOME" setup --dry-run --only dotfiles
check 'a dry run shows the move and leaves it alone' equals "$(grep -c 'move to ~/.config/gh' "$FAKE/out") $(find "$HOME" | sort)" "1 $before"
XDG_CONFIG_HOME="$HOME" setup --yes --only cli
check 'nothing moves without the config files step' test -f "$HOME/gh/hosts.yml"
XDG_CONFIG_HOME="$HOME" setup --yes --only dotfiles; rc=$?
check 'succeeds' equals "$rc" 0
check 'moves the GitHub sign-in' equals "$(cat "$HOME/.config/gh/hosts.yml"; ls -d "$HOME/gh" 2>/dev/null)" login
check 'leaves a project with the same name alone' test -f "$HOME/helm/Chart.yaml"
check 'keeps the settings the terminal used' equals "$(cat "$HOME/.config/opencode/service.json")" used
check 'keeps settings that were only in ~/.config' test -f "$HOME/.config/opencode/opencode.jsonc"
check 'backs up both when there were two' equals "$(cat "$HOME"/.mac-setup-backups/*/opencode/service.json "$HOME"/.mac-setup-backups/*/.config/opencode/service.json | paste -sd' ' -)" 'used unused'
check 'links Neovim and backs up the old config' equals "$(readlink "$HOME/.config/nvim") $(cat "$HOME"/.mac-setup-backups/*/.config/nvim/init.lua)" "$ROOT/dotfiles/nvim mine"
check 'updates the path podman stored, and only that' equals "$(cat "$HOME/.config/containers/podman/machine/libkrun/m.json")" "{\"Source\":\"$HOME/.config/containers\",\"Image\":\"$HOME/.local/share/containers/x\"}"

echo 'The one-line command'
export HOME="$FAKE/new-home"; mkdir -p "$HOME"
/bin/bash -c "$(cat "$ROOT/install.sh")" install.sh --list >"$FAKE/out" 2>&1 </dev/null; rc=$?
check 'downloads the repo and runs it' equals "$rc $(grep -c '^app-store' "$FAKE/out")" '0 1'
check 'from the public address' called "git clone https://github.com/susyabashti/mac-setup.git $HOME/.mac-setup"

echo 'Nothing personal'
check 'no email addresses, home folders or private servers' not grep -rnIE '/Users/[a-z]|C:.{1,2}Users|[A-Za-z0-9._%+-]+@(gmail|icloud|outlook|hotmail|yahoo|proton)|https?://([a-z0-9-]+|[0-9.]+):[0-9]+' "$ROOT/dotfiles" "$ROOT/packages" "$ROOT/lib" "$ROOT/install.sh" "$ROOT/README.md" "$ROOT/docs"

echo 'Wrong usage'
setup --only nope; check 'an unknown step exits with 2' equals "$?" 2
setup; check 'no terminal and no --yes exits with 2' equals "$?" 2

echo
echo "$PASS passed, $FAILS failed"
if (( FAILS )); then echo "--- last output"; tail -n 40 "$FAKE/out"; exit 1; fi
