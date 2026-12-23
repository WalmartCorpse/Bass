#!/usr/bin/env bash
# Hear-better audio (spec "Hear-better audio"), sourced by lib/audio.sh:
#   bass audio hear on [surround] [eq] | off | status [--json]
# shellcheck shell=bash
#
# Off by default. On writes two user drop-ins and restarts PipeWire:
#  ~/.config/pipewire/pipewire.conf.d/60-bass-hear.conf
#     PipeWire filter chains (they run inside PipeWire, only while sound
#     plays through them; no extra program):
#       bass_hear_game    "Bass Game (surround)": 7.1 in, headphone virtual
#                         surround (HRTF: the Neumann KU100 head from
#                         bass-hrtf, else libmysofa's MIT KEMAR), then
#                         the HD 280 PRO correction, then a limiter at
#                         -1 dBFS -> GoXLR Game (Line1)
#       bass_hear_game_comp    the same plus competitive tuning
#       bass_hear_game_stereo  correction and limiter only (see "Game sinks")
#                         (also takes the stereo streams of a 7.1 game, moved
#                         there by the game's helper, bass_helper_stereo)
#       bass_hear_chat    voice clarity (high-pass 90 Hz, +3 dB at 3 kHz) and
#                         correction -> GoXLR Chat (Headphones)
#       bass_hear_music   correction only -> GoXLR Music (Line2)
#       bass_hear_system  correction only -> GoXLR System (Speaker); also the
#                         default output while on (priority.session 2600)
#  ~/.config/pipewire/pipewire-pulse.conf.d/60-bass-hear.conf
#     the 1.0 routing rules again, pointing at those sinks (a later file's
#     rules win).
# While this is on, bass-game points games at the game sinks (PULSE_SINK;
# the per-game choice adds PULSE_PROP bass.game.sound, see the pulse rules),
# so Proton games see a 7.1 device and output real surround.
# Correction: AutoEq, oratory1990 measurement of the Sennheiser HD 280 Pro
# (github.com/jaakkopasanen/AutoEq, MIT licence), preamp -5.8 dB so it never
# clips. "on surround" or "on eq" picks one part; "on" is both.
# Off removes both files: routing is exactly the 1.0 routing again.

# Head models for the 7.1: the Neumann KU100 (SADIE II, package bass-hrtf),
# and MIT KEMAR (libmysofa) when that file is not there. No owner choice.
_HEAR_SOFA_KU100=/usr/share/bass/hrtf/sadie-ii-ku100-48k.sofa
_HEAR_SOFA_KEMAR=/usr/share/libmysofa/MIT_KEMAR_normal_pinna.sofa
_HEAR_GOXLR=alsa_output.usb-TC-Helicon_GoXLRMini-00.HiFi

# HD 280 PRO, AutoEq oratory1990 ParametricEQ: type freq gain q
_HEAR_EQ=(
  "bq_lowshelf 105 -4.2 0.70"
  "bq_peaking 475 -2.1 0.42"
  "bq_peaking 3946 5.9 1.82"
  "bq_peaking 77 4.7 2.17"
  "bq_peaking 41 -3.0 1.35"
  "bq_highshelf 10000 3.0 0.70"
  "bq_peaking 126 -3.7 3.71"
  "bq_peaking 178 2.3 3.81"
  "bq_peaking 101 2.7 6.00"
  "bq_peaking 7834 1.1 3.95"
)
_HEAR_PREAMP=0.5129 # -5.8 dB

_hear_pw_file() { bass_path "${XDG_CONFIG_HOME:-$HOME/.config}/pipewire/pipewire.conf.d/60-bass-hear.conf"; }
_hear_pulse_file() { bass_path "${XDG_CONFIG_HOME:-$HOME/.config}/pipewire/pipewire-pulse.conf.d/60-bass-hear.conf"; }

# _hear_sofa: the head model a drop-in written now names. Its file is missing
# only when both are.
_hear_sofa() {
  if [[ -f "$(bass_path "$_HEAR_SOFA_KU100")" ]]; then
    echo "$_HEAR_SOFA_KU100"
  else
    echo "$_HEAR_SOFA_KEMAR"
  fi
}

# _hear_eq_nodes <prefix>: filter-chain nodes for the correction (preamp + 10).
_hear_eq_nodes() {
  local p="$1" i=0 t f g q
  printf '                    { type = builtin label = linear name = %s_pre control = { "Mult" = %s "Add" = 0.0 } }\n' "$p" "$_HEAR_PREAMP"
  for i in "${!_HEAR_EQ[@]}"; do
    read -r t f g q <<<"${_HEAR_EQ[$i]}"
    printf '                    { type = builtin label = %s name = %s_%d control = { "Freq" = %s "Q" = %s "Gain" = %s } }\n' "$t" "$p" "$((i + 1))" "$f" "$q" "$g"
  done
}

