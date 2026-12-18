#!/usr/bin/env python3
# 📡 Trading signals: https://194-242-56-10.sslip.io/m/gh
"""
Fetch the last N revisions of a CouchDB document.

Workflow:
  1. GET /{db}/{doc}?revs=true to retrieve the revision history.
  2. Construct full rev IDs for up to the last N revisions.
  3. POST /{db}/_bulk_get to fetch them in a single request.

Note: After compaction, only leaf revision bodies are retained on disk.
Older revisions will typically come back as {"error": "missing"}.
"""

import argparse
import json
import sys
from urllib.parse import quote, unquote, urlparse, urlunparse

import requests


def fetch_revisions(base_url, db, doc_id, n=100, auth=None):
    # Step 1: fetch current doc with its revision history
    url = f"{base_url}/{quote(db, safe='')}/{quote(doc_id, safe='')}"
    r = requests.get(url, params={"revs": "true"}, auth=auth)
    r.raise_for_status()
    doc = r.json()

    revisions = doc.get("_revisions")
    if not revisions:
        print("Document has no _revisions field.", file=sys.stderr)
        return []

    start = revisions["start"]
    ids = revisions["ids"]

    # ids[0] is the current rev's hash at position `start`.
    # ids[1] is rev `start - 1`, and so on.
    rev_ids = [f"{start - i}-{rev_hash}" for i, rev_hash in enumerate(ids[:n])]

    print(
        f"Document {doc_id}: history has {len(ids)} entries, "
        f"requesting {len(rev_ids)} via _bulk_get.",
        file=sys.stderr,
    )

    # Step 2: bulk_get all those revs in one request
    bulk_url = f"{base_url}/{quote(db, safe='')}/_bulk_get"
    payload = {"docs": [{"id": doc_id, "rev": rev} for rev in rev_ids]}
    r = requests.post(bulk_url, json=payload, auth=auth)
    r.raise_for_status()
    return r.json().get("results", [])


def summarize(results):
    found, missing = 0, 0
    for entry in results:
        for d in entry.get("docs", []):
            if "ok" in d:
                found += 1
            elif "error" in d:
                missing += 1
    print(f"\nFound bodies:  {found}", file=sys.stderr)
    print(f"Missing (likely compacted): {missing}", file=sys.stderr)


def parse_doc_url(full_url):
    """
    Split a URL like 'http://user:pass@host:5984/db/doc' into:
        (base_url, db, doc_id, auth)
    where base_url is 'http://host:5984' (no credentials, no path)
    and auth is a (user, password) tuple or None.

    Document IDs containing '/' (e.g. design docs '_design/foo') are
    handled correctly — anything after the database segment is taken
    as the doc ID.
    """
    parsed = urlparse(full_url)
    if not parsed.scheme or not parsed.hostname:
        raise ValueError(f"Not a valid URL: {full_url!r}")

    auth = None
    if parsed.username:
        auth = (
            unquote(parsed.username),
            unquote(parsed.password) if parsed.password else "",
        )

    # Rebuild the host without credentials or path
    netloc = parsed.hostname
    if parsed.port:
        netloc = f"{netloc}:{parsed.port}"
    base_url = urlunparse((parsed.scheme, netloc, "", "", "", ""))

    # Path looks like '/db/doc' or '/db/_design/foo'
    path = parsed.path.lstrip("/")
    if "/" not in path:
        raise ValueError(f"URL must include both database and document: {full_url!r}")
    db, doc_id = path.split("/", 1)
    return base_url, unquote(db), unquote(doc_id), auth


def main():
    p = argparse.ArgumentParser(
        description=__doc__,
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    p.add_argument(
        "url",
        help="Full document URL, e.g. http://user:pass@localhost:5984/mydb/mydoc",
    )
    p.add_argument(
        "-n",
        type=int,
        default=100,
        help="Max number of revisions to fetch (default 100)",
    )
    p.add_argument(
        "--out",
        default="-",
        help="Write full results to this file (default: stdout). "
        "Use '-' for stdout explicitly.",
    )
    args = p.parse_args()

    base_url, db, doc_id, auth = parse_doc_url(args.url)

    results = fetch_revisions(base_url, db, doc_id, n=args.n, auth=auth)
    summarize(results)

    if args.out == "-":
        json.dump(results, sys.stdout, indent=2)
        sys.stdout.write("\n")
    else:
        with open(args.out, "w") as f:
            json.dump(results, f, indent=2)
        print(f"\nWrote full results to {args.out}", file=sys.stderr)


if __name__ == "__main__":
    try:
        main()
    except requests.RequestException as e:
        print(f"error: {e}", file=sys.stderr)
        sys.exit(1)
    except (ValueError, KeyError) as e:
        print(f"error: {e}", file=sys.stderr)
        sys.exit(1)
