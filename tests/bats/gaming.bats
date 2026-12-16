load helpers

setup() {
  setup_bass_env
  SETTINGS="$BASS_REPO_DIR/packages/bass-settings"
  FIX="$BASS_REPO_DIR/tests/stubs/fixtures/cachyos-settings-gaming.txt"
  SCRIPT="$SETTINGS/steam/steam-default-compat"
  ENVF="$SETTINGS/environment/bass-gaming.conf"
  MH="$SETTINGS/mangohud/MangoHud.conf"
  # fake Steam + Proton-GE install
  export STEAM_DIR="$BASS_ROOT/home/.local/share/Steam"
  export BASS_COMPAT_TOOL_DIR="$BASS_ROOT/usr/share/steam/compatibilitytools.d/proton-ge-custom"
  mkdir -p "$STEAM_DIR/config" "$BASS_COMPAT_TOOL_DIR" "$BASS_ROOT/bin"
  echo '"compatibilitytools" {}' >"$BASS_COMPAT_TOOL_DIR/compatibilitytool.vdf"
  VDF="$STEAM_DIR/config/config.vdf"
  # pgrep stub: exit status from $BASS_ROOT/steam-running
  printf '#!/bin/sh\n[ -e "%s/steam-running" ]\n' "$BASS_ROOT" >"$BASS_ROOT/bin/pgrep"
  chmod +x "$BASS_ROOT/bin/pgrep"
  export PATH="$BASS_ROOT/bin:$PATH"
}
teardown() { teardown_bass_env; }

manifest_dest() { awk -v s="$1" '$1==s {print $2}' "$SETTINGS/files.manifest"; }

write_vdf() { # write_vdf <body of the Steam block>
  printf '"InstallConfigStore"\n{\n\t"Software"\n\t{\n\t\t"Valve"\n\t\t{\n\t\t\t"Steam"\n\t\t\t{\n%s\t\t\t}\n\t\t}\n\t}\n}\n' "$1" >"$VDF"
}

# ---- static files ----------------------------------------------------------

@test "fixture records the CachyOS-Settings commit it was built from" {
  grep -qE '^# Commit: [0-9a-f]{40} ' "$FIX"
}

@test "ntsync is loaded at boot (by cachyos-settings; Bass does not repeat it)" {
  grep -qx 'module: ntsync' "$FIX"
  [ ! -e "$SETTINGS/modules-load/ntsync.conf" ]
  ! grep -q 'modules-load.d' "$SETTINGS/files.manifest" || false
  grep -q "'cachyos-settings'" "$BASS_REPO_DIR/packages/bass-meta/PKGBUILD"
}

@test "MangoHud is off by default and positioned top-left" {
  grep -qx 'no_display' "$MH"
  grep -qx 'position=top-left' "$MH"
  [ "$(manifest_dest mangohud/MangoHud.conf)" = /etc/skel/.config/MangoHud/MangoHud.conf ]
}

@test "MangoHud shows fps, frametime, CPU/GPU temps and load; hotkey is Shift_R+F12" {
  for k in fps frametime frame_timing=1 cpu_stats cpu_temp gpu_stats gpu_temp 'toggle_hud=Shift_R+F12'; do
    grep -qx "$k" "$MH" || { echo "missing: $k"; return 1; }
  done
}

@test "gaming environment file lives in the vendor dir and has only KEY=value lines" {
  [ "$(manifest_dest environment/bass-gaming.conf)" = /usr/lib/environment.d/60-bass-gaming.conf ]
  ! grep -vE '^(#.*|[A-Za-z_][A-Za-z0-9_]*=[^ ]*|)$' "$ENVF" || false
  grep -q '^[A-Za-z_]' "$ENVF"
}

@test "no gaming env var duplicates a CachyOS settings key" {
  while IFS='=' read -r name _; do
    ! grep -qxF "env: $name" "$FIX" || { echo "duplicate: $name"; return 1; }
  done < <(grep -E '^[A-Za-z_]' "$ENVF")
  # nor a sysctl key
  ! grep -E '^[a-z_.]+ *=' "$ENVF" || false
  # and each env var is set once inside the file
  [ -z "$(grep -E '^[A-Za-z_]' "$ENVF" | cut -d= -f1 | sort | uniq -d)" ]
}

@test "no env var or file touches game directories" {
  ! grep -rE 'steamapps/common' "$ENVF" "$MH" "$SCRIPT" "$SETTINGS/systemd/bass-steam-compat.service" || false
  ! grep -rEi 'steamapps' "$SCRIPT" | grep -vE '^\s*#' || false
}

@test "steam default tool script and unit are installed and enabled by preset" {
  [ "$(manifest_dest steam/steam-default-compat)" = /usr/lib/bass-settings/steam-default-compat ]
  grep -qE '^steam/steam-default-compat .* 755$' "$SETTINGS/files.manifest"
  [ "$(manifest_dest systemd/bass-steam-compat.service)" = /usr/lib/systemd/user/bass-steam-compat.service ]
  grep -qx 'enable bass-steam-compat.service' "$SETTINGS/systemd/81-bass-settings-user.preset"
  grep -q 'ExecStart=/usr/lib/bass-settings/steam-default-compat' "$SETTINGS/systemd/bass-steam-compat.service"
  grep -q 'bass-steam-compat.service' "$SETTINGS/bass-settings.install"
}

