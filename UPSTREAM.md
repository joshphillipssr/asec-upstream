# Upstream lineage and licence record

**This repository is a modified version of an AGPL-3.0 project.** This file is
the prominent notice required by section 5(a) of the GNU Affero General Public
License, version 3, and the pointer to the complete modification record.

The upstream names in this file are deliberate and are required by the licence.
They are not permitted anywhere else in this repository's documentation:
`README.md` must contain no occurrence of the upstream product name in any case
form, and no occurrence of the upstream organisation or author name.

---

## 1. Upstream project

| | |
|---|---|
| Upstream project | ARTEX |
| Upstream repository | <https://github.com/BaaRai/ARTEX> |
| Upstream organisation | `BaaRai` |
| Upstream author's account | `Autumn-27` |
| Upstream licence | GNU Affero General Public License, version 3 (`AGPL-3.0`) |
| Upstream licence file | `LICENSE` — the verbatim AGPL-3.0 text, 661 lines |
| Upstream default branch | `main` |
| Implementation language | Go |
| Visibility | public |

Upstream's own repository description reads:

> ARTEX: AI autonomous penetration testing system. Self-hosted, model-agnostic, evidence-backed findings. Community continuation of Autumn-27/ARTEX, AGPL-3.0.

Upstream's Go module path was `module github.com/Autumn-27/artex`. Its one
internal dependency is required as `github.com/Autumn-27/norma v0.4.11` and
redirected by a `replace` directive to `github.com/BaaRai/Norma v0.4.15`, which
is the module the build actually resolves.

### 1.1 The exact upstream commit this tree is based on

```
b750e3f2b4c3ceb1ba9eae572e23b9df638911f5
    feat: check findings against their traffic, keep client accounts from locking (#2110)
```

That is upstream's `main` tip. It is mirrored verbatim on the sanitiser
repository's `main` branch. The sanitised tree this repository is based on is
the rewritten form of exactly this commit: the same 3,331 commits, the same
2,507 file paths at the tip, different object ids.

---

## 2. Which commit is which

Three commit ids appear in this repository's history and in its tooling, and
they mean three different things. They are never interchangeable.

| SHA | What it is |
|---|---|
| `b750e3f2b4c3ceb1ba9eae572e23b9df638911f5` | **The raw upstream source.** Upstream `BaaRai/ARTEX` `main`, mirrored byte for byte on the sanitiser repository's `main` branch. This is the commit the tree is *based on*. |
| `cf5462ee56df4475790eb8214889720a874033f2` | **The sanitised output.** The result of rewriting the upstream history. It is the tip of the sanitiser repository's `sanitized` and `downstream` branches, and the tip of this repository's `upstream` branch. It is not upstream's code: it is upstream's content with the rewrite of §3 applied. |
| `94501a96867200056b450dcb4e416940d72ff1f7` | **This repository's `development` tip.** The sanitised tree plus this fork's own delta — exactly four commits on top of `cf5462ee…`. It is the tip that is built, reviewed and promoted. |

The `development` tip advances as fork commits land, and the sanitised tip
advances when the sanitiser next runs. Neither of them is upstream's tip.

---

## 3. The sanitiser and the rules it applies

The rewrite is performed by `sanitise.sh` in the mirror repository
`https://github.com/joshphillipssr/asec-upstream`, branch `sanitiser`, driven
by `.github/workflows/sanitize.yml` (scheduled daily, or on demand).

The sanitiser never builds, tests, dispatches or executes upstream source. It
rewrites text and pushes. Compilation validation happens in the consumer
repository's CI, where the rewritten tree is an ordinary branch tip.

### 3.1 The six replace-text rules, verbatim

The rules live in `sanitiser-rules.txt` in the same branch and are passed to
`git filter-repo --replace-text` by **absolute path** — the script changes
directory before invoking filter-repo, and filter-repo resolves a relative
rules path against its own working directory.

```
github.com/BaaRai/ARTEX==>github.com/JoshSr-AI/aegis-secops-console
ghcr.io/baarai/artex==>ghcr.io/joshsr-ai/aegis-secops-console
github.com/Autumn-27/artex==>github.com/JoshSr-AI/aegis-secops-console
ARTEX==>ASEC
Artex==>Asec
regex:(?<!Cle)(?<!cle)artex==>asec
```

