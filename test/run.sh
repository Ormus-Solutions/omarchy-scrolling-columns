#!/bin/bash
# Runs the Super+F tests against hypr.lua.
#
# Run it from a terminal inside Hyprland. It starts a second, hidden Hyprland
# with two virtual screens, opens test windows there, presses Super+F through
# the plugin's own handler, and compares the row before and after. Nothing
# shows on your monitors and your focus stays where it is.
#
#   test/run.sh                     every test
#   test/run.sh --only core         one group: core or extra
#   test/run.sh --only 9,10         tests by number
#   test/run.sh --plugin FILE       test another copy of the plugin
#   test/run.sh --shots DIR         save a picture of the wide screen per test
#   test/run.sh -v                  show every step, also for tests that pass
#
# Needs: Hyprland 0.56+, hyprctl, foot, jq. grim for --shots.
# Each test takes about ten seconds.

set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/lib.sh"

PLUGIN="$HERE/../hypr.lua"
ONLY=""
SHOTS=""
VERBOSE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --plugin) PLUGIN="$2"; shift 2 ;;
    --only) ONLY="$2"; shift 2 ;;
    --shots) SHOTS="$2"; shift 2 ;;
    -v) VERBOSE=1; shift ;;
    -h | --help) sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done

for tool in hyprctl Hyprland foot jq; do
  command -v "$tool" >/dev/null || { echo "missing: $tool" >&2; exit 2; }
done
[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] || { echo "run this from inside Hyprland" >&2; exit 2; }
PLUGIN="$(cd "$(dirname "$PLUGIN")" && pwd)/$(basename "$PLUGIN")"
[ -f "$PLUGIN" ] || { echo "no plugin file at $PLUGIN" >&2; exit 2; }
if [ -n "$SHOTS" ]; then
  command -v grim >/dev/null || { echo "missing: grim" >&2; exit 2; }
  mkdir -p "$SHOTS" && SHOTS="$(cd "$SHOTS" && pwd)"
fi

# Read the list: group, number, layout, steps, focus, shape.
TESTS=()
group=""
number=0
while IFS= read -r line; do
  case "$line" in
    "## "*) group="${line#\#\# }"; continue ;;
    "#"* | "") continue ;;
  esac
  number=$((number + 1))
  TESTS+=("$group|$number|$line")
done < "$HERE/sequences.txt"

wanted() { # group number
  [ -z "$ONLY" ] && return 0
  case "$ONLY" in
    core | extra) [ "$1" = "$ONLY" ] ;;
    *) case ",$ONLY," in *",$2,"*) return 0 ;; *) return 1 ;; esac ;;
  esac
}

trim() { local s="$1"; s="${s#"${s%%[![:space:]]*}"}"; s="${s%"${s##*[![:space:]]}"}"; printf '%s' "$s"; }

build() {
  case "$1" in
    L2) spawn A; spawn B ;;
    L3) spawn A; spawn B; spawn C ;;
    L2s) spawn A; spawn B; spawn C; focus B 0.3; lmsg consume; lmsg "colresize all 0.5"; lmsg "fit all" ;;
    L2t) spawn A; spawn B; spawn C; focus A 0.3; lmsg consume; lmsg "colresize all 0.5"; lmsg "fit all" ;;
    L3s) spawn A; spawn B; spawn C; spawn D ;;
    L3m) spawn A; spawn B; spawn C; focus B 0.4; spawn D ;;
    L4s) spawn A; spawn B; spawn C; spawn D; focus D 0.4; lmsg promote; spawn E ;;
    *) echo "unknown layout: $1" >&2; return 1 ;;
  esac
}

trap 'sc_stop' EXIT
trap 'exit 130' INT TERM
sc_start "$PLUGIN" || exit 2

