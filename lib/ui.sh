# shellcheck shell=bash
# Everything that draws on the screen. Prompts use gum when it is installed and
# fall back to plain questions when it is not.

INTERACTIVE=0
[[ -t 0 && -t 1 ]] && INTERACTIVE=1

if [[ -t 1 && -z "${NO_COLOR:-}" && "${TERM:-dumb}" != dumb ]]; then
  RESET=$'\033[0m' BOLD=$'\033[1m'
  ACCENT=$'\033[38;5;141m' GREEN=$'\033[38;5;114m' YELLOW=$'\033[38;5;221m'
  RED=$'\033[38;5;203m' DIM=$'\033[38;5;245m'
else
  RESET='' BOLD='' ACCENT='' GREEN='' YELLOW='' RED='' DIM=''
fi

export GUM_CHOOSE_CURSOR_FOREGROUND=141 GUM_CHOOSE_SELECTED_FOREGROUND=114
export GUM_CHOOSE_HEADER_FOREGROUND=255 GUM_CHOOSE_CURSOR='› '
export GUM_CHOOSE_CURSOR_PREFIX='○ ' GUM_CHOOSE_UNSELECTED_PREFIX='○ ' GUM_CHOOSE_SELECTED_PREFIX='● '
export GUM_CHOOSE_PADDING='0 2' GUM_CONFIRM_PADDING='0 2' GUM_INPUT_PADDING='0 2'
export GUM_CONFIRM_PROMPT_FOREGROUND=255 GUM_CONFIRM_SELECTED_BACKGROUND=141 GUM_CONFIRM_SELECTED_FOREGROUND=16
export GUM_INPUT_PROMPT_FOREGROUND=141 GUM_INPUT_CURSOR_FOREGROUND=141 GUM_INPUT_HEADER_FOREGROUND=255

SPINNER=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
CHILD=''   # pid of the running task, so Ctrl-C can stop it

have() { command -v "$1" >/dev/null 2>&1; }
use_gum() { (( INTERACTIVE )) && have gum; }

# Asks the terminal itself, through /dev/tty so that it also works inside pipes
# and loops. `tput cols` answers 80 whenever its output is captured.
term_size() { # term_size <1 for rows, 2 for columns> <fallback>
  local n; n=$({ stty size </dev/tty | cut -d' ' -f"$1"; } 2>/dev/null)
  if [[ "$n" =~ ^[0-9]+$ ]] && (( n > 0 )); then echo "$n"; else echo "$2"; fi
}
columns() { term_size 2 80; }

# Keys pressed while a task runs would otherwise print over the spinner.
quiet_keys()  { (( INTERACTIVE )) && { stty -echo </dev/tty; } 2>/dev/null; return 0; }
normal_keys() { (( INTERACTIVE )) && { stty echo </dev/tty; } 2>/dev/null; return 0; }

say()  { printf '  %s\n' "$*"; }
note() { # dimmed, wrapped at words
  local text; printf '%s\n' "$*" | fold -s -w "$(( $(columns) - 4 ))" | while IFS= read -r text; do
    printf '  %s%s%s\n' "$DIM" "$text" "$RESET"
  done
}

