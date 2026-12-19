# Migrating the release signing key (the attestation path)

The APK signing identity lives in the YubiKey's **PIV slot 9c
(SIGNATURE)** — the SunPKCS11/OpenSC view that `sign.sh` consumes (the
`SIG certificate` alias). The migration = moving that signing identity
to a NEW card. Two paths:

- **the IMPORT path**: the old key's secret, exported off-card, imported
  to the new card's 9c (`ykman piv keys import`). The SAME key, the SAME
  cert, the installed base upgrades untouched — but the secret existed
  in software, and imported keys get NO attestation.
- **the ATTESTATION path (preferred)**: the new card's 9c key is
  GENERATED on-card and **attested** — Yubico's attestation chain
  proves, to anyone auditing, that the key was born inside YubiKey
  secure hardware and never left it. The identity changes (a new key),
  so the installed base needs the transition handling below. This is
  the path this runbook walks.

## The sequence

1. **the new card's PIV setup** — the management key and the PIV PIN set
   (`ykman piv reset` if the card is second-hand; then the defaults
   changed). Verify: `ykman piv info`.

2. **the 9c key generated on-card** (the public half comes out; the
   secret never does):

       ykman piv keys generate -a RSA4096 9c new-signer-pub.pem

3. **the attestation** — the proof of hardware provenance, signed by the
   YubiKey's attestation key (the Yubico CA chain):

       ykman piv keys attest 9c attestation.pem

   Store it HERE, in this repo, dated and card-serial-named — it is the
   audit trail that the release key was hardware-born:

       docs/attestations/<date>-card-<serial>/attestation.pem

4. **the signing certificate** — a self-signed X.509 for the new key,
   imported into the 9c slot so the PKCS#11 view completes (the
   `SIG certificate` alias needs cert + key):

       openssl req -x509 -new -subj "/CN=Android Signer" -days 13000 \
         -key <the software key if the generation was off-card, or via
               the PKCS11 provider through the card> \
         -outform DER -out android-signing.der
       ykman piv certificates import 9c android-signing.der

   The attestation and the self-signed cert are different objects: the
   attestation = the provenance proof (stored here); the self-signed =
   the PKCS#11's operational cert (stored on the card).

5. **the view check** — the alias must show cert + key under the NEW
   key's fingerprint:

       keytool -list -keystore NONE -storetype PKCS11 \
         -providerClass sun.security.pkcs11.SunPKCS11 \
         -providerArg <app-repo>/android/opensc.cfg | grep -A2 SIG

6. **the installed base** — the APK signature changes with the key:
   - **the v3-lineage two-phase** (keeps upgrades alive): release N
     signed new+lineage (`apksigner rotate`), the gate accepting both
     certs; release N+1 drops the lineage once every device has N;
   - or the honest path for a small fleet: the uninstall/reinstall (the
     vault re-rides the remote clone; the app's data resets).

7. **the consumers checklist** — the README's fingerprint block, the
   F-Droid clients' re-add, the commit-signer enrollments (the OpenPGP
   applet's keys are SEPARATE from PIV — a PIV migration does not touch
   the vault, the commits, or the SSH line).

## What NOT to do

- Do not import a key that could have been generated on-card instead —
  the attestation's whole value is the hardware-born proof.
- Do not skip storing the attestation here — an attestation nobody can
  find is not an audit trail.
- Do not run `gpg --card-edit generate` for the PIV slot — the OpenPGP
  applet's keys and PIV's are different applets; the PIV keys are
  ykman-managed.
