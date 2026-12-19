# The SIG-slot rotation runbook (a new signing key + cert for the APKs and the F-Droid repo)

How to put a **new signing identity** on the YubiKey's OpenPGP SIGN
slot and carry every consumer across. The identity has TWO layers —
missing either is how you end up with a card that signs commits fine
but can't sign an APK:

1. **The OpenPGP key** on the SIG slot (gpg's world: commit signing,
   the vault's recipient set, the SSH line's sibling).
2. **The self-signed X.509 certificate minted for that key** — the
   bridge into the Java/PKCS11 world (apksigner/jarsigner via
   SunPKCS11 + OpenSC). The OpenPGP applet has no X.509 concept; the
   cert is what makes the keystore show a usable entry
   (`--ks-key-alias "SIG certificate"`).

The live artifact: offlinecam commit `ae6915c` ("Self-signed cert and
signing configuration") — `cert.der`, `CN=Android Signer`, self-signed,
valid 2026 → 2063, SHA-256
`D3:D5:77:95:62:34:58:8B:6A:68:EE:BE:73:70:A3:E0:9B:EB:D2:67:66:6C:FF:0B:43:B3:3F:76:36:37:FB:2A`
— the cert every APK since carries and the fingerprint the F-Droid
clients pin. **The commit recorded the artifact but not the procedure** —
this runbook is the procedure, with one step still to pin empirically
(§4).

## §0 — the dependencies (the gpg + YubiKey stack)

Paste end-to-end on a fresh machine:

    scripts/card-env-bootstrap.sh

A LINEAR sequence of copy-pasteable blocks: sections 1–4 (the packages,
the polkit reader-permission rule, the scdaemon `disable-ccid` standing
config, verify) are SAFE — the whole file pastes top-to-bottom,
idempotent. Sections 5–6 are the GENERATION flows (the card
initialization; the SIG-only swap with the self-encrypted backup before
the move) — deliberately commented, since they drive an interactive gpg
and one overwrites a card slot; copy each block when standing at that
step of this runbook. The deps install covers (gnupg2/scdaemon, pcscd + pcsc-tools,
opensc — the PKCS11 module the cert + APK signing speak through,
ykcs11/yubikey-manager), lands the two steps that bite later if skipped
(the **polkit rule** — pcscd denies non-root users on Crostini by
default — and scdaemon's **`disable-ccid`**, the gpg↔pcscd reader
sharing conflict), enables pcscd, and verifies against a plugged-in
key. Source of truth: `~/bootstrap.sh`, the machine this posture was
proven on. The AIRGAPPED generation machine (§1, the preferred path)
needs the same set — install it there before the machine goes dark,
or §1 has no gpg to run.

## The blast radius (read before touching the card)

| Consumer | After the rotation |
|---|---|
| The F-Droid index | the next `fdroid update` signs with the new key automatically (`keystore: NONE` reads whatever cert the slot presents) — config.yml unchanged |
| F-Droid clients | the update FAILS LOUD (fingerprint mismatch) — **no accept-the-new-key prompt exists** (the pin IS the repo's identity). Fix per device: edit the existing repo entry's fingerprint field in place (URL + settings survive), or delete + re-add. The README's fingerprint block updates |
| Installed APKs | **cannot upgrade in place** across the signature change — uninstall/reinstall (app-private state resets; the vault re-rides the remote clone / backup import). Escape hatch: the v3-lineage two-phase dance (§6) |
| Commit-signer enrollment | re-enroll in the app (Setup → Commit signer); both generations verify via `scripts/verify-commit-sig.py` |
| The vault (DEC slot) | untouched by a SIG-only swap; a whole-identity rotation adds the new public key as a vault recipient |
| GitHub deploy key (AUT slot) | untouched by a SIG-only swap |

Sequence it **between releases**. Rehearse on a second card if you have
one — the production card's slots are never gambled.

## §1 — the new key onto the SIG slot

Two generation postures, chosen by WHERE the key is born:

**PREFERRED — the FULL key born in software on an AIRGAPPED machine,
`keytocard`, then the backup self-encrypted to the key itself and
EVERY plaintext copy destroyed — including gpg's own.** After the
ceremony the airgapped machine's keyring holds only the PUBLIC half;
the secret lives in exactly two places: the **card** (the subkeys) and
the **self-encrypted artifacts** — the backup file and the qrft frames
— both inert without the card. So: machine death is fully restorable
(the card decrypts the backup; the software copy returns); **card
death loses the identity by design** — the recovery is a fresh
identity through this same runbook, with the re-enrollment checklist
(§5) carrying the system across. (For rotating an EXISTING identity's
SIG key — rather than a fresh identity — the same order applies to the
new subkey alone: `addkey` → export → `keytocard` → self-encrypt →
delete.)

```bash
# 1. the FULL key, IN SOFTWARE, on the AIRGAPPED machine (never
#    networked): master + the three subkeys — NIST P-521 across the
#    slots (ECDSA SIGN / ECDH ENC / ECDSA AUT): the strongest classical
#    flavor the card supports, until PQ hardware (the ML-KEM composite
#    DEC) arrives. ed25519/cv25519 stays the lighter alternative.
gpg --full-generate-key --expert

# 2. the FULL secret export — the one moment the whole identity sits
#    in one plaintext file:
gpg --export-secret-keys > full-key.backup.raw

# 3. keytocard: the three SUBKEYS move onto the card's slots, ONE at a
#    time (select, move, deselect — the indices per your listing). The
#    master STAYS in this keyring for the moment — keytocard only
#    takes subkeys.
gpg --edit-key <MASTER-KEY-ID>
  gpg> key 1          # the SIGN subkey
  gpg> keytocard      # → the signature slot
  gpg> key 1          # deselect
  gpg> key 2          # the ENC subkey
  gpg> keytocard      # → the encryption slot
  gpg> key 2          # deselect
  gpg> key 3          # the AUT subkey
  gpg> keytocard      # → the authentication slot
  gpg> save

# 4. self-encrypt the backup (a strong passphrase, itself stored
#    off-machine — an encrypted file whose passphrase sits next to it
#    is theater):
gpg --symmetric --cipher-algo AES256 --output full-key.backup.gpg full-key.backup.raw

# 5. DELETE THE PLAINTEXT COPIES — the export file AND the keyring's
#    secret keys. After this the secret exists exactly twice: in the
#    card (the subkeys) and in the self-encrypted backup (the full
#    identity). The airgapped machine keeps only the public half:
shred -u full-key.backup.raw
gpg --delete-secret-keys <MASTER-KEY-ID>

# 6. move full-key.backup.gpg OFF-MACHINE (a printed passphrase + an
#    encrypted USB that lives elsewhere), then print the public half
#    for the world:
gpg --export > my-keys.pub

# 7. verify the card:
gpg --card-status | grep -E "Signature key|Encryption key|Authentication key"
```

**FALLBACK — on-card generate, when no airgap is available.** `gpg
--card-edit` → `admin` → `key-attr` (the slot algorithms) →
`generate` — SIG+DEC+AUT in one stroke, the keys never existing off
the card. Acceptable — but the card becomes the **only** copy of the
identity, permanently: an on-card generated key can NEVER be exported
later (no backup exists and none can be created — the only
recoverability is what was enrolled alongside it at birth). A damaged
card then means the key is gone, and every deployment challenge that
follows (re-keying the vault's recipients, re-enrolling the commit
signer, re-publishing the new public half) rides on that loss. If the
machine at hand can't be trusted to hold the secret even briefly, this
is the honest choice; if it can, the airgapped path above is strictly
better — it is the only one that ever produces a restorable backup.

The card-bound result is identical under both paths — the slot holds a
new key the scripts can't tell from a fresh generate.

### The recovery — the same ceremony provisions a NEW card

The self-encrypted backup plus the live old card are the two halves:
the old card decrypts, the new card receives. (This is also how a
backup card gets made in the first place.)

```bash
# 0. the NEW card's key-attr flavors FIRST — a blank card defaults to
#    RSA-2048, and keytocard refuses/mismatches against P-521 keys:
#    gpg --card-edit → admin → key-attr → P-521 ×3 → quit (new card in)
# 1. the OLD card in the reader — its ENC subkey opens the backup:
gpg --decrypt full-key.backup.gpg > full-key.restore.raw
# 2. the secret keys return to the keyring:
gpg --import full-key.restore.raw
# 3. SWAP CARDS — the NEW card in the reader now (keytocard writes to
#    whichever card is present!), then the same dance as §1 step 3:
#    gpg --edit-key <MASTER-KEY-ID>
#      gpg> key 1 / keytocard / key 1 ... gpg> save
# 4. the cert onto the new card (the public artifact from the rotation):
gpg-connect-agent "SCD WRITECERT --openpgp <SIG-FPR> cert-new.der" /bye
# 5. no plaintext survives — again:
shred -u full-key.restore.raw
gpg --delete-secret-keys <MASTER-KEY-ID>
```

## §2 — mint the cert: gpgsm's interactive menu flow (it stores it ON the card)

The proven path: **`gpgsm --learn-card` first**, then the INTERACTIVE
`gpgsm --gen-key` menu flow — "(3) Existing key from card" — which
creates the self-signed cert FOR the card-held key and **stores it in
the SIG slot's certificate DO automatically** (verified live: gpg-card
list shows the SIG keyref's "used for ...: X.509" entry after the
gen-key; the `-o` file stays empty — the cert went to the card, not the
file). Expect the touch + the OpenPGP User PIN at the signing op.

```bash
gpgsm --learn-card
gpgsm --gen-key -o /tmp/gpgsm-cert.pem
#   3 (existing key from card) → the SIG slot's key → the sign usage →
#   the subject (CN=Planet Altitude Android Signer) → the email → y → y
gpgsm -k | head -8                       # the cert in the X.509 keyring
gpgsm --export -o /tmp/gpgsm-cert.der "Planet Altitude"   # the DER copy
```

The parameter-file (--batch) route is a documented dead-end for this
flow: gpgsm's --batch mode accepts a parameter block (Key-Type first,
Key-Curve over the RSA-era Key-Length validator, Name-DN in RFC2253)
and reports "certificate created" — then discards it: the `-o` file
stays empty, the keyring untouched. Retired.

