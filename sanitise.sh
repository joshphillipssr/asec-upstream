#!/usr/bin/env bash
# Maintain the sanitiser mirror.
#
#   main        upstream, verbatim. Fast-forward only. Our sync owns it.
#   downstream  the rewritten and stamped upstream, published by this script with
#               an explicit lease after the strict gate passes. Machine-owned; it
#               may be reset because the rewrite changes every commit SHA. This
#               is the single published branch and the org fork consumes it.
#
# The two publishes are independent: each is attempted even when the other one
# is refused, and the job fails if either was refused. A refusal on one branch
# must never freeze the other one.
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
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
RULES="$SCRIPT_DIR/sanitiser-rules.txt"
# The sibling tooling is addressed the same way: absolute, derived from this
# script's own directory. The scheduled workflow checks the `sanitiser` branch
# out into `tooling/` and runs `tooling/sanitise.sh`, so every path below is
# resolved against that checkout and never against the current working
# directory (the script cd's into the mirror clone).
TEMPLATES_DIR="$SCRIPT_DIR/templates"
STRICT_GATE="$SCRIPT_DIR/strict-gate.py"
BLOB_CALLBACK="$SCRIPT_DIR/blob-callback.py"
TOKEN="${GITHUB_TOKEN:?}"
REMOTE="https://x-access-token:${TOKEN}@github.com/${REPO}.git"
# refs/heads/main is upstream verbatim, upstream's .github/workflows/* files
# included, and GitHub refuses a push that writes a workflow file without the
# workflows scope. The workflow's own token never has that scope: 'workflows'
# is not a value the workflow 'permissions:' mapping accepts (the workflow
# parser rejects it), and a token without the scope is refused with
# "refusing to allow a GitHub App to create or update workflow ...". The main
# publish therefore uses PUBLISH_TOKEN, the credential that has the scope, and
# falls back to the workflow's own token when the repository carries none.
MAIN_TOKEN="${PUBLISH_TOKEN:-$TOKEN}"
MAIN_REMOTE="https://x-access-token:${MAIN_TOKEN}@github.com/${REPO}.git"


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
#
# The blob-callback closes the binary-blob blind spot of --replace-text:
# filter-repo applies --replace-text ONLY to blobs with no NUL byte in their
# first 8 KiB (git_filter_repo.py, RepoFilter._tweak_blob), so the three
# historical CHANGELOG.md blobs that hold one kept the upstream product name
# verbatim through the whole rewrite. The callback re-applies the SAME rules
# file to exactly those blobs and leaves every other blob byte-identical.
#
# The callback reads the rules from SANITISER_RULES_FILE, so that variable MUST
# be EXPORTED - merely assigning it is not enough, and an unexported variable
# makes the callback abort the rewrite with exit 2 instead of rewriting nothing.
export SANITISER_RULES_FILE="$RULES"
# Upstream's .github/workflows are EXCLUDED from the sanitised output. They are
# upstream's own CI and image-release definitions, inherited verbatim by the
# rewrite - the sanitiser introduces none of its own here - and they are not
# part of the product source:
#   - GitHub refuses a push that creates or updates a workflow file from a
#     GITHUB_TOKEN, so the publish could not be done with the workflow's own
#     token at all.
#   - Every push to the published branch would fire upstream's CI in this
#     mirror.
#   - upstream's release.yml builds and pushes images on a v* tag, and that must
#     never fire in our repositories.
# The verbatim upstream tree, those files included, is preserved byte-exactly on
# the mirror's main branch, which is a plain mirror of upstream.
#
# They are removed with the filename callback, which returns None for them:
# filter-repo takes a None filename as "drop this file from this commit", so
# they leave every commit in the rewritten history and not just the tip. A
# --path/--invert-paths filter does the same thing but also deletes the
# rewritten ref, leaving nothing to publish.
git filter-repo --force --refs refs/heads/main \
  --replace-text "$RULES" \
  --blob-callback "$BLOB_CALLBACK" \
  --filename-callback 'if filename is None: return None
if filename.startswith(b".github/workflows/"): return None
return filename.replace(b"ARTEX", b"ASEC").replace(b"Artex", b"Asec").replace(b"artex", b"asec")' \
  --message-callback 'msg = message; msg = msg.replace(b"ARTEX", b"ASEC").replace(b"Artex", b"Asec").replace(b"artex", b"asec"); return msg'
