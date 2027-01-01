# shellcheck shell=bash
# The parts of the setup that are more than a list of packages.

BACKUP_ROOT="$HOME/.mac-setup-backups"

# ---------------------------------------------------------------- basics ----

load_brew() {
  local b
  # The tests set MAC_SETUP_BREW to a stand-in.
  for b in ${MAC_SETUP_BREW:-/opt/homebrew/bin/brew /usr/local/bin/brew}; do
    if [[ -x "$b" ]]; then eval "$("$b" shellenv bash)"; return 0; fi
  done
  have brew
}

# nvm is a shell function and does not survive `set -u`.
load_node() {
  export NVM_DIR="$HOME/.nvm"
  local script="${HOMEBREW_PREFIX:-/opt/homebrew}/opt/nvm/nvm.sh"
  if [[ -s "$script" && -d "$NVM_DIR/versions/node" ]]; then
    set +u
    # shellcheck disable=SC1090
    . "$script" >/dev/null 2>&1
    set -u
  fi
  have npm
}

prerequisites() {
  local tool
  if ! load_brew; then
    heading 'Homebrew is not installed yet'
    note 'It installs nearly everything else, along with Apple'"'"'s command line tools.'
    note 'Its own installer explains each step and asks for your Mac password.'
    echo
    confirm 'Install Homebrew now?' || { say 'Nothing was changed.'; exit 0; }
    if ! /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" || ! load_brew; then
      fail Homebrew 'could not be installed; see the messages above'
      exit 1
    fi
  fi
  for tool in gum gh; do
    have "$tool" || run_task "$tool" 'needed by this installer' brew install --formula "$tool" || true
  done
}

# ---------------------------------------------------------------- GitHub ----

# says <pattern> <command>...   Does the command print this? Its exit code is
# ignored on purpose: `ssh -T git@github.com` exits 1 even when it succeeds.
says() {
  local pattern=$1 out; shift
  out=$("$@" 2>&1)
  grep -q -- "$pattern" <<<"$out"
}

github_ssh_works() {
  says 'successfully authenticated' ssh -T -o BatchMode=yes -o ConnectTimeout=8 git@github.com </dev/null
}

trust_github_host() {
  mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"
  ssh-keygen -F github.com >/dev/null 2>&1 && return 0
  # Taken from GitHub's API over HTTPS rather than from whoever answers on port 22.
  gh api meta --jq '.ssh_keys[] | "github.com " + .' >>"$HOME/.ssh/known_hosts"
}

step_github() {
  local key="$HOME/.ssh/id_ed25519"
  if github_ssh_works; then ok 'SSH to GitHub' 'already works'; return 0; fi
  if (( DRY_RUN )); then
    line '+' "$ACCENT" 'GitHub sign-in' 'gh auth login (in your browser), if needed'
    [[ -f "$key" ]] || line '+' "$ACCENT" 'SSH key' "ssh-keygen -t ed25519 -f $key"
    line '+' "$ACCENT" 'Add key to GitHub' "gh ssh-key add $key.pub"
    return 0
  fi
  if (( ASSUME_YES )) || (( ! INTERACTIVE )); then
    warn 'SSH to GitHub' 'skipped: signing in needs you. Run: ./install.sh --only github,dotfiles'
    return 0
  fi

  note 'Each Mac gets its own SSH key. The private half never leaves this Mac.'
  note 'Without it, git uses your GitHub sign-in over HTTPS, which also works.'
  echo
  confirm 'Set up an SSH key for GitHub?' || { skip 'SSH key' 'skipped; git will use HTTPS'; return 0; }

  if ! gh auth status -h github.com >/dev/null 2>&1; then
    gh auth login -h github.com -p https -w -s admin:public_key || { fail 'GitHub sign-in' 'did not finish'; return 1; }
  elif ! says 'admin:public_key' gh auth status -h github.com; then
    note 'GitHub needs your approval before this Mac can add a key.'
    gh auth refresh -h github.com -s admin:public_key || { fail 'GitHub permission' 'was not granted'; return 1; }
  fi

  if [[ -f "$key" ]]; then
    ok 'SSH key' 'using the one already on this Mac'
  else
    note 'Choose a passphrase for the key. macOS can remember it in your keychain.'
    mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"
    ssh-keygen -t ed25519 -f "$key" -C "$(whoami)@$(scutil --get LocalHostName 2>/dev/null || hostname -s)" ||
      { fail 'SSH key' 'was not created'; return 1; }
  fi
  if [[ ! -e "$HOME/.ssh/config" ]]; then
    printf 'Host *\n  AddKeysToAgent yes\n  UseKeychain yes\n  IdentityFile ~/.ssh/id_ed25519\n' >"$HOME/.ssh/config"
    chmod 600 "$HOME/.ssh/config"
  fi
  ssh-add --apple-use-keychain "$key" || warn 'Keychain' 'the key was not added; ssh will ask for its passphrase'

  trust_github_host || warn 'GitHub host key' 'could not be fetched; ssh will ask you to confirm it'
  gh ssh-key add "$key.pub" --title "$(scutil --get ComputerName 2>/dev/null || hostname -s)" >/dev/null ||
    { fail 'Add key to GitHub' 'GitHub did not accept it'; return 1; }
  if github_ssh_works; then ok 'SSH to GitHub' 'works'; else fail 'SSH to GitHub' 'the key was added, but signing in with it failed'; return 1; fi
}

