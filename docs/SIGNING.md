# Turning on Bass updates (signing key)

Arch and CachyOS packages always update normally. Bass's own packages (Control Center, Bass Boost, GoXLR Utility, Vesktop, ...) can only update through pacman once they are **signed with your key**. Until then they update when you install a newer Bass ISO. You do this once, about 5 minutes.

1. On your PC, in the Bass repo folder (a `git clone` of WalmartCorpse/bass, branch `bass-1.0`):
   ```
   scripts/make-signing-key.sh
   ```
   It makes three things and tells you where they are:
   - `packages/bass-keyring/`: the public key. Commit it and push.
   - `~/bass-signing-subkey.asc`: the signing key for GitHub.
   - `~/bass-primary-key-BACKUP.asc`: the master key. Copy it to a USB stick, keep it somewhere safe, then delete it from the PC. Whoever has it can make keys your PC trusts.
2. GitHub, WalmartCorpse/bass, **Settings**, **Secrets and variables**, **Actions**, **New repository secret**:
   - `BASS_SIGNING_KEY`: paste the whole contents of `bass-signing-subkey.asc`.
   - `BASS_SIGNING_KEY_ID`: the key id the script printed.
   Then delete `bass-signing-subkey.asc` from the PC.
3. Push. The next GitHub run signs every package and publishes the Bass repo (the `repo` release). The ISO from that run has your key and the Bass repo switched on.
4. Install that ISO once. After that, **Control Center, Updates** (or `sudo pacman -Syu`) updates Bass too, with a snapshot first as always.

**If the subkey leaks:** make a new subkey with your backup master key (`gpg --import bass-primary-key-BACKUP.asc`, then `gpg --quick-add-key <fingerprint> ed25519 sign 2y`), revoke the old one, and replace the GitHub secret. The subkey expires after 2 years; renew it the same way.
