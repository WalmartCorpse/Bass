#!/usr/bin/env bash
# bass oc start [--yes] | stop | on | off | reset | status [--json] - automatic
# overclocking: finds this PC's own CPU undervolt (Curve Optimizer, per core)
# and GPU clock offsets, and keeps them on.
# shellcheck shell=bash
#
# Everything real happens as root in libexec/bass-oc (what it changes, its
# files and how it survives a freeze are described there); this file asks,
# refuses while a game runs or Boost is on, and says how it is going, from
# the world-readable /var/lib/bass/oc/{state,profile}.json.
# Not to be confused with `bass tune <game>`, which picks Bass settings for
# one game and changes no clocks.

# shellcheck source=packages/bass-cli/lib/game-run.sh
. "${BASS_LIB:-/usr/lib/bass}/game-run.sh" 2>/dev/null || bass_game_running() { return 1; }

_OC_WARNING="Bass will test your processor and graphics card for about 4 hours, best overnight.
- Save your work and close everything first. Leave the PC alone until it is done.
- The PC can freeze and restart by itself, more than once. That is how it finds the limit; it goes on by itself after each restart.
- If it stays frozen for more than 3 minutes, hold the power button to turn it off, then turn it on again.
- A backup first is a good idea: a PC that freezes can damage a file that is being written."

_oc_dir() { bass_path /var/lib/bass/oc; }