# ----------------------------------------------------------------- shell ----

clone() { git clone --depth 1 "https://github.com/$1" "$2"; }

# `ghost-complete install` rewrites ~/.zshrc and would replace our link with a
# plain file. The .zshrc here already loads it, so only the support files are
# needed: let it install into a temporary home and move them over.
install_ghost_complete_files() {
  local tmp rc
  tmp=$(mktemp -d) || return 1
  touch "$tmp/.zshrc"
  HOME="$tmp" ghost-complete install && mkdir -p "$HOME/.config" &&
    mv "$tmp/.config/ghost-complete" "$HOME/.config/ghost-complete"
  rc=$?
  rm -rf "$tmp"
  return "$rc"
}

# item <label> <detail> <already done? command> -- <command>...
item() {
  local label=$1 detail=$2 check=$3; shift 4
  if eval "$check"; then skip "$label" 'already set up'; return 0; fi
  if (( DRY_RUN )); then line '+' "$ACCENT" "$label" "$*"; return 0; fi
  if run_task "$label" "$detail" "$@"; then N_INSTALLED=$(( N_INSTALLED + 1 )); else FAILED+=("$CURRENT_STEP"$'\t'); fi
}

step_shell() {
  # shellcheck disable=SC2034  # used by the checks below, through eval
  local omz="$HOME/.oh-my-zsh" plugins="$HOME/.oh-my-zsh/custom/plugins"
  item 'Oh My Zsh' 'zsh framework, gianu theme' '[[ -f "$omz/oh-my-zsh.sh" ]]' -- clone ohmyzsh/ohmyzsh "$omz"
  # The plugins live inside that folder. Cloning them without it would create the
  # folder and stop Oh My Zsh from installing on the next run.
  if [[ -f "$omz/oh-my-zsh.sh" ]] || (( DRY_RUN )); then
    item 'zsh-autosuggestions' 'suggests commands as you type' '[[ -d "$plugins/zsh-autosuggestions" ]]' \
      -- clone zsh-users/zsh-autosuggestions "$plugins/zsh-autosuggestions"
    item 'zsh-syntax-highlighting' 'colors commands as you type' '[[ -d "$plugins/zsh-syntax-highlighting" ]]' \
      -- clone zsh-users/zsh-syntax-highlighting "$plugins/zsh-syntax-highlighting"
  fi
  if ! left_out ghost-complete && { have ghost-complete || (( DRY_RUN )); }; then
    item 'ghost-complete' 'autocomplete popup files' '[[ -f "$HOME/.config/ghost-complete/shell/init.zsh" ]]' \
      -- install_ghost_complete_files
  fi
}

