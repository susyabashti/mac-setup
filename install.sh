#!/bin/bash
# Sets up a Mac like the main one. Safe to run again at any time: it checks
# what is there first and only does what is missing.
#
# Runs on the bash 3.2 that ships with macOS, so no associative arrays,
# ${var,,} or mapfile.

set -uo pipefail

# Started with the one-line command from the README, so there is no repo yet.
# Download it, then carry on with that copy.
if [[ -z "${BASH_SOURCE[0]:-}" ]]; then
  repo="$HOME/.mac-setup"
  if ! xcode-select -p >/dev/null 2>&1; then
    echo 'This Mac has no git yet. Homebrew brings it, so that goes first.'
    /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" || exit 1
  fi
  if [[ -d "$repo/.git" ]]; then git -C "$repo" pull --ff-only
  else git clone https://github.com/susyabashti/mac-setup.git "$repo"; fi || exit 1
  exec "$repo/install.sh" "$@"
fi

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
STAMP=$(date +%Y-%m-%d_%H%M%S)
LOG_DIR="$HOME/Library/Logs/mac-setup/$STAMP"
# The tests point these elsewhere.
APPS_DIR=${MAC_SETUP_APPS_DIR:-/Applications} FONTS_DIR=${MAC_SETUP_FONTS_DIR:-/Library/Fonts}

ASSUME_YES=0 DRY_RUN=0 MINIMAL=0 ONLY='' N_INSTALLED=0 BACKED_UP=0
# Roughly what each setup takes up, in GB. Xcode is most of the full one.
FULL_GB=80 MINIMAL_GB=10

# The same value .zshrc sets. gh, Homebrew, k9s and helm all keep settings
# here, so the installer and your shell have to agree on it. An older .zshrc set
# it to the home folder: see use_config_home.
SHELL_CONFIG_HOME=${XDG_CONFIG_HOME:-}
export XDG_CONFIG_HOME="$HOME/.config"
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ENV_HINTS=1 HOMEBREW_NO_ASK=1 HOMEBREW_NO_ANALYTICS=1
# Go fetches private modules of whoever owns this copy of the repo directly.
OWNER=$(git -C "$ROOT" remote get-url origin 2>/dev/null | sed -nE 's#.*github\.com[:/]([^/]+)/.*#\1#p')
export GOPRIVATE="${OWNER:+github.com/$OWNER/*}" GIT_TERMINAL_PROMPT=0
export PATH="$PATH:$HOME/go/bin:$HOME/.local/bin"

# name | title | what it covers, in the order they run. Steps that need you come
# first, and dotfiles come after the packages: .gitconfig changes how git
# reaches GitHub, which Homebrew depends on.
ALL_STEPS=(
  'github|GitHub|SSH key for this Mac'
  'password|Installers that need your password|Java 17, Zoom, VNC Viewer'
  'cli|Command-line tools|gh, ripgrep, bat, neovim, just…'
  'languages|Languages|Go, Rust, Python, Bun, Deno, Zig, Elixir, Ruby, nvm…'
  'cloud|Containers and cloud|OrbStack, kubectl, k9s, Helm, AWS, Supabase…'
  'ai|AI tools|Claude, Codex, ChatGPT, Antigravity, Grok, OpenCode…'
  'dev-apps|Developer apps|Ghostty, Zed, Android Studio, Figma…'
  'apps|Everyday apps|Obsidian, Maccy, IINA, Discord, Steam…'
  'shell|Shell|Oh My Zsh, its plugins, ghost-complete'
  'runtimes|Runtimes|Node LTS, Python 3.10, Helm repos'
  'dotfiles|Config files|zsh, git, Ghostty, Zed, Neovim, k9s…'
  'tools|Go, Python and Node tools|gopls, delve, goreleaser, lighthouse…'
  'macos|macOS preferences|Dock, dark mode, mouse speed'
  'app-store|App Store|Tailscale, Telegram, Keynote, Xcode…'
)

for file in ui packages steps; do
  # shellcheck source=/dev/null
  . "$ROOT/lib/$file.sh"
done

usage() {
  cat <<USAGE
Usage: ./install.sh [options]

  With no options it asks what to install and shows the plan before it starts.

  --minimal        Install only the essentials: the lines marked ★ in packages/
  --dry-run        Show the exact commands that would run, and change nothing
  --only a,b       Run only these steps
  --yes            Take the default answer to every question
  --list           List the steps
  --help           Show this help

Exit codes: 0 all good, 1 something failed, 2 wrong usage, 130 stopped by you.
USAGE
}

