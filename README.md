# planetaltitude F-Droid repository

The shared F-Droid repository for planetaltitude Android apps.

## Enroll in F-Droid

F-Droid client: **Repositories → ➕ → scan**:

<p align="center">
  <img src="repo-qr.png" alt="Add the planetaltitude F-Droid repo" width="220">
</p>

[https://planetaltitude.github.io/releases/fdroid/repo](https://planetaltitude.github.io/releases/fdroid/repo)

Verify the pinned fingerprint on first add:

```
Fingerprint: d273 3ce2 223b d171 79b6 e4c5 e64a 4f89
             7489 b30d a781 cc9e 9ad6 c97c 5984 0be0
```

*(Rotated from `d3d5 7795 6234 588b 6a68 eebe 7370 a3e0 9beb d267 666c ff0b 43b3 f763 637f b2a3` via Android APK v3 lineage — existing installs upgrade in place once the repo URL/fingerprint is updated.)*

## Layout

- `config.yml`, `opensc.cfg`, `metadata/` — fdroidserver configuration (YubiKey PKCS11 index signing; `keystore: NONE`)
- `update.sh` — stages/verifies APKs, runs `fdroid update` inside a memory scope, enforces the all-apps index gate and trust-chain gate
- `deploy.sh` — swaps `repo/` into `gh-pages` (`fdroid/repo`) and pushes
- `docs/` — [`release-cut.md`](docs/release-cut.md), [`key-migration.md`](docs/key-migration.md), [`sig-key-rotation.md`](docs/sig-key-rotation.md)
