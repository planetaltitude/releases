# Cutting a release from a source repo

The generic release flow for any app whose repo carries the thin
runners (`scripts/release.sh`: build/sign/verify/publish/repo) and
points at THIS repo's machinery (update.sh/deploy.sh). The app-specific
details live in each app's own runbook (offlinepass:
docs/fdroid-runbook.md; dnswhitelist: android/v2/releases/README.md) —
this file is the shared shape.

## Prerequisites

- the app repo cloned, its runner present;
- THIS repo cloned beside it (the shared machinery: config.yml,
  metadata/, update.sh, deploy.sh);
- the card plugged in, `gpg --card-status` seeing the OpenPGP applet,
  `ykman piv info` seeing PIV (the APK signature = the PIV 9c slot);
- the deps: the app repo's card-env-bootstrap (sections 1–4) already run
  on this machine.

## The sequence (offlinepass's shape; other apps match)

    scripts/release.sh build <version>    # bump+commit+tag, gradle, stage
    cd android && ./sign.sh && cd ..      # the APK signature (PIV 9c: the
                                          #   SunPKCS11 login = the PIV PIN,
                                          #   then the touch if the slot's
                                          #   touch policy asks)
    scripts/release.sh build <version>    # restage (the fresh signed APK)
    scripts/release.sh sign <version>     # the GPG .asc sidecars (touch)
    scripts/release.sh verify <version>   # gpg + checksums
    scripts/release.sh publish <version>  # tag/push/GitHub release
    scripts/release.sh repo <version>     # stage into the shared checkout +
                                          #   update.sh: fdroid update, the
                                          #   all-apps index gate, the trust
                                          #   chain, the cert DO writes —
                                          #   the touches and the OpenPGP PIN
    scripts/release.sh repo-push          # the gh-pages deploy (an SSH touch)

## The shared machinery's contracts

- **the all-apps index gate**: update.sh refuses to deploy unless EVERY
  app in metadata/ appears in the generated index — a silently-halved
  repo cannot ship;
- **the trust chain**: the index signing cert must equal EVERY staged
  APK's signer cert — the installs stay upgradeable from the GitHub
  releases;
- **the single home**: the machinery lives HERE — the app repos' runners
  stage and call; the pipelines cannot drift. A new app = one metadata
  file here + the runner there;
- **the offlinepass note**: its metadata entry is intentionally absent
  from the first pushes — it lands when the app's first release under
  the shared repo is ready (its runner is proven; the metadata file is
  the only missing piece).

## After the deploy

- the Pages build (a minute), then the URL serves index.html;
- the F-Droid clients: the repo's fingerprint pin, then the update;
- the consumers: the READMEs' fingerprints, the install docs.
