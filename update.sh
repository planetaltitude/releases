#!/usr/bin/env bash
#
# The canonical F-Droid repo deploy for planetaltitude's apps.
#
# ONE repo identity (the index is signed by the one YubiKey key) serving
# every app: each app repo's `scripts/release.sh repo <version>` runs its
# APP-SPECIFIC invariants, stages its YubiKey-signed release APKs (+ the
# .asc sidecars) into repo/ here, then calls this script. Everything
# repo-shaped happens HERE — the fdroid update, the gates, the gh-pages
# deploy — so the app pipelines cannot drift.
#
# Usage (from the releases working copy):
#   bash update.sh
#
# Gates (a failure kills the run BEFORE any deploy):
#   1. every app in metadata/ must appear in the generated index —
#      fdroid update skips unsigned/invalid APKs with only a warning,
#      and a silently-emptied (or silently-halved) repo must not deploy
#   2. the index signing cert == every staged release APK's signer cert
#      (F-Droid installs must stay upgradeable from the GitHub releases)
#
# The index is signed by the YubiKey (keystore NONE + PKCS11): expect
# the OpenPGP PIN prompt and TWO touches (#2 = index-v1.jar,
# #3 = entry.jar). The PIN is prompted, never stored.
#
set -euo pipefail

die() { echo "update: $*" >&2; exit 1; }