REWRITTEN_TIP=$(git rev-parse refs/heads/main)
echo "[sanitise] rewritten tip: $REWRITTEN_TIP"

# ---------------------------------------------------------------------------
# TEMPLATE STAMPING -- AFTER the filter-repo rewrite, BEFORE the residual
# verification and the publish/promote steps.
#
# The fork's README.md, UPSTREAM.md and the startup banner are stamped from
# templates that live beside this script, so the next upstream sync cannot
# clobber the rebrand back to the upstream wording. The stamp is a pure
# function of (rewritten tree, template bytes): no timestamp and no other
# run-varying data enters the commit. The commit metadata is DERIVED FROM the
# rewritten upstream tip (author and committer name/email/date taken from that
# commit), never from the wall clock, so two independent runs produce an
# identical tip SHA. The message is token-free because the residual gate
# scans commit messages.
# ---------------------------------------------------------------------------
echo "[sanitise] stamping fork templates (README.md, UPSTREAM.md, banner art)"
STAMP_TREE="$WORK/tree"
mkdir -p "$STAMP_TREE"
git archive refs/heads/main | tar -x -C "$STAMP_TREE"

# The banner art, by structure: the stamper locates the `const banner = ` raw
# string and the single product line that follows it. It fails closed unless
# it finds exactly one of each.
python3 "$TEMPLATES_DIR/stamp-banner.py" "$STAMP_TREE" "$TEMPLATES_DIR/banner-art.txt"

# The whole-file templates.
install -m 0644 "$TEMPLATES_DIR/README.md" "$STAMP_TREE/README.md"
install -m 0644 "$TEMPLATES_DIR/UPSTREAM.md" "$STAMP_TREE/UPSTREAM.md"

# Index plumbing (the rewrite is a bare clone: there is no work tree).
export GIT_INDEX_FILE="$WORK/index"
git read-tree refs/heads/main
for p in README.md UPSTREAM.md cmd/asec/main.go; do
  blob=$(git hash-object -w --no-filters "$STAMP_TREE/$p")
  git update-index --add --cacheinfo "100644,$blob,$p"
done
STAMPED_TREE=$(git write-tree)
unset GIT_INDEX_FILE

# Commit metadata derived from the rewritten upstream tip (never wall clock).
export GIT_AUTHOR_NAME="$(git show -s --format=%an "$REWRITTEN_TIP")"
export GIT_AUTHOR_EMAIL="$(git show -s --format=%ae "$REWRITTEN_TIP")"
export GIT_AUTHOR_DATE="$(git show -s --format=%ad --date=raw "$REWRITTEN_TIP")"
export GIT_COMMITTER_NAME="$(git show -s --format=%cn "$REWRITTEN_TIP")"
export GIT_COMMITTER_EMAIL="$(git show -s --format=%ce "$REWRITTEN_TIP")"
export GIT_COMMITTER_DATE="$(git show -s --format=%cd --date=raw "$REWRITTEN_TIP")"
STAMPED_TIP=$(git commit-tree "$STAMPED_TREE" -p "$REWRITTEN_TIP" \
  -m "Stamp fork documentation and banner templates")
unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_AUTHOR_DATE \
      GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL GIT_COMMITTER_DATE
git update-ref refs/heads/main "$STAMPED_TIP"
echo "[sanitise] stamped tip: $STAMPED_TIP"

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

# The stamped UPSTREAM.md is the AGPL-3.0 lineage record. AGPL requires a
# modified version to carry prominent notice that it was changed, so that file
# legitimately names the upstream project. It is exempted at EXACTLY the root
# path UPSTREAM.md and nowhere else. The token set is UNCHANGED (the same
# '[a-z]*artex[a-z]*' expression and the same cleartext-family exclusion), no
# object class is skipped, and the count above is still printed un-scoped for
# transparency.
RESIDUAL_TREE_EXEMPT=$(git grep -I -o -iE '[a-z]*artex[a-z]*' refs/heads/main -- \
                        ':(top,exclude)UPSTREAM.md' 2>/dev/null \
                 | sed 's/.*://' | grep -ivE 'cleartext' | wc -l || true)
echo "[sanitise] residual tree (excluding the exempt root path UPSTREAM.md)=$RESIDUAL_TREE_EXEMPT"

