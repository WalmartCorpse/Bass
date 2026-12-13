#!/usr/bin/env bash
# make-signing-key.sh [--out DIR]
# Run ONCE, on your own PC (Nobara is fine), from the Bass repo folder.
# Makes the Bass package signing key so Bass can update itself with pacman:
#   - a primary key (certify only) that stays OFFLINE: back up
#     bass-primary-key-BACKUP.asc to a USB stick and delete it from the PC;
#     whoever has it can make keys pacman trusts
#   - a signing subkey for GitHub Actions: bass-signing-subkey.asc goes into
#     the repository secret BASS_SIGNING_KEY, the printed key id into
#     BASS_SIGNING_KEY_ID (GitHub > Settings > Secrets and variables > Actions)
#   - packages/bass-keyring/ (the public key) to commit and push
# Env: BASS_KEY_NAME (default "Bass packages"), BASS_KEY_EMAIL, GNUPGHOME.
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
out="$HOME"
[[ "${1:-}" == --out ]] && out="${2:?--out needs a folder}"
name="${BASS_KEY_NAME:-Bass packages}"
email="${BASS_KEY_EMAIL:-bass@localhost}"
dest="$repo/packages/bass-keyring"

[[ -e "$dest/bass.gpg" ]] && { echo "packages/bass-keyring already exists: the key was made before. Not making a second one." >&2; exit 1; }
command -v gpg >/dev/null || { echo "gpg is needed" >&2; exit 1; }

gpg --batch --pinentry-mode loopback --passphrase '' --quick-generate-key "$name <$email>" ed25519 cert 5y
fpr="$(gpg --batch --with-colons --list-keys "$name <$email>" | awk -F: '$1=="fpr" {print $10; exit}')"
[[ "$fpr" =~ ^[0-9A-F]{40}$ ]] || { echo "could not read the new key's fingerprint" >&2; exit 1; }
gpg --batch --pinentry-mode loopback --passphrase '' --quick-add-key "$fpr" ed25519 sign 2y
sub="$(gpg --batch --with-colons --list-keys "$fpr" | awk -F: '$1=="sub" && $12 ~ /s/ {print $5; exit}')"
[[ -n "$sub" ]] || { echo "could not read the signing subkey" >&2; exit 1; }

mkdir -p "$dest" "$out"
gpg --batch --armor --export "$fpr" >"$dest/bass.gpg"
printf '%s:4:\n' "$fpr" >"$dest/bass-trusted"
: >"$dest/bass-revoked"
sed "s/@PKGVER@/$(date +%Y%m%d)/" "$repo/scripts/bass-keyring.PKGBUILD.in" >"$dest/PKGBUILD"
cat >"$dest/bass-keyring.install" <<'INST'
post_install() {
  if usr/bin/pacman-key -l >/dev/null 2>&1; then
    usr/bin/pacman-key --populate bass
  fi
}
post_upgrade() { post_install; }
INST

(umask 077
  gpg --batch --pinentry-mode loopback --passphrase "" --armor --export-secret-subkeys "${sub}!" >"$out/bass-signing-subkey.asc"
  gpg --batch --pinentry-mode loopback --passphrase "" --armor --export-secret-keys "$fpr" >"$out/bass-primary-key-BACKUP.asc")

cat <<MSG

Done. Key fingerprint: $fpr
1. GitHub > WalmartCorpse/bass > Settings > Secrets and variables > Actions > New secret:
     BASS_SIGNING_KEY    = the whole contents of $out/bass-signing-subkey.asc
     BASS_SIGNING_KEY_ID = $sub
2. Commit and push packages/bass-keyring (it holds only the public key).
3. Copy $out/bass-primary-key-BACKUP.asc to a USB stick, keep it safe, then delete
   it and bass-signing-subkey.asc from this PC.
The next GitHub run signs and publishes the Bass packages, and new ISOs
update Bass with the normal update (Control Center > Updates).
MSG
