# shellcheck shell=bash
# Reads the lists in packages/, works out what is missing, and installs it.
# The lists are ordinary Brewfiles, so `brew bundle --file=...` works on them too.

# parse_entry <Brewfile line>   Sets P_TYPE, P_NAME, P_SHORT, P_DESC, P_APP, P_ID,
# P_SOURCE, P_TRUST and P_ESSENTIAL. Returns 1 for blank lines and comments.
parse_entry() {
  local re='^(tap|brew|cask|mas|go|uv|npm|cargo)[[:space:]]+"([^"]+)"(.*)$' rest options
  [[ "$1" =~ $re ]] || return 1
  P_TYPE=${BASH_REMATCH[1]} P_NAME=${BASH_REMATCH[2]} rest=${BASH_REMATCH[3]}
  P_DESC='' P_APP='' P_ID='' P_SOURCE='' P_TRUST=0 P_ESSENTIAL=0
  options=$rest
  if [[ "$rest" == *'# '* ]]; then P_DESC=${rest#*# }; options=${rest%%# *}; fi
  if [[ "$P_DESC" == '★ '* ]]; then P_ESSENTIAL=1; P_DESC=${P_DESC#'★ '}; fi
  if [[ "$P_DESC" == *'.app · '* ]]; then P_APP="${P_DESC%%.app · *}.app"; P_DESC=${P_DESC#*.app · }; fi
  re='id:[[:space:]]*([0-9]+)';          [[ "$options" =~ $re ]] && P_ID=${BASH_REMATCH[1]}
  re='source:[[:space:]]*"([^"]+)"';     [[ "$options" =~ $re ]] && P_SOURCE=${BASH_REMATCH[1]}
  [[ "$options" == *'trusted: true'* ]] && P_TRUST=1
  re='^,[[:space:]]*"([^"]+)"'
  [[ "$P_TYPE" == tap && "$options" =~ $re ]] && P_SOURCE=${BASH_REMATCH[1]}
  P_SHORT=$P_NAME
  case "$P_TYPE" in
    brew|cask) P_SHORT=${P_NAME##*/} ;;
    go) [[ "$P_SHORT" =~ /v[0-9]+$ ]] && P_SHORT=${P_SHORT%/*}; P_SHORT=${P_SHORT##*/} ;;
    mas) P_APP="$P_NAME.app" ;;
  esac
  return 0
}

list_file() { echo "$ROOT/packages/$1.Brewfile"; }
entries()   { grep -E '^(brew|cask|mas|go|uv|npm|cargo) ' "$(list_file "$1")"; }

# One look at what is installed, instead of asking Homebrew about each package.
snapshot() {
  HAVE_BREW='' HAVE_CASK='' HAVE_UV='' HAVE_NPM=''
  if have brew; then
    HAVE_BREW=$(brew list --formula -1 2>/dev/null)
    HAVE_CASK=$(brew list --cask -1 2>/dev/null)
  fi
  have uv && HAVE_UV=$(uv tool list 2>/dev/null | awk '/^[^-]/ {print $1}')
  load_node && HAVE_NPM=$(npm ls -g --depth=0 --parseable 2>/dev/null | sed 's#.*/node_modules/##')
  return 0
}

has_line() { grep -Fxq -- "$2" <<<"$1"; }

# Apps downloaded from a website count too. Homebrew would refuse to replace them.
cask_installed_another_way() {
  if [[ -n "$P_APP" ]]; then [[ -d "$APPS_DIR/$P_APP" ]]; return; fi
  if [[ "$P_SHORT" == font-jetbrains-mono ]]; then
    [[ -f "$FONTS_DIR/JetBrainsMono-Regular.ttf" || -f "$HOME/Library/Fonts/JetBrainsMono-Regular.ttf" ]]; return
  fi
  have "$P_SHORT"
}

# Is the entry last read by parse_entry installed?
is_installed() {
  case "$P_TYPE" in
    brew) has_line "$HAVE_BREW" "$P_SHORT" ;;
    cask) has_line "$HAVE_CASK" "$P_SHORT" || cask_installed_another_way ;;
    mas) [[ -d "$APPS_DIR/$P_APP" ]] ;;
    go) [[ -x "$HOME/go/bin/$P_SHORT" ]] ;;
    uv) has_line "$HAVE_UV" "$P_NAME" ;;
    npm) has_line "$HAVE_NPM" "$P_NAME" || [[ -d "$HOME/.local/lib/node_modules/$P_NAME" ]] ||
         [[ -d "$HOME/.bun/install/global/node_modules/$P_NAME" ]] ;;
    cargo) [[ -x "$HOME/.cargo/bin/$P_NAME" ]] ;;
  esac
}

