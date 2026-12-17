load helpers

setup() {
  setup_bass_env
  W="$(mktemp -d)"
  mkdir -p "$W/repo/scripts" "$W/repo/packages" "$W/out"
  cp "$BASS_REPO_DIR/scripts/make-signing-key.sh" "$BASS_REPO_DIR/scripts/bass-keyring.PKGBUILD.in" "$W/repo/scripts/"
  export GNUPGHOME="$W/gnupg"
  mkdir -m 700 "$GNUPGHOME"
}
teardown() {
  gpgconf --kill gpg-agent 2>/dev/null || true
  rm -rf "$W"
  teardown_bass_env
}

@test "make-signing-key makes an offline primary, a signing subkey and the keyring package" {
  command -v gpg >/dev/null || skip "gpg not installed"
  run "$W/repo/scripts/make-signing-key.sh" --out "$W/out"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  local k="$W/repo/packages/bass-keyring"
  [ -f "$k/bass.gpg" ] && [ -f "$k/bass-trusted" ] && [ -f "$k/bass-revoked" ] && [ -f "$k/PKGBUILD" ]
  grep -qE '^[0-9A-F]{40}:4:$' "$k/bass-trusted"
  grep -q 'BEGIN PGP PUBLIC KEY BLOCK' "$k/bass.gpg"
  ! grep -q 'PRIVATE' "$k"/* || false
  # the secret file for GitHub holds the subkey only: its primary is a stub (gpg shows "sec#")
  local G2="$W/g2"; mkdir -m 700 "$G2"
  GNUPGHOME="$G2" gpg --batch --import "$W/out/bass-signing-subkey.asc" 2>/dev/null
  GNUPGHOME="$G2" gpg --batch --list-secret-keys | grep -q '^sec#'
  GNUPGHOME="$G2" gpgconf --kill gpg-agent 2>/dev/null || true
  [ "$(stat -c %a "$W/out/bass-primary-key-BACKUP.asc")" = 600 ]
  [[ "$output" == *"BASS_SIGNING_KEY_ID"* ]]
  bash -n "$k/PKGBUILD"
  # a second run refuses: one key only
  run "$W/repo/scripts/make-signing-key.sh" --out "$W/out"
  [ "$status" -eq 1 ]
}

@test "CI renames epoch file names before signing (GitHub assets cannot hold ':')" {
  grep -q 'mv -- "$p" "${p//:/.}"' "$BASS_REPO_DIR/scripts/ci-sign.sh"
  local s r
  s="$(grep -n 'mv -- "$p"' "$BASS_REPO_DIR/scripts/ci-sign.sh" | cut -d: -f1)"
  r="$(grep -n '^repo-add' "$BASS_REPO_DIR/scripts/ci-sign.sh" | cut -d: -f1)"
  [ "$s" -lt "$r" ]
}

@test "the image enables the signed [bass] repo only when bass-keyring was built" {
  local j="$BASS_REPO_DIR/scripts/ci-iso-job.sh"
  grep -q 'bass-keyring-\[0-9\]\*.pkg.tar.zst' "$j"
  grep -q "s/^#\\\\\[bass\\\\\]\$/\[bass\]/" "$j"
  # off by default in the image
  grep -qx '#\[bass\]' "$BASS_REPO_DIR/iso/airootfs/etc/pacman.conf"
  grep -qx '#SigLevel = Required' "$BASS_REPO_DIR/iso/airootfs/etc/pacman.conf"
  grep -q 'keyrings+=(bass)' "$BASS_REPO_DIR/iso/airootfs/etc/calamares/bass/bass-prepare"
}

@test "sign-publish runs only for pushes to bass-1.0, and only with the key" {
  run python3 -c '
import sys, yaml
j = yaml.safe_load(open(sys.argv[1]))["jobs"]["sign-publish"]
assert "pull_request" not in j["if"] and "refs/heads/bass-1.0" in j["if"] and "refs/heads/main" not in j["if"]
assert "BASS_SIGNING_KEY" in j["env"]["HAS_SIGNING_KEY"]
assert all(s.get("if") == "env.HAS_SIGNING_KEY == '"'"'true'"'"'" for s in j["steps"])
' "$BASS_REPO_DIR/.github/workflows/packages.yml"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
}