The curve note: **the SIG slot = NIST P-384** — gpgsm's gen-key
silently discards the cert for a nistp521 card key (the parameters
parse, the creation doesn't survive — reproduced on 2.4.7; the manual's
own card examples are nistp384/nistp256 only). DEC/AUT keep P-521 (they
never touch gpgsm). The cert's strength-receipt: `openssl x509 -text |
grep -E "Public-Key|ASN1 OID"` → secp384r1 — gpgsm's "Key length: 1024"
confirmation line is its parameter default, not the key's.

## §3 — the DO (re-)provision: ONE gpg-card command

The gen-key flow stores the cert on the card automatically. If the DO
ever needs a re-provision (a card swap, a cert refresh), it's one
command — the glued `"<"+FILE` token is the form gpg-card's parser
wants, and it must run from a real terminal (the PIN prompt):

```bash
gpg-card writecert OPENPGP.3 "</tmp/gpgsm-cert.der"
```

(The --openpgp variant: `gpg-card writecert --openpgp OPENPGP.3
<keyblock-file>` takes an OpenPGP keyblock and wraps it in a CMS
container; the bare-FPR form was tried and rejected with "Invalid
value". The CERTREF/openpgp-applet mapping is opaque — the write under
OPENPGP.3 is what the sig-scoped PKCS#11 token's `SIG certificate`
presents, verified live; treat the pairing as observed behavior, not
spec.)

## §4 — verify the keystore view before anything else

```bash
keytool -list -keystore NONE -storetype PKCS11 \
  -providerClass sun.security.pkcs11.SunPKCS11 -providerArg opensc.cfg \
  -storepass test | grep -A2 "SIG certificate"
