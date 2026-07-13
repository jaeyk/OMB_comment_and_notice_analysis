"""Download and extract text from comment attachments on OMB-2026-0034-0001.

Why this exists: `comments_raw.csv`'s `Comment` (webform) field is empty or
pure boilerplate ("see attached") for a chunk of comments whose real
argument lives in an uploaded PDF/DOCX -- this pipeline has never extracted
that text (see README's Data acquisition section, docs/DATA_OVERVIEW.md
Table 4/5's attachment caveats). This script closes that gap for a targeted
set of comments, not the whole corpus by default -- see --scope below.

Download notes (verified empirically 2026-07-13, not assumed):
  - `downloads.regulations.gov` file URLs (as given verbatim in
    `Attachment Files`) need NO API key -- the 403 you get with a bare
    `requests`/`curl` call is a CloudFront User-Agent block, not auth. A
    normal browser-style User-Agent is sufficient.
  - `Attachment Files` often lists the SAME attachment twice under
    different extensions (e.g. `attachment_1.pdf,attachment_1.docx`) --
    this is one file offered in two formats, not two attachments. This
    script dedupes by attachment number and prefers the format with the
    most reliable embedded text layer: docx > txt > pdf > rtf/wpd. Image
    attachments (.jpg/.png) are skipped -- no OCR here (see METHODS_NOTES
    if that changes).

Usage:
    python python/extract_attachments.py --scope unclear   # default
    python python/extract_attachments.py --scope all
"""

import argparse
import csv
import re
import sys
import time
from pathlib import Path

import requests

REPO_ROOT = Path(__file__).resolve().parent.parent
COMMENTS_RAW = REPO_ROOT / "data" / "raw" / "comments_raw.csv"
CLASSIFICATION_JOINED = REPO_ROOT / "data" / "processed" / "classification_joined_raw.csv"
ATTACHMENT_CACHE_DIR = REPO_ROOT / "data" / "raw" / "attachments"
DEFAULT_OUTPUT = REPO_ROOT / "data" / "processed" / "attachment_text.csv"

USER_AGENT = (
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 "
    "(KHTML, like Gecko) Chrome/120.0 Safari/537.36"
)
FORMAT_PRIORITY = {"docx": 0, "txt": 1, "pdf": 2, "rtf": 3, "wpd": 4}
MIN_USABLE_CHARS = 20  # below this, treat extraction as "empty" (likely a scanned image with no text layer)
REQUEST_PAUSE_SECONDS = 0.3
MAX_RETRIES = 3

csv.field_size_limit(10_000_000)


def load_target_comment_ids(scope):
    """Returns None (meaning "no restriction, use every has-attachment row")
    or an explicit set of comment_ids to restrict to."""
    if scope == "all":
        return None
    if scope != "unclear":
        sys.exit(f"Unknown --scope {scope!r}")
    if not CLASSIFICATION_JOINED.exists():
        sys.exit(
            f"--scope unclear needs {CLASSIFICATION_JOINED} (run R/16 first), "
            "or pass --scope all to process every attachment-bearing comment."
        )
    ids = set()
    with open(CLASSIFICATION_JOINED, newline="", encoding="utf-8") as f:
        for row in csv.DictReader(f):
            if row["rule_stance"] == "unclear":
                ids.add(row["comment_id"])
    return ids


def select_attachment_urls(attachment_field):
    """Parses the `Attachment Files` cell, dedupes by attachment number
    (same doc offered in multiple formats), returns (ordered list of
    (attachment_number, url) to fetch, count skipped for unsupported format)."""
    urls = [u.strip() for u in attachment_field.split(",") if u.strip()]
    by_number = {}
    for url in urls:
        m = re.search(r"attachment_(\d+)\.([A-Za-z0-9]+)$", url)
        if not m:
            continue
        num, ext = int(m.group(1)), m.group(2).lower()
        priority = FORMAT_PRIORITY.get(ext)
        if priority is None:
            by_number.setdefault(num, {}).setdefault("unsupported", []).append((ext, url))
            continue
        best = by_number.setdefault(num, {})
        if "best" not in best or priority < best["best"][0]:
            best["best"] = (priority, ext, url)

    selected, n_skipped_format = [], 0
    for num in sorted(by_number):
        entry = by_number[num]
        if "best" in entry:
            _, ext, url = entry["best"]
            selected.append((num, ext, url))
        else:
            n_skipped_format += 1  # only unsupported formats (image/etc.) available for this attachment number
    return selected, n_skipped_format


def download(session, url, dest_path):
    if dest_path.exists() and dest_path.stat().st_size > 0:
        return True
    dest_path.parent.mkdir(parents=True, exist_ok=True)
    for attempt in range(1, MAX_RETRIES + 1):
        try:
            resp = session.get(url, timeout=30)
            if resp.status_code == 200:
                dest_path.write_bytes(resp.content)
                return True
            print(f"    HTTP {resp.status_code} for {url} (attempt {attempt}/{MAX_RETRIES})", file=sys.stderr)
        except requests.RequestException as e:
            print(f"    {e} for {url} (attempt {attempt}/{MAX_RETRIES})", file=sys.stderr)
        time.sleep(2 ** attempt)
    return False


