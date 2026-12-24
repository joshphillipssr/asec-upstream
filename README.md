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
| `downstream` | the rewritten and stamped upstream | machine-owned, published by this script with an explicit lease after the strict gate passes. **This is the single published branch, and this is what the fork consumes** |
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
4. publish `downstream` with an explicit lease;
5. sync upstream → `main`, fast-forward only.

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
- **`downstream` is fast-forward only.** If it ever needs a reset, that is a
  deliberate, one-time decision, not something the workflow will do for you.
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

## Ownership

Maintained by the Aegis SecOps Console session. The consumer fork's own
documentation records how `downstream` is promoted into the fork and how the
image is published from it.
