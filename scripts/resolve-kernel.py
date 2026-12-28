#!/usr/bin/env python3
"""Resolve supported series to a released upstream tag and immutable commit."""
import argparse
import json
import re
import subprocess
import sys

STABLE = "https://github.com/gregkh/linux.git"
MAINLINE = "https://github.com/torvalds/linux.git"
FALLBACK = {
    "6.18": ("6.18.71", STABLE, "68322516d3972657bbf338e17fd1dcad276aa2ad"),
    "7.4": ("7.4", MAINLINE, "87b69755cfd30f028f8f8822a7f1ea88036f7d88"),
}
TAG_RE = re.compile(r"refs/tags/v(6\.18|7\.4)(?:\.([1-9][0-9]*))?(\^\{\})?")
REQUEST_RE = re.compile(r"(6\.18|7\.4)(?:\.(0|[1-9][0-9]*))?")


def tags(repo, series):
    raw = subprocess.check_output(
        ["git", "ls-remote", "--tags", repo, "refs/tags/v" + series + "*"],
        text=True, timeout=120)
    found = {}
    for line in raw.splitlines():
        fields = line.split()
        if len(fields) != 2:
            continue
        oid, ref = fields
        m = TAG_RE.fullmatch(ref)
        if not m or m[1] != series or not re.fullmatch(r"[0-9a-f]{40}", oid):
            continue
        patch = int(m[2] or "0")
        # Annotated tags have their commit on the peeled entry.
        if m[3] or patch not in found:
            found[patch] = oid
    return found


def resolve(request, lookup=tags):
    m = REQUEST_RE.fullmatch(request)
    if not m:
        raise ValueError("Expected 6.18 or 7.4 series, or exact 6.18.N / 7.4.N release (N=0 selects initial release)")
    series, patch = m.groups()
    wanted = None if patch is None else int(patch)
    version, fallback_repo, fallback_oid = FALLBACK[series]
    fallback_patch = int(version.split(".")[2]) if version.count(".") == 2 else 0
    try:
        candidates = lookup(STABLE, series)
    except (subprocess.SubprocessError, OSError) as exc:
        if wanted is not None:
            raise ValueError(f"Cannot resolve exact release {request}: {exc}") from exc
        print(f"WARNING: stable upstream lookup failed, using verified fallback {version}: {exc}", file=sys.stderr)
        return dict(series=series, version=version, repo=fallback_repo, commit=fallback_oid, fallback=True)
    # Never silently regress below the last known-good pin, or accept a retagged pin.
    if fallback_patch in candidates and candidates[fallback_patch] != fallback_oid:
        raise ValueError(f"Upstream tag for known release {version} changed; refusing build")
    repo = STABLE
    if wanted is None:
        if not candidates or max(candidates) < fallback_patch:
            print(f"WARNING: stable mirror lacks known release, using verified fallback {version}", file=sys.stderr)
            return dict(series=series, version=version, repo=fallback_repo, commit=fallback_oid, fallback=True)
        chosen = max(candidates)
    else:
        chosen = wanted
        if chosen not in candidates and chosen == 0:
            candidates = lookup(MAINLINE, series)
            repo = MAINLINE
        if chosen not in candidates:
            raise ValueError(f"Upstream release {request} not found")
    actual = series if chosen == 0 else f"{series}.{chosen}"
    oid = candidates[chosen]
    if chosen == fallback_patch and oid != fallback_oid:
        raise ValueError(f"Upstream tag for known release {actual} changed; refusing build")
    return dict(series=series, version=actual, repo=repo, commit=oid, fallback=False)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("request", nargs="?", default="")
    p.add_argument("--matrix", action="store_true", help="resolve both supported series when blank")
    p.add_argument("--default-series", choices=FALLBACK, default="6.18")
    p.add_argument("--lines", action="store_true", help="single resolution as shell-readable lines")
    args = p.parse_args()
    requests = [args.request] if args.request else (list(FALLBACK) if args.matrix else [args.default_series])
    try:
        results = [resolve(request) for request in requests]
        if args.matrix:
            print(json.dumps({"include": [dict(r, variant=variant) for r in results for variant in ("4g", "nomodem")]}))
        elif args.lines:
            r = results[0]
            print(r["series"], r["version"], r["repo"], r["commit"], sep="\n")
        else:
            print(json.dumps(results[0]))
    except (ValueError, subprocess.SubprocessError, OSError) as exc:
        print(f"Kernel resolution failed: {exc}", file=sys.stderr)
        sys.exit(2)


if __name__ == "__main__":
    main()