# line <symbol> <color> <label> [detail] [suffix]
line() {
  local width label=$3 detail=${4:-} suffix=${5:-} room
  width=$(columns)
  room=$(( width - 32 - ${#suffix} - 3 )); (( room < 1 )) && room=1
  (( INTERACTIVE )) && (( ${#detail} > room )) && detail="${detail:0:room-1}…"
  printf '  %s%s%s %-26s %s%s%s%s\n' "$2" "$1" "$RESET" "$label" "$DIM" "$detail" "${suffix:+  $suffix}" "$RESET"
}
ok()   { line '✓' "$GREEN" "$@"; }
skip() { line '·' "$DIM" "$@"; }
warn() { line '!' "$YELLOW" "$@"; }
fail() { line '✗' "$RED" "$@"; }

STEP=0 STEPS=0
section() { # section <title> [subtitle]
  STEP=$(( STEP + 1 ))
  local i bar=''
  for (( i = 1; i <= STEPS; i++ )); do
    if (( i <= STEP )); then bar+="${ACCENT}━━"; else bar+="${DIM}──"; fi
  done
  printf '\n  %s%s  %s%d/%d%s\n  %s%s%s\n' "$bar" "$RESET" "$DIM" "$STEP" "$STEPS" "$RESET" "$BOLD" "$1" "$RESET"
  [[ -n "${2:-}" ]] && note "$2"
  echo
}

heading() { printf '\n  %s%s%s\n' "$BOLD" "$1" "$RESET"; }

box() { # reads the content from stdin
  if use_gum; then
    gum style --border rounded --border-foreground 141 --padding '1 3' --margin '1 2' "$(cat)"
  else
    echo; sed 's/^/  /'; echo
  fi
}

# A cancelled gum prompt (Ctrl-C or Esc) must stop the run, not count as "no".
cancelled() { [[ $1 -eq 130 ]] && on_interrupt; return 0; }

# confirm <question> [yes|no]   With --yes, or without a terminal, takes the default.
confirm() {
  local default=${2:-yes} answer rc
  if (( ASSUME_YES )) || (( ! INTERACTIVE )); then [[ "$default" == yes ]]; return; fi
  if use_gum; then
    if [[ "$default" == yes ]]; then gum confirm "$1"; else gum confirm --default=false "$1"; fi
    rc=$?
    cancelled "$rc"
    return "$rc"
  fi
  if [[ "$default" == yes ]]; then printf '  %s [Y/n] ' "$1"; else printf '  %s [y/N] ' "$1"; fi
  read -r answer || on_interrupt
  answer=${answer:-$default}
  [[ "$answer" == [Yy]* ]]
}

# ask <question> <suggestion>   Prints the answer.
ask() {
  local answer rc
  if (( ASSUME_YES )) || (( ! INTERACTIVE )); then echo "$2"; return; fi
  if use_gum; then
    answer=$(gum input --header "$1" --value "$2" --placeholder ''); rc=$?
    (( rc == 0 )) || return "$rc"
  else
    printf '  %s [%s] ' "$1" "$2" >&2
    read -r answer || return 130
  fi
  echo "${answer:-$2}"
}

# pick_one <question> "label::value"...   Prints the value. The first is the default.
pick_one() {
  local header=$1 item answer; shift
  if (( ASSUME_YES )) || (( ! INTERACTIVE )); then echo "${1##*::}"; return; fi
  if use_gum; then
    gum choose --header "$header" --label-delimiter '::' "$@"
    return
  fi
  for item in "$@"; do
    printf '  %s [y/N] ' "${item%%::*}" >&2
    read -r answer || return 130
    [[ "$answer" == [Yy]* ]] && { echo "${item##*::}"; return; }
  done
}

# pick_many <question> "label::value"...   Everything starts selected. Prints the values.
# In gum 2, x and tab toggle an item. Space does not, so do not tell people it does.
pick_many() {
  local header=$1 item answer height; shift
  if use_gum; then
    height=$(term_size 1 24)
    height=$(( height - 6 )); (( height < 5 )) && height=5; (( height > $# )) && height=$#
    gum choose --no-limit --selected '*' --height "$height" --header "$header" --label-delimiter '::' "$@"
    return
  fi
  for item in "$@"; do
    printf '  %s [Y/n] ' "${item%%::*}" >&2
    read -r answer || return 130
    [[ "$answer" == [Nn]* ]] || echo "${item##*::}"
  done
}

# The most recent readable line of a log, for the live status next to the spinner.
last_line() {
  tail -c 400 "$1" 2>/dev/null | tr '\r' '\n' |
    sed $'s/\033\\[[0-9;?]*[a-zA-Z]//g' | LC_ALL=C tr -d '\000-\011\013-\037' | grep -v '^ *$' | tail -n 1
}

elapsed() { if (( $1 < 60 )); then echo "${1}s"; else echo "$(( $1 / 60 ))m $(( $1 % 60 ))s"; fi; }

# run_task <label> <detail> <command>...
# Runs the command with a spinner and its latest output, and keeps the full
# output in TASK_LOG. COMPACT=1 leaves out the line for a success.
COMPACT=0
run_task() {
  local label=$1 detail=$2 start=$SECONDS rc i=0 status='' width room; shift 2
  TASK_LOG="$LOG_DIR/$(printf '%s' "$label" | tr -c 'A-Za-z0-9._@+-' '-').log"
  printf '$ %s\n' "$*" >"$TASK_LOG"
  "$@" >>"$TASK_LOG" 2>&1 </dev/null &
  CHILD=$!
  if (( INTERACTIVE )); then
    printf '\033[?25l'
    quiet_keys
    width=$(columns)
    while kill -0 "$CHILD" 2>/dev/null; do
      (( i % 6 == 0 )) && status=$(last_line "$TASK_LOG")
      room=$(( width - 42 )); (( room < 0 )) && room=0
      printf '\r\033[K  %s%s%s %-26s %s%5s  %s%s' "$ACCENT" "${SPINNER[i % 10]}" "$RESET" "${label:0:26}" \
        "$DIM" "$(elapsed $(( SECONDS - start )))" "${status:0:room}" "$RESET"
      i=$(( i + 1 ))
      sleep 0.1
    done
    normal_keys
    printf '\r\033[K\033[?25h'
  fi
  wait "$CHILD"; rc=$?
  CHILD=''
  finish_task "$rc" "$label" "$detail" "$(( SECONDS - start ))"
}

# Same, but in the foreground so that the command can ask for a password.
run_task_tty() {
  local label=$1 detail=$2 start=$SECONDS rc; shift 2
  TASK_LOG="$LOG_DIR/$(printf '%s' "$label" | tr -c 'A-Za-z0-9._@+-' '-').log"
  printf '$ %s\n' "$*" >"$TASK_LOG"
  (( INTERACTIVE )) && line '…' "$ACCENT" "$label" 'working; type your Mac password if asked'
  "$@" >>"$TASK_LOG" 2>&1; rc=$?
  finish_task "$rc" "$label" "$detail" "$(( SECONDS - start ))"
}

finish_task() { # rc label detail seconds
  if (( $1 == 0 )); then
    (( COMPACT )) || ok "$2" "$3" "$(elapsed "$4")"
  else
    fail "$2" "$(last_line "$TASK_LOG")"
  fi
  return "$1"
}