# _hear_eq_links <prefix>: links pre -> 1 -> ... -> 10.
_hear_eq_links() {
  local p="$1" i prev="$1_pre"
  for i in $(seq 1 "${#_HEAR_EQ[@]}"); do
    printf '                    { output = "%s:Out" input = "%s_%d:In" }\n' "$prev" "$p" "$i"
    prev="${p}_$i"
  done
}

# _hear_stereo_sink <name> <description> <target> <eq 0|1> <voice 0|1> <priority>
_hear_stereo_sink() {
  local name="$1" desc="$2" target="$3" eq="$4" voice="$5" prio="$6"
  cat <<EOF
    { name = libpipewire-module-filter-chain
        flags = [ nofail ]
        args = {
            node.description = "$desc"
            media.name       = "$desc"
            filter.graph = {
                nodes = [
EOF
  if ((voice)); then
    printf '                    { type = builtin label = bq_highpass name = v_hp control = { "Freq" = 90.0 "Q" = 0.7 } }\n'
    printf '                    { type = builtin label = bq_peaking name = v_pres control = { "Freq" = 3000.0 "Q" = 1.0 "Gain" = 3.0 } }\n'
  fi
  if ((eq)); then
    _hear_eq_nodes e
  fi
  if ! ((voice || eq)); then
    printf '                    { type = builtin label = copy name = pass }\n'
  fi
  echo "                ]"
  echo "                links = ["
  if ((voice)); then
    printf '                    { output = "v_hp:Out" input = "v_pres:In" }\n'
    ((eq)) && printf '                    { output = "v_pres:Out" input = "e_pre:In" }\n'
  fi
  ((eq)) && _hear_eq_links e
  echo "                ]"
  cat <<EOF
            }
            audio.channels = 2
            audio.position = [ FL FR ]
            capture.props = {
                node.name      = "$name"
                media.class    = Audio/Sink
                priority.session = $prio
            }
            playback.props = {
                node.name      = "$name.out"
                node.passive   = true
                target.object  = "$target"
            }
        }
    }
EOF
}

# --- Game sinks -----------------------------------------------------------
# Three sinks, all -> GoXLR Game (Line1), all ending in the limiter (1.2.1):
#   bass_hear_game         full sound: 7.1 -> HRTF -> correction -> limiter
#   bass_hear_game_comp    stereo, never 7.1 (the game does its own 3D
#                          sound): correction -> competitive tuning (EQ that
#                          lifts footsteps and callouts, lowers rumble;
#                          compressor) -> limiter
#   bass_hear_game_stereo  stereo: correction -> limiter
# bass-game picks one per game (PULSE_PROP bass.game.sound=surround|comp|
# stereo, matched by the pulse rules below). "on eq" (no surround): there is
# no 7.1, so bass_hear_game is stereo too:
# bass_hear_game = bass_hear_game_stereo (correction), bass_hear_game_comp =
# correction + competitive tuning. "on surround" (no eq): no correction in
# any of the three, as in every other Bass sink.
#
# Loudness (1.2.1 fix: surround was ~15 dB quieter, mixer 0.35 x preamp
# 0.51). The front inputs (FL FR) are at unity, so a front channel's path
# through the 7.1 sink has the same configured gain as through the stereo
# sink (mixer 1.0 x preamp, against preamp), within the 1 dB target.
# Assumption: the SOFA HRTF counts as unity gain (the test sums the
# configured gains in the graph; the HRTF's own level is not part of that
# sum). Channels adding up can go over 0 dBFS: PipeWire mixes in float, so
# nothing clips inside the graph, and the limiter at the end holds every game
# sink at -1 dBFS.
#
# Downmix gains (1.4; 1.3 had 1.0 for all eight, so a busy 7.1 scene summed
# far above one channel and the limiter flattened it). ITU-R BS.775 style,
# the same numbers as PipeWire's own channelmix defaults (center-level,
# surround-level 0.707, lfe-level 0.5 in channelmix-ops.h): the fronts carry
# the mix at 1.0; centre, sides and rears at 0.707 (-3 dB: two such channels
# summed by power equal one front); LFE at 0.5 (-6 dB, headphones need far
# less low end than a subwoofer room). In _HEAR_MIX order FL FR FC LFE RL RR
# SL SR, the mixer's "Gain 1".."Gain 8".
# LFE has no direction (and the old elevation -60 was outside the MIT KEMAR
# set's -40..+90), so it skips the head model: it goes straight to both ear
# mixers through a 120 Hz low-pass (1.5; the LFE channel is bass only).
#
# LSP LV2 plugins (package lsp-plugins-lv2). URIs and control port symbols are
# from the plugin's own LV2 description, lsp-plugins.lv2/limiter_stereo.ttl
# and compressor_stereo.ttl (lsp-plugins-lv2 1.2.14, the same symbols as the
# 1.2.x Arch package), read from
# http://archive.ubuntu.com/ubuntu/pool/universe/l/lsp-plugins/lsp-plugins-lv2_1.2.14-1_amd64.deb
# (lv2info is not available where this was written; `lv2info <uri>` on the
# PC lists the same ports). Gain ports (th, al, mk) are linear, not dB.
# Audio ports: in_l in_r out_l out_r.
#   limiter_stereo: th = threshold (0.891251 = -1 dB); boost = "gain boost",
#     which would add back the threshold so peaks land at 0 dBFS (Easy
#     Effects' manual, https://wwmm.github.io/easyeffects/limiter.html):
#     off, so peaks stay at -1 dBFS.
#     Timing, chosen for games and to be checked by ear on the PC:
#     lk = lookahead 1.5 ms (LSP default 5 ms adds latency for nothing in
#     competitive shooters); rt = release 20 ms, the port's maximum (range
#     0.25-20 ms; PipeWire clamps larger values to it), longer than one 60 Hz
#     cycle (16.7 ms) so heavy gain reduction does not distort low
#     frequencies (the 5 ms default is shorter than that); at = attack 1 ms
#     (range 0.25-20 ms), kept <= the lookahead so the lookahead covers the
#     whole attack and peaks cannot overshoot -1 dBFS (the 5 ms default is
#     longer than the 1.5 ms lookahead).
#   compressor_stereo: cm = mode (0 = downward), al = attack threshold
#     (0.031623 = -30 dB), cr = ratio, at/rt = attack/release ms,
#     mk = makeup (1.995262 = +6 dB).
# PipeWire filter-chain LV2 node syntax (docs.pipewire.org,
# page_module_filter_chain): { type = lv2 plugin = "<uri>" name = <n>
# control = { "<port symbol>" = <value> } }; ports are "<name>:<symbol>".
_HEAR_LSP=http://lsp-plug.in/plugins/lv2
declare -gA _HEAR_MIX=([FL]=1.0 [FR]=1.0 [FC]=0.707 [LFE]=0.5 [RL]=0.707 [RR]=0.707 [SL]=0.707 [SR]=0.707)
_HEAR_LIMIT='"th" = 0.891251 "boost" = 0 "lk" = 1.5 "at" = 1.0 "rt" = 20.0'
_HEAR_COMP='"cm" = 0 "al" = 0.031623 "cr" = 3.0 "at" = 5.0 "rt" = 80.0 "mk" = 1.995262'
# Competitive tuning, before the compressor: type freq gain q
_HEAR_COMP_EQ=(
  "bq_lowshelf 120 -4.0 0.7"
  "bq_peaking 2500 4.0 0.9"
  "bq_peaking 5000 2.0 1.5"
)

# Graph builder for the game sinks (explicit L/R paths: the stereo LV2 nodes
# cannot be duplicated per channel like the mono builtin chains above).
# Uses the caller's locals: nodes links (arrays), head tail (assoc, by L/R).
_hg_node() { nodes+=("                    $1"); }
# _hg_step <L|R> <in port> <out port>: append a stage to one side.
_hg_step() {
  if [[ -n "${tail[$1]:-}" ]]; then
    links+=("                    { output = \"${tail[$1]}\" input = \"$2\" }")
  else
    head[$1]="$2"
  fi
  tail[$1]="$3"
}
# _hg_stereo <name>: a stereo LV2 node (in_l/in_r -> out_l/out_r) on both sides.
_hg_stereo() {
  _hg_step L "$1:in_l" "$1:out_l"
  _hg_step R "$1:in_r" "$1:out_r"
}

# _hear_game_sink <node> <description> <surround 0|1> <eq 0|1> <comp 0|1>
_hear_game_sink() {
  local node="$1" desc="$2" sur="$3" eq="$4" comp="$5" ch az s i t f g q
  local -a nodes=() links=() ins=()
  local -A head=() tail=()
  local sofa
  local -a chans=(FL FR FC LFE RL RR SL SR)
  local -A azim=([FL]=30 [FR]=330 [FC]=0 [LFE]=0 [RL]=150 [RR]=210 [SL]=90 [SR]=270)
  if ((sur)); then
    local gains=""
    sofa="$(_hear_sofa)"
    i=1
    for ch in "${chans[@]}"; do
      if [[ "$ch" == LFE ]]; then
        _hg_node '{ type = builtin label = bq_lowpass name = lfe control = { "Freq" = 120.0 "Q" = 0.707 } }'
        ins+=("lfe:In")
      else
        az="${azim[$ch]}"
        _hg_node "$(printf '{ type = sofa label = spatializer name = sp%s config = { filename = "%s" } control = { "Azimuth" = %s.0 "Elevation" = 0.0 "Radius" = 3.0 } }' \
          "$ch" "$sofa" "$az")"
        ins+=("sp$ch:In")
      fi
      gains+="\"Gain $i\" = ${_HEAR_MIX[$ch]} "
      i=$((i + 1))
    done
    for s in L R; do
      _hg_node "{ type = builtin label = mixer name = mix$s control = { ${gains% } } }"
      i=1
      for ch in "${chans[@]}"; do
        if [[ "$ch" == LFE ]]; then
          links+=("                    { output = \"lfe:Out\" input = \"mix$s:In $i\" }")
        else
          links+=("                    { output = \"sp$ch:Out $s\" input = \"mix$s:In $i\" }")
        fi
        i=$((i + 1))
      done
      tail[$s]="mix$s:Out"
    done
  fi
  for s in L R; do
    if ((eq)); then
      _hg_node "$(printf '{ type = builtin label = linear name = e%s_pre control = { "Mult" = %s "Add" = 0.0 } }' "$s" "$_HEAR_PREAMP")"
      _hg_step "$s" "e${s}_pre:In" "e${s}_pre:Out"
      for i in "${!_HEAR_EQ[@]}"; do
        read -r t f g q <<<"${_HEAR_EQ[$i]}"
        _hg_node "$(printf '{ type = builtin label = %s name = e%s_%d control = { "Freq" = %s "Q" = %s "Gain" = %s } }' "$t" "$s" "$((i + 1))" "$f" "$q" "$g")"
        _hg_step "$s" "e${s}_$((i + 1)):In" "e${s}_$((i + 1)):Out"
      done
    fi
    if ((comp)); then
      for i in "${!_HEAR_COMP_EQ[@]}"; do
        read -r t f g q <<<"${_HEAR_COMP_EQ[$i]}"
        _hg_node "$(printf '{ type = builtin label = %s name = c%s_%d control = { "Freq" = %s "Q" = %s "Gain" = %s } }' "$t" "$s" "$((i + 1))" "$f" "$q" "$g")"
        _hg_step "$s" "c${s}_$((i + 1)):In" "c${s}_$((i + 1)):Out"
      done
    fi
  done
  if ((comp)); then
    _hg_node "{ type = lv2 plugin = \"$_HEAR_LSP/compressor_stereo\" name = comp control = { $_HEAR_COMP } }"
    _hg_stereo comp
  fi
  _hg_node "{ type = lv2 plugin = \"$_HEAR_LSP/limiter_stereo\" name = lim control = { $_HEAR_LIMIT } }"
  _hg_stereo lim
  ((sur)) || ins=("${head[L]}" "${head[R]}")

  cat <<EOF
    { name = libpipewire-module-filter-chain
        flags = [ nofail ]
        args = {
            node.description = "$desc"
            media.name       = "$desc"
            filter.graph = {
                nodes = [
EOF
  printf '%s\n' "${nodes[@]}"
  echo "                ]"
  echo "                links = ["
  ((${#links[@]})) && printf '%s\n' "${links[@]}"
  echo "                ]"
  printf '                inputs  = [%s ]\n' "$(printf ' "%s"' "${ins[@]}")"
  printf '                outputs = [ "%s" "%s" ]\n' "${tail[L]}" "${tail[R]}"
  if ((sur)); then
    set -- 8 "FL FR FC LFE RL RR SL SR"
  else
    set -- 2 "FL FR"
  fi
  # channelmix.upmix = false (also in the pulse rules): a stereo stream stays
  # on FL/FR of the 7.1 sink instead of being spread over all eight.
  cat <<EOF
            }
            capture.props = {
                node.name      = "$node"
                media.class    = Audio/Sink
                audio.channels = $1
                audio.position = [ $2 ]
                channelmix.upmix = false
                priority.session = 1000
            }
            playback.props = {
                node.name      = "$node.out"
                node.passive   = true
                audio.channels = 2
                audio.position = [ FL FR ]
                target.object  = "${_HEAR_GOXLR}__Line1__sink"
            }
        }
    }
EOF
}

_hear_pw_conf() {
  local sur="$1" eq="$2"
  echo "# Bass hear-better audio (bass audio hear on|off). Generated; do not edit."
  echo "context.modules = ["
  if ((sur)); then
    _hear_game_sink bass_hear_game "Bass Game (surround)" 1 "$eq" 0
  else
    _hear_game_sink bass_hear_game "Bass Game" 0 "$eq" 0
  fi
  # Competitive games (CS2, Deadlock, ...) make their own 3D headphone sound
  # (Steam Audio HRTF). Bass's 7.1 HRTF on top of that turned it into 3D twice:
  # left and right pulled toward virtual front speakers, detail smeared. So the
  # competitive sink is always stereo: correction + competitive tuning only.
  _hear_game_sink bass_hear_game_comp "Bass Game (competitive)" 0 "$eq" 1
  _hear_game_sink bass_hear_game_stereo "Bass Game (stereo)" 0 "$eq" 0
  _hear_stereo_sink bass_hear_chat "Bass Chat (voice clarity)" "${_HEAR_GOXLR}__Headphones__sink" "$eq" 1 1000
  _hear_stereo_sink bass_hear_music "Bass Music" "${_HEAR_GOXLR}__Line2__sink" "$eq" 0 1000
  _hear_stereo_sink bass_hear_system "Bass System" "${_HEAR_GOXLR}__Speaker__sink" "$eq" 0 2600
  echo "]"
}

# _hear_rule <target> <match lines...>
# Game sinks also get channelmix.upmix = false: a stereo game stays on FL/FR
# and is never spread into centre and rears, whatever a distro or user sets
# for PipeWire's channelmix (research 1.4, B1).
_hear_rule() {
  local target="$1" m extra=""
  shift
  [[ "$target" == bass_hear_game* ]] && extra=" channelmix.upmix = false"
  echo "  {"
  echo "    matches = ["
  for m in "$@"; do echo "      { media.class = \"Stream/Output/Audio\", $m }"; done
  echo "    ]"
  echo "    actions = { update-props = { target.object = \"$target\" state.restore-target = false$extra } }"
  echo "  }"
}

# Per-game sound: bass-game starts a game with PULSE_PROP="bass.game.sound=
# surround|comp|stereo" (pipewire-pulse copies the client's properties onto
# its streams). These rules come first. PipeWire applies EVERY matching rule
# in order and a later one overrides an earlier one (pw_conf_match_rules in
# src/pipewire/conf.c, PipeWire 1.6.11), so order alone cannot make them win:
# the generic game rule after them also requires bass.game.sound to be unset
# (null), and never touches a stream that carries its own choice.
_hear_pulse_conf() {
  local nop='bass.game.sound = null'
  echo "# Bass hear-better audio routing (bass audio hear on|off). Generated; do not edit."
  echo "# Same matches as /usr/share/pipewire/pipewire-pulse.conf.d/50-bass-goxlr-routing.conf,"
  echo "# after the per-game sound rules (bass.game.sound, set by bass-game)."
  echo "stream.rules = ["
  _hear_rule bass_hear_game 'bass.game.sound = "surround"'
  _hear_rule bass_hear_game_comp 'bass.game.sound = "comp"'
  _hear_rule bass_hear_game_stereo 'bass.game.sound = "stereo"'
  _hear_rule bass_hear_game "$nop, application.process.binary = \"~^(steam|steamwebhelper)\$\"" \
    "$nop, application.process.binary = \"~^gamescope\"" \
    "$nop, application.process.binary = \"~^wine(64)?-preloader\$\"" \
    "$nop, application.name = \"~[.](exe|EXE)\$\""
  _hear_rule bass_hear_chat 'application.process.binary = "vesktop"' 'application.name = "~^[Vv]esktop$"'
  _hear_rule bass_hear_system 'application.process.binary = "~^zen(-bin)?$"' 'application.name = "~^Zen( Browser)?$"'
  _hear_rule bass_hear_music 'application.process.binary = "spotify"'
  echo "]"
}

# The head model the running sound server loaded: a marker with the file the
# 7.1 drop-in named when PipeWire last started with it (a restart here, or the
# login). Empty: no 7.1. No marker: not known.
_hear_head_marker() { bass_path "${XDG_STATE_HOME:-$HOME/.local/state}/bass/hear-head"; }
_hear_dropin_head() { sed -n 's/.*filename = "\([^"]*\)".*/\1/p' "$(_hear_pw_file)" 2>/dev/null | head -n1; }
# _hear_mark_running: record the drop-in's head as the one running. Best effort.
_hear_mark_running() {
  local m
  m="$(_hear_head_marker)"
  if [[ -f "$(_hear_pw_file)" ]]; then
    mkdir -p "${m%/*}" 2>/dev/null && { _hear_dropin_head >"$m"; } 2>/dev/null
  else
    rm -f "$m"
  fi
  return 0
}

_hear_restart() {
  command -v systemctl >/dev/null 2>&1 || return 0
  if systemctl --user restart pipewire.service pipewire-pulse.service wireplumber.service 2>/dev/null; then
    _hear_mark_running
  else
    echo "bass audio: restart PipeWire (or log out and in) to apply" >&2
  fi
  # Vesktop (Electron) keeps a device list from before the restart and then
  # shows "No Input Devices" until it is restarted itself (seen on the owner's
  # PC). Not restarted for him: he may be in a call.
  if pgrep -u "$(id -u)" -x vesktop >/dev/null 2>&1; then
    echo "Vesktop is open: restart it so it sees the new sound devices (tray icon > Quit, then start it again)."
    notify-send --app-name=Bass --icon=bass-hear "Restart Vesktop" \
      "Sound was restarted. Quit Vesktop (tray icon > Quit) and start it again so Discord finds your mic and headphones." \
      >/dev/null 2>&1 || true
  fi
}

_hear_on() {
  local sur=1 eq=1 a pw pu
  if (($#)); then
    sur=0 eq=0
    for a in "$@"; do
      case "$a" in
        surround) sur=1 ;;
        eq) eq=1 ;;
        *) echo "Usage: bass audio hear on [surround] [eq]" >&2; return 2 ;;
      esac
    done
  fi
  if ((sur)) && [[ ! -f "$(bass_path "$(_hear_sofa)")" ]]; then
    bass_die 3 "the head model for virtual surround is missing ($_HEAR_SOFA_KU100 from bass-hrtf, or $_HEAR_SOFA_KEMAR from libmysofa)"
  fi
  _hear_write "$sur" "$eq"
  bass_conf_set HEAR "surround=$sur eq=$eq"
  _hear_restart
  echo "Hear-better: on ($( ((sur)) && echo "virtual surround for games")$( ((sur && eq)) && echo ", ")$( ((eq)) && echo "HD 280 PRO correction"))."
}

_hear_off() {
  rm -f "$(_hear_pw_file)" "$(_hear_pulse_file)"
  bass_conf_set HEAR off
  _hear_restart
  echo "Hear-better: off (normal GoXLR routing)."
}

# _hear_head: the head model the 7.1 drop-in names, if its file is there:
# ku100 or kemar, else nothing (the 7.1 sink cannot load without its file).
_hear_head() {
  local f
  f="$(_hear_dropin_head)"
  [[ -n "$f" && -f "$(bass_path "$f")" ]] || return 0
  case "$f" in
    "$_HEAR_SOFA_KU100") echo ku100 ;;
    "$_HEAR_SOFA_KEMAR") echo kemar ;;
  esac
}

# _hear_head_pending: 0 when the drop-in names another head model than the
# one the running sound server loaded.
_hear_head_pending() {
  local m
  m="$(_hear_head_marker)"
  [[ -f "$m" && "$(cat "$m" 2>/dev/null)" != "$(_hear_dropin_head)" ]]
}

# _hear_head_line <head>: the status line for _hear_head's answer. A drop-in
# that does not match what is installed is rewritten at the next login.
_hear_head_line() {
  local now next="MIT KEMAR"
  now="$(_hear_sofa)"
  [[ "$now" == "$_HEAR_SOFA_KU100" ]] && next="the Neumann KU100"
  case "$1" in
    ku100) echo "Head model: Neumann KU100 (SADIE II)" ;;
    kemar)
      if [[ "$now" == "$_HEAR_SOFA_KU100" ]]; then
        echo "Head model: MIT KEMAR (switches to the Neumann KU100 next time you log in)"
      else
        echo "Head model: MIT KEMAR (the KU100 head model is missing: install bass-hrtf)"
      fi
      ;;
    *)
      if [[ -f "$(bass_path "$now")" ]]; then
        echo "Head model: missing (the file the 7.1 uses is gone; switches to $next next time you log in)"
      else
        echo "Head model: missing (install bass-hrtf or libmysofa)"
      fi
      ;;
  esac
}