step_field() { # step_field <name> <2 for title, 3 for summary>
  local s
  for s in "${ALL_STEPS[@]}"; do
    [[ "${s%%|*}" == "$1" ]] && { cut -d'|' -f"$2" <<<"$s"; return 0; }
  done
  return 1
}
has_list() { [[ -f "$ROOT/packages/$1.Brewfile" ]]; }

on_interrupt() {
  trap - INT TERM
  [[ -n "$CHILD" ]] && kill "$CHILD" 2>/dev/null
  normal_keys
  (( INTERACTIVE )) && printf '\r\033[K\033[?25h'
  echo
  say 'Stopped. Run ./install.sh again to continue; finished items are skipped.'
  exit 130
}

welcome() {
  local model chip free
  model=$(system_profiler SPHardwareDataType 2>/dev/null | sed -n 's/.*Model Name: //p')
  chip=$(sysctl -n machdep.cpu.brand_string 2>/dev/null)
  free=$(df -g "$HOME" | awk 'NR==2 {print $4}')
  printf '%smac-setup%s\n%s%s · %s · macOS %s\n%s GB free%s\n' "$BOLD$ACCENT" "$RESET" \
    "$DIM" "${model:-Mac}" "$chip" "$(sw_vers -productVersion)" "$free" "$RESET" | box
  [[ "$free" =~ ^[0-9]+$ ]] || return 0
  if (( MINIMAL )); then
    (( free < MINIMAL_GB )) && warn 'Disk space' "$free GB free. The minimal setup needs about $MINIMAL_GB GB."
  elif (( free < FULL_GB )); then
    warn 'Disk space' "$free GB free. The full setup needs about $FULL_GB GB, mostly for Xcode."
  fi
  return 0
}