| Rule | What it does |
|---|---|
| `github.com/BaaRai/ARTEX==>github.com/JoshSr-AI/aegis-secops-console` | Rewrites the upstream repository URL to this repository's URL everywhere it appears — badges, links, source comments, changelog entries. |
| `ghcr.io/baarai/artex==>ghcr.io/joshsr-ai/aegis-secops-console` | Rewrites the upstream container image reference to this fork's published image reference, so compose files, workflows and Dockerfiles pull the fork's image and not upstream's. |
| `github.com/Autumn-27/artex==>github.com/JoshSr-AI/aegis-secops-console` | Rewrites the upstream Go module path — the path upstream's tree actually used (`module github.com/Autumn-27/artex`) — to this fork's module path. Every internal import follows with it, because the imports are the module path. |
| `ARTEX==>ASEC` | Rewrites the upper-case product name to this fork's short product name. It runs after the three URL rules, so the URLs are already rewritten when it reaches them. |
| `Artex==>Asec` | Rewrites the title-case form of the product name to the title-case fork name (`Artex` → `Asec`). |
| `regex:(?<!Cle)(?<!cle)artex==>asec` | Rewrites the remaining lower-case occurrences of the product name to `asec`, **except** where the token is part of the ordinary English word *cleartext* (or *Cleartext*). The negative lookbehind is what keeps those identifiers intact: renaming them would be semantically wrong and would collide with every upstream change to them. |

The same three case forms are applied outside file contents as well:

```
--filename-callback 'return filename.replace(b"ARTEX", b"ASEC").replace(b"Artex", b"Asec").replace(b"artex", b"asec")'
--message-callback 'msg = message; msg = msg.replace(b"ARTEX", b"ASEC").replace(b"Artex", b"Asec").replace(b"artex", b"asec"); return msg'
```

The filename callback renames files and directories whose names carry the
product name; the message callback rewrites commit messages.

### 3.2 What the rewrite does not touch

- **`LICENSE` is not rewritten.** The AGPL text must be conveyed verbatim
  (§4 of the licence) and is the one file the sanitiser leaves alone.
- **The upstream organisation name (`BaaRai`) and the upstream author's account
  (`Autumn-27`) are not tokens in the rules.** Where they appear outside the
  three rewritten URL forms they survive in the tree; the surviving locations
  are inventoried in the rebrand report. The most significant of them is the
  `Norma` SDK module path, which is pinned by a `replace` directive and by
  `go.sum` and is therefore a dependency change rather than a text change.
- **The startup banner's ASCII wordmark is invisible to the rules.** It is
  drawn from `_ / \ | < >` characters and contains no literal token, so
  neither the replace-text rules nor the residual check can see it. It can
  only be changed by the sanitiser stamping a template over the rewritten
  tree's copy of the file.

---

## 4. Branch model and promotion rules

```
BaaRai/ARTEX  (upstream, public)
     |  mirrored verbatim, fast-forward only
     v
mirror: main
     |  git filter-repo rewrite (--refs refs/heads/main)
     v
mirror: downstream   (the single published branch: rewritten, stamped, gate-passed)
     |                                                        |
     |  machine-owned; the only branch that may be reset        |  fast-forward only
     v                                                        v
fork: upstream <----------------------------------------------  (fork's sync workflow)
     |
     |  fork delta, applied through reviewed pull requests
     v
fork: development
     |
     |  separate, reviewed promotion
     v
fork: production ---- publishes the image ----> ghcr.io/joshsr-ai/aegis-secops-console
     |
     |  records an approved immutable artefact; does not rebuild or activate
     v
fork: deployment
```

| From | To | Rule |
|---|---|---|
| upstream `main` | mirror `main` | Fast-forward only, verbatim. The mirror's `main` must equal upstream's `main`, object for object. |
| mirror `main` | mirror `downstream` | Machine-owned, produced by the rewrite and the stamped templates. This is the only branch that may be reset |
| mirror `downstream` exclusions | `.github/workflows` | Upstream's own CI and image-release definitions are not part of the product source and are excluded from the sanitised output. The verbatim upstream tree, those files included, is preserved byte-exactly on the mirror's `main` branch. |
| mirror `sanitized` | *removed* | The rewritten upstream was published as `sanitized` and promoted to `downstream`. The two branches always held identical content and the promotion ran in the same job, so the gate between them was a formality rather than a control. The branch has been removed and `downstream` is published directly. |
| mirror `downstream` | the single published branch | Machine-owned: the rewritten upstream plus the stamped templates, published with an explicit lease after the strict residual gate passes. **This is the only branch the fork consumes.** |
| fork `upstream` | fork `development` | The sanitised tree plus this fork's own delta, applied through reviewed pull requests that preserve the fork differences. `development` is the branch that is built and validated. |
| fork `development` | fork `production` | A separate, reviewed promotion. `production` is the release source; the container image is published from it. |
| fork `production` | fork `deployment` | Records an approved immutable artefact (`image@sha256:…`, source SHA, platform, publication receipt). It does not rebuild and does not activate anything. |

