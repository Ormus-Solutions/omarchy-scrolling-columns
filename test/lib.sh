#!/bin/bash
# Helpers for the hidden test session. Sourced by run.sh.
#
# The session is a second Hyprland started from the running one. It opens on
# a special workspace that is never shown, and its config turns every real
# output off, so nothing appears on a monitor and focus does not move.

SC_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SC_SIG=""
SC_PID=""
SC_SOCKET=""
SC_RUN=""

# Every command goes to the test session by name. Never to the session you
# are sitting in: with no test session this refuses instead of falling back.
hn() {
  if [ -z "$SC_SIG" ] || [ "$SC_SIG" = "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
    echo "no test session" >&2
    return 1
  fi
  hyprctl -i "$SC_SIG" "$@"
}

sc_fail_start() {
  echo "test session did not start: $1" >&2
  [ -f "$SC_RUN/hyprland.out" ] && grep -iE 'error|crit|lua' "$SC_RUN/hyprland.out" | grep -viE '^.*DEBUG' | tail -5 >&2
  return 1
}

# sc_start PLUGIN_FILE
sc_start() {
  local plugin="$1" pid="" i
  SC_RUN="$(mktemp -d "${XDG_RUNTIME_DIR:-/tmp}/sc-test.XXXXXX")" || return 1
  printf '%s\n' "$plugin" > "$SC_RUN/plugin"
  printf '%s\n' "$SC_LIB_DIR/session.lua" > "$SC_RUN/config"
  cat > "$SC_RUN/start.sh" <<EOF
#!/bin/sh
echo \$\$ > "$SC_RUN/pid"
SC_PLUGIN="\$(cat "$SC_RUN/plugin")"
export SC_PLUGIN HYPRLAND_NO_SD_VARS=1 HYPRLAND_NO_RT=1 HYPRLAND_NO_SD_NOTIFY=1 HYPRLAND_NO_CRASHREPORTER=1
exec Hyprland --config "\$(cat "$SC_RUN/config")" > "$SC_RUN/hyprland.out" 2>&1
EOF
  # A test window: its name in large type, so a picture shows which is which.
  cat > "$SC_RUN/win.sh" <<'EOF'
#!/bin/sh
printf '\n   %s\n' "$1"
exec sleep 100000
EOF
  chmod +x "$SC_RUN/start.sh" "$SC_RUN/win.sh"

  hyprctl dispatch "hl.dsp.exec_cmd(\"$SC_RUN/start.sh\", { workspace = \"special:sc-test silent\", no_initial_focus = true, no_focus = true })" >/dev/null \
    || { sc_fail_start "the running Hyprland refused the launch"; return 1; }

  for i in $(seq 1 80); do
    [ -s "$SC_RUN/pid" ] && pid="$(cat "$SC_RUN/pid")"
    if [ -n "$pid" ]; then
      SC_SIG="$(hyprctl instances -j 2>/dev/null | jq -r --argjson p "$pid" '.[] | select(.pid == $p) | .instance' | head -1)"
      SC_SOCKET="$(hyprctl instances -j 2>/dev/null | jq -r --argjson p "$pid" '.[] | select(.pid == $p) | .wl_socket' | head -1)"
      [ -n "$SC_SIG" ] && hn monitors -j >/dev/null 2>&1 && break
    fi
    sleep 0.25
  done
  SC_PID="$pid"
  [ -n "$SC_SIG" ] || { sc_fail_start "no new Hyprland instance appeared"; return 1; }

  hn output create headless SCTEST >/dev/null
  hn output create headless SCTEST2 >/dev/null
  for i in $(seq 1 40); do
    [ "$(hn monitors -j | jq -r '[.[] | select(.name == "SCTEST")][0].width // 0')" = "5120" ] && break
    sleep 0.25
  done
  [ "$(hn monitors -j | jq -r '[.[] | select(.name == "SCTEST")][0].width // 0')" = "5120" ] \
    || { sc_fail_start "the virtual screen did not come up"; return 1; }
  [ "$(hn repl 'return sc ~= nil' 2>/dev/null)" = "true" ] \
    || { sc_fail_start "the plugin did not load: $(hn configerrors 2>/dev/null | head -3)"; return 1; }
}

sc_stop() {
  local i dir pid="$SC_PID"
  # A start that failed half way can leave a process and no session name.
  if [ -z "$pid" ] && [ -n "$SC_RUN" ] && [ -s "$SC_RUN/pid" ]; then
    pid="$(cat "$SC_RUN/pid")"
  fi
  if [ -n "$SC_SIG" ]; then
    closeall
    hn dispatch 'hl.dsp.exit()' >/dev/null 2>&1
  fi
  if [ -n "$pid" ]; then
    for i in $(seq 1 40); do
      kill -0 "$pid" 2>/dev/null || break
      sleep 0.25
    done
    kill -0 "$pid" 2>/dev/null && kill "$pid" 2>/dev/null
  fi
  dir="${XDG_RUNTIME_DIR:-}/hypr/$SC_SIG"
  if [ -n "$SC_SIG" ] && [ -n "${XDG_RUNTIME_DIR:-}" ] && [ -d "$dir" ] && ! kill -0 "$pid" 2>/dev/null; then
    rm -r -- "$dir"
  fi
  [ -n "$SC_RUN" ] && [ -d "$SC_RUN" ] && rm -r -- "$SC_RUN"
  SC_SIG=""
  SC_PID=""
  SC_RUN=""
}

# spawn NAME [WORKSPACE]   Open a test window. With a workspace it opens there
# without taking focus.
spawn() {
  local rule="" i
  [ -n "${2:-}" ] && rule=", { workspace = \"$2 silent\" }"
  hn dispatch "hl.dsp.exec_cmd(\"foot --app-id=$1 --title=$1 -o font=monospace:size=110 $SC_RUN/win.sh $1\"$rule)" >/dev/null
  for i in $(seq 1 50); do
    hn clients -j | jq -e --arg c "$1" 'any(.[]; .class == $c and .mapped)' >/dev/null && break
    sleep 0.1
  done
  sleep 0.9
}

closeall() {
  local i
  hn clients -j 2>/dev/null | jq -r '.[].pid' | xargs -r kill 2>/dev/null
  for i in $(seq 1 30); do
    [ "$(hn clients -j 2>/dev/null | jq length)" = "0" ] && break
    sleep 0.1
  done
  sleep 0.5
}

close() {
  hn clients -j | jq -r --arg c "$1" '.[] | select(.class == $c) | .pid' | xargs -r kill
  sleep 0.9
}

# A step normally waits for the plugin's timers before the next one.
# SC_QUICK=1 skips that wait: a fast hand.
pause() {
  [ "${SC_QUICK:-0}" = 1 ] || sleep "$1"
}

focus() {
  hn dispatch "hl.dsp.focus({ window = \"class:^$1\$\" })" >/dev/null
  pause "${2:-0.6}"
}

superf() {
  hn eval 'sc.super_fullscreen()' >/dev/null
  pause 0.7
}

alt_tab() {
  hn dispatch 'hl.dsp.window.cycle_next()' >/dev/null
  sleep 0.6
}

lmsg() {
  hn dispatch "hl.dsp.layout(\"$1\")" >/dev/null
  sleep 0.3
}

# pointer_into NAME   Put the pointer inside NAME, away from its centre, the
# way a mouse arrives. Prints the spot. Focus does not follow in the session.
pointer_into() {
  local spot
  spot="$(hn clients -j | jq -r --arg c "$1" '.[] | select(.class == $c) | "\(.at[0] + (.size[0] * 0.2 | floor)) \(.at[1] + (.size[1] * 0.3 | floor))"')"
  hn dispatch "hl.dsp.cursor.move({ x = ${spot% *}, y = ${spot#* } })" >/dev/null
  sleep 0.2
  echo "${spot% *}, ${spot#* }"
}

state() { hn repl 'return sc.state()'; }
focused() { hn activewindow -j | jq -r '.class // "-"'; }
anyfs() { hn clients -j | jq -e 'any(.[]; .fullscreen > 0)' >/dev/null; }
parked() { hn clients -j | jq -r '[.[] | select(.workspace.name | startswith("special"))] | map(.class) | join(",")'; }

# row [WS]     Columns left to right with place and width: [A x=12 w=2541] [B+C x=2567 w=2541]
# A stack lists top to bottom. A star marks a window that covers the screen.
row() {
  hn clients -j | jq -r --argjson ws "${1:-1}" '
    [.[] | select(.workspace.id == $ws and (.floating | not))]
    | sort_by(.at[0], .at[1]) | group_by(.at[0])
    | map("[" + (map(.class + (if .fullscreen > 0 then "*" else "" end)) | join("+"))
          + " x=" + (.[0].at[0] | tostring) + " w=" + (.[0].size[0] | tostring) + "]")
    | join(" ")'
}

# shape [WS]   The same without the numbers: [A] [B+C]
shape() {
  hn clients -j | jq -r --argjson ws "${1:-1}" '
    [.[] | select(.workspace.id == $ws and (.floating | not))]
    | sort_by(.at[0], .at[1]) | group_by(.at[0])
    | map("[" + (map(.class) | join("+")) + "]") | join(" ")'
}

# fits [WS]    True when every tiled window on WS lies inside its monitor.
fits() {
  local mons
  mons="$(hn monitors -j)"
  hn clients -j | jq -e --argjson ws "${1:-1}" --argjson mons "$mons" '
    [.[] | select(.workspace.id == $ws and (.floating | not))]
    | all(. as $w | ($mons[] | select(.id == $w.monitor)) as $m
          | $w.at[0] >= $m.x and ($w.at[0] + $w.size[0]) <= ($m.x + $m.width))' >/dev/null
}

# pointer_on NAME   True when the pointer is inside NAME.
pointer_on() {
  local pos
  pos="$(hn cursorpos)"
  hn clients -j | jq -e --arg c "$1" --argjson px "${pos%,*}" --argjson py "${pos#*, }" '
    any(.[]; .class == $c and $px >= .at[0] and $px <= (.at[0] + .size[0])
             and $py >= .at[1] and $py <= (.at[1] + .size[1]))' >/dev/null
}

# shot FILE [OUTPUT]   Picture of a virtual screen.
shot() {
  WAYLAND_DISPLAY="$SC_SOCKET" grim -o "${2:-SCTEST}" "$1"
}