_hear_status() {
  local json="$1" on=false sur=false eq=false live=false model="" pending=false line
  if [[ -f "$(_hear_pw_file)" ]]; then
    on=true
    grep -q 'type = sofa' "$(_hear_pw_file)" && sur=true
    grep -q 'name = e_pre\|name = eL_pre' "$(_hear_pw_file)" && eq=true
    [[ "$sur" == true ]] && model="$(_hear_head)"
    [[ -n "$model" ]] && _hear_head_pending && pending=true
    live=null
    if bass_hear_live; then live=true; elif (($? == 1)); then live=false; fi
  fi
  if ((json)); then
    local j sinks='[]'
    [[ "$on" == true ]] && sinks='["bass_hear_game","bass_hear_game_comp","bass_hear_game_stereo"]'
    j="$(bass_json hear "$on" surround "$sur" eq "$eq" head "${model:-null}" head_pending "$pending")"
    printf '%s,"game_sinks":%s,"live":%s}\n' "${j%\}}" "$sinks" "$live"
  else
    echo "Hear-better: $([[ "$on" == true ]] && echo on || echo off) (surround: $sur, HD 280 PRO correction: $eq)"
    if [[ "$sur" == true ]]; then
      line="$(_hear_head_line "$model")"
      [[ "$pending" == true && "$line" != *"next time you log in"* ]] && line+=" (switches over next time you log in)"
      echo "$line"
    fi
    [[ "$live" == false ]] && echo "The 1.3 game sound switches over next time you log in (or now: bass audio hear migrate now)."
    return 0
  fi
}