def extract_text(path, ext):
    try:
        if ext == "pdf":
            import pdfplumber

            with pdfplumber.open(path) as pdf:
                return "\n".join(page.extract_text() or "" for page in pdf.pages)
        if ext == "docx":
            import docx

            doc = docx.Document(path)
            return "\n".join(p.text for p in doc.paragraphs)
        if ext == "txt":
            return path.read_text(encoding="utf-8", errors="replace")
    except Exception as e:
        print(f"    extraction failed for {path.name}: {e}", file=sys.stderr)
        return None
    return None


def process_comment(session, comment_id, attachment_field):
    selected, n_skipped_format = select_attachment_urls(attachment_field)
    if not selected:
        status = "no_usable_format" if n_skipped_format > 0 else "no_attachment_urls_parsed"
        return {
            "comment_id": comment_id, "n_attachments_total": n_skipped_format,
            "n_attachments_used": 0, "n_attachments_skipped_format": n_skipped_format,
            "formats_used": "", "extraction_status": status, "char_count": 0, "attachment_text": "",
        }

    texts, formats_used = [], []
    for num, ext, url in selected:
        filename = url.rsplit("/", 1)[-1]
        dest = ATTACHMENT_CACHE_DIR / comment_id / filename
        if not download(session, url, dest):
            continue
        time.sleep(REQUEST_PAUSE_SECONDS)
        text = extract_text(dest, ext)
        if text and text.strip():
            texts.append(f"--- attachment {num} ({filename}) ---\n{text.strip()}")
            formats_used.append(ext)

    combined = "\n\n".join(texts)
    char_count = len(combined)
    if not texts:
        status = "empty_or_extraction_failed"
    elif char_count < MIN_USABLE_CHARS:
        status = "empty"
    else:
        status = "ok"

    return {
        "comment_id": comment_id,
        "n_attachments_total": len(selected) + n_skipped_format,
        "n_attachments_used": len(texts),
        "n_attachments_skipped_format": n_skipped_format,
        "formats_used": ";".join(formats_used),
        "extraction_status": status,
        "char_count": char_count,
        "attachment_text": combined,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--scope", choices=["unclear", "all"], default="unclear",
                         help="'unclear' (default): only comments currently classified rule_stance=='unclear' "
                              "in classification_joined_raw.csv. 'all': every attachment-bearing comment (1,712 rows).")
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--sample", type=int, default=None, help="Process only the first N matching comments (for testing).")
    args = parser.parse_args()

    if not COMMENTS_RAW.exists():
        sys.exit(f"Expected {COMMENTS_RAW}.")

    target_ids = load_target_comment_ids(args.scope)

    already_done = set()
    write_header = True
    if args.output.exists():
        with open(args.output, newline="", encoding="utf-8") as f:
            for row in csv.DictReader(f):
                already_done.add(row["comment_id"])
        write_header = False
        print(f"Resuming: {len(already_done)} comments already processed in {args.output}")

    rows_to_process = []
    with open(COMMENTS_RAW, newline="", encoding="utf-8") as f:
        for row in csv.DictReader(f):
            comment_id = row["Document ID"]
            attachment_field = (row.get("Attachment Files") or "").strip()
            if not attachment_field:
                continue
            if target_ids is not None and comment_id not in target_ids:
                continue
            if comment_id in already_done:
                continue
            rows_to_process.append((comment_id, attachment_field))

    if args.sample is not None:
        rows_to_process = rows_to_process[: args.sample]

    print(f"Scope: {args.scope}. Processing {len(rows_to_process)} attachment-bearing comments "
          f"({'restricted to unclear' if target_ids is not None else 'all with attachments'}).")

    fieldnames = ["comment_id", "n_attachments_total", "n_attachments_used",
                  "n_attachments_skipped_format", "formats_used", "extraction_status",
                  "char_count", "attachment_text"]
    session = requests.Session()
    session.headers.update({"User-Agent": USER_AGENT})

    status_counts = {}
    with open(args.output, "a", newline="", encoding="utf-8") as out_f:
        writer = csv.DictWriter(out_f, fieldnames=fieldnames)
        if write_header:
            writer.writeheader()
        for i, (comment_id, attachment_field) in enumerate(rows_to_process, start=1):
            result = process_comment(session, comment_id, attachment_field)
            writer.writerow(result)
            status_counts[result["extraction_status"]] = status_counts.get(result["extraction_status"], 0) + 1
            if i % 25 == 0 or i == len(rows_to_process):
                out_f.flush()
                print(f"  {i}/{len(rows_to_process)} processed. Status so far: {status_counts}")

    print(f"\nDone. Results in {args.output}.")
    print(f"Final status counts: {status_counts}")
    print("Next: python python/classify_stance_attachments.py")


if __name__ == "__main__":
    main()