# Sets P_CMD to the exact command for the entry last read by parse_entry.
entry_command() {
  case "$P_TYPE" in
    brew) P_CMD=(brew install --formula "$P_NAME") ;;
    cask) P_CMD=(brew install --cask "$P_NAME") ;;
    mas) P_CMD=(mas install "$P_ID") ;;
    go) P_CMD=(go install "$P_NAME@latest") ;;
    uv) P_CMD=(uv tool install "$P_NAME") ;;
    npm) P_CMD=(npm install --global "$P_NAME") ;;
    cargo) if [[ -n "$P_SOURCE" ]]; then P_CMD=(cargo install --locked --git "$P_SOURCE" "$P_NAME")
           else P_CMD=(cargo install --locked "$P_NAME"); fi ;;
  esac
}

# Third-party Homebrew packages have to be trusted by name before Homebrew loads them.
prepare_entry() {
  local kind=formula tap url
  [[ "$P_TYPE" == brew || "$P_TYPE" == cask ]] || return 0
  [[ "$P_NAME" == */*/* ]] || return 0
  tap=${P_NAME%/*}
  [[ "$P_TYPE" == cask ]] && kind=cask
  url=$(sed -nE "s#^tap \"$tap\", \"([^\"]+)\".*#\\1#p" "$ROOT"/packages/*.Brewfile | head -n 1)
  {
    if [[ -n "$url" ]]; then brew tap "$tap" "$url"; else brew tap "$tap"; fi &&
      { (( ! P_TRUST )) || brew trust "--$kind" "$P_NAME"; }
  } </dev/null
}

install_parsed() { prepare_entry && "${P_CMD[@]}"; }

# install_entry <line> [tty]
install_entry() {
  parse_entry "$1" || return 0
  entry_command
  if [[ "${2:-}" == tty ]]; then
    run_task_tty "$P_SHORT" "$P_DESC" install_parsed
  else
    # Without this, a surprise password prompt would hide behind the spinner.
    HOMEBREW_NO_SUDO=1 run_task "$P_SHORT" "$P_DESC" install_parsed
  fi
}

count_missing() { # count_missing <list>   Sets N_MISSING and N_PRESENT.
  local entry
  N_MISSING=0 N_PRESENT=0
  while IFS= read -r entry; do
    parse_entry "$entry" || continue
    if is_excluded "$entry"; then continue; fi
    if is_installed; then N_PRESENT=$(( N_PRESENT + 1 )); else N_MISSING=$(( N_MISSING + 1 )); fi
  done < <(entries "$1")
  return 0
}

EXCLUDED=''   # entries the user unticked or the minimal setup leaves out, one per line
is_excluded() { [[ -n "$EXCLUDED" ]] && has_line "$EXCLUDED" "$1"; }
# left_out <name>   The same, for steps that know a package by its name only.
left_out() { [[ "$EXCLUDED" == *[\"/]"$1"\"* ]]; }

# Leaves out everything without a ★, and the sections that have nothing left.
keep_essentials() {
  local s entry kept=() with_essentials=''
  for s in "${ALL_STEPS[@]}"; do
    s=${s%%|*}
    has_list "$s" || { with_essentials+="$s"$'\n'; continue; }
    while IFS= read -r entry; do
      parse_entry "$entry" || continue
      if (( P_ESSENTIAL )); then with_essentials+="$s"$'\n'; else EXCLUDED+="$entry"$'\n'; fi
    done < <(entries "$s")
  done
  for s in ${SELECTED[@]+"${SELECTED[@]}"}; do has_line "$with_essentials" "$s" && kept+=("$s"); done
  SELECTED=(${kept[@]+"${kept[@]}"})
}

# The command each package type needs before anything of that type can install.
missing_tool() {
  case "$1" in
    brew|cask) have brew || echo Homebrew ;;
    mas) have mas || echo mas ;;
    go) have go || echo Go ;;
    uv) have uv || echo uv ;;
    npm) have npm || echo Node ;;
    cargo) have cargo || echo Rust ;;
  esac
}

FAILED=()   # "list<TAB>entry"
install_list() { # install_list <list> [tty]
  local entry list=$1 mode=${2:-} total=0 present=0 tool todo=()
  while IFS= read -r entry; do
    parse_entry "$entry" || continue
    is_excluded "$entry" && continue
    if is_installed; then present=$(( present + 1 )); else todo+=("$entry"); fi
  done < <(entries "$list")
  total=${#todo[@]}
  (( present )) && skip "$present already installed"
  (( total )) || return 0

  for entry in "${todo[@]}"; do
    parse_entry "$entry"; entry_command
    if (( DRY_RUN )); then
      line '+' "$ACCENT" "$P_SHORT" "$([[ $P_NAME == */*/* && $P_TRUST == 1 ]] && echo 'trust, then ')${P_CMD[*]}"
      continue
    fi
    tool=$(missing_tool "$P_TYPE")
    if [[ -n "$tool" ]]; then
      warn "$P_SHORT" "skipped: needs $tool, which is not installed"
      FAILED+=("$list"$'\t'"$entry")
      continue
    fi
    if install_entry "$entry" "$mode"; then
      N_INSTALLED=$(( N_INSTALLED + 1 ))
    else
      FAILED+=("$list"$'\t'"$entry")
    fi
  done
  hash -r
  return 0
}