@test "bass-meta depends on cachyos-settings and check-meta requires it" {
  grep -q "'cachyos-settings'" "$BASS_REPO_DIR/packages/bass-meta/PKGBUILD"
  grep -q 'cachyos-settings' "$BASS_REPO_DIR/scripts/check-meta.sh"
}

# ---- Proton-GE default tool script ------------------------------------------

@test "steam compat: sets Proton-GE as default when mapping is missing" {
  write_vdf $'\t\t\t\t"AutoUpdateWindowStart"\t\t"-1"\n'
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  grep -q '"CompatToolMapping"' "$VDF"
  grep -q '"name"[[:space:]]*"Proton-GE"' "$VDF"
  grep -q '"AutoUpdateWindowStart"' "$VDF"
  [ "$(tr -cd '{' <"$VDF" | wc -c)" -eq "$(tr -cd '}' <"$VDF" | wc -c)" ]
  [ -f "$VDF.bass-backup" ]
}

@test "steam compat: adds entry 0 to an existing mapping without touching others" {
  write_vdf $'\t\t\t\t"CompatToolMapping"\n\t\t\t\t{\n\t\t\t\t\t"730"\n\t\t\t\t\t{\n\t\t\t\t\t\t"name"\t\t"proton_9"\n\t\t\t\t\t}\n\t\t\t\t}\n'
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  grep -q '"name"[[:space:]]*"proton_9"' "$VDF"
  grep -q '"0"' "$VDF"
  grep -q '"Proton-GE"' "$VDF"
  [ "$(tr -cd '{' <"$VDF" | wc -c)" -eq "$(tr -cd '}' <"$VDF" | wc -c)" ]
}

@test "steam compat: never overrides a default the owner already chose" {
  write_vdf $'\t\t\t\t"CompatToolMapping"\n\t\t\t\t{\n\t\t\t\t\t"0"\n\t\t\t\t\t{\n\t\t\t\t\t\t"name"\t\t"proton_experimental"\n\t\t\t\t\t}\n\t\t\t\t}\n'
  cp "$VDF" "$BASS_ROOT/before"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  cmp "$VDF" "$BASS_ROOT/before"
  [ ! -e "$VDF.bass-backup" ]
}

@test "steam compat: is idempotent" {
  write_vdf $'\t\t\t\t"AutoUpdateWindowStart"\t\t"-1"\n'
  "$SCRIPT"
  cp "$VDF" "$BASS_ROOT/once"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  cmp "$VDF" "$BASS_ROOT/once"
}

@test "steam compat: does nothing while Steam is running (it would rewrite the file)" {
  write_vdf $'\t\t\t\t"AutoUpdateWindowStart"\t\t"-1"\n'
  cp "$VDF" "$BASS_ROOT/before"
  touch "$BASS_ROOT/steam-running"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  cmp "$VDF" "$BASS_ROOT/before"
}

@test "steam compat: does nothing when Steam has no config yet" {
  rm -rf "$STEAM_DIR"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ ! -e "$VDF" ]
}

@test "steam compat: does nothing when Proton-GE is not installed" {
  rm -rf "$BASS_COMPAT_TOOL_DIR"
  write_vdf $'\t\t\t\t"AutoUpdateWindowStart"\t\t"-1"\n'
  cp "$VDF" "$BASS_ROOT/before"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  cmp "$VDF" "$BASS_ROOT/before"
}

@test "steam compat: leaves an unrecognised config.vdf alone" {
  echo 'garbage {' >"$VDF"
  cp "$VDF" "$BASS_ROOT/before"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  cmp "$VDF" "$BASS_ROOT/before"
}

# ---- realistic config.vdf ----------------------------------------------------

balanced() { local t; t="$(grep -v "brace in a string" "$1")"; [ "$(tr -cd "{" <<<"$t" | wc -c)" -eq "$(tr -cd "}" <<<"$t" | wc -c)" ]; }

@test "steam compat (realistic vdf): adds 0 to the real Steam block's mapping only" {
  cp "$BASS_REPO_DIR/tests/stubs/fixtures/steam-config.vdf" "$VDF"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  balanced "$VDF"
  [ "$(grep -c '"Proton-GE"' "$VDF")" -eq 1 ]
  # added inside the Steam-level mapping (before "730"), not the decoy under MTBF
  awk '/"Proton-GE"/{p=1} /"730"/{ if(!p) exit 1 }' "$VDF"
  grep -q '"decoy"' "$VDF"
  # everything else preserved: removing the added 6 lines gives the original
  [ "$(wc -l <"$VDF")" -eq $(( $(wc -l <"$VDF.bass-backup") + 6 )) ]
  grep -q 'Pre-caching enabled' "$VDF"
  grep -q '"Valve Sibling Key"' "$VDF"
  grep -q '{brace in a string' "$VDF"
}