# bass_hear_live: 0 when the sound server has all three 1.3 game sinks
# (bass_hear_game, _comp, _stereo), 1 when it answers without them, 2 when it
# cannot tell (no pactl, no server within 2 s). Without Steam's libraries:
# bass-game calls it from inside Steam's runtime.
bass_hear_live() {
  local out
  command -v pactl >/dev/null 2>&1 || return 2
  out="$(env -u LD_PRELOAD -u LD_LIBRARY_PATH timeout 2 pactl list short sinks 2>/dev/null </dev/null)" || return 2
  out="$(printf '%s\n' "$out" | cut -f2)"
  grep -qx bass_hear_game <<<"$out" && grep -qx bass_hear_game_comp <<<"$out" &&
    grep -qx bass_hear_game_stereo <<<"$out"
}

# --- Stereo-only games ------------------------------------------------------
# A game that only sends stereo would go through the 7.1 sink's head model as
# two virtual front speakers. No stream rule can tell: pipewire-pulse applies
# them before the stream's format is known. So while such a game runs, a
# helper unit (bass_run_helper stereo, started by bass-game) moves its
# 2-channel streams to bass_hear_game_stereo. A game that opens a 7.1 stream
# and fills only the fronts cannot be told apart.
_hear_pactl() { env -u LD_PRELOAD -u LD_LIBRARY_PATH timeout 2 pactl "$@" 2>/dev/null </dev/null; }

