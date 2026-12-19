# Cutting a release from a source repo

The generic release flow for any app whose repo carries the thin
runners (`scripts/release.sh`: build/sign/verify/publish/repo/repo-push)
and points at THIS repo's machinery (`update.sh` / `deploy.sh`). App-
specific details live in each app's own release doc (dnswhitelist:
`android/v2/releases/README.md`; offlinepass: `docs/fdroid-runbook.md`).

## Prerequisites

- the app repo cloned, its runner present (`FDROID_RELEASES_DIR`,
  defaulting to `~/3p/releases`);
- THIS repo cloned (`~/3p/releases`: `config.yml`, `metadata/`,
  `update.sh`, `deploy.sh`);
- the signing YubiKey plugged in (`gpg --card-status` sees the OpenPGP
  applet's SIG slot; `OPENSC_DRIVER=openpgp` is used by `sign.sh` and
  `update.sh`);
- `fdroid` on PATH (`pip install fdroidserver`, or conda env) + Android
  SDK (`ANDROID_HOME` / `~/android-sdk`).

---

## A. Migration release (`1.2.9` — rotating from `osono` to `tombo` with lineage)

Used **once** for the transition build so existing devices (signed by
`osono`, `d3d5 7795…`) upgrade in place to `tombo` (`d273 3ce2…`) via
Android APK Signature Scheme v3 (`lineage.bin`).

1. **Both cards plugged in** (`osono` on `slot = 5` in `opensc-old.cfg`,
   `tombo` on `slot = 1` in `opensc-new.cfg` — verify with
   `OPENSC_DRIVER=openpgp pkcs11-tool --module /usr/lib/x86_64-linux-gnu/opensc-pkcs11.so --list-slots`).
2. **Build + tag `1.2.9`** (bumps `gitCount`/`gitName` in gradle, tags
   `v1.2.9` at HEAD, builds unsigned APK + stages debug APK):
   ```bash
   cd ~/3p/2/dnswhitelist-fdroid
   scripts/release.sh build 1.2.9
   ```
3. **Sign `1.2.9` with `lineage.bin`** (v1/v2 signed by `osono`, v3+
   signed by `tombo` with `--rotation-min-sdk-version 28`; prompts:
   `osono` User PIN -> touch `osono` -> `tombo` User PIN -> touch `tombo`):
   ```bash
   cd android/v2
   SIGN_LINEAGE=~/3p/releases/lineage.bin ./sign.sh
   cd ../..
   ```
   Verify `Signers`: `apksigner verify --print-certs -v android/v2/app-release-signed.apk`
   must show both `CN=Android Signer` (`d3d57795…`) and
   `CN=Planet Altitude Android Signer` (`d2733ce2…`) under v3.
4. **Restage, GPG-sign, verify, publish to GitHub**:
   ```bash
   scripts/release.sh build 1.2.9            # restages the lineage-signed APK
   scripts/release.sh sign 1.2.9             # GPG .asc sidecars (tombo touch)
   scripts/release.sh verify 1.2.9           # gpg --verify + sha256sum
   scripts/release.sh publish 1.2.9 0.1.3    # push + GitHub release
   ```
   *(If `redteam-v0.1.3` needs GPG re-signing or if `dist/redteam-v0.1.3/*.asc`
   already exists from `osono`, `publish` accepts existing `.asc` sidecars.)*
5. **Stage into `~/3p/releases/repo/` & sign the F-Droid index**
   (`update.sh` allows `LEGACY_SIGNER_FPS` for historical `osono` APKs
   while requiring `tombo` on `v1.2.9`; prompts: `tombo` OpenPGP PIN ->
   2 touches on `tombo`):
   ```bash
   scripts/release.sh repo 1.2.9 0.1.3
   ```
6. **Deploy `gh-pages` & push `main`** (SSH touch):
   ```bash
   export SSH_AUTH_SOCK=$(gpgconf --list-dirs agent-ssh-socket)
   scripts/release.sh repo-push 1.2.9 0.1.3
   ( cd ~/3p/releases && git push -u origin main )
   ```
7. **Enable GitHub Pages (one-time)** on `planetaltitude/releases`:
   Settings -> Pages -> Deploy from branch `gh-pages`, `/ (root)`.
8. **Verify + migrate clients**:
   - Confirm `https://planetaltitude.github.io/releases/fdroid/repo/index-v1.json`
     serves `v1.2.9` signed by `d273 3ce2…`.
   - On each phone: update/re-add the F-Droid repo URL to
     `https://planetaltitude.github.io/releases/fdroid/repo` with the new
     fingerprint (`d273 3ce2 … 5984 0be0`) -> install `v1.2.9` in place
     over `v1.2.8` (no uninstall needed).
   - Once every device has installed `v1.2.9`, disable GitHub Pages on
     `planetaltitude/dnswhitelist` so no stale frozen index remains live.

---

## B. Future releases (`1.2.10+` with the new signing key alone)

Once the fleet has taken `1.2.9`, Android has recorded `tombo`
(`d273 3ce2…`) as the active signer. **Unplug `osono`** — `1.2.10+`
never touches the old card or `lineage.bin` again.

1. **Only `tombo` plugged in** (defaults to `slot = 1` in `android/v2/opensc.cfg`).
2. **Normal release flow**:
   ```bash
   cd ~/3p/2/dnswhitelist
   scripts/release.sh build 1.2.10           # bump+commit+tag, gradle, stage
   cd android/v2 && ./sign.sh && cd ../..    # single-card tombo sign (1 touch + PIN)
   scripts/release.sh build 1.2.10           # restage signed APK
   scripts/release.sh sign 1.2.10            # GPG .asc sidecars (touch)
   scripts/release.sh verify 1.2.10          # gpg + checksums
   scripts/release.sh publish 1.2.10 0.1.3   # push + GitHub release
   scripts/release.sh repo 1.2.10 0.1.3      # stage + fdroid update (PIN + 2 touches)
   scripts/release.sh repo-push 1.2.10 0.1.3 # gh-pages deploy (SSH touch)
   ```
3. **Retiring legacy certs (optional, later)**:
   When you no longer need historical `osono`-signed APKs (`v1.2.1`..`v1.2.7`,
   `redteam-v0.1.1`..`0.1.3`) in `~/3p/releases/repo/`, remove them from
   `repo/` (or re-release `redteam` signed by `tombo`) and clear
   `LEGACY_SIGNER_FPS` in `update.sh` so Gate 2 enforces a single cert
   across every APK in the repo.
