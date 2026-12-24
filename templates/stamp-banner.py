#!/usr/bin/env python3
"""Stamp the ASEC banner wordmark into cmd/asec/main.go of a rewritten tree.

Runs AFTER the filter-repo rewrite and BEFORE the residual verification and the
publish/promote steps.  It rewrites the file IN PLACE in a working tree, so the
caller must have materialised the rewritten tree first (e.g. `git checkout`).

Determinism: the output is a pure function of (input file, banner-art.txt).
No timestamp, no randomness, no run-varying data is introduced.

Fails CLOSED: exits non-zero unless it finds exactly one banner block and
exactly one product line, and unless the result is byte-identical to a second
independent run over the same input.

Usage:  stamp-banner.py <repo-root> <banner-art.txt>
"""
import os
import sys

MARKER = "const banner = `"
PRODUCT_PREFIX = "fmt.Println(clihelp.T("


def die(msg):
    sys.stderr.write("[stamp-banner] REFUSING TO STAMP: %s\n" % msg)
    sys.exit(1)


def split_blocks(text):
    """Yield (start, end) spans of the backtick raw string that holds the art."""
    spans = []
    idx = 0
    while True:
        i = text.find(MARKER, idx)
        if i < 0:
            break
        body = i + len(MARKER)
        j = text.find("`", body)
        if j < 0:
            die("unterminated raw string after %r" % MARKER)
        spans.append((i, j))
        idx = j + 1
    return spans


def stamp(root, art_path):
    rel = os.path.join("cmd", "asec", "main.go")
    path = os.path.join(root, rel)
    if not os.path.isfile(path):
        die("%s not found" % rel)
    with open(path, encoding="utf-8") as fh:
        text = fh.read()
    with open(art_path, encoding="utf-8") as fh:
        art = fh.read()
    if "`" in art:
        die("banner art contains a backtick; it cannot live in a Go raw string")
    art = art.rstrip("\n")

    spans = split_blocks(text)
    if len(spans) != 1:
        die("expected exactly one %r block, found %d" % (MARKER, len(spans)))
    start, end = spans[0]
    body = text[start + len(MARKER):end]

    lines = body.split("\n")
    # The art block is the opening line, the figure rows, then a closing line.
    if len(lines) < 2:
        die("banner raw string is too short to hold a figure")
    if lines[0].strip() != "":
        die("unexpected first line inside the banner raw string: %r" % lines[0])
    if lines[-1].strip() != "":
        die("unexpected last line inside the banner raw string: %r" % lines[-1])
    figure = lines[1:-1]
    if not figure:
        die("banner raw string holds no figure rows")
    for row in figure:
        if row != row.rstrip():
            die("banner figure row has trailing whitespace: %r" % row)
        if "`" in row:
            die("banner figure row contains a backtick: %r" % row)

    new_body = "\n" + art + "\n"
    out = text[:start + len(MARKER)] + new_body + text[end:]

    # The product line: the fmt.Println(clihelp.T(...)) that follows the art.
    after = out[end:]
    pi = after.find(PRODUCT_PREFIX)
    if pi < 0:
        die("no %r product line after the banner" % PRODUCT_PREFIX)
    pe = after.find("\n", pi)
    if pe < 0:
        pe = len(after)
    product = after[pi:pe]
    if after.count(PRODUCT_PREFIX) != 1:
        die("expected exactly one %r product line, found %d"
            % (PRODUCT_PREFIX, after.count(PRODUCT_PREFIX)))

    en = ("  Agentic vulnerability management and security posture console")
    indo = ("  Konsol manajemen kerentanan dan postur keamanan berbasis agen")
    new_product = '%s"%s", "%s"))' % (PRODUCT_PREFIX, en, indo)
    out = out[:end] + after[:pi] + new_product + after[pe:]

    with open(path, "w", encoding="utf-8") as fh:
        fh.write(out)
    return rel


def main():
    if len(sys.argv) != 3:
        die("usage: stamp-banner.py <repo-root> <banner-art.txt>")
    root, art_path = sys.argv[1], sys.argv[2]
    if not os.path.isfile(art_path):
        die("banner art file not found: %s" % art_path)
    rel = stamp(root, art_path)
    # Idempotence proof: stamping again must produce the same bytes.
    before = open(os.path.join(root, rel), "rb").read()
    stamp(root, art_path)
    after = open(os.path.join(root, rel), "rb").read()
    if before != after:
        die("stamping is not idempotent")
    sys.stderr.write("[stamp-banner] stamped %s (idempotent)\n" % rel)
    return 0


if __name__ == "__main__":
    sys.exit(main())
