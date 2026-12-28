load helpers

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  ROOTHELPER="$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root"
}
teardown() { teardown_bass_env; }

@test "bass with no args prints usage and exits 2" {
  run "$BASS"
  [ "$status" -eq 2 ]
  [[ "$output" == *Usage* ]]
}

@test "unknown module exits 2" {
  run "$BASS" nosuchmodule foo
  [ "$status" -eq 2 ]
}

@test "module name with path traversal exits 2" {
  run "$BASS" ../common foo
  [ "$status" -eq 2 ]
  run "$BASS" 'Bad' foo
  [ "$status" -eq 2 ]
}

@test "bass version prints Bass 1.6" {
  run "$BASS" version
  [ "$status" -eq 0 ]
  [ "$output" = "Bass 1.6" ]
}

@test "every Bass package is version 1.5 (the packages/aur mirrors keep their upstream versions)" {
  local p n=0
  for p in "$BASS_REPO_DIR"/packages/bass-*/PKGBUILD; do
    grep -qx 'pkgver=1.6' "$p" || { echo "not 1.6: $p" >&2; return 1; }
    n=$((n + 1))
  done
  [ "$n" -ge 6 ]
  grep -qx "pkgdesc='Bass 1.6 - meta package (dependency list only)'" "$BASS_REPO_DIR/packages/bass-meta/PKGBUILD"
  grep -qx 'pkgver=0.15' "$BASS_REPO_DIR/packages/aur/bass-voice-model/PKGBUILD"
}

@test "dispatcher runs bass_<module>_main from BASS_LIB" {
  d="$(mktemp -d)"
  cp "$BASS_LIB/common.sh" "$d/"
  echo 'bass_demo_main() { echo "demo $*"; return 3; }' > "$d/demo.sh"
  BASS_LIB="$d" run "$BASS" demo a b
  rm -rf "$d"
  [ "$status" -eq 3 ]
  [ "$output" = "demo a b" ]
}

@test "bass_json emits valid JSON with tricky strings" {
  run bash -c '. "$BASS_LIB/common.sh"; bass_json name "a\"b\\c
d	e" ok true off false n null count 42 f 1.5 neg -3 s "007" empty ""'
  [ "$status" -eq 0 ]
  echo "$output" | python3 -m json.tool >/dev/null
  v="$(echo "$output" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["ok"], d["off"], d["n"], d["count"], d["s"], repr(d["name"]), repr(d["empty"]))')"
  [ "$v" = "True False None 42 007 'a\"b\\\\c\nd\te' ''" ]
}

@test "bass_json key:str forces a string for number-like codes and versions" {
  run bash -c '. "$BASS_LIB/common.sh"; bass_json code:str 12345678 other:str 1234E567 t:str true n 12345678'
  [ "$status" -eq 0 ]
  [ "$output" = '{"code":"12345678","other":"1234E567","t":"true","n":12345678}' ]
  echo "$output" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["code"]=="12345678" and d["other"]=="1234E567"'
}

@test "report code and ma3 version are emitted as JSON strings" {
  grep -q 'code:str "\$code"' "$BASS_LIB/report.sh"
  grep -q 'version:str "\$ver"' "$BASS_LIB/ma3.sh"
}

@test "bass_json with no args prints {}" {
  run bash -c '. "$BASS_LIB/common.sh"; bass_json'
  [ "$output" = "{}" ]
}

@test "bass_path prefixes BASS_ROOT" {
  run bash -c '. "$BASS_LIB/common.sh"; bass_path /etc/foo'
  [ "$output" = "$BASS_ROOT/etc/foo" ]
}

@test "bass_path is identity when BASS_ROOT empty" {
  run env -u BASS_ROOT bash -c '. "$BASS_LIB/common.sh"; bass_path /etc/foo'
  [ "$output" = "/etc/foo" ]
}

@test "bass_state_set/get round trip under run/bass" {
  run bash -c '. "$BASS_LIB/common.sh"; bass_state_set boost on; bass_state_get boost'
  [ "$output" = "on" ]
  [ -f "$BASS_ROOT/run/bass/boost" ]
}

