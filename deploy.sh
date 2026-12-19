#!/usr/bin/env bash
#
# The GitHub half of the shared F-Droid repo deploy: swap the built +
# signed repo/ (from update.sh — the OpenPGP index-signing step) into
# the gh-pages deploy clone and push. Authenticates with the card's SSH
# identity (a touch at the push) — no OpenPGP PIN here; the two keys
# prompt in two separate steps (the PIN/touch relay race is why this is
# not one script).
#
# Usage (from the releases working copy):  bash deploy.sh [label...]
# The labels only name the deploy commit.
#
set -euo pipefail

die() { echo "deploy: $*" >&2; exit 1; }

WORK="$(cd "$(dirname "$0")" && pwd)"
cd "$WORK"
[ -f repo/index-v1.json ] \
  || die "no built repo under $WORK/repo — run update.sh first"


deploy_dir="$WORK/gh-pages"
gh_user=$(git -C "$WORK" config user.name || echo "planetaltitude releases")
gh_mail=$(git -C "$WORK" config user.email || echo "release@planetaltitude.invalid")
if [ -d "$deploy_dir/.git" ]; then
  git -C "$deploy_dir" fetch origin gh-pages       || die "fetch of gh-pages failed — fix git auth and re-run (it resumes)"
  git -C "$deploy_dir" reset --hard origin/gh-pages
else
  rm -rf "$deploy_dir"
  if git -C "$WORK" ls-remote --heads origin gh-pages | grep -q gh-pages; then
    git clone -q --branch gh-pages --single-branch "$WORK" "$deploy_dir"         || die "cloning gh-pages failed — re-run (it resumes)"
  else
    git clone -q "$WORK" "$deploy_dir"         || die "cloning the repo failed — re-run (it resumes)"
    git -C "$deploy_dir" checkout -q --orphan gh-pages
    git -C "$deploy_dir" rm -rqf . 2>/dev/null || true
  fi
fi
mkdir -p "$deploy_dir/fdroid"
rm -rf "$deploy_dir/fdroid/repo.new"
cp -a "$WORK/repo" "$deploy_dir/fdroid/repo.new"     || die "staging the repo into the deploy worktree failed — re-run (it resumes)"
rm -rf "$deploy_dir/fdroid/repo"
mv "$deploy_dir/fdroid/repo.new" "$deploy_dir/fdroid/repo"     || die "repo swap failed — re-run (it resumes)"
git -C "$deploy_dir" add -A
if git -C "$deploy_dir" -c user.name="$gh_user" -c user.email="$gh_mail" diff --cached --quiet; then
  echo "[=] F-Droid repo unchanged — nothing to deploy"
else
  git -C "$deploy_dir" -c user.name="$gh_user" -c user.email="$gh_mail" commit -q -m "F-Droid repo: $*"
  git -C "$deploy_dir" -c user.name="$gh_user" -c user.email="$gh_mail" push -q origin gh-pages || die "push failed — fix git auth and re-run (it resumes)"
  echo "[+] F-Droid repo deployed to gh-pages (fdroid/repo)"
fi
# the deploy clone's origin is the LOCAL repo — carry gh-pages the rest
# of the way to the real remote (Pages serves from there)
git -C "$WORK" push -q origin gh-pages \
  || die "pushing gh-pages to the remote failed — fix git auth and re-run (it resumes)"
echo "[+] F-Droid repo pushed to the remote (gh-pages)"
echo "    (the index fingerprint printed at the update step — clients pin it)"
