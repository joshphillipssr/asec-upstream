# Deterministic scrub for the blobs that filter-repo's --replace-text skips.
#
# WHY THIS FILE EXISTS
#   filter-repo applies --replace-text ONLY to blobs that have no NUL byte in
#   their first 8 KiB (git_filter_repo.py, RepoFilter._tweak_blob):
#
#       if ( self._args.replace_text
#           and not self._file_info_callback
#           and not b"\0" in blob.data[0:8192]):
#
#   A blob holding a single stray NUL byte is therefore classified as binary
#   and the replace-text rules are skipped for it ENTIRELY. Upstream's
#   CHANGELOG.md is a UTF-8 text file with one embedded NUL, so three
#   historical CHANGELOG.md blobs kept the upstream product name verbatim
#   through the whole rewrite.
#
# WHAT THIS DOES
#   filter-repo calls this callback for EVERY blob, AFTER --replace-text has
#   already run. This callback re-applies the SAME rules to exactly the blobs
#   --replace-text skipped: those whose first 8 KiB contain a NUL byte. Every
#   other blob is left byte-identical, so the rewrite differs from the
#   previous one only in the blobs that used to leak.
#
#   The rules are parsed with filter-repo's OWN parser
#   (FilteringOptions.get_replace_text), the very function --replace-text
#   uses, so the literals and the regex are applied in the same order and
#   with the same semantics. There is no second, divergent copy of the rules.
#
# FAIL CLOSED
#   If the rules file is unset, is not an absolute path, does not exist, or
#   cannot be parsed, this aborts the rewrite instead of rewriting nothing.
#   If a rule set were ever not idempotent, the fixed-point check below aborts
#   the rewrite rather than silently emitting a half-rewritten blob.
#
# DETERMINISM
#   The output is a pure function of (blob bytes, rules file bytes). No
#   timestamp, no randomness, nothing environment-dependent beyond the
#   absolute path of the rules file, whose CONTENT is what matters.
#
# Usage:
#   SANITISER_RULES_FILE=/abs/path/sanitiser-rules.txt \
#     git filter-repo --force --refs refs/heads/main \
#       --replace-text /abs/path/sanitiser-rules.txt \
#       --blob-callback /abs/path/blob-callback.py
import os
import sys

RULES_ENV = "SANITISER_RULES_FILE"
BINARY_PROBE_BYTES = 8192


def _fail(msg):
    sys.stderr.write("[sanitise] FATAL: %s\n" % msg)
    raise SystemExit(2)


def _load_rules():
    path = os.environ.get(RULES_ENV)
    if not path:
        _fail("%s is not set; the NUL-blob scrub cannot run." % RULES_ENV)
    if not os.path.isabs(path):
        _fail("%s must be an ABSOLUTE path (got %r)." % (RULES_ENV, path))
    if not os.path.isfile(path):
        _fail("rules file %s does not exist." % path)
    if "FilteringOptions" not in globals():
        _fail("filter-repo's FilteringOptions is not available to the "
              "blob callback; refusing to rewrite with divergent rules.")
    try:
        return FilteringOptions.get_replace_text(path)
    except Exception as exc:
        _fail("cannot parse rules file %s: %s" % (path, exc))


def _apply(rules, data):
    for literal, replacement in rules["literals"]:
        data = data.replace(literal, replacement)
    for regex, replacement in rules["regexes"]:
        data = regex.sub(replacement, data)
    return data


# The rules are parsed once per rewrite and cached in the callback's own
# module globals (the callback module is imported once per filter-repo run).
_RULES = None
try:
    _RULES = _RULES_CACHE
except NameError:
    _RULES = _load_rules()
    _RULES_CACHE = _RULES

# Mirror filter-repo's own binary test exactly: these are the blobs that the
# --replace-text pass skipped, and the only ones this callback touches.
if b"\0" in blob.data[0:BINARY_PROBE_BYTES]:
    _new = _apply(_RULES, blob.data)
    # Fixed-point check: applying the rules twice must equal applying them
    # once. This proves the scrub is idempotent and that the rewrite is
    # insensitive to whether a blob was already processed by --replace-text.
    if _apply(_RULES, _new) != _new:
        _fail("the replace-text rules are not idempotent; refusing to "
              "rewrite blob %r." % (blob.original_id,))
    blob.data = _new