# _oc_json: one object: state (none|running|waiting|stopped|failed|on|off),
# text, percent, cpu (offsets or null), gpu, gain, note,
# and with --json also summary (what status prints).
#   waiting  the search is unfinished but not running (the PC just started)
_oc_json() {
  local d running=false active=false
  d="$(_oc_dir)"
  [[ -e "$d/active" ]] && active=true
  systemctl is-active --quiet bass-oc-tune.service 2>/dev/null && running=true
  jq -n --argjson running "$running" --argjson active "$active" \
    --slurpfile s <(cat "$d/state.json" 2>/dev/null) --slurpfile p <(cat "$d/profile.json" 2>/dev/null) '
    ($s[0] // null) as $s | ($p[0] // null) as $p |
    # share of the work done, by phase; inside a phase by what is finished
    (if $s == null then 0
     elif $s.phase == "start" then 0
     elif $s.phase == "cpu" then 2 + 5 * ([$s.cpu[] | select(.done)] | length)
     elif $s.phase == "cpusoak" then 42
     elif $s.phase == "gpu" then (if $s.core.done then 70 else 52 end)
     elif $s.phase == "both" then 85
     elif $s.phase == "gain" then 97
     else 100 end) as $pct |
    {state: (if $running then "running" elif $active then "waiting"
             elif $s != null and $s.phase != "finish" and $s.text != "Stopped" then "failed"
             elif $s != null and $s.phase != "finish" then "stopped"
             elif $p == null then "none" elif $p.on then "on" else "off" end),
     text: ($s.text // ""), percent: $pct, watchdog: ($s.watchdog // false), restarts: ($s.crashes // 0),
     parts: ($s.parts // {}), kept: ($p != null), on: ($p.on // false),
     cpu: $p.cpu, gpu: $p.gpu, gain: ($p.gain // {}), note: ($p.note // ""), made: ($p.made // 0)}'
}

# _oc_text <json>: the same for people.
_oc_text() {
  jq -r '
    def kept: [
      (if .cpu and any(.cpu[]; . != 0) then "Processor: Curve Optimizer " + ([.cpu[] | tostring] | join(", ")) + " (cores 1 to 8)" else empty end),
      (if .gpu then "Graphics card: +\(.gpu.core) MHz, memory +\(.gpu.mem / 2 | floor) MHz, highest power limit" else empty end),
      (if (.gain | length) > 0 then "Gained in the Bass test: graphics \(.gain.fps // 0) %, graphics memory \(.gain.mem // 0) %" else empty end)];
    def why: [.parts | to_entries[] | select(.value | type == "string") |
      (if .key == "cpu" then "Processor" else "Graphics card" end) + " not tuned: " + .value + "."];
    (if .state == "running" then ["Automatic overclocking: \(.percent) % done. \(.text)."]
     elif .state == "waiting" then ["Automatic overclocking: goes on in a moment (\(.percent) % done)."]
     elif .state == "failed" then ["Automatic overclocking did not finish. \(.text)."]
     elif .state == "stopped" then ["Automatic overclocking: stopped at \(.percent) %. Start goes on from there."]
     elif .state == "none" then ["Automatic overclocking: not done yet."]
     elif .state == "off" then ["Automatic overclocking: off."]
     elif .cpu == null and .gpu == null or ((kept | length) == 0) then ["Automatic overclocking: done. Stock settings were already the best."]
     else ["Automatic overclocking: on."] end
     + (if .kept then kept else [] end)
     + (if .state == "none" then [] else why end)
     + (if .note != "" then [.note + "."] else [] end)) | .[]' <<<"$1"
}

_oc_start() {
  local yes="$1" answer=""
  [[ "$(bass_state_get boost)" == on ]] && bass_die 1 "Bass Boost is on. Close your game and turn Boost off, then start again."
  bass_game_running && bass_die 1 "a game is running. Close it, then start again."
  systemctl --user is-active --quiet bass-prepare.service 2>/dev/null && bass_die 1 "Bass is preparing a game. Wait, or stop it: bass prepare stop"
  [[ -f "$(bass_path /run/bass)/vr" ]] && bass_die 1 "VR is on. Turn it off first: bass vr off"
  if systemctl is-active --quiet bass-oc-tune.service 2>/dev/null; then
    echo "Automatic overclocking is already running."
    return 0
  fi
  if ((!yes)); then
    printf '%s\n' "$_OC_WARNING"
    [[ -t 0 ]] || bass_die 1 "add --yes to start without the question"
    read -r -p "Start now? [y/N] " answer
    [[ "$answer" == [yY]* ]] || { echo "Not started."; return 0; }
  fi
  bass_root oc-start || bass_die 1 "could not start automatic overclocking"
  echo "Started. See how it is going: bass oc status"
}

bass_oc_main() {
  local action="" json=0 yes=0 a st
  for a in "$@"; do
    case "$a" in
      --json) json=1 ;;
      --yes) yes=1 ;;
      -*) action=bad ;;
      *) if [[ -z "$action" ]]; then action="$a"; else action=bad; fi ;;
    esac
  done
  case "$action" in
    start) _oc_start "$yes" ;;
    stop)
      bass_root oc-stop || bass_die 1 "could not stop it"
      echo "Stopped. The PC is at stock settings; what it found so far is kept for the next start."
      ;;
    on)
      [[ -f "$(_oc_dir)/profile.json" ]] || bass_die 1 "nothing to turn on yet: run bass oc start first."
      bass_root oc-on || bass_die 1 "could not turn it on: $(jq -r '.note // ""' "$(_oc_dir)/profile.json" 2>/dev/null)"
      echo "Automatic overclocking: on."
      ;;
    off)
      bass_root oc-off || bass_die 1 "could not turn it off; restart the PC to be sure"
      echo "Automatic overclocking: off."
      ;;
    reset)
      bass_root oc-reset || bass_die 1 "could not forget the settings"
      echo "Forgotten. The PC is at stock settings."
      ;;
    status)
      st="$(_oc_json)" || bass_die 1 "could not read the state"
      if ((json)); then jq -c --arg said "$(_oc_text "$st")" '. + {summary: $said}' <<<"$st"; else _oc_text "$st"; fi
      ;;
    *)
      cat >&2 <<'USAGE'
Usage: bass oc start [--yes]    (find this PC's best clocks: about 4 hours, overnight)
       bass oc stop             (stop the search; start goes on from there)
       bass oc on|off           (use the settings it found, or stock)
       bass oc reset            (forget them)
       bass oc status [--json]
USAGE
      return 2
      ;;
  esac
}
