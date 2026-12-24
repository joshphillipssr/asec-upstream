#!/usr/bin/env bash
# Maintain the sanitiser mirror.
#
#   main        upstream, verbatim. Fast-forward only. Our sync owns it.
#   sanitized   the rewritten upstream. Machine-owned; may be reset.
#   downstream  promoted from sanitized. Fast-forward only. The org fork consumes it.
#
# Never builds, tests, dispatches or executes upstream source. It rewrites text
# and pushes. Compilation validation happens in the consumer fork's CI.
set -euo pipefail

UPSTREAM_URL="${UPSTREAM_URL:-https://github.com/BaaRai/ARTEX.git}"
REPO="${REPO:?REPO must be set, e.g. joshphillipssr/asec-upstream}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
# Absolute: the script cd's into the mirror before invoking filter-repo,
# and filter-repo resolves a relative rules path against its own cwd.
RULES="$(cd "$(dirname "$0")" && pwd)/sanitiser-rules.txt"
TOKEN="${GITHUB_TOKEN:?}"
REMOTE="https://x-access-token:${TOKEN}@github.com/${REPO}.git"


echo "[sanitise] cloning upstream"
git clone --quiet --mirror "$UPSTREAM_URL" "$WORK/mirror.git"
cd "$WORK/mirror.git"
# Fetch our own refs so the pushes carry a current expectation; a stale
# expectation is refused even with --force.
git remote add target "$REMOTE" 2>/dev/null || true
git fetch --quiet target '+refs/heads/*:refs/remotes/target/*' || true
UPSTREAM_TIP=$(git rev-parse refs/heads/main)
UPSTREAM_COUNT=$(git rev-list --count refs/heads/main)

echo "[sanitise] rewriting history"
# Rewrite ONLY refs/heads/main, with --refs, from a pristine clone whose ref
# set is identical on every run. A full-rewrite across every upstream branch
# prunes empty commits differently depending on which other refs exist, so the
# rewritten shas of the shared prefix change between runs and the chain stops
# fast-forwarding. Pinning the ref set makes the transform reproducible.
git filter-repo --force --refs refs/heads/main \
  --replace-text "$RULES" \
  --filename-callback 'return filename.replace(b"ARTEX", b"ASEC").replace(b"Artex", b"Asec").replace(b"artex", b"asec")' \
  --message-callback 'msg = message; msg = msg.replace(b"ARTEX", b"ASEC").replace(b"Artex", b"Asec").replace(b"artex", b"asec"); return msg'

# Capture whole words, not the bare token: `git grep -o` emits only the match,
# so a 'cleartext' guard cannot discriminate. The lowercase token is a
# substring of the English word 'cleartext' (C-l-e-a-r-t-e-x-t), and those
# identifiers must survive untouched.
RESIDUAL_TREE=$(git grep -I -o -iE '[a-z]*artex[a-z]*' refs/heads/main -- 2>/dev/null \
                 | sed 's/.*://' | grep -ivE 'cleartext' | wc -l || true)
RESIDUAL_PATHS=$(git ls-tree -r --name-only refs/heads/main | grep -ic artex || true)
RESIDUAL_MSGS=$(git log --format=%B refs/heads/main | grep -ic artex || true)
MODULE=$(git show refs/heads/main:go.mod | head -1)
echo "[sanitise] residual tree=$RESIDUAL_TREE paths=$RESIDUAL_PATHS messages=$RESIDUAL_MSGS"
echo "[sanitise] module: $MODULE"
if [ "$RESIDUAL_TREE" -ne 0 ] || [ "$RESIDUAL_PATHS" -ne 0 ] || [ "$RESIDUAL_MSGS" -ne 0 ]; then
  echo "[sanitise] REFUSING TO PUBLISH: residual token found" >&2; exit 1
fi
case "$MODULE" in
  *"aegis-secops-console"*) ;;
  *) echo "[sanitise] REFUSING TO PUBLISH: module path not rewritten" >&2; exit 1 ;;
esac

echo "[sanitise] publishing sanitized"
git push --force --quiet "$REMOTE" refs/heads/main:refs/heads/sanitized
SANITIZED_TIP=$(git rev-parse refs/heads/main)

echo "[sanitise] promoting sanitized -> downstream (fast-forward only)"
if git ls-remote --exit-code "$REMOTE" refs/heads/downstream >/dev/null 2>&1; then
  git push --quiet "$REMOTE" "$SANITIZED_TIP:refs/heads/downstream" 2>/dev/null \
    || { echo "[sanitise] downstream is not a fast-forward of sanitized; refusing to reset it" >&2; exit 1; }
  echo "[sanitise] downstream promoted"
else
  git push --quiet "$REMOTE" "$SANITIZED_TIP:refs/heads/downstream"
  echo "[sanitise] downstream created"
fi

echo "[sanitise] syncing upstream -> main (fast-forward only)"
if git ls-remote --exit-code "$REMOTE" refs/heads/main >/dev/null 2>&1; then
  git push --quiet "$REMOTE" "$UPSTREAM_TIP:refs/heads/main" 2>/dev/null \
    || { echo "[sanitise] main is not a fast-forward of upstream; refusing to reset it" >&2; exit 1; }
  echo "[sanitise] main synced"
else
  git push --quiet "$REMOTE" "$UPSTREAM_TIP:refs/heads/main"
  echo "[sanitise] main created"
fi

DOWNSTREAM_COUNT=$(git ls-remote "$REMOTE" refs/heads/downstream | cut -f1)
echo "[sanitise] upstream commits:      $UPSTREAM_COUNT"
echo "[sanitise] sanitised commits:     $(git rev-list --count "$SANITIZED_TIP")"
echo "[sanitise] pending sanitisation:  $((UPSTREAM_COUNT - $(git rev-list --count "$SANITIZED_TIP")))"
echo "[sanitise] downstream tip:        $DOWNSTREAM_COUNT"