`development`, `production` and `deployment` are protected branches: changes
arrive as pull requests. The `dependabot/*` branches are not part of this
process, and neither the sanitiser nor the rebrand touches them.

---

## 5. Determinism

The rewrite is reproducible: **two independent clones of upstream, rewritten
with the same command line, produce an identical tip SHA.**

```
git filter-repo --force --refs refs/heads/main \
  --replace-text "$RULES" \
  --filename-callback 'return filename.replace(b"ARTEX", b"ASEC").replace(b"Artex", b"Asec").replace(b"artex", b"asec")' \
  --message-callback 'msg = message; msg = msg.replace(b"ARTEX", b"ASEC").replace(b"Artex", b"Asec").replace(b"artex", b"asec"); return msg'
```

The `--refs refs/heads/main` scope is what makes this hold. A rewrite across
*every* upstream ref is **not** deterministic: filter-repo prunes commits that
become empty, and whether a commit is pruned depends on which other refs
exist, so the rewritten ids of the shared history change from run to run and
the chain stops fast-forwarding downstream. Pinning the ref set makes the
transform a pure function of the upstream commit.

The proof, as measured:

| | |
|---|---|
| Upstream input | `b750e3f2b4c3ceb1ba9eae572e23b9df638911f5` |
| Rewritten tip | `cf5462ee56df4475790eb8214889720a874033f2` |
| Published `downstream` tip | `cf5462ee56df4475790eb8214889720a874033f2` |
| Published `downstream` tip | `cf5462ee56df4475790eb8214889720a874033f2` |
| Fork `upstream` branch tip | `cf5462ee56df4475790eb8214889720a874033f2` |

A fresh, independent bare clone of upstream, rewritten with the production
command line, produced `cf5462ee56df4475790eb8214889720a874033f2` — identical
to the published tip.

Two further properties keep the result stable:

- **Commit metadata is derived from the upstream commit.** The rewritten tip
  carries the upstream author and committer identities and dates verbatim, so
  no run-varying value — no timestamp, no run id — is introduced into the
  rewritten history.
- **The commit count is preserved.** The sanitised tree has exactly the same
  3,331 commits as upstream.

---

## 6. This is a modified version

**`JoshSr-AI/aegis-secops-console` is a modified version of ARTEX and is
distributed under the GNU Affero General Public License, version 3 (AGPL-3.0),
the same licence as the upstream work.** Nothing in this repository changes the
terms of that licence.

The modification record is kept in two places, and both are part of the
repository:

1. **In the commit history.** Every fork commit is a visible delta on top of
   the sanitised upstream history. The `development` branch is the sanitised
   tree plus exactly four commits — the upstream selection and mirror sync, and
   two fixes to the container runtime — and each of them is a separate,
   reviewable commit with its own author and date. The dates that section 5(a)
   requires are the dates carried by that history.
2. **In the sanitiser tooling.** The rewrite is not a one-off script run. It is
   a maintained tool in the mirror repository's `sanitiser` branch, together
   with the rules it applies and the verification it refuses to publish
   without. The tool, the rules and this file are together the reproducible
   definition of "what was changed relative to upstream".

Section 13 of the AGPL additionally requires that a modified version offered
over a network prominently offer its corresponding source to the users
interacting with it remotely. This fork is built and run internally and is not
distributed outside the organisation, so the obligation does not attach to
external users; it is recorded here because it is part of the licence the fork
is distributed under.

---

## 7. LICENSE

`LICENSE` is upstream's, kept **exactly** as upstream has it: the verbatim GNU
Affero General Public License, version 3, 19 November 2007, 661 lines. It is
not deleted, not rewritten, not reworded and not replaced by a stub.