# The streams moved so far, by sink-input index, in the helper's shell: each
# is moved once, so one the owner moves back to bass_hear_game stays there.
declare -gA _HEAR_STEREO_MOVED

# bass_hear_stereo_scan: one pass; print the number of streams moved. Moved:
# a game's stream (bass.game.sound=surround) with 2 channels that is on
# bass_hear_game and was not moved before. 7.1 streams and streams on any
# other sink are left alone.
bass_hear_stereo_scan() {
  local sinks inputs from i n=0
  sinks="$(_hear_pactl list short sinks)" || sinks=""
  from="$(awk -F'\t' '$2 == "bass_hear_game" { print $1; exit }' <<<"$sinks")"
  if [[ "$from" =~ ^[0-9]+$ ]] && cut -f2 <<<"$sinks" | grep -qx bass_hear_game_stereo &&
    inputs="$(_hear_pactl -f json list sink-inputs)"; then
    while IFS= read -r i; do
      [[ "$i" =~ ^[0-9]+$ && -z "${_HEAR_STEREO_MOVED[$i]:-}" ]] || continue
      _hear_pactl move-sink-input "$i" bass_hear_game_stereo >/dev/null || continue
      _HEAR_STEREO_MOVED[$i]=1
      n=$((n + 1))
    done < <(jq -r --argjson from "$from" '.[]
      | select(.sink == $from and .properties."bass.game.sound" == "surround"
          and (.sample_specification | tostring | test("^\\S+ 2ch")))
      | .index' <<<"$inputs" 2>/dev/null)
  fi
  echo "$n"
}

# bass_helper_stereo <pid>: the helper's body: scan every
# BASS_HEAR_STEREO_POLL seconds (2) while bass-game <pid> runs and its record
# exists.
bass_helper_stereo() {
  local pid="$1" poll="${BASS_HEAR_STEREO_POLL:-2}"
  [[ "$poll" =~ ^[0-9]+([.][0-9]+)?$ && "$poll" =~ [1-9] ]] || poll=2
  while kill -0 "$pid" 2>/dev/null && bass_run_get "$pid" APPID >/dev/null; do
    bass_hear_stereo_scan >/dev/null
    sleep "$poll"
  done
}

# _hear_parts: "<surround> <eq>" (0/1) of the hear-better that is on: from
# bass.conf HEAR (written by every `hear on` since 1.2), else from the drop-in
# itself; neither found = both (plain `bass audio hear on`).
_hear_parts() {
  local h sur=0 eq=0 f re='^surround=([01]) eq=([01])$'
  h="$(bass_conf_get HEAR | tail -n1)"
  if [[ "$h" =~ $re ]]; then
    echo "${BASH_REMATCH[1]} ${BASH_REMATCH[2]}"
    return 0
  fi
  f="$(_hear_pw_file)"
  grep -q 'type = sofa' "$f" 2>/dev/null && sur=1
  grep -q 'name = e_pre\|name = eL_pre' "$f" 2>/dev/null && eq=1
  ((sur || eq)) || { sur=1 eq=1; }
  echo "$sur $eq"
}

# _hear_write <surround> <eq>: (re)write both drop-ins; nothing restarted.
_hear_write() {
  local sur="$1" eq="$2" pw pu
  pw="$(_hear_pw_file)"
  pu="$(_hear_pulse_file)"
  mkdir -p "${pw%/*}" "${pu%/*}" || bass_die 1 "cannot create PipeWire config folders"
  _hear_put "$pw" _hear_pw_conf "$sur" "$eq" || bass_die 1 "could not write $pw"
  _hear_put "$pu" _hear_pulse_conf || bass_die 1 "could not write $pu"
}

# _hear_put <file> <generator> [args]: the generator's output into <file>
# atomically: a mktemp file in the same folder (two runs at once cannot share
# a temporary name), then mv. The temporary file goes if anything fails.
_hear_put() {
  local dest="$1" t
  shift
  t="$(mktemp "$dest.XXXXXX")" || return 1
  if "$@" >"$t" && chmod 644 "$t" && mv -f "$t" "$dest"; then
    return 0
  fi
  rm -f "$t"
  return 1
}

# _hear_surround_stale <drop-in>: 0 when it has 7.1 and lacks the LFE
# low-pass or names another head model than a fresh one would.
_hear_surround_stale() {
  grep -q 'type = sofa' "$1" || return 1
  grep -q 'label = bq_lowpass name = lfe' "$1" || return 0
  grep 'filename =' "$1" | grep -qvF "filename = \"$(_hear_sofa)\""
}

# bass_hear_migrate [now]: Bass 1.2 left drop-ins without the competitive and
# stereo game sinks, the limiter and the per-game rules, and `status` still
# says on; Bass 1.3 left them without the 1.4 7.1 (downmix gains, LFE
# without HRTF, the channelmix.upmix pin, which marks a 1.4 drop-in); Bass 1.4
# left the LFE without its low-pass. A 7.1 drop-in that names another head
# model than _hear_sofa (bass-hrtf arrived or went) is out of date too.
# While hear-better is on and its drop-ins lack them, rewrite both
# with the same parts (surround, eq). No marker: an up-to-date drop-in is
# left alone, so it runs on every game start (bass-game) and Sound page load.
# Sound is not restarted (a game or a call may be running): the new sinks
# come with the next login. "now" rewrites whenever hear-better is on and
# restarts sound. Skipped (exit 0) if surround is on but its head model is gone.
# Sets _HEAR_MIGRATED=1 when it rewrote the drop-ins.
bass_hear_migrate() {
  local now="${1:-}" pw pu sur eq
  _HEAR_MIGRATED=0
  pw="$(_hear_pw_file)"
  pu="$(_hear_pulse_file)"
  [[ -f "$pw" ]] || return 0
  if [[ "$now" != now ]] && ! _hear_surround_stale "$pw" &&
    grep -q 'bass_hear_game_comp' "$pw" && grep -q 'channelmix.upmix' "$pw" &&
    grep -q 'bass.game.sound' "$pu" 2>/dev/null && grep -q 'channelmix.upmix' "$pu"; then
    return 0
  fi
  read -r sur eq <<<"$(_hear_parts)"
  if ((sur)) && [[ ! -f "$(bass_path "$(_hear_sofa)")" ]]; then
    echo "bass audio: the head model for virtual surround is missing ($(_hear_sofa)); 7.1 left as it is" >&2
    return 0
  fi
  # nothing recorded yet: PipeWire runs what the drop-in said until now
  [[ -f "$(_hear_head_marker)" ]] || _hear_mark_running
  _hear_write "$sur" "$eq"
  _HEAR_MIGRATED=1
  bass_conf_set HEAR "surround=$sur eq=$eq"
  if [[ "$now" == now ]]; then
    _hear_restart
    echo "7.1 updated; sound restarted."
  else
    echo "7.1 was updated: it switches over next time you log in."
  fi
}

# bass_hear_login: at login (`bass boost restore-session`). PipeWire has
# already read the old drop-in, so a rewrite here restarts sound once; an
# up-to-date drop-in is the one it runs.
bass_hear_login() {
  bass_hear_migrate >/dev/null
  if ((_HEAR_MIGRATED)); then
    _hear_restart
  else
    _hear_mark_running
  fi
}

_audio_hear() {
  local json="$1"
  shift
  case "${1:-}" in
    on) shift; _hear_on "$@" ;;
    off) _hear_off ;;
    status) _hear_status "$json" ;;
    migrate)
      case "${2:-}" in
        "" | now) bass_hear_migrate "${2:-}" ;;
        *) echo "Usage: bass audio hear migrate [now]" >&2; return 2 ;;
      esac
      ;;
    *) echo "Usage: bass audio hear on [surround] [eq] | off | status [--json] | migrate [now]" >&2; return 2 ;;
  esac
}
