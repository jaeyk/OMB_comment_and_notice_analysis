"""Site-wide distribution of POSTED comments per rule, across all agencies.

A one-off/miscellaneous analysis, unrelated to this repo's OMB-2026-0034
pipeline -- kept out of R/ and python/ for that reason, and not sharing
R/00_setup.R's DOCKET_ID/DOCUMENT_ID constants (those are specific to that
docket).

Scope: every `Proposed Rule` or `Rule` document, site-wide (all agencies),
posted in the last N months (--months, default 3) whose comment period has
ALREADY CLOSED (`commentEndDate` populated and in the past) -- open rules
are excluded on purpose, since their comment count is still a snapshot of a
count still climbing, not a finished total (per user instruction). If the
closed-only set in the window is too small, rerun with a larger --months;
this script does not auto-widen, since "how much history counts" is a
judgment call, not something to infer silently.

IMPORTANT LIMITATION, carried over from this project's own docket-level
finding (docs/DATA_OVERVIEW.md's Table 2): only "Comments POSTED" is
retrievable via the v4 API (`/comments?filter[commentOnId]=<objectId>`,
reading `meta.totalElements` -- confirmed empirically 2026-07-13, matches
the known OMB-2026-0034 posted total of 51,055 exactly). The larger
"Comments RECEIVED" figure regulations.gov shows on docket pages is NOT
exposed anywhere in the v4 API for any rule, not just this one -- a comment
the agency withheld/redacted never gets an id, so there's nothing to count.
This script can only ever report posted counts, never a received-vs-posted
gap, for ANY rule.

`commentOnId` requires the document's OBJECT ID (a long hex string in each
document's own `attributes.objectId`), not its human-readable document id
-- verified directly: filtering by the human-readable id silently returns
0 results rather than erroring, which would have been a silent, wrong-zero
bug if not checked.

Usage:
    python misc_analysis/rule_comment_distribution.py --months 3
    python misc_analysis/rule_comment_distribution.py --months 6 --output misc_analysis/rule_comment_distribution_6mo.csv
"""

import argparse
import csv
import json
import subprocess
import sys
import time
from datetime import date, timedelta
from pathlib import Path

import requests

REPO_ROOT = Path(__file__).resolve().parent.parent
API_BASE = "https://api.regulations.gov/v4"
DOCUMENT_TYPES = ["Proposed Rule", "Rule"]
PAGE_SIZE = 250
COMMENT_COUNT_PAUSE_SECONDS = 0.3


def resolve_api_key():
    """Mirrors R/00_setup.R's key resolution (Keychain via keyring, else
    REGULATIONS_GOV_API_KEYS in .Renviron/env) by shelling out to Rscript --
    avoids reimplementing macOS Keychain access in Python for a one-off script."""
    result = subprocess.run(
        ["Rscript", "-e", '''
        if (file.exists(".Renviron")) readRenviron(".Renviron")
        k <- Sys.getenv("REGULATIONS_GOV_API_KEYS")
        if (k == "" && requireNamespace("keyring", quietly=TRUE)) {
          k <- tryCatch(keyring::key_get("regulationsdotgov_api_key","default"), error=function(e) "")
        }
        cat(strsplit(k, ",")[[1]][1])
        '''],
        cwd=REPO_ROOT, capture_output=True, text=True,
    )
    key = result.stdout.strip()
    if not key:
        sys.exit("No regulations.gov API key found (checked Keychain and .Renviron via R/00_setup.R's own logic).")
    return key


def fetch_documents(session, api_key, document_type, posted_from, posted_to, comment_end_before):
    documents, page = [], 1
    while True:
        params = {
            "filter[postedDate][ge]": posted_from,
            "filter[postedDate][le]": posted_to,
            "filter[documentType]": document_type,
            "filter[commentEndDate][le]": comment_end_before,
            "page[size]": PAGE_SIZE,
            "page[number]": page,
            "api_key": api_key,
        }
        resp = session.get(f"{API_BASE}/documents", params=params, timeout=30)
        resp.raise_for_status()
        body = resp.json()
        for row in body["data"]:
            attrs = row["attributes"]
            if not attrs.get("commentEndDate"):
                continue  # documentType=Rule with commentEndDate filter can still include null-end-date rows on some pages; skip defensively
            if attrs.get("withinCommentPeriod"):
                # The server-side filter[commentEndDate][le]=<date> filter is NOT
                # reliable at the exact boundary -- confirmed directly: it let
                # OMB-2026-0034-0001 through (commentEndDate 2026-07-14T03:59:59Z,
                # a date-string comparison quirk) despite the API's own
                # withinCommentPeriod field saying True for it at the same moment.
                # withinCommentPeriod is the authoritative "is this actually
                # still open" signal and costs nothing extra (already in the
                # list response), so it's the real filter; commentEndDate's
                # API-side filter is just a coarse pre-filter to cut page count.
                continue
            documents.append({
                "document_id": row["id"],
                "object_id": attrs["objectId"],
                "docket_id": attrs["docketId"],
                "agency_id": attrs["agencyId"],
                "document_type": attrs["documentType"],
                "subtype": attrs.get("subtype") or "",
                "title": attrs["title"],
                "posted_date": attrs["postedDate"],
                "comment_start_date": attrs.get("commentStartDate") or "",
                "comment_end_date": attrs["commentEndDate"],
            })
        meta = body["meta"]
        if page >= meta["totalPages"]:
            break
        page += 1
    return documents