@test "steam compat (realistic vdf): leaves an existing default alone" {
  sed 's|"730"|"0"|' "$BASS_REPO_DIR/tests/stubs/fixtures/steam-config.vdf" >"$VDF"
  cp "$VDF" "$BASS_ROOT/before"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  cmp "$VDF" "$BASS_ROOT/before"
}

@test "steam compat (CRLF): edits with CRLF endings kept on every line" {
  sed 's/$/\r/' "$BASS_REPO_DIR/tests/stubs/fixtures/steam-config.vdf" >"$VDF"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  grep -q '"Proton-GE"' "$VDF"
  balanced "$VDF"
  # no line lacks its CR
  [ "$(grep -c -v $'\r$' "$VDF")" -eq 0 ]
}

@test "steam compat (mixed endings): refuses and leaves the file alone" {
  cp "$BASS_REPO_DIR/tests/stubs/fixtures/steam-config.vdf" "$VDF"
  sed -i '3s/$/\r/' "$VDF"
  cp "$VDF" "$BASS_ROOT/before"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  cmp "$VDF" "$BASS_ROOT/before"
}

@test "steam compat: keeps file mode and non-UTF-8 bytes" {
  cp "$BASS_REPO_DIR/tests/stubs/fixtures/steam-config.vdf" "$VDF"
  printf '\t\t\t\t"Name"\t\t"caf\xe9"\n' >"$BASS_ROOT/odd"
  sed -i "/\"Rate\"/r $BASS_ROOT/odd" "$VDF"
  chmod 600 "$VDF"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$(stat -c %a "$VDF")" = 600 ]
  grep -q $'caf\xe9' "$VDF"
  grep -q '"Proton-GE"' "$VDF"
}

@test "steam compat: only the owner's own steam process counts, and the unit waits for the session" {
  grep -q 'pgrep.*-u' "$SCRIPT"
  grep -qx 'After=graphical-session.target' "$SETTINGS/systemd/bass-steam-compat.service"
}

@test "steam compat: Steam starting during the edit aborts the write" {
  cp "$BASS_REPO_DIR/tests/stubs/fixtures/steam-config.vdf" "$VDF"
  cp "$VDF" "$BASS_ROOT/before"
  # pgrep reports "not running" on the first call, "running" afterwards
  printf '#!/bin/sh\nif [ -e "%s/seen" ]; then exit 0; fi; touch "%s/seen"; exit 1\n' "$BASS_ROOT" "$BASS_ROOT" >"$BASS_ROOT/bin/pgrep"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  cmp "$VDF" "$BASS_ROOT/before"
  [ ! -e "$VDF.bass-tmp" ]
}

@test "reliable sleep: NVIDIA keeps video memory across suspend (on disk) and its sleep services are enabled" {
  local m="$SETTINGS/modprobe/bass-nvidia-sleep.conf" u
  grep -qx 'options nvidia NVreg_PreserveVideoMemoryAllocations=1 NVreg_TemporaryFilePath=/var/tmp' "$m"
  grep -qE '^modprobe/bass-nvidia-sleep.conf /usr/lib/modprobe.d/bass-nvidia-sleep.conf 644$' "$SETTINGS/files.manifest"
  for u in nvidia-suspend nvidia-resume nvidia-hibernate nvidia-suspend-then-hibernate; do
    grep -qx "enable $u.service" "$SETTINGS/systemd/81-bass-settings.preset"
    grep -q "$u.service" "$SETTINGS/bass-settings.install"
  done
  # no option repeats a key CachyOS-Settings' nvidia.conf sets
  ! grep -q 'NVreg_InitializeSystemMemoryAllocations\|NVreg_DynamicPowerManagement' "$m"
}

@test "Show Mode still blocks sleep" {
  grep -q 'systemd-inhibit' "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-show-hold"
  grep -q 'sleep' "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-show-hold"
}

# ---- competitive list (per-game sound "auto") ---------------------------------

@test "competitive list: one '<appid> # <name>' per line, installed to /usr/share/bass/games" {
  local f="$SETTINGS/games/competitive.list" line
  [ -f "$f" ]
  [ "$(manifest_dest games/competitive.list)" = /usr/share/bass/games/competitive.list ]
  while IFS= read -r line; do
    [[ -z "$line" || "$line" == \#* ]] && continue
    [[ "$line" =~ ^[0-9]{1,10}\ \#\ [^[:cntrl:]]+$ ]] || { echo "bad line: $line" >&2; return 1; }
  done <"$f"
  # no appid twice
  [ -z "$(grep -oE '^[0-9]+' "$f" | sort | uniq -d)" ]
}

@test "competitive list has the games from the plan (each checked against its Steam store page)" {
  local f="$SETTINGS/games/competitive.list" id
  for id in 730 570 440 1422450 1172470 359550 578080 2357570 2767030 2073850 252490 594650; do
    grep -qE "^$id # " "$f" || { echo "missing $id" >&2; return 1; }
  done
}