if [ "$RESIDUAL_TREE_EXEMPT" -ne 0 ] || [ "$RESIDUAL_PATHS" -ne 0 ] || [ "$RESIDUAL_MSGS" -ne 0 ]; then
  echo "[sanitise] REFUSING TO PUBLISH: residual token found" >&2; exit 1
fi
case "$MODULE" in
  *"aegis-secops-console"*) ;;
  *) echo "[sanitise] REFUSING TO PUBLISH: module path not rewritten" >&2; exit 1 ;;
esac

# Strict gate over ALL reachable objects: every reachable blob, every
# reachable tree (so every path name ever used) and every reachable commit
# (message plus author/committer metadata). The tip-level greps above cannot
# see a historical blob that filter-repo classified as binary, so this gate
# is what proves the published tree carries zero upstream tokens. It fails
# closed with a non-zero exit.
echo "[sanitise] strict all-reachable-objects residual gate"
python3 "$STRICT_GATE" refs/heads/main UPSTREAM.md

PUBLISHED_TIP=$(git rev-parse refs/heads/main)

# Classify a refused push and say what to do about it. The causes need
# different fixes and the remote's message names only one of them, so the
# earlier single-line "publish refused" sent the reader to the wrong place.
report_push_refusal() {
  local branch="$1" log="$2" intent="$3"
  echo "[sanitise] $branch publish REFUSED: $intent was rejected by the remote" >&2
  if grep -qi "cannot force-push" "$log"; then
    echo "[sanitise]   cause: a repository rule forbids a non-fast-forward push to refs/heads/$branch." >&2
    echo "[sanitise]   The rewrite changes every commit SHA, so the published tip is never a descendant" >&2
    echo "[sanitise]   of the previous one: the publish of downstream is a reset, and the lease is what" >&2
    echo "[sanitise]   makes that safe. A 'non_fast_forward' rule therefore blocks the sanitiser itself." >&2
    echo "[sanitise]   fix: the ruleset covering refs/heads/$branch must not carry the 'non_fast_forward'" >&2
    echo "[sanitise]   rule. Keep 'deletion' on that branch, and keep 'deletion' + 'non_fast_forward' on" >&2
    echo "[sanitise]   refs/heads/main, where the mirror is fast-forward only." >&2
  elif grep -qi "non-fast-forward" "$log"; then
    echo "[sanitise]   cause: the push was not a fast-forward. refs/heads/$branch is not an ancestor of" >&2
    echo "[sanitise]   upstream, so the mirror cannot be fast-forwarded onto it and is never reset." >&2
  elif grep -qi "stale info" "$log"; then
    echo "[sanitise]   cause: the lease is stale - refs/heads/$branch moved after this run fetched it." >&2
    echo "[sanitise]   Nothing was pushed. Re-run the workflow: it fetches the new value and retries." >&2
  elif grep -qi "refusing to allow a GitHub App to create or update workflow" "$log"; then
    echo "[sanitise]   cause: the credential may not write .github/workflows/* files." >&2
    echo "[sanitise]   refs/heads/main is upstream verbatim and carries upstream's workflow files, so its" >&2
    echo "[sanitise]   publish needs a credential with the workflows scope. The workflow's own token never" >&2
    echo "[sanitise]   has that scope - 'workflows' is not a value the workflow 'permissions:' mapping" >&2
    echo "[sanitise]   accepts - so the repository must carry the PUBLISH_TOKEN secret." >&2
  elif grep -qiE "invalid username or token|authentication failed|bad credentials" "$log"; then
    echo "[sanitise]   cause: the credential is invalid or expired." >&2
    echo "[sanitise]   The repository secret must hold a current token; a revoked or expired one fails" >&2
    echo "[sanitise]   exactly this way, and the workflow's own token cannot stand in for it when the" >&2
    echo "[sanitise]   publish has to write a workflow file." >&2
  elif grep -qi "permission to .* denied" "$log"; then
    echo "[sanitise]   cause: the credential has no write permission on $REPO." >&2
  else
    echo "[sanitise]   cause: unclassified refusal; the remote said:" >&2
  fi
  sed -e 's/^remote: //' -e 's/^/[sanitise]   /' "$log" >&2
}