The licence file is byte-identical in all three trees — upstream `main`, the
sanitised tree, and this repository's `development` tip — with the same blob id
`be3f7b28e564e7dd05eaf59d64adba1a4065ac0e`. Section 4 of the licence requires
that the licence text be conveyed with the work and that all notices be kept
intact; that is why it is the one file the sanitiser does not rewrite.

---

## 8. Residual verification, and this file's exemption

The sanitiser refuses to publish unless a residual scan finds zero surviving
upstream tokens. The token set is the product name in every case form, matched
as a whole word, with the *cleartext* family filtered explicitly:

```
[a-z]*artex[a-z]*      (case-insensitive), minus the cleartext family
```

This file deliberately contains the upstream product name, so the scan sees it.
The gate therefore needs a **path-scoped exemption for `UPSTREAM.md` at the
repository root** — and for that path only. Without such an exemption a
correctly documented tree would be refused for publication.

The exemption has to stay narrow:

- it is by path, never by token — every other file in the tree must still
  contain zero occurrences of the upstream product name;
- it applies to this lineage record only. The product's own documentation
  (`README.md`) must contain no upstream product name in any case form and no
  upstream organisation or author name, and the gate keeps checking it.

---

## 9. Open items

### 9.1 Blobs containing a NUL byte escape the rewrite (known defect, not fixed)

`git filter-repo` applies the `--replace-text` rules only to blobs it treats
as text. Its rule is: the rules are applied when `b"\0" not in
blob.data[0:8192]`. A blob that contains a NUL byte in its first 8 KiB is
classified as binary, and **the replace-text rules are skipped for it
entirely**.

Three historical `CHANGELOG.md` blobs in the upstream history contain a stray
NUL byte and therefore escaped the rewrite:

| Blob | Surviving occurrences |
|---|---|
| `e1bcfab93d7b2bbccde4def342287e0267d9a1c7` | 13 × `ARTEX` + 2 × `artex` |
| `a7df7732ad3b816407f30b7a8f50a9f3055c65cd` | 13 × `ARTEX` + 2 × `artex` |
| `7a8e7983e1a62d754befdf65f92172dbb4716d84` | 12 × `ARTEX` + 2 × `artex` |

That is 44 residual occurrences (38 `ARTEX` + 6 `artex`) across all reachable
objects of the sanitised tree. The leak is proven: blob `e1bcfab9…` is
byte-identical in the raw upstream tree and in the sanitised tree — an
unchanged blob keeps its id across a rewrite.

The leaked text includes the upstream product name and upstream URLs, plus the
product name used as a fixed administrator username and as a prefix in
environment-variable names in the upstream changelog prose.

**This is an open item to be fixed in the sanitiser**, not in this document.
The rewrite needs a blob callback that applies the same literal and regex
rules to the blobs the text heuristic rejects. Fixing it changes the rewritten
history, so it requires a one-time, operator-approved reset of the sanitiser
repository's `downstream` branch — the fast-forward-only promotion path cannot
advance onto rewritten history. Until that is done, the residual count for the
published sanitised tree is 44, not 0.

### 9.2 The residual check that ships covers the tip tree only

The gate in the current `sanitise.sh` inspects the tip tree, the tip's path
names and all commit messages. It does not scan the 10,816 historical blob
versions that are reachable from the branch but absent from its tip — of the
13,323 reachable blobs, only the 2,507 present at the tip are examined. A
strict all-reachable-objects check — every reachable blob, every reachable
tree, every reachable commit — is the gate that finds the leak in §9.1, and it
is the gate that has to be in place for the fix above to be verifiable.

### 9.3 Upstream organisation and author names outside this file

The upstream organisation name and the upstream author's account are not tokens
in the rewrite rules, so they survive outside the three rewritten URL forms.
They are inventoried, unmodified, in the rebrand report. One of them is still
executed at runtime: the opt-in release update check queries the upstream
repository rather than this fork, which is a functional defect as well as a
naming leak.

---

## 10. Object counts of the sanitised tree

For reference, the sanitised tree measured as follows:

| | |
|---|---|
| Reachable commits | 3,331 |
| Reachable objects | 28,745 |
| — blobs | 13,323 |
| — trees | 12,091 |
| Distinct path names ever used | 2,801 |
| File paths at the tip | 2,507 |

This repository's `development` tip adds the fork's four commits on top: 13,335
commits and 28,774 reachable objects.