count_entries() { # count_entries [★]   Counts every list, or only the essentials.
  cat "$ROOT"/packages/*.Brewfile | grep -cE "^(brew|cask|mas|go|uv|npm|cargo) .*${1:-}"
}

choose_steps() {
  local s mode options=() list entry picked
  SELECTED=()
  if [[ -n "$ONLY" ]]; then
    for s in "${ALL_STEPS[@]}"; do [[ ",$ONLY," == *",${s%%|*},"* ]] && SELECTED+=("${s%%|*}"); done
  else
    for s in "${ALL_STEPS[@]}"; do SELECTED+=("${s%%|*}"); done
  fi
  if (( MINIMAL )); then keep_essentials; return 0; fi
  [[ -n "$ONLY" ]] && return 0
  if (( ASSUME_YES || DRY_RUN || ! INTERACTIVE )); then return 0; fi

  echo
  mode=$(pick_one 'How do you want to set up this Mac?' \
    "Full: everything on the main Mac ($(count_entries) apps and tools, about $FULL_GB GB)::all" \
    "Minimal: only the essentials ($(count_entries ★) apps and tools, about $MINIMAL_GB GB)::minimal" \
    'Choose sections::sections' \
    'Choose sections and single items::items' \
    'Only show what the full setup would do::dry') || on_interrupt
  case "$mode" in
    all) return 0 ;;
    minimal) MINIMAL=1; keep_essentials; return 0 ;;
    dry) DRY_RUN=1; return 0 ;;
    sections|items) ;;
    *) on_interrupt ;;
  esac

  for s in "${ALL_STEPS[@]}"; do options+=("$(printf '%-36s %s' "$(cut -d'|' -f2 <<<"$s")" "$(cut -d'|' -f3 <<<"$s")")::${s%%|*}"); done
  picked=$(pick_many 'Sections (x or tab to untick, enter to continue)' "${options[@]}") || on_interrupt
  SELECTED=()
  for s in "${ALL_STEPS[@]}"; do has_line "$picked" "${s%%|*}" && SELECTED+=("${s%%|*}"); done
  [[ "$mode" == items ]] || return 0

  for list in ${SELECTED[@]+"${SELECTED[@]}"}; do
    has_list "$list" || continue
    options=()
    while IFS= read -r entry; do
      parse_entry "$entry" && ! is_installed && options+=("$(printf '%-28s %s' "$P_SHORT" "$P_DESC")::$entry")
    done < <(entries "$list")
    (( ${#options[@]} )) || continue
    picked=$(pick_many "$(step_field "$list" 2) (x or tab to untick, enter to continue)" "${options[@]}") || on_interrupt
    for s in "${options[@]}"; do has_line "$picked" "${s#*::}" || EXCLUDED+="${s#*::}"$'\n'; done
  done
}

selected() { local s; for s in ${SELECTED[@]+"${SELECTED[@]}"}; do [[ "$s" == "$1" ]] && return 0; done; return 1; }

# What a step without a list covers, minus what was left out.
step_summary() {
  local parts=()
  case "$1" in
    shell)
      parts=('Oh My Zsh' 'its plugins')
      left_out ghost-complete || parts+=(ghost-complete) ;;
    runtimes)
      left_out nvm || parts+=('Node LTS')
      left_out pyenv || parts+=('Python 3.10')
      left_out helm || parts+=('Helm repos')
      (( ${#parts[@]} )) || parts=('Go settings') ;;
    *) step_field "$1" 3; return ;;
  esac
  printf '%s\n' "${parts[@]}" | paste -sd, - | sed 's/,/, /g'
}

show_plan() {
  local s entry trusted='' names
  heading 'The plan'
  for s in "${SELECTED[@]}"; do
    if has_list "$s"; then
      count_missing "$s"
      if (( N_MISSING )); then line '+' "$ACCENT" "$(printf '%-36s' "$(step_field "$s" 2)")" "$N_MISSING to install$( (( N_PRESENT )) && echo ", $N_PRESENT already here")"
      else line '✓' "$GREEN" "$(printf '%-36s' "$(step_field "$s" 2)")" 'nothing to do'; fi
      names=''
      while IFS= read -r entry; do
        parse_entry "$entry" && ! is_installed && ! is_excluded "$entry" || continue
        names+="${names:+, }$P_SHORT"
        (( P_TRUST )) && trusted+="$P_NAME "
      done < <(entries "$s")
      # Short enough to name here, and you have not seen yet what counts as essential.
      (( MINIMAL )) && [[ -n "$names" ]] && fold -s -w "$(( $(columns) - 6 ))" <<<"$names" | sed "s/^/    $DIM/; s/\$/$RESET/"
    else
      line '+' "$ACCENT" "$(printf '%-36s' "$(step_field "$s" 2)")" "$(step_summary "$s")"
    fi
  done
  if [[ -n "$trusted" ]]; then
    echo
    note 'From outside the official Homebrew catalog. Each is trusted by name, not its whole tap:'
    fold -s -w "$(( $(columns) - 6 ))" <<<"$trusted" | sed "s/^/  $YELLOW/; s/\$/$RESET/"
  fi
}

run_step() {
  CURRENT_STEP=$1
  section "$(step_field "$1" 2)"
  case "$1" in
    github)    step_github || FAILED+=($'github\t') ;;
    shell)     step_shell ;;
    runtimes)  step_runtimes ;;
    dotfiles)  step_dotfiles ;;
    macos)     step_macos ;;
    app-store) step_app_store ;;
    password)  install_list password tty ;;
    *)         install_list "$1" ;;
  esac
}

retry_failed() {
  local again=() f
  for f in ${FAILED[@]+"${FAILED[@]}"}; do [[ -n "${f#*$'\t'}" ]] && again+=("$f"); done
  (( ${#again[@]} )) || return 0
  (( INTERACTIVE && ! ASSUME_YES )) || return 0
  heading "${#again[@]} did not install"
  echo
  confirm 'Try those again? This time they can ask for your password.' || return 0
  echo
  for f in "${FAILED[@]}"; do [[ -z "${f#*$'\t'}" ]] && again+=("$f"); done
  FAILED=()
  load_node
  for f in "${again[@]}"; do
    if [[ -n "${f#*$'\t'}" ]] && install_entry "${f#*$'\t'}" tty; then N_INSTALLED=$(( N_INSTALLED + 1 )); else FAILED+=("$f"); fi
  done
}

summary() {
  local f step entry
  {
    if (( ${#FAILED[@]} )); then printf '%sDone, except for %d%s\n' "$BOLD$YELLOW" "${#FAILED[@]}" "$RESET"
    else printf '%sThis Mac is ready%s\n' "$BOLD$GREEN" "$RESET"; fi
    printf '%s%d installed in %s%s' "$DIM" "$N_INSTALLED" "$(elapsed "$SECONDS")" "$RESET"
  } | box

  if (( ${#FAILED[@]} )); then
    for f in "${FAILED[@]}"; do
      step=${f%%$'\t'*} entry=${f#*$'\t'}
      if parse_entry "$entry"; then fail "$P_SHORT" "$(step_field "$step" 2)"; else fail "$(step_field "$step" 2)" 'see the messages above'; fi
    done
    note "Details: $(tilde "$LOG_DIR")"
    note 'Run ./install.sh again to retry. It skips everything that worked.'
  fi
  (( BACKED_UP )) && note "Your old config files: $(tilde "$BACKUP_ROOT/$STAMP")"

  heading 'Left for you'
  selected dotfiles && say 'Open a new terminal window to load the new shell.'
  [[ -d "$APPS_DIR/OrbStack.app" && ! -S "$HOME/.orbstack/run/docker.sock" ]] && say 'Open OrbStack once, so that the docker command works.'
  [[ -d "$APPS_DIR/Xcode.app" ]] && say 'Open Xcode once to accept its license and add iOS support.'
  [[ -d "$APPS_DIR/Android Studio.app" && ! -d "$HOME/Library/Android/sdk" ]] && say 'Open Android Studio once to download the Android SDK.'
  say "Sign in to your apps and CLIs (npm login, $(left_out awscli || echo 'aws configure, ')claude, codex)."
  say 'Copy over SSH keys and hosts for your own servers, if you need them.'
  (( MINIMAL )) && say 'For the rest, run ./install.sh again and choose Full or sections.'
  return 0
}

main() {
  while (( $# )); do
    case "$1" in
      --yes|-y) ASSUME_YES=1 ;;
      --dry-run|-n) DRY_RUN=1 ;;
      --minimal|-m) MINIMAL=1 ;;
      --only) [[ $# -ge 2 ]] || { echo '--only needs a list of steps, for example: --only cli,shell' >&2; exit 2; }; ONLY=$2; shift ;;
      --only=*) ONLY=${1#*=} ;;
      --list) for s in "${ALL_STEPS[@]}"; do printf '%-12s %s: %s\n' "${s%%|*}" "$(cut -d'|' -f2 <<<"$s")" "$(cut -d'|' -f3 <<<"$s")"; done; exit 0 ;;
      --help|-h) usage; exit 0 ;;
      *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
    shift
  done
  if [[ -n "$ONLY" ]]; then
    local name
    while IFS= read -r name; do
      step_field "$name" 1 >/dev/null || { echo "Unknown step: $name. See ./install.sh --list" >&2; exit 2; }
    done < <(tr ',' '\n' <<<"$ONLY")
  fi
  [[ "$(uname -s)" == Darwin ]] || { echo 'This only runs on macOS.' >&2; exit 2; }
  (( EUID )) || { echo 'Run this as yourself, without sudo. It asks for your password when needed.' >&2; exit 2; }
  if (( ! INTERACTIVE && ! ASSUME_YES && ! DRY_RUN )); then
    echo 'There is no terminal to ask questions in. Use --dry-run to see the plan, or --yes to run it.' >&2
    exit 2
  fi

  trap on_interrupt INT TERM
  welcome
  if (( DRY_RUN )); then load_brew; else mkdir -p "$LOG_DIR"; prerequisites; fi
  snapshot
  choose_steps
  (( ${#SELECTED[@]} )) || { say 'Nothing selected, so nothing was changed.'; exit 0; }
  STEPS=${#SELECTED[@]}

  if (( DRY_RUN )); then
    use_config_home
    for s in "${SELECTED[@]}"; do run_step "$s"; done
    echo; say 'Nothing was changed.'
    exit 0
  fi

  show_plan
  if selected dotfiles; then ask_dotfiles; show_old_config; ask_git_identity; fi
  selected macos && ask_macos
  if selected app-store && count_missing app-store && (( N_MISSING )); then
    heading 'App Store'
    note 'Sign in to the App Store app before you start. Its apps install last and need'
    note 'your password once. After the first few minutes, everything until then is hands-off.'
  fi
  echo
  confirm 'Start?' || { say 'Nothing was changed.'; exit 0; }

  use_config_home
  local s
  for s in "${SELECTED[@]}"; do run_step "$s"; done
  retry_failed
  summary
  (( ${#FAILED[@]} == 0 ))
}

main "$@"