# ---------------------------------------------------------------------------
# PUBLICATION
#
# Two independent publishes, each attempted even when the other one is
# refused, so a refusal on one branch cannot freeze the other. The job still
# fails when either publish was refused: the refusal must be visible.
#
#   main        upstream, verbatim, fast-forward only. It carries upstream's
#               .github/workflows/* files, so the push needs a credential that
#               may write workflow files (MAIN_TOKEN above).
#   downstream  the rewritten and stamped upstream. The rewrite changes every
#               commit SHA, so the branch can only be advanced by a reset, and
#               the lease is what makes that safe. It carries no workflow
#               files - the rewrite excludes them - so the workflow's own
#               token can publish it.
# ---------------------------------------------------------------------------
MAIN_REFUSED=0
DOWNSTREAM_REFUSED=0

echo "[sanitise] syncing upstream -> main (fast-forward only)"
if git ls-remote --exit-code "$REMOTE" refs/heads/main >/dev/null 2>&1; then
  MAIN_INTENT="a fast-forward of upstream"
else
  MAIN_INTENT="the creation of main"
fi
if git push --quiet "$MAIN_REMOTE" "$UPSTREAM_TIP:refs/heads/main" 2>"$WORK/main-push.log"; then
  echo "[sanitise] main synced"
elif [ "$MAIN_TOKEN" != "$TOKEN" ] && grep -qiE "invalid username or token|authentication failed|bad credentials" "$WORK/main-push.log"; then
  # PUBLISH_TOKEN is invalid or expired. The workflow's own token can still
  # carry the mirror whenever the upstream range touches no workflow file, so
  # the mirror does not have to wait for a refreshed secret to track upstream.
  echo "[sanitise] PUBLISH_TOKEN is invalid or expired; retrying the main publish with the workflow's own token" >&2
  if git push --quiet "$REMOTE" "$UPSTREAM_TIP:refs/heads/main" 2>"$WORK/main-push.log"; then
    echo "[sanitise] main synced with the workflow's own token (PUBLISH_TOKEN is unusable)"
  else
    MAIN_REFUSED=1
    report_push_refusal main "$WORK/main-push.log" "$MAIN_INTENT"
  fi
else
  MAIN_REFUSED=1
  report_push_refusal main "$WORK/main-push.log" "$MAIN_INTENT"
fi

echo "[sanitise] publishing downstream"
# The rewrite changes every commit SHA, so the published tip is never a
# descendant of the previous one: this branch can only be advanced by a reset,
# and the lease is what makes that safe. It pins the exact old value, so the
# branch can only move from the state we just fetched - nothing else.
# --force-with-lease needs that value explicitly: the script fetches the
# published refs into refs/remotes/target/* but pushes to $REMOTE, so git
# cannot find the remote-tracking ref it would otherwise use and refuses the
# push with "stale info".
DOWNSTREAM_OLD=$(git rev-parse --verify --quiet refs/remotes/target/downstream || echo "")
if git push --force-with-lease="refs/heads/downstream:$DOWNSTREAM_OLD" --quiet "$REMOTE" "$PUBLISHED_TIP:refs/heads/downstream" 2>"$WORK/downstream-push.log"; then
  echo "[sanitise] downstream published at $PUBLISHED_TIP"
else
  DOWNSTREAM_REFUSED=1
  report_push_refusal downstream "$WORK/downstream-push.log" "a lease-protected reset"
fi

DOWNSTREAM_COUNT=$(git ls-remote "$REMOTE" refs/heads/downstream | cut -f1)
echo "[sanitise] upstream commits:      $UPSTREAM_COUNT"
echo "[sanitise] rewritten tip:         $REWRITTEN_TIP"
echo "[sanitise] stamped tip:           $STAMPED_TIP"
echo "[sanitise] published tip:         $PUBLISHED_TIP"
echo "[sanitise] published commits:     $(git rev-list --count "$PUBLISHED_TIP")"
echo "[sanitise] pending sanitisation:  $((UPSTREAM_COUNT - $(git rev-list --count "$PUBLISHED_TIP")))"
echo "[sanitise] downstream tip:        $DOWNSTREAM_COUNT"

if [ "$MAIN_REFUSED" -ne 0 ] || [ "$DOWNSTREAM_REFUSED" -ne 0 ]; then
  echo "[sanitise] REFUSING TO COMPLETE: at least one publish was refused; see the diagnosis above" >&2
  exit 1
fi