```

The alias must show the NEW cert's fingerprint (and android/sign.sh
works untouched). A test APK signed here settles it end to end:

```bash
cd android && OPENSC_DRIVER=openpgp ./sign.sh   # expect the touch + the new cert's fingerprint
```

## §5 — the consumers checklist (in order)

1. `scripts/release.sh repo` (any app) — the index re-signs with the new
   cert; the printed fingerprint is the new pin.
2. `README.md`'s fingerprint block (both repos) — replace `d3d5…`.
3. The F-Droid clients — per device: the update breaks with a
   fingerprint-mismatch error; fix by editing the existing repo entry's
   fingerprint field in place (verify against this README first), or
   delete + re-add. The README carries BOTH fingerprints during the
   transition (old → new, dated) — a user who sees only an unfamiliar
   fingerprint can't authenticate it except through the operator's
   out-of-band announcement.
4. The apps — cut the next release; devices reinstall (or §6).
5. The commit-signer enrollment — re-enroll on each device.
6. The vault recipients — add the new public key (whole-identity
   rotations only).
7. `update.sh`'s trust-chain gate — during the transition it must accept
   BOTH certs (the accumulated old APKs stay indexed); see §6.

## §6 — the v3-lineage two-phase escape (keep upgrades alive)

The Android-sanctioned rotation: devices verify a new-key APK through a
**lineage** certifying old→new, so they upgrade in place.

- **Release N** (the transition): cut `lineage.bin` across both cards,
  then sign the transition release with both signers + `--lineage`.
  Android records the new key the moment a device installs N.
  `update.sh`'s `LEGACY_SIGNER_FPS` carries the retired cert for
  accumulated historical APKs in `repo/` while requiring the new cert
  on the transition APK.
- **Release N+1** (the drop): once every device has N installed
  (check the app's version screen — the fleet, not the calendar),
  drop `--lineage` (sign with the new card alone via `sign.sh`); once
  historical APKs leave `repo/`, clear `LEGACY_SIGNER_FPS`.
- Stranded devices = a skipped N → the next update is signature-refused
  (the uninstall/reinstall path). New installs never see the old key.
- The lineage does NOT save the F-Droid clients — the index-key pin
  changes at rotation regardless (that's §5.3; a separate software key
  for the INDEX would decouple them, if rotation becomes routine).

### Cutting `lineage.bin` across two OpenPGP cards (proven procedure)

Both cards plugged in simultaneously. Several non-obvious flags are
required (each earned live):

1. **`OPENSC_DRIVER=openpgp` is mandatory** — without it OpenSC defaults
   to PIV (`piv_II`), rejecting OpenPGP slot IDs (`CKR_TOKEN_NOT_RECOGNIZED`)
   and hitting PIV PIN counters instead of OpenPGP PINs.
2. **Discover the `CK_SLOT_ID` for each card's `(sig)` token**:
   ```bash
   gpgconf --kill scdaemon 2>/dev/null || true
   OPENSC_DRIVER=openpgp pkcs11-tool --module /usr/lib/x86_64-linux-gnu/opensc-pkcs11.so --list-slots
   ```
   Look at the hex ID in parentheses for each card's `OpenPGP card (User PIN (sig))`
   slot (e.g. `0x1` → `slot = 1`, `0x5` → `slot = 5`). Put them in
   `opensc-old.cfg` (`name = old-signer`) and `opensc-new.cfg`
   (`name = new-signer`) in this repo.
3. **`--next-provider` + `--ks-provider-name` are mandatory** — `--provider-class`
   and `--provider-arg` are global in `apksigner` (not per-signer). Without
   `--next-provider`, the second provider overwrites the first and `rotate`
   silently writes a duplicate-cert lineage! And putting global `--provider-*`
   flags inside `--old-signer` kicks the parser out so `--ks-key-alias` fails.
   Each `SunPKCS11` config registers as `SunPKCS11-<name>`.

```bash
gpgconf --kill scdaemon 2>/dev/null || true
OPENSC_DRIVER=openpgp /home/ko/android-sdk/build-tools/35.0.0/apksigner \
  -J-add-exports=jdk.crypto.cryptoki/sun.security.pkcs11=ALL-UNNAMED \
  rotate \
  --out lineage.bin \
  --provider-class sun.security.pkcs11.SunPKCS11 --provider-arg opensc-old.cfg \
  --next-provider \
  --provider-class sun.security.pkcs11.SunPKCS11 --provider-arg opensc-new.cfg \
  --old-signer --ks NONE --ks-type PKCS11 --ks-provider-name SunPKCS11-old-signer --ks-key-alias "SIG certificate" \
  --new-signer --ks NONE --ks-type PKCS11 --ks-provider-name SunPKCS11-new-signer --ks-key-alias "SIG certificate"

