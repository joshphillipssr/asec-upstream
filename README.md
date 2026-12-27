# Sanitiser

This repository keeps our mirror of the upstream project free of the product
name, so that every downstream artefact — the fork, the published image, the
CMP manifests, the operator runbooks — can be reviewed without it.

It is a **tool**, not a product. The product lives in
[`JoshSr-AI/aegis-secops-console`](https://github.com/JoshSr-AI/aegis-secops-console).

## Branches

| Branch | Content | Contract |
|---|---|---|
| `main` | upstream **verbatim** | fast-forward only. Fast-forwarding it is the whole point: `git rev-parse main` equals `git rev-parse BaaRai/ARTEX:main` |
| `downstream` | the rewritten and stamped upstream | machine-owned, published by this script with an explicit lease after the strict gate passes. The rewrite changes every commit SHA, so this branch is **reset under the lease** on every run, not fast-forwarded. **This is the single published branch, and this is what the fork consumes** |
| `sanitiser` | this branch: the workflow, the rules, the script | default branch, because GitHub only runs scheduled workflows from the default branch |

```
BaaRai/ARTEX  (upstream, public)
     │  mirrored verbatim, fast-forward
     ▼
main ──────────────────────────  what upstream says
     │  rewritten, stamped, gated
     ▼
downstream ────► JoshSr-AI/aegis-secops-console
     │  machine-owned, may be reset with an explicit lease
     └─ the single published branch
```

## What the workflow does

`.github/workflows/sanitize.yml`, daily at 05:17 UTC, or on demand from the
Actions tab:

1. clone upstream as a mirror;
2. rewrite the history — the product name becomes the short form, everywhere,
   in file contents, in file and directory names, and in commit messages;
3. **verify, and refuse to publish if anything survives**;
4. sync upstream → `main`, fast-forward only;
5. publish `downstream` with an explicit lease.

Steps 4 and 5 are **independent**: each is attempted even when the other one is
refused, and the job fails if either was refused. The order matters — `main` is
synced first, so a refusal on `downstream` cannot freeze the verbatim mirror.
(Before this was true, a single refused publish of `downstream` aborted the run
before the `main` sync, and `main` silently stopped tracking upstream.)

The sanitised output excludes upstream's `.github/workflows` - upstream's own CI
and image-release definitions, which are not part of the product source. GitHub
refuses a push that writes a workflow file from a `GITHUB_TOKEN`, a push to the
published branch would otherwise fire upstream's CI in this mirror on every
run, and upstream's `release.yml` builds and pushes images on a `v*` tag, which
must never fire in our repositories. The verbatim upstream tree, those files
included, is preserved byte-exactly on `main`.

There is one published branch. The rewritten tree used to be published as
`sanitized` and then promoted to `downstream`, but the two branches always held
identical content and the promotion happened in the same run, so the gate between
them was a formality rather than a control. `sanitized` has been removed.

It never builds, tests, dispatches or executes upstream source. It rewrites
text and pushes. Compilation validation happens in the consumer fork's CI, where
the rewritten tree is an ordinary branch tip.

## Rules worth knowing

- **The rewrite is reproducible only when scoped to `refs/heads/main`.** A full
  rewrite across every upstream branch prunes empty commits differently
  depending on the whole ref set, so the chain stops fast-forwarding. Pinning
  the ref set makes it reproducible — two independent clones produce the
  identical tip.
- **`downstream` is reset on every run, under a lease.** The rewrite changes
  every commit SHA, so the published tip is never a descendant of the previous
  one: the only way to advance that branch is a reset. The script pins the
  exact old value with `--force-with-lease`, so it can only move from the state
  it just fetched — nothing else. A repository rule that forbids
  non-fast-forward pushes therefore blocks the sanitiser itself, not a
  stranger.
- **The lowercase name is a substring of an ordinary English word.** The
  rewrite uses a negative lookbehind so `cleartext` and its relatives are left
  untouched — renaming them would be semantically wrong and would collide with
  every upstream change to those identifiers.

## Do not use "Sync fork"

This repository is a GitHub **fork** of the upstream project. GitHub's "Sync
fork" button merges the parent's default branch into **this** repository's
default branch — which is now `sanitiser`, the branch carrying our workflow.
That merge would drop unsanitised upstream into our machinery and could
disable the sanitiser.

**The workflow owns the upstream sync.** There is no need to press that button,
and pressing it does harm.

## Repository rules and credentials

The two published branches need **different** repository rules, because they
are advanced in **different** ways.

| Branch | How it is advanced | Rules that must be allowed |
|---|---|---|
| `main` | fast-forward only, upstream verbatim | `deletion` and `non_fast_forward` both enforced |
| `downstream` | lease-protected reset (non-fast-forward) | `deletion` enforced, **`non_fast_forward` must not be** |

One ruleset covering both branches cannot express this: a `non_fast_forward`
rule that protects `main` also blocks the sanitiser on `downstream`, and the
publish fails with

```
remote: error: GH013: Repository rule violations found for refs/heads/downstream.
remote: - Cannot force-push to this branch
```

Use two rulesets — one scoped to `refs/heads/main` with `deletion` +
`non_fast_forward`, one scoped to `refs/heads/downstream` with `deletion`
only. `deletion` on `downstream` still prevents anyone from removing the
published branch.

The publish of `downstream` uses the workflow's own token: the sanitised tree
carries **no** workflow files, so it needs nothing beyond `contents`.

The publish of `main` uses `PUBLISH_TOKEN`. `main` is upstream verbatim,
upstream's `.github/workflows/*` files included, and GitHub refuses a push that
writes a workflow file without the **workflows scope**:

```
remote: ! [remote rejected] ... (refusing to allow a GitHub App to create or
update workflow `.github/workflows/ci.yml` without `workflows` permission)
```

That scope cannot be granted to the workflow's own token: `workflows` is not a
value the workflow `permissions:` mapping accepts, and the workflow parser
rejects it outright ("Unexpected value 'workflows'"). The repository therefore
carries `PUBLISH_TOKEN`, a credential that may write workflow files. When that
secret is absent the script falls back to the workflow's own token, and the
`main` publish fails with exactly the message above the first time upstream
changes a workflow file.

## Ownership

Maintained by the Aegis SecOps Console session. The consumer fork's own
documentation records how `downstream` is promoted into the fork and how the
image is published from it.