# -------------------------------------------------------------- runtimes ----

PYENV_PYTHON=3.10.12

install_node() {
  set +u
  export NVM_DIR="$HOME/.nvm"; mkdir -p "$NVM_DIR"
  # shellcheck disable=SC1091
  . "$HOMEBREW_PREFIX/opt/nvm/nvm.sh"
  nvm install --lts && nvm alias default 'lts/*'
}

step_runtimes() {
  if left_out nvm; then :
  elif [[ -s "${HOMEBREW_PREFIX:-/opt/homebrew}/opt/nvm/nvm.sh" ]] || (( DRY_RUN )); then
    item 'Node' 'newest LTS, through nvm' 'ls -d "$HOME"/.nvm/versions/node/v* >/dev/null 2>&1' -- install_node
    load_node
  else
    warn Node 'skipped: nvm is not installed'
  fi
  if left_out pyenv; then :
  elif have pyenv || (( DRY_RUN )); then
    item "Python $PYENV_PYTHON" 'through pyenv; compiles for a few minutes' '[[ -d "$HOME/.pyenv/versions/$PYENV_PYTHON" ]]' \
      -- pyenv install --skip-existing "$PYENV_PYTHON"
  else
    warn "Python $PYENV_PYTHON" 'skipped: pyenv is not installed'
  fi
  if [[ -n "$GOPRIVATE" ]] && { have go || (( DRY_RUN )); }; then
    item 'Go private modules' 'fetches your own repos directly' '[[ "$(go env GOPRIVATE 2>/dev/null)" == "$GOPRIVATE" && -f "$(go env GOENV)" ]]' \
      -- go env -w "GOPRIVATE=$GOPRIVATE"
  fi
  if have helm && ! left_out helm; then
    item 'Helm: traefik' 'chart repository' 'says ^traefik helm repo list' \
      -- helm repo add traefik https://traefik.github.io/charts
    item 'Helm: prometheus' 'chart repository' 'says ^prometheus-community helm repo list' \
      -- helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
  fi
}

# -------------------------------------------------------------- dotfiles ----