# Verify both signers (old -> new) appear cleanly:
/home/ko/android-sdk/build-tools/35.0.0/apksigner lineage --print-certs --in lineage.bin
```

Expect **one touch on the old card** (which signs the rotation proof) and
PIN prompts for both cards.

### Signing the transition APK with `lineage.bin`

Because `minSdk < 28` keeps v1/v2 signing enabled, `apksigner sign --lineage`
requires **both** the oldest signer (for v1/v2) and the new signer (for v3+)
delimited by `--next-signer` (with `--rotation-min-sdk-version 28` so
Android 9–12 also use the rotated v3.0 block instead of only 13+ v3.1):

```bash
gpgconf --kill scdaemon 2>/dev/null || true
OPENSC_DRIVER=openpgp /home/ko/android-sdk/build-tools/35.0.0/apksigner \
  -J-add-exports=jdk.crypto.cryptoki/sun.security.pkcs11=ALL-UNNAMED \
  sign --lineage lineage.bin --rotation-min-sdk-version 28 \
  --provider-class sun.security.pkcs11.SunPKCS11 --provider-arg opensc-old.cfg \
  --next-provider \
  --provider-class sun.security.pkcs11.SunPKCS11 --provider-arg opensc-new.cfg \
  --ks NONE --ks-type PKCS11 --ks-provider-name SunPKCS11-old-signer --ks-key-alias "SIG certificate" \
  --next-signer \
  --ks NONE --ks-type PKCS11 --ks-provider-name SunPKCS11-new-signer --ks-key-alias "SIG certificate" \
  --out app-release-signed.apk \
  app-release-unsigned.apk
