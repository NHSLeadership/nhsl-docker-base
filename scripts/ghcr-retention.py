#!/usr/bin/env python3
"""Deletes old versions of a GHCR container package, never breaking a tag.

GHCR lists every manifest as a package version: each multi-arch image index,
its per-platform images and its attestation manifests. Only the index carries
the tags, so deleting "untagged" versions blindly would break every tag. This
works out what each kept tag needs (recursively, plus anything whose OCI
`subject` points at a kept manifest) and never deletes that.

Kept:
  - every version with a tag that isn't dated (8.4-master, latest, 2.11.9, ...)
  - dated tags (<series>-YYYYMMDD[.N]) younger than --keep-days, and the newest
    --keep-min of each series whatever their age
  - everything a kept version references
  - anything younger than --grace-days (in-flight builds push by digest first)
Everything else is deleted, but only with --delete; otherwise this is a dry run.

  GITHUB_TOKEN=... scripts/ghcr-retention.py --org nhsleadership --package nhsl-caddy
"""
import argparse
import base64
import datetime as dt
import json
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request

API = "https://api.github.com"
REGISTRY = "https://ghcr.io"
DATED = re.compile(r"^(?P<series>.+)-(?P<date>\d{8})(?:\.\d+)?$")
MANIFEST_TYPES = ", ".join([
    "application/vnd.oci.image.index.v1+json",
    "application/vnd.oci.image.manifest.v1+json",
    "application/vnd.docker.distribution.manifest.list.v2+json",
    "application/vnd.docker.distribution.manifest.v2+json",
])


def request(url, token=None, method="GET", accept="application/vnd.github+json", auth="Bearer"):
    req = urllib.request.Request(url, method=method)
    req.add_header("Accept", accept)
    if token:
        req.add_header("Authorization", f"{auth} {token}")
    with urllib.request.urlopen(req, timeout=60) as resp:
        body = resp.read()
        return resp.headers, (json.loads(body) if body else None)


def list_versions(org, package, token):
    url = f"{API}/orgs/{org}/packages/container/{package}/versions?per_page=100"
    versions = []
    while url:
        headers, page = request(url, token)
        versions += page
        match = re.search(r'<([^>]+)>;\s*rel="next"', headers.get("Link") or "")
        url = match.group(1) if match else None
    return versions


def registry_token(org, package, token):
    scope = urllib.parse.quote(f"repository:{org}/{package}:pull")
    basic = base64.b64encode(f"x:{token}".encode()).decode() if token else None
    _, body = request(f"{REGISTRY}/token?service=ghcr.io&scope={scope}", basic,
                      accept="application/json", auth="Basic")
    return body["token"]


def manifest(org, package, digest, token):
    _, body = request(f"{REGISTRY}/v2/{org}/{package}/manifests/{digest}", token, accept=MANIFEST_TYPES)
    return body


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--org", required=True)
    p.add_argument("--package", required=True)
    p.add_argument("--keep-days", type=int, default=90)
    p.add_argument("--keep-min", type=int, default=10)
    p.add_argument("--grace-days", type=int, default=14)
    p.add_argument("--delete", action="store_true", help="actually delete (default: dry run)")
    args = p.parse_args()
    token = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN")
    if not token:
        sys.exit("set GITHUB_TOKEN")

    now = dt.datetime.now(dt.timezone.utc)
    versions = list_versions(args.org, args.package, token)
    by_digest = {v["name"]: v for v in versions}
    created = {v["name"]: dt.datetime.fromisoformat(v["created_at"].replace("Z", "+00:00")) for v in versions}

    # Tagged versions to keep
    roots = set()
    dated = {}  # series -> [(date, digest)]
    for v in versions:
        for tag in v["metadata"]["container"]["tags"]:
            m = DATED.match(tag)
            if not m:
                roots.add(v["name"])
                continue
            day = dt.datetime.strptime(m["date"], "%Y%m%d").replace(tzinfo=dt.timezone.utc)
            dated.setdefault(m["series"], []).append((day, v["name"]))
            if (now - day).days < args.keep_days:
                roots.add(v["name"])
    for series in dated.values():
        series.sort(reverse=True)
        roots.update(d for _, d in series[: args.keep_min])

    # Everything the kept tags reference. Any failure here aborts the run.
    reg = registry_token(args.org, args.package, token)
    keep, todo = set(), list(roots)
    while todo:
        digest = todo.pop()
        if digest in keep:
            continue
        keep.add(digest)
        for child in manifest(args.org, args.package, digest, reg).get("manifests", []):
            todo.append(child["digest"])

    delete = []
    for v in versions:
        digest = v["name"]
        if digest in keep or (now - created[digest]).days < args.grace_days:
            continue
        # Referrers (e.g. pushed attestations) of a kept manifest stay too
        subject = (manifest(args.org, args.package, digest, reg) or {}).get("subject")
        if subject and subject.get("digest") in keep:
            continue
        delete.append(v)

    tagged_kept = sum(1 for d in keep if d in by_digest and by_digest[d]["metadata"]["container"]["tags"])
    print(f"{args.package}: {len(versions)} versions, keeping {len(versions) - len(delete)} "
          f"({tagged_kept} tagged), deleting {len(delete)}{'' if args.delete else ' (dry run)'}")
    for v in sorted(delete, key=lambda v: v["created_at"]):
        tags = ",".join(v["metadata"]["container"]["tags"]) or "untagged"
        print(f"  {'delete' if args.delete else 'would delete'} {v['name']} {v['created_at']} {tags}")
        if args.delete:
            try:
                request(f"{API}/orgs/{args.org}/packages/container/{args.package}/versions/{v['id']}",
                        token, method="DELETE")
            except urllib.error.HTTPError as e:
                sys.exit(f"failed to delete version {v['id']}: {e.code} {e.read().decode(errors='replace')}")


if __name__ == "__main__":
    main()