WORK="$(cd "$(dirname "$0")" && pwd)"
cd "$WORK"
command -v fdroid >/dev/null 2>&1 || die "fdroid not on PATH — pip install fdroidserver"
# fdroidserver does its OWN apksigner discovery (into its config) and
# crashes with KeyError: 'apksigner' at sign_jar when the caller's shell
# has no ANDROID_HOME — EXPORT the resolved dir so fdroid's discovery
# always succeeds (hit live in dnswhitelist: the v1 index signed, then
# make_v2 died before entry.jar)
sdk_dir="${ANDROID_HOME:-$HOME/android-sdk}"
if ! command -v apksigner >/dev/null 2>&1 \
   && ! ls "$sdk_dir"/build-tools/*/apksigner >/dev/null 2>&1; then
  die "apksigner not found (PATH, \$ANDROID_HOME, $sdk_dir) — fdroid update needs the Android SDK"
fi
export ANDROID_HOME="$sdk_dir"

# The repo index is signed by the YubiKey (keystore NONE + PKCS11).
# ALWAYS prompt for the card PIN and never fall back to a default —
# a wrong PIN burns one of the card's 3 verification attempts (at 0
# the user PIN locks; only the Admin PIN can reset it). The PIN is
# used in-process and never stored or logged. Software-keystore
# configs (tests) skip the prompt.
if grep -qE '^keystore: *"?NONE"?' config.yml; then
  pin=""
  while [ -z "$pin" ]; do
    read -rsp "OpenPGP card PIN (repo index signing): " pin || die "the PIN prompt needs a TTY"
    echo >&2
    [ -n "$pin" ] || echo "[!] empty PIN — the card counts failed logins; type the real PIN" >&2
  done
  export FDROID_CARD_PIN="$pin"
  unset pin
fi
# scdaemon (gpg-agent's card daemon) holds the reader exclusively and
# breaks every PKCS11 op — same dance sign.sh does; gpg respawns it.
if pgrep -x scdaemon >/dev/null; then
  echo "[*] killing scdaemon (holds the reader exclusively)..."
  gpgconf --kill scdaemon
  sleep 1
fi
# the sign.sh machinery, for fdroidserver's internal java calls:
# OpenSC must talk to the OpenPGP applet (slot 1 — the default driver
# sees only PIV), and Java 21's module encapsulation blocks apksigner's
# reflective SunPKCS11 load without the add-exports
export OPENSC_DRIVER=openpgp
export JDK_JAVA_OPTIONS='--add-exports jdk.crypto.cryptoki/sun.security.pkcs11=ALL-UNNAMED'

# fdroid checks config.yml's mode and warns (it holds the keystore env
# indirections): keep it 0600
chmod 600 config.yml 2>/dev/null || true

# the repo icon: repo-icons/icon.png → BOTH places fdroid cares about:
# repo/icons/icon.png (the output the client fetches) and ./icon.png
# (the raw cwd-relative value fdroid update's exists-check tests)
if [ -f repo-icons/icon.png ]; then
  mkdir -p repo/icons
  cp repo-icons/icon.png repo/icons/icon.png
  cp repo-icons/icon.png icon.png
fi

n_apks=$(ls -1 repo/*-release.apk 2>/dev/null | wc -l)
[ "$n_apks" -gt 0 ] || die "no release APKs staged in $WORK/repo — the runners stage before calling update"
echo "[*] repo holds $n_apks signed APK(s), running fdroid update..."
echo "[*] fdroid update signs TWO artifacts — YubiKey touches #2 and #3 of 3:"
echo "    #2 = the repo index (index-v1.jar)   #3 = entry.jar — touch when the key blinks"
# a memory container: androguard's APK parsing balloons on real (multi-MB)
# APKs, and this box is a Crostini VM without swap — a runaway fdroid
# must die ALONE in its scope, not take the VM (and every other agent on
# it) down. No systemd-run → run bare (the container is best-effort).
run_fdroid() { ( fdroid update ); }
if command -v systemd-run >/dev/null 2>&1 \
   && systemd-run --user --quiet --scope true 2>/dev/null; then
  run_fdroid() {
    systemd-run --user --quiet --scope -p MemoryMax=1200M -p MemorySwapMax=0 \
      bash -c 'cd "$1" && fdroid update' _ "$WORK"
  }
fi
if ! run_fdroid 2>&1 | tee update.log; then
  die "fdroid update failed — see its output above"
fi
upd_out=$(cat update.log)
rm -f update.log

# --- gate 0: fdroid update must not silently skip any APK ----------------
if grep -qE "Skipping '.*\.apk' with invalid signature" <<<"$upd_out"; then
  grep -E "ERROR: APK signatures|Skipping '.*\.apk'" <<<"$upd_out" >&2
  die "fdroid update skipped one or more APKs (e.g. mixed v2/v3 certs) — aborting"
fi

# --- gate 1: every app in metadata/ must be in the generated index --------
local_found=""
for yml in metadata/*.yml; do
  pkg="$(basename "${yml%.yml}")"
  grep -q "\"$pkg\"" repo/index-v1.json \
    || die "$pkg missing from the generated index — check fdroid update's output (unsigned/invalid APK?)"
  local_found="$local_found $pkg"
done
echo "[+] index gate OK — all apps present:$local_found"

# --- gate 2: the index cert == every staged APK's signer cert -------------
# During a key-rotation transition (lineage.bin), accumulated historical
# APKs in repo/ carry the retired signer cert (osono -> tombo) while
# v1.2.8+ APKs carry the new cert (+ lineage). Every cert on every APK
# must belong to {index_fp} U LEGACY_SIGNER_FPS, and at least one APK
# must carry index_fp directly. Drop the legacy hash once historical
# APKs are retired or re-signed.
LEGACY_SIGNER_FPS="D3D577956234588B6A68EEBE7370A3E09BEBD267666CFF0B43B33F763637FB2A"
sdk_dir="${ANDROID_HOME:-$HOME/android-sdk}"
apksigner_bin=$(command -v apksigner || ls "$sdk_dir"/build-tools/*/apksigner 2>/dev/null | sort -V | tail -1)
# the cert hex prints on the LINE AFTER "this key (SHA256):" — but that
# line carries a log-timestamp prefix ("2026-12-13 15:48:14,025 INFO: D3
# D5 …"), so take the LAST spaced-hex-pair run on the line (the cert)
# and strip spaces; (…) || var="" keeps pipefail+set -e from exiting
# silently when the pattern is missing (the [ -n ] guard then dies loudly)
index_fp=$(grep -A1 "this key (SHA256):" <<<"$upd_out" | tail -1 | grep -oE "([0-9A-F]{2} )+[0-9A-F]{2}" | tail -1 | tr -d '[:space:]') || index_fp=""
[ -n "$index_fp" ] || die "fdroid update did not report the index signing cert — cannot verify the trust chain"
saw_index_fp=0
for apk in repo/*-release.apk; do
  signer_fps=$("$apksigner_bin" verify --print-certs "$apk" 2>/dev/null | grep -oE "SHA-256 digest: [0-9a-f]+" | grep -oE "[0-9a-f]+$") || signer_fps=""
  [ -n "$signer_fps" ] || die "$(basename "$apk") has no verifiable APK signature — aborting"
  while IFS= read -r fp; do
    [ -n "$fp" ] || continue
    if [ "${fp^^}" = "${index_fp^^}" ]; then
      saw_index_fp=1
    elif ! grep -qiw "$fp" <<<"$LEGACY_SIGNER_FPS"; then
      die "$(basename "$apk") signer cert ($fp) != index signing cert (${index_fp}) and not in LEGACY_SIGNER_FPS — aborting"
    fi
  done <<<"$signer_fps"
done
[ "$saw_index_fp" = 1 ] || die "no staged APK carries the index signing cert ($index_fp) — aborting"
echo "[+] trust chain OK: index (${index_fp:0:16}…) matches staged APK(s) (+ allowed lineage legacy certs)"
repo_url=$(grep -oE '^repo_url: *"?[^" ]+' config.yml | head -1 | cut -d' ' -f2 | tr -d '"')
echo "[+] F-Droid repo built + index signed"
echo "    repo URL: ${repo_url:-https://planetaltitude.github.io/releases/fdroid/repo}"
echo "    index fingerprint (clients pin this on first add): ${index_fp,,}"
echo "    (grouped: $(echo "${index_fp,,}" | fold -w8 | tr '\n' ' '))"
echo "    next: bash deploy.sh   (deploys to gh-pages — an SSH touch at the push)"

