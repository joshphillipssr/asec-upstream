#!/usr/bin/env python3
"""Strict residual gate over ALL reachable objects of a rewritten tree.

Usage:  strict-gate.py <ref> [exempt-path]

Scans every reachable blob (content), every reachable tree (every path name
ever used) and every reachable commit (message + author/committer metadata).

PATH-SCOPED EXEMPTION (the AGPL-vs-gate collision):
  The stamped root path UPSTREAM.md is the AGPL-3.0 lineage record and it
  LEGITIMATELY names the upstream project. The gate exempts EXACTLY that one
  root path - and only for blobs that are reachable at NO other path.
  The token set is UNCHANGED, no object class is skipped, and the exemption
  is reported transparently.

FAIL CLOSED: exit non-zero if any upstream-token occurrence survives outside
the cleartext family and outside the single exempted path.
"""
import re
import subprocess
import sys

TOKEN_RE = re.compile(rb"[a-z]*artex[a-z]*", re.IGNORECASE)
CLEAR_RE = re.compile(rb"cleartext", re.IGNORECASE)


def git_bytes(*args):
    return subprocess.run(("git",) + args, check=True,
                          stdout=subprocess.PIPE).stdout


def git_lines(*args):
    return git_bytes(*args).splitlines()


def stream_objects(oids):
    """Stream (oid, type, data) per object over a single `git cat-file --batch`.

    The batch output is parsed incrementally so the whole repository is never
    held in memory.
    """
    if not oids:
        return
    p = subprocess.Popen(["git", "cat-file", "--batch"],
                         stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    # Feed the OIDs without buffering the whole output.
    import threading

    def feed():
        try:
            for oid in oids:
                p.stdin.write(oid + b"\n")
            p.stdin.close()
        except BrokenPipeError:
            pass

    t = threading.Thread(target=feed, daemon=True)
    t.start()
    out = p.stdout
    while True:
        header = out.readline()
        if not header:
            break
        parts = header.split()
        if len(parts) < 3:
            continue
        oid, otype, size = parts[0], parts[1].decode(), int(parts[2])
        body = out.read(size)
        out.read(1)  # trailing newline
        yield oid, otype, body
    p.wait()


def scan(oids):
    """Return (total_matches, cleartext_matches, residual_matches,
    per_oid_residual_map)."""
    total = clear = resid = 0
    per_oid = {}
    for oid, otype, body in stream_objects(oids):
        hits = TOKEN_RE.findall(body)
        if not hits:
            continue
        total += len(hits)
        c = sum(1 for h in hits if CLEAR_RE.search(h))
        clear += c
        r = len(hits) - c
        if r:
            resid += r
            per_oid[oid] = r
    return total, clear, resid, per_oid


def parse_tree(body):
    """Parse a raw git tree object into (mode, name, child_oid) tuples."""
    entries = []
    i = 0
    n = len(body)
    while i < n:
        sp = body.index(b" ", i)
        mode = body[i:sp]
        nul = body.index(b"\x00", sp)
        name = body[sp + 1:nul]
        child = body[nul + 1:nul + 21]
        entries.append((mode, name, child))
        i = nul + 21
    return entries


def main():
    if len(sys.argv) < 2:
        sys.stderr.write("usage: strict-gate.py <ref> [exempt-path]\n")
        return 2
    ref = sys.argv[1]
    exempt_path = sys.argv[2] if len(sys.argv) > 2 else "UPSTREAM.md"

    revs = git_bytes("rev-list", "--objects", "--no-object-names", ref).split()
    commit_oids = git_bytes("rev-list", ref).split()
    types = {}
    for oid, otype, _ in stream_objects(revs):
        types[oid] = otype
    blobs = [o for o, t in types.items() if t == "blob"]
    trees = [o for o, t in types.items() if t == "tree"]

    print("[strict] ref:                %s" % ref)
    print("[strict] reachable objects:  %d" % len(revs))
    print("[strict] reachable commits:  %d" % len(commit_oids))
    print("[strict] reachable blobs:    %d" % len(blobs))
    print("[strict] reachable trees:    %d" % len(trees))
    print("[strict] exemption path:     %s (exactly one root path; token set unchanged)"
          % exempt_path)

    b_total, b_clear, b_resid, b_map = scan(blobs)
    t_total, t_clear, t_resid, _ = scan(trees)
    c_total, c_clear, c_resid, _ = scan(commit_oids)

    total = b_total + t_total + c_total
    clear = b_clear + t_clear + c_clear
    resid_pre = b_resid + t_resid + c_resid

    print("[strict] token matches (whole word): %d" % total)
    print("[strict]   cleartext family (excluded): %d" % clear)
    print("[strict]   residual matches (pre-exemption): %d" % resid_pre)
    print("[strict]   residual matches in blobs:  %d" % b_resid)
    print("[strict]   residual matches in trees:  %d" % t_resid)
    print("[strict]   residual matches in commits: %d" % c_resid)

    # --- exemption resolution -------------------------------------------
    # The blob(s) stored at the exempt path in the tip tree.
    exempt_oids = set()
    for line in git_lines("ls-tree", "-r", ref, "--", exempt_path):
        parts = line.split(None, 3)
        if len(parts) >= 4:
            exempt_oids.add(parts[2])

    violation = False
    exempt_matches = 0
    report = []
    if b_map:
        # Every path at which each residual blob is reachable, across history.
        # Build the tree DAG once (one batch pass over all tree objects) and
        # walk it with memoisation, so the whole history costs O(#trees).
        tree_entries = {}
        for oid, otype, body in stream_objects(trees):
            tree_entries[oid] = parse_tree(body)
        commit_trees = {}
        for oid, otype, body in stream_objects(commit_oids):
            commit_trees[oid] = body.split(b"\n", 1)[0].split()[1]

        def paths_in_tree(tree_oid, target, memo):
            """Paths (relative to tree_oid) at which `target` (hex str) occurs."""
            if tree_oid in memo:
                return memo[tree_oid]
            memo[tree_oid] = set()
            out = set()
            for mode, name, child in tree_entries.get(tree_oid, ()):
                if mode == b"40000":
                    for p in paths_in_tree(child, target, memo):
                        out.add(name + b"/" + p)
                elif child.hex() == target:
                    out.add(name)
            memo[tree_oid] = out
            return out

        path_index = {}
        for oid, n in b_map.items():
            target = oid.decode()
            memo = {}
            found = set()
            for c, root in commit_trees.items():
                for p in paths_in_tree(root, target, memo):
                    found.add(p.decode("utf-8", "replace"))
            path_index[oid] = found
        for oid, n in b_map.items():
            paths = path_index.get(oid, set())
            non_exempt = sorted(p for p in paths if p != exempt_path)
            if not non_exempt and paths == {exempt_path}:
                exempt_matches += n
                report.append("EXEMPT  blob %s  path=%s  (%d residual matches, "
                              "reachable at no other path)"
                              % (oid.decode(), exempt_path, n))
            else:
                violation = True
                report.append(
                    "VIOLATION blob %s reachable at non-exempt paths: %s"
                    % (oid.decode(), ", ".join(non_exempt) or "(none)"))

    resid_after = resid_pre - exempt_matches
    print("[strict]   residual matches inside the exempt path (%s): %d"
          % (exempt_path, exempt_matches))
    print("[strict]   RESIDUAL upstream tokens after the path exemption: %d" % resid_after)
    if report:
        print("[strict] exemption report (transparent):")
        for r in report:
            print("[strict]   %s" % r)

    if resid_after != 0 or violation:
        print("[strict] RESIDUAL TOKENS SURVIVED (fail closed)", file=sys.stderr)
        for oid, n in sorted(b_map.items(), key=lambda kv: -kv[1])[:20]:
            print("[strict]   blob %s: %d residual matches" % (oid.decode(), n),
                  file=sys.stderr)
        return 1

    print("[strict] OK: 0 upstream-token occurrences across all %d reachable "
          "objects (exemption: exactly %s)" % (len(revs), exempt_path))
    return 0


if __name__ == "__main__":
    sys.exit(main())