```

## §7 — what NOT to do

- Don't reuse the old `cert.der` with a new key — the cert's public key
  must BE the new slot's key, or the keystore entry signs with a key
  that doesn't match the cert (apksigner refuses; and if it didn't,
  every verifier would).
- Don't rotate the DEC slot casually — the vault's decrypt lives there;
  a lost card with no off-card backup and no other recipient is a lost
  vault.
- Don't skip the rehearsal card — §3 is an experiment until pinned.

## §8 — the simplified pasteable script (the whole ceremony, end to end)

The §1–§4 sequence as one paste, for the machine that has already been
through `card-env-bootstrap.sh`'s sections 1–4. Fill the placeholders;
run on the AIRGAPPED machine; expect the touches/PINs where the card is
exercised.

```bash
#!/usr/bin/env bash
# the SIG-key ceremony, end to end (AIRGAPPED machine; docs/sig-key-rotation.md)
set -euo pipefail
SIG_FPR=<to-be-read>                                   # printed after generation

gpg --full-generate-key --expert                       # the master (cert-only) +
gpg --expert --edit-key "$SIG_FPR"                     #   addkey: the ECC subkeys —
#   addkey → NIST P-384 → sign                         #   the SIG slot's flavor
#   addkey → NIST P-521 → encrypt                      #   (gpgsm's ceiling; see §2)
#   addkey → NIST P-521 → authenticate
#   save
gpg --card-edit                                        # the target card's
#   admin → key-attr → the slots' attrs per the above  #   attributes FIRST
#   quit
gpg --export-secret-keys > full-key.backup.raw         # the one plaintext moment
gpg --edit-key "$SIG_FPR"                              # the keytocard dance, one
#   key <subkey-fpr> / keytocard / key <fpr> ...       #   subkey at a time
#   save
gpg --encrypt --recipient "$SIG_FPR" --output full-key.backup.gpg full-key.backup.raw
shred -u full-key.backup.raw
gpg --delete-secret-keys "$SIG_FPR"                    # no plaintext survives

# the cert: gpgsm learns the card, then the interactive menu flow —
# the cert lands ON the card automatically (§2):
gpgsm --learn-card
gpgsm --gen-key -o /tmp/gpgsm-cert.pem
#   3 (existing key from card) → the SIG slot's key → the sign usage →
#   the subject (CN=Planet Altitude Android Signer) → the email → y → y
gpgsm --export -o /tmp/gpgsm-cert.der "Planet Altitude"
openssl x509 -inform DER -in /tmp/gpgsm-cert.der -noout -subject -fingerprint -sha256

# the consumers checklist (§5): the README's fingerprint, the F-Droid
# clients' re-add, the commit-signer re-enrollments, the release flow.
```