MAX_RATE_LIMIT_RETRIES = 4


def fetch_posted_comment_count(session, api_key, object_id):
    params = {"filter[commentOnId]": object_id, "page[size]": 5, "api_key": api_key}
    for attempt in range(1, MAX_RATE_LIMIT_RETRIES + 1):
        resp = session.get(f"{API_BASE}/comments", params=params, timeout=30)
        if resp.status_code != 429:
            resp.raise_for_status()
            return resp.json()["meta"]["totalElements"]
        # api.data.gov enforces 1,000 requests/hour per key on a rolling window --
        # a short backoff won't clear a fully-exhausted quota, but does smooth over
        # the boundary case where it's mid-recovery (seen in practice: remaining
        # count partially replenishes within minutes, not a full hour later).
        if attempt == MAX_RATE_LIMIT_RETRIES:
            resp.raise_for_status()
        time.sleep(min(10 * 2 ** (attempt - 1), 90))
    return None  # unreachable, satisfies linters


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--months", type=int, default=3, help="How far back to look for postedDate (default 3).")
    parser.add_argument("--output", type=Path, default=REPO_ROOT / "misc_analysis" / "rule_comment_distribution.csv")
    args = parser.parse_args()

    api_key = resolve_api_key()
    session = requests.Session()

    today = date.today()
    posted_from = (today - timedelta(days=30 * args.months)).isoformat()
    posted_to = today.isoformat()
    comment_end_before = today.isoformat()

    print(f"Fetching {DOCUMENT_TYPES} documents posted {posted_from}..{posted_to}, comment period closed by {comment_end_before} ...")
    all_documents = []
    for doc_type in DOCUMENT_TYPES:
        docs = fetch_documents(session, api_key, doc_type, posted_from, posted_to, comment_end_before)
        print(f"  {doc_type}: {len(docs)} closed-comment-period documents")
        all_documents.extend(docs)

    if not all_documents:
        sys.exit("No matching documents -- try a larger --months.")

    already_done = {}
    if args.output.exists():
        n_prior_failures = 0
        with open(args.output, newline="", encoding="utf-8") as f:
            for row in csv.DictReader(f):
                # A blank n_comments_posted means a prior run's fetch failed for
                # this document (see the try/except below) -- treating it as
                # "done" would permanently bake in the failure, since a re-run
                # would just copy the blank forward forever instead of retrying.
                if row["n_comments_posted"] != "":
                    already_done[row["document_id"]] = row
                else:
                    n_prior_failures += 1
        print(f"Resuming: {len(already_done)} documents already have a comment count in {args.output}"
              + (f" ({n_prior_failures} prior failures will be retried)" if n_prior_failures else ""))

    fieldnames = list(all_documents[0].keys()) + ["n_comments_posted"]
    with open(args.output, "w", newline="", encoding="utf-8") as out_f:
        writer = csv.DictWriter(out_f, fieldnames=fieldnames)
        writer.writeheader()
        for i, doc in enumerate(all_documents, start=1):
            if doc["document_id"] in already_done:
                writer.writerow(already_done[doc["document_id"]])
                continue
            try:
                n = fetch_posted_comment_count(session, api_key, doc["object_id"])
            except requests.RequestException as e:
                print(f"  FAILED {doc['document_id']}: {e}", file=sys.stderr)
                n = ""
            doc["n_comments_posted"] = n
            writer.writerow(doc)
            out_f.flush()
            time.sleep(COMMENT_COUNT_PAUSE_SECONDS)
            if i % 25 == 0 or i == len(all_documents):
                print(f"  {i}/{len(all_documents)} comment counts fetched")

    counts = [int(r["n_comments_posted"]) for r in [row for row in csv.DictReader(open(args.output, encoding="utf-8"))] if r["n_comments_posted"] != ""]
    manifest = {
        "run_date": today.isoformat(),  # same `today` the date range was computed from, not a fresh call that could drift past midnight on a long run
        "document_types": DOCUMENT_TYPES,
        "posted_date_from": posted_from,
        "posted_date_to": posted_to,
        "comment_end_date_on_or_before": comment_end_before,
        "months_window": args.months,
        "n_rules": len(counts),
        "total_comments_posted": sum(counts),
        "median_comments_posted": sorted(counts)[len(counts) // 2] if counts else None,
        "max_comments_posted": max(counts) if counts else None,
        "n_rules_with_zero_comments": sum(1 for c in counts if c == 0),
    }
    manifest_path = args.output.with_name(args.output.stem + "_manifest.json")
    with open(manifest_path, "w", encoding="utf-8") as f:
        json.dump(manifest, f, indent=2)

    print(f"\nDone. {len(all_documents)} rules written to {args.output}.")
    print(f"Run manifest (params + summary stats, for reproducibility) written to {manifest_path}.")
    print("NOTE: n_comments_posted only -- 'Comments Received' is not exposed anywhere in the v4 API for any rule (see this script's docstring / docs/DATA_OVERVIEW.md's Table 2).")


if __name__ == "__main__":
    main()