@test "bass_state names are validated" {
  run bash -c '. "$BASS_LIB/common.sh"; bass_state_set ../x 1'
  [ "$status" -eq 2 ]
  run bash -c '. "$BASS_LIB/common.sh"; bass_state_get ../x'
  [ "$status" -eq 2 ]
  [ ! -e "$BASS_ROOT/x" ]
}

@test "bass_json with odd args exits 2" {
  run bash -c '. "$BASS_LIB/common.sh"; bass_json a 1 b'
  [ "$status" -eq 2 ]
}

@test "bass-root pins PATH (only when BASS_ROOT is unset) and umask" {
  grep -q '^  PATH=/usr/bin:/usr/sbin' "$ROOTHELPER"
  grep -q '^if \[\[ -z "${BASS_ROOT:-}" \]\]' "$ROOTHELPER"
  grep -q '^umask 022' "$ROOTHELPER"
}

@test "bass_state_get of missing state is empty and succeeds" {
  run bash -c '. "$BASS_LIB/common.sh"; bass_state_get nothing'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "bass_conf_get reads KEY=value" {
  mkdir -p "$BASS_ROOT$HOME/.config/bass"
  printf '# c\nA=1\nB=two words\n' > "$BASS_ROOT$HOME/.config/bass/bass.conf"
  run bash -c '. "$BASS_LIB/common.sh"; bass_conf_get B; bass_conf_get A; bass_conf_get Z'
  [ "$output" = "$(printf 'two words\n1')" ]
}

@test "bass_die prints to stderr and exits with code" {
  run bash -c '. "$BASS_LIB/common.sh"; bass_die 3 "nope"'
  [ "$status" -eq 3 ]
  [[ "$output" == *nope* ]]
}

@test "bass_root calls pkexec with bass-root path" {
  run bash -c '. "$BASS_LIB/common.sh"; bass_root some-action a b'
  assert_called "pkexec /usr/lib/bass/bass-root some-action a b"
}

@test "BASS_PKEXEC overrides pkexec" {
  run env BASS_PKEXEC=systemctl bash -c '. "$BASS_LIB/common.sh"; bass_root x'
  assert_called "systemctl /usr/lib/bass/bass-root x"
}

@test "bass-root rejects unknown action with exit 2" {
  run "$ROOTHELPER" definitely-not-an-action
  [ "$status" -eq 2 ]
  run "$ROOTHELPER"
  [ "$status" -eq 2 ]
}

@test "bass-root refuses when not root and BASS_ROOT unset" {
  command -v setpriv >/dev/null || skip "no setpriv"
  run env -u BASS_ROOT setpriv --reuid=65534 --regid=65534 --clear-groups "$ROOTHELPER" anything
  [ "$status" -eq 1 ]
}

@test "bass-root accepts the built-in noop action" {
  run "$ROOTHELPER" noop
  [ "$status" -eq 0 ]
}

@test "stubs log calls as basename plus args" {
  systemctl status x
  assert_called "systemctl status x"
  pkexec a b
  assert_called "pkexec a b"
  powerprofilesctl get >/dev/null
  assert_called "powerprofilesctl get"
  journalctl -b >/dev/null
  notify-send hi there
  assert_called "notify-send hi there"
  assert_called "journalctl -b"
}

@test "stub invoked by absolute path logs its basename" {
  "$BASS_REPO_DIR/tests/stubs/systemctl" is-active foo
  assert_called "systemctl is-active foo"
}

@test "stubs return fixture output when present" {
  mkdir -p "$BASS_TEST_LOG.fx"
  echo "performance" > "$BASS_TEST_LOG.fx/powerprofilesctl"
  BASS_STUB_FIXTURES="$BASS_TEST_LOG.fx" run powerprofilesctl get
  [ "$output" = "performance" ]
  rm -rf "$BASS_TEST_LOG.fx"
}

@test "polkit rule restricts yes to local active wheel; tmpfiles and PKGBUILD ship them" {
  d="$BASS_REPO_DIR/packages/bass-cli"
  grep -q 'org.bass.root' "$d/polkit/49-bass.rules"
  grep -q 'subject.local' "$d/polkit/49-bass.rules"
  grep -q 'subject.active' "$d/polkit/49-bass.rules"
  grep -q 'isInGroup("wheel")' "$d/polkit/49-bass.rules"
  grep -q '<allow_active>auth_admin</allow_active>' "$d/polkit/org.bass.root.policy"
  grep -qx 'd /run/bass 0755 root root -' "$d/tmpfiles/bass.conf"
  grep -q 'rules.d/49-bass.rules' "$d/PKGBUILD"
  grep -q 'tmpfiles.d/bass.conf' "$d/PKGBUILD"
}

@test "zsh completion and polkit policy are well formed" {
  python3 -c 'import xml.dom.minidom as m; m.parse("'"$BASS_REPO_DIR"'/packages/bass-cli/polkit/org.bass.root.policy")'
  head -1 "$BASS_REPO_DIR/packages/bass-cli/completion/_bass" | grep -q '^#compdef bass'
  grep -qE '^modules=\(.*\bsnapshot\b' "$BASS_REPO_DIR/packages/bass-cli/completion/_bass"
  grep -qE 'snapshot "list create restore"' "$BASS_REPO_DIR/packages/bass-cli/completion/_bass"
  if command -v zsh >/dev/null; then zsh -n "$BASS_REPO_DIR/packages/bass-cli/completion/_bass"; fi
}

@test "every bass module has a completion entry and every completed module exists" {
  local c="$BASS_REPO_DIR/packages/bass-cli/completion/_bass" f m mods
  mods="$(sed -n 's/^modules=(\(.*\))$/\1/p' "$c")"
  for f in "$BASS_REPO_DIR"/packages/bass-cli/lib/*.sh; do
    m="$(basename "$f" .sh)"
    [ "$m" = common ] && continue
    [[ "$m" == *-* ]] && continue   # helper files (audio-hear.sh), not modules
    [[ " $mods " == *" $m "* ]] || { echo "no completion for $m" >&2; return 1; }
  done
  for m in $mods; do
    [ "$m" = version ] || [ -f "$BASS_REPO_DIR/packages/bass-cli/lib/$m.sh" ] || { echo "no module $m" >&2; return 1; }
  done
}

@test "zsh completion knows the 1.3 commands" {
  local c="$BASS_REPO_DIR/packages/bass-cli/completion/_bass"
  grep -qE 'game "[^"]*\bsound\b[^"]*"' "$c"
  grep -qE 'game "[^"]*\bprompt\b[^"]*"' "$c"
  grep -qE 'boost "[^"]*\btoggle\b[^"]*"' "$c"
  grep -qE 'sound "[^"]*\bcheck\b[^"]*"' "$c"
  grep -q 'voice "listen open games teach vacuum shutdown status on off"' "$c"
  # third word: bass game add --all, bass game prompt on|off, bass audio hear on|off|status
  grep -qF '"game add" "--all"' "$c"
  grep -qF '"game prompt" "on off"' "$c"
  grep -qF '"audio hear" "on off status migrate"' "$c"
  if command -v zsh >/dev/null; then zsh -n "$c"; fi
}

@test "zsh completion knows the 1.4 commands" {
  local c="$BASS_REPO_DIR/packages/bass-cli/completion/_bass" m
  for m in bench speed mouse; do
    grep -qE "^modules=\(.*\b$m\b" "$c" || { echo "no module $m" >&2; return 1; }
  done
  grep -qF 'net "status measure shape"' "$c"
  grep -qF '"mouse accel" "flat gentle classic"' "$c"
}

@test "every action the zsh completion offers is one its module handles" {
  local c="$BASS_REPO_DIR/packages/bass-cli/completion/_bass" m a f
  while read -r m a; do
    f="$BASS_REPO_DIR/packages/bass-cli/lib/$m.sh"
    # a case branch "    a)" or "    x | a | y)" in the module
    grep -qE "^ +([a-z|-]+ *\| *)*${a}( *\| *[a-z|-]+)*\)" "$f" || { echo "bass $m $a: no branch in $f" >&2; return 1; }
  done < <(sed -n 's/^actions=(\(.*\))$/\1/p' "$c" | grep -oE '[a-z0-9]+ "[^"]*"' | tr -d '"' |
    while read -r m rest; do for a in $rest; do echo "$m $a"; done; done)
}

@test "docs: the 1.3 guide and release checks, with the Control Center's real labels" {
  local D="$BASS_REPO_DIR/docs/INSTALL.md" R="$BASS_REPO_DIR/docs/RELEASE-CHECKS.md"
  local P="$BASS_REPO_DIR/packages/bass-controlcenter/pysrc/bass_cc/pages" l
  grep -q '^## 10. New in Bass 1.3$' "$D"
  for l in 'sudo limine-mkinitcpio' 'bass game add --all' 'Meta+Shift+B' 'Meta+Z' '"Bass, goodnight"' \
    '"Bass, kill frequency"' '"Bass, cancel"' 'bass voice off' 'bass sound check' 'WINEPREFIX' \
    "Discord can't hear you while Bass listens" 'If a wallpaper misbehaves afterwards, run `bass wallpaper reset`'; do
    grep -qF -- "$l" "$D" || { echo "INSTALL.md lacks: $l" >&2; return 1; }
  done
  # every Control Center label the guide names is on a page
  for l in 'Set up 7.1' 'Update now (restarts sound)' 'Put every game through Bass' 'Game-start window' 'Voice control' \
    'Check sounds'; do
    grep -qF -- "*$l*" "$D" || { echo "INSTALL.md does not name: $l" >&2; return 1; }
    cat "$P"/*.py | grep -qF -- "$l" || { echo "no Control Center label: $l" >&2; return 1; }
  done
  grep -q '^# Bass 1.6 release checks' "$R"
  grep -q '^### D13. Bass 1.3$' "$R"
  grep -qF 'git tag v1.6' "$R"
  ! grep -q 'v1\.0' "$R" || false
  for l in 'bass_hear_game_stereo' 'speaker-test -t pink' 'Meta+Shift+B' 'Enter' '"Bass, good night"' \
    '"Bass, kill frequency"' '"Bass, cancel"' 'bass ma3 launch' 'pacman -Q kwin' 'pacman -Qo /etc/xdg/kwinrulesrc' \
    "grep -wE 'bass_hear_game(_comp|_stereo)?'" 'exactly three lines' 'switches over next time you log in' \
    'cannot hear you' 'SDL_AUDIODRIVER=pulseaudio' 'bass voice listen' 'root account is locked' '1920x1080' '2560x1080' 'Check sounds'; do
    grep -qF -- "$l" "$R" || { echo "RELEASE-CHECKS.md lacks: $l" >&2; return 1; }
  done
}

@test "docs: the 1.4 guide and D14 release checks" {
  local D="$BASS_REPO_DIR/docs/INSTALL.md" R="$BASS_REPO_DIR/docs/RELEASE-CHECKS.md" l d14
  grep -q '^## 11. New in Bass 1.4$' "$D"
  for l in '1.3.6' 'While you play' 'Speed & screens' 'Network' 'Mouse' 'G703' \
    'Measure' '1080p' 'Vesktop remembers it' 'What to try first' '7.1 surround sounds cleaner' \
    'no longer spread into the back speakers' 'with 7.1 turned off for that game' 'pauses only for fullscreen games' \
    'fullscreen or borderless'; do
    grep -qF -- "$l" "$D" || { echo "INSTALL.md lacks: $l" >&2; return 1; }
  done
  ! grep -qiF 'stereo games stay stereo' "$D" || { echo "INSTALL.md still says stereo games stay stereo" >&2; return 1; }
  d14="$(sed -n '/^### D14. Bass 1.4$/,/^## E. /p' "$R")"
  [ -n "$d14" ]
  for l in a b c d e f g h i j k l m n o p q r s t; do
    grep -q "^- \[ \] \*\*D14$l\. " <<<"$d14" || { echo "no D14$l" >&2; return 1; }
  done
  for l in 'BASS_FAN_CPU_HEADER' 'BASS_FAN_GAME_DEFAULT=auto' 'SERVICE_RESULT=success' 'ATOMIC_ASYNC_PAGE_FLIP' \
    'kde-baloo.service' 'steam_app_1422450' 'BENCH_RUNS=5' 'chrome' 'supportsRotation' 'log out and back in' \
    '046d:4086' 'bass-test-broken' 'ntsync' 'CPUWeight' '__up' 'ifb-bass' 'nvidia-smi -q -d CLOCK' \
    'channelmix.upmix = false' 'pw-top' 'FORMAT' 'Full sound' 'Stereo' 'Log out during a game' 'bass-boost-restore'; do
    grep -qiF -- "$l" <<<"$d14" || { echo "D14 lacks: $l" >&2; return 1; }
  done
  # F18: the one line that switches the game fan profile off is really there
  grep -qx 'BASS_FAN_GAME_DEFAULT=auto' "$BASS_REPO_DIR/packages/bass-cli/lib/fan.sh"
}

@test "docs: the 1.5 guide and D15 release checks" {
  local D="$BASS_REPO_DIR/docs/INSTALL.md" R="$BASS_REPO_DIR/docs/RELEASE-CHECKS.md" l d15
  grep -q '^## 12. New in Bass 1.5$' "$D"
  grep -q '^## 13. Ultrawide: smoothest and sharpest$' "$D"
  grep -q '^## 14. If something goes wrong$' "$D"
  for l in 'bass-1.6-x86_64.iso' 'Find best settings' 'Find stutter causes' 'Stutter causes' 'KU100' \
    'deep rumble' 'stereo' 'bass-hrtf'; do
    grep -qF -- "$l" "$D" || { echo "INSTALL.md lacks: $l" >&2; return 1; }
  done
  d15="$(sed -n '/^### D15. Bass 1.5$/,/^## E. /p' "$R")"
  [ -n "$d15" ]
  for l in a b c d e f g h i j; do
    grep -q "^- \[ \] \*\*D15$l\. " <<<"$d15" || { echo "no D15$l" >&2; return 1; }
  done
  for l in 'bass tune status' 'TUNED=' 'CPUUsageNSec' 'DETECTIVE_PROC_EVERY=2' 'DETECTIVE_PROC_EVERY=3' \
    'Head model: Neumann KU100' 'bass_hear_game_stereo' 'pw-top' 'bq_lowpass name = lfe' 'bass-boost-restore' \
    'sadie-ii-ku100-48k.sofa'; do
    grep -qF -- "$l" <<<"$d15" || { echo "D15 lacks: $l" >&2; return 1; }
  done
  grep -qF 'middle number' "$R"
}

@test "docs: the 1.6 guide and D16 release checks" {
  local D="$BASS_REPO_DIR/docs/INSTALL.md" R="$BASS_REPO_DIR/docs/RELEASE-CHECKS.md" l
  grep -q '^## 15. New in Bass 1.6$' "$D"
  for l in 'Bass, open Deadlock' 'Which one?' 'Teach Bass your voice' 'bass voice vacuum setup'; do
    grep -qF -- "$l" "$D" || { echo "INSTALL.md lacks: $l" >&2; return 1; }
  done
  grep -q '^### D16. Bass 1.6 ' "$R"
  for l in a b c d e f g; do
    grep -q "^- \[ \] \*\*D16$l\. " "$R" || { echo "no D16$l" >&2; return 1; }
  done
}

@test "1.1 modules print usage and exit 2 on a bad action" {
  local m
  for m in obs sound wallpaper fan discord startup clean; do
    run "$BASS_REPO_DIR/packages/bass-cli/bin/bass" "$m" bogus
    [ "$status" -eq 2 ] || { echo "$m exited $status" >&2; return 1; }
    [[ "$output" == *Usage* ]]
  done
}

@test "every bass-root action branch is on the allow-list and vice versa" {
  local r="$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root" listed branches
  listed="$(sed -n '/^BASS_ROOT_ACTIONS=(/,/^)/p' "$r" | sed '1d;$d' | tr -d ' ' | sort)"
  branches="$(sed -n '/^case "\$action" in/,/^esac/p' "$r" | sed -n 's/^  \([a-z0-9-]*\))\s.*/\1/p' | sort)"
  [ "$listed" = "$branches" ] || { diff <(echo "$listed") <(echo "$branches"); return 1; }
}