echo "plugin: $PLUGIN"
declare -A RAN PASSED
FAILED=0
for entry in "${TESTS[@]}"; do
  IFS='|' read -r group number layout steps want_focus want_shape <<<"$entry"
  layout="$(trim "$layout")"; steps="$(trim "$steps")"
  want_focus="$(trim "$want_focus")"; want_shape="$(trim "${want_shape:-}")"
  wanted "$group" "$number" || continue

  closeall
  hn reload >/dev/null
  sleep 0.4
  # A test may have ended on another workspace or screen. Start on the wide one.
  hn dispatch 'hl.dsp.focus({ workspace = "1" })' >/dev/null
  sleep 0.2
  build "$layout" || exit 2
  sleep 0.4
  before="$(row)"
  trace="   start: $before"
  want_pointer=""
  for step in $steps; do
    quick=0
    case "$step" in *!) quick=1; step="${step%!}" ;; esac
    case "$step" in
      F:*) focus "${step#F:}" 0.4; SC_QUICK=$quick superf ;;
      P) SC_QUICK=$quick superf ;;
      f:*) SC_QUICK=$quick focus "${step#f:}" ;;
      T) alt_tab ;;
      m:*) want_pointer="$(pointer_into "${step#m:}")"; focus "${step#m:}" ;;
      O:*@*) name="${step#O:}"; spawn "${name%@*}" "${name#*@}" ;;
      O:*) spawn "${step#O:}" ;;
      X:*) close "${step#X:}" ;;
      *) echo "unknown step: $step" >&2; exit 2 ;;
    esac
    left="$(parked)"
    trace+=$'\n'"   $step: $(row)${left:+   hidden: $left}"
  done
  presses=0
  while anyfs && [ "$presses" -lt 4 ]; do
    superf
    presses=$((presses + 1))
    trace+=$'\n'"   Super+F: $(row)"
  done
  sleep 0.6

  after="$(row)"
  why=()
  if [ -n "$want_shape" ]; then
    got_shape="$(shape)"
    [ "$got_shape" = "$want_shape" ] || why+=("row is $got_shape, wanted $want_shape")
    # A row of up to three columns has to fit the screen. A wider one cannot.
    columns="$(grep -o '\[' <<<"$want_shape" | wc -l)"
    if [ "$columns" -le 3 ] && ! fits; then why+=("a column is off the screen: $after"); fi
  elif [ "$before" != "$after" ]; then
    why+=("row changed") why+=("  was: $before") why+=("  now: $after")
  fi
  left="$(parked)"
  [ -z "$left" ] || why+=("still hidden: $left")
  anyfs && why+=("a window still covers the screen")
  got_focus="$(focused)"
  [ "$got_focus" = "$want_focus" ] || why+=("focus is on $got_focus, wanted $want_focus")
  # Only when the last thing done was going to a window. After a window
  # stops covering the screen, the pointer is simply where it was.
  if [ "$presses" -eq 0 ] && [ "$step" != P ]; then
    pointer_on "$want_focus" || why+=("pointer is not on $want_focus: $(hn cursorpos)")
  fi
  if [ -n "$want_pointer" ] && [ "$(hn cursorpos)" != "$want_pointer" ]; then
    why+=("pointer is at $(hn cursorpos), the mouse was at $want_pointer")
  fi

  RAN[$group]=$((${RAN[$group]:-0} + 1))
  label="$(printf '%2d  %-4s| %s' "$number" "$layout" "$steps")"
  if [ ${#why[@]} -eq 0 ]; then
    PASSED[$group]=$((${PASSED[$group]:-0} + 1))
    echo "ok    $label"
    [ "$VERBOSE" = 1 ] && echo "$trace"
    verdict=ok
  else
    FAILED=$((FAILED + 1))
    echo "FAIL  $label"
    printf '      %s\n' "${why[@]}"
    echo "$trace" | sed 's/^/   /'
    verdict=fail
  fi
  [ -n "$SHOTS" ] && shot "$SHOTS/$(printf '%02d' "$number")-$verdict.png"
done

echo
for group in core extra; do
  [ -n "${RAN[$group]:-}" ] && echo "$group: ${PASSED[$group]:-0} of ${RAN[$group]} pass"
done
[ "$FAILED" -eq 0 ]