trim() { local s=$1; s="${s#"${s%%[![:space:]]*}"}"; echo "${s%"${s##*[![:space:]]}"}"; }

# each_dotfile <function>   Calls it with: source, destination, link|copy.
each_dotfile() {
  local src dest mode
  while IFS='|' read -r src dest mode; do
    src=$(trim "$src"); [[ -z "$src" || "$src" == \#* ]] && continue
    dest=$(trim "$dest"); mode=$(trim "$mode")
    "$1" "$ROOT/dotfiles/$src" "$HOME/${dest#\~/}" "$mode"
  done <"$ROOT/dotfiles/links.conf"
}

# Prints: done, new, kept (a copy the user already has) or replace.
dotfile_state() {
  local src=$1 dest=$2 mode=$3
  if [[ "$(readlink "$dest" 2>/dev/null)" == "$src" ]]; then echo 'done'
  elif [[ ! -e "$dest" && ! -L "$dest" ]]; then echo new
  elif [[ "$mode" == copy ]]; then echo kept
  else echo replace; fi
}

tilde() { echo "${1/#$HOME/~}"; }

DOTFILES_REPLACE=1   # 0 keeps files that are already on this Mac
collect_replace() {
  local dest=$2 old="$HOME/${2#"$XDG_CONFIG_HOME"/}"
  [[ ! -e "$dest" && -e "$old" ]] && dest=$old   # it is about to move: see move_old_config
  [[ "$(dotfile_state "$1" "$dest" "$3")" == replace ]] || return 0
  made_by_gh "$dest" && return 0
  REPLACE+=("$dest") REPLACE_SRC+=("$1")
}

# `gh auth login` creates a ~/.gitconfig that holds nothing but its own sign-in.
# Nobody should have to answer a question about a file they never wrote.
made_by_gh() {
  [[ "$1" == "$HOME/.gitconfig" ]] && ! git config --file "$1" --name-only --list | grep -v '^credential\.' >/dev/null
}

ask_dotfiles() {
  local i choice
  REPLACE=() REPLACE_SRC=()
  each_dotfile collect_replace
  (( ${#REPLACE[@]} )) || return 0
  heading 'Some config files already exist on this Mac'
  for i in "${REPLACE[@]}"; do say "${YELLOW}~${RESET} $(tilde "$i")"; done
  echo
  while :; do
    choice=$(pick_one 'What should happen to them?' \
      'Back them up, then use the ones from the repo::replace' \
      'Show me the differences first::diff' \
      'Keep mine::keep') || on_interrupt
    case "$choice" in
      diff)
        for (( i = 0; i < ${#REPLACE[@]}; i++ )); do
          git --no-pager diff --no-index --color=always -- "${REPLACE[i]}" "${REPLACE_SRC[i]}"
        done | less -R ;;
      keep) DOTFILES_REPLACE=0; skip 'Existing files' 'yours stay as they are'; return 0 ;;
      *) DOTFILES_REPLACE=1; ok 'Existing files' "will be moved to $(tilde "$BACKUP_ROOT")"; return 0 ;;
    esac
  done
}

place_dotfile() {
  local src=$1 dest=$2 mode=$3 state name backup label=${1#"$ROOT/dotfiles/"}
  state=$(dotfile_state "$@"); name=$(tilde "$dest")
  case "$state" in
    'done') skip "$label" "$name"; return 0 ;;
    kept) skip "$label" "kept yours: $name"; return 0 ;;
    replace) (( DOTFILES_REPLACE )) || { skip "$label" "kept yours: $name"; return 0; } ;;
  esac
  if (( DRY_RUN )); then
    line '+' "$ACCENT" "$label" "$mode to $name$([[ $state == replace ]] && echo ' (yours is backed up)')"
    return 0
  fi
  if [[ "$state" == replace ]]; then
    backup="$BACKUP_ROOT/$STAMP/${dest#"$HOME"/}"
    if ! { mkdir -p "$(dirname "$backup")" && mv "$dest" "$backup"; }; then
      fail "$label" 'could not be backed up, so it was left alone'; FAILED+=($'dotfiles\t'); return 0
    fi
    BACKED_UP=1
  fi
  mkdir -p "$(dirname "$dest")"
  if [[ "$mode" == link ]]; then ln -s "$src" "$dest"; else cp "$src" "$dest"; fi &&
    ok "$label" "$name$([[ $state == replace ]] && echo ' (yours is backed up)')" ||
    { fail "$label" "could not be written to $name"; FAILED+=($'dotfiles\t'); }
}

# An older .zshrc set XDG_CONFIG_HOME to the home folder, so these tools kept
# their settings in ~/gh, ~/nvim and so on. Each path here is something only the
# tool itself makes, so a project of yours called ~/helm is left alone.
OLD_CONFIG=(
  gh/hosts.yml nvim/init.lua k9s/config.yaml helm/repositories.yaml homebrew/trust.json
  containers/podman-connections.json cursor/cli-config.json opencode/service.json outl/actor
  stripe/config.toml dlv/config.yml croc/version-check.json swiftpm/configuration
  cloudflare/dev-registry configstore
)
old_config() {
  local path
  for path in "${OLD_CONFIG[@]}"; do [[ -e "$HOME/$path" ]] && echo "${path%%/*}"; done
}

# If you keep your own .zshrc, it decides where these folders are.
gets_our_zshrc() {
  selected dotfiles || return 1
  (( DOTFILES_REPLACE )) || [[ "$(dotfile_state "$ROOT/dotfiles/zshrc" "$HOME/.zshrc" link)" != replace ]]
}

show_old_config() {
  local names; names=$(old_config | sed 's#^#~/#' | paste -sd' ' -)
  [[ -n "$names" ]] && gets_our_zshrc || return 0
  heading 'Config folders that move into ~/.config'
  fold -s -w "$(( $(columns) - 6 ))" <<<"$names" | sed "s/^/  $YELLOW/; s/\$/$RESET/"
  note 'An older .zshrc kept them in your home folder. Terminals that are already open'
  note 'will not find them there anymore, so close those afterwards.'
}

move_old_config() {
  local name old new file backup="$BACKUP_ROOT/$STAMP"
  [[ -n "$(old_config)" ]] || return 0
  heading 'Config folders that move into ~/.config'
  while IFS= read -r name; do
    old="$HOME/$name" new="$XDG_CONFIG_HOME/$name"
    if (( DRY_RUN )); then line '+' "$ACCENT" "$(tilde "$old")" "move to ~/.config/$name"; continue; fi
    if [[ ! -e "$new" && ! -L "$new" ]]; then
      mkdir -p "$XDG_CONFIG_HOME" && mv "$old" "$new" && ok "$(tilde "$old")" "moved to ~/.config/$name"
    else
      # Your terminal used the one in the home folder, so its files win.
      mkdir -p "$backup/.config" && cp -Rp "$new" "$backup/.config/$name" && ditto "$old" "$new" &&
        mv "$old" "$backup/$name" && BACKED_UP=1 && ok "$(tilde "$old")" "merged into ~/.config/$name (both are backed up)"
    fi || { fail "$(tilde "$old")" 'could not be moved'; FAILED+=($'dotfiles\t'); }
  done < <(old_config)
  # Podman's Linux machine mounts this folder by its full path.
  for file in "$XDG_CONFIG_HOME"/containers/podman/machine/*/*.json; do
    [[ -f "$file" ]] && (( ! DRY_RUN )) && sed -i '' "s#\"$HOME/containers\"#\"$XDG_CONFIG_HOME/containers\"#g" "$file"
  done
  return 0
}

# Runs before the first step, because gh, brew and helm read these folders.
use_config_home() {
  if gets_our_zshrc; then
    move_old_config
    (( DRY_RUN )) || return 0
  fi
  [[ "$SHELL_CONFIG_HOME" == "$HOME" ]] && export XDG_CONFIG_HOME="$HOME"
  return 0
}

GIT_NAME='' GIT_EMAIL=''
ask_git_identity() {
  # Suggests what git already uses, or else the name on this Mac's account.
  GIT_NAME=$(git config --global user.name || id -F 2>/dev/null)
  GIT_EMAIL=$(git config --global user.email)
  (( DRY_RUN || ASSUME_YES )) && return 0
  heading 'Git'
  GIT_NAME=$(ask 'Your name, for git commits' "$GIT_NAME") || on_interrupt
  GIT_EMAIL=$(ask 'Your email, for git commits' "$GIT_EMAIL") || on_interrupt
  ok 'Commits will be from' "$GIT_NAME <$GIT_EMAIL>"
}

write_git_local() {
  local file="$HOME/.gitconfig.local"
  [[ -n "$GIT_NAME" ]] && git config --file "$file" user.name "$GIT_NAME"
  [[ -n "$GIT_EMAIL" ]] && git config --file "$file" user.email "$GIT_EMAIL"
  # Sending every GitHub URL over SSH only makes sense once SSH works. Before
  # that it would break every clone, including Homebrew's.
  if github_ssh_works; then
    git config --file "$file" 'url.ssh://git@github.com/.insteadOf' 'https://github.com/'
    ok '.gitconfig.local' 'name, email, GitHub over SSH'
  else
    git config --file "$file" 'credential.https://github.com.helper' "!$(command -v gh || echo gh) auth git-credential"
    ok '.gitconfig.local' 'name, email, GitHub over HTTPS'
  fi
}

step_dotfiles() {
  # Before linking .gitconfig, so git never runs without your name and sign-in.
  if (( DRY_RUN )); then line '+' "$ACCENT" '.gitconfig.local' 'your name, email and GitHub sign-in method'; else write_git_local; fi
  each_dotfile place_dotfile
}

# ----------------------------------------------------------------- macOS ----

# each_default <function>   Calls it with: domain, key, type, value, description.
each_default() {
  local domain key type value desc
  while IFS='|' read -r domain key type value desc; do
    domain=$(trim "$domain"); [[ -z "$domain" || "$domain" == \#* ]] && continue
    "$1" "$domain" "$(trim "$key")" "$(trim "$type")" "$(trim "$value")" "$(trim "$desc")"
  done <"$ROOT/macos/defaults.conf"
}

current_default() { # domain key type
  local v; v=$(defaults read "$1" "$2" 2>/dev/null) || { echo 'not set'; return; }
  if [[ "$3" == bool ]]; then [[ "$v" == 1 ]] && v=true || v=false; fi
  echo "$v"
}

show_default() {
  local now; now=$(current_default "$1" "$2" "$3")
  [[ "$now" == "$4" ]] && return 0
  PENDING_DEFAULTS=$(( PENDING_DEFAULTS + 1 ))
  printf '  %s~%s %-48s %s%s → %s%s\n' "$YELLOW" "$RESET" "$5" "$DIM" "$now" "$4" "$RESET"
}

apply_default() {
  local now; now=$(current_default "$1" "$2" "$3")
  if [[ "$now" == "$4" ]]; then return 0; fi
  if (( DRY_RUN )); then line '+' "$ACCENT" "$2" "$5 ($now → $4)"; return 0; fi
  printf '%s %s: %s -> %s\n' "$1" "$2" "$now" "$4" >>"$LOG_DIR/macos-previous-values.log"
  if defaults write "$1" "$2" "-$3" "$4"; then ok "$2" "$5 ($now → $4)"; CHANGED_DEFAULTS=1
  else fail "$2" 'could not be changed'; FAILED+=($'macos\t'); fi
}

APPLY_DEFAULTS=1
ask_macos() {
  heading 'macOS preferences that would change'
  PENDING_DEFAULTS=0
  each_default show_default
  if (( ! PENDING_DEFAULTS )); then note 'None. They already match.'; return 0; fi
  echo
  if confirm 'Change these?'; then APPLY_DEFAULTS=1; ok 'Preferences' 'will be changed'
  else APPLY_DEFAULTS=0; skip 'Preferences' 'stay as they are'; fi
}

step_macos() {
  CHANGED_DEFAULTS=0
  (( APPLY_DEFAULTS )) || { skip 'macOS preferences' 'left as they are'; return 0; }
  PENDING_DEFAULTS=0; each_default show_default >/dev/null
  (( PENDING_DEFAULTS )) || { skip 'macOS preferences' 'already match'; return 0; }
  each_default apply_default
  (( CHANGED_DEFAULTS )) && killall Dock 2>/dev/null
  return 0
}

# ------------------------------------------------------------- App Store ----

# mas needs root for every app and reuses a sudo session if there is one, so ask
# for the password once and keep the session alive. This cannot work for the
# Homebrew steps, because Homebrew ends the session each time it runs.
step_app_store() {
  local mode='' keeper=''
  if (( ! DRY_RUN )); then
    have mas || run_task mas 'installs App Store apps' brew install --formula mas || true
    osascript -e 'display notification "App Store apps are next and need your password." with title "mac-setup"' >/dev/null 2>&1
    count_missing app-store
    if (( INTERACTIVE && N_MISSING )) && have mas; then
      note 'The App Store tool installs apps as root, so it needs your Mac password once.'
      if sudo -v; then
        ( while sleep 50 && kill -0 $$ 2>/dev/null; do sudo -n -v; done ) >/dev/null 2>&1 &
        keeper=$!
      else
        mode='tty'
      fi
      echo
    fi
  fi
  install_list app-store "$mode"
  if [[ -n "$keeper" ]]; then kill "$keeper" 2>/dev/null; sudo -k; fi
}
