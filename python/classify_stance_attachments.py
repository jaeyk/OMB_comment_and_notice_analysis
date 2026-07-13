"""Reclassify `unclear` comments using attachment text, on top of webform text.

Targeted backfill, not a re-run: `classification_joined_raw.csv` (the
project's analysis-ready per-comment file, see docs/CLASSIFICATION_RESULTS.md)
labels a comment `unclear` when its WEBFORM text alone gives the classifier
nothing to go on -- often because the real argument is "see attached" and
sits in a PDF/DOCX this pipeline never read (README's Data acquisition
section). `python/extract_attachments.py --scope unclear` pulls that text
out; this script re-sends just those comments (webform text + attachment
text combined) through the *same* prompt/schema/model as
`classify_stance_openai.py`, so results stay comparable to the rest of the
corpus rather than introducing a second methodology.

This does NOT overwrite anything -- it writes a separate file joined back
onto the corpus by R/18, which keeps the original label alongside the new
one so "how many flipped, and to what" is itself reportable, not silently
absorbed into the base numbers.

Usage:
    python python/classify_stance_attachments.py --sample 10
    python python/classify_stance_attachments.py
"""

import argparse
import csv
import sys
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from classify_stance_openai import (  # noqa: E402
    build_response_schema, build_system_prompt, classify_one, load_env_from_renviron,
)

REPO_ROOT = Path(__file__).resolve().parent.parent
COMMENTS_RAW = REPO_ROOT / "data" / "raw" / "comments_raw.csv"
ATTACHMENT_TEXT = REPO_ROOT / "data" / "processed" / "attachment_text.csv"
DEFAULT_OUTPUT = REPO_ROOT / "data" / "processed" / "attachment_reclassification.csv"
DEFAULT_CODEBOOK = Path(__file__).resolve().parent / "codebook_hypotheses.json"
DEFAULT_MODEL = "gpt-5-mini"

csv.field_size_limit(10_000_000)


def load_webform_text():
    texts = {}
    with open(COMMENTS_RAW, newline="", encoding="utf-8") as f:
        for row in csv.DictReader(f):
            texts[row["Document ID"]] = (row.get("Comment") or "").strip()
    return texts


def build_combined_texts():
    if not ATTACHMENT_TEXT.exists():
        sys.exit(f"Expected {ATTACHMENT_TEXT} -- run python/extract_attachments.py --scope unclear first.")
    webform_text = load_webform_text()

    combined = []
    with open(ATTACHMENT_TEXT, newline="", encoding="utf-8") as f:
        for row in csv.DictReader(f):
            if row["extraction_status"] != "ok":
                continue  # empty/scanned-image/no-usable-format rows have nothing new to classify from
            comment_id = row["comment_id"]
            webform = webform_text.get(comment_id, "")
            attachment = row["attachment_text"]
            text = f"{webform}\n\n{attachment}".strip() if webform else attachment
            combined.append({
                "comment_id": comment_id,
                "text": text,
                "char_count_webform": len(webform),
                "char_count_attachment": int(row["char_count"]),
            })
    return combined


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--codebook", type=Path, default=DEFAULT_CODEBOOK)
    parser.add_argument("--model", default=DEFAULT_MODEL)
    parser.add_argument("--reasoning-effort", default=None, choices=[None, "low", "medium", "high"])
    parser.add_argument("--sample", type=int, default=None)
    parser.add_argument("--max-workers", type=int, default=8)
    parser.add_argument("--price-in-per-1m", type=float, default=None)
    parser.add_argument("--price-out-per-1m", type=float, default=None)
    args = parser.parse_args()

    load_env_from_renviron()
    if not __import__("os").environ.get("OPENAI_API_KEY"):
        sys.exit("No OPENAI_API_KEY found in the environment or .Renviron. See .Renviron.example.")

    from openai import OpenAI
    client = OpenAI()

    import json
    with open(args.codebook, encoding="utf-8") as f:
        codebook = json.load(f)
    topic_ids = [t["id"] for t in codebook["topics"]]
    system_prompt = build_system_prompt(codebook)
    schema = build_response_schema()

    print(f"Model: {args.model} | run date: {time.strftime('%Y-%m-%d %H:%M:%S %Z')}")
    print("Reusing classify_stance_openai.py's system prompt unchanged (see that file for the printed text).")

    rows = build_combined_texts()
    if args.sample is not None:
        rows = rows[: args.sample]

    already_done = set()
    write_header = True
    if args.output.exists():
        with open(args.output, newline="", encoding="utf-8") as f:
            for row in csv.DictReader(f):
                already_done.add(row["comment_id"])
        write_header = False
        print(f"Resuming: {len(already_done)} comments already reclassified in {args.output}")
    rows = [r for r in rows if r["comment_id"] not in already_done]
    print(f"Reclassifying {len(rows)} unclear comments using webform+attachment text ...")

    fieldnames = ["comment_id", "source", "char_count_webform", "char_count_attachment",
                  "rule_stance"] + [f"topic{tid}_stance" for tid in topic_ids]
    total_prompt_tokens = 0
    total_completion_tokens = 0
    start = time.time()

    with open(args.output, "a", newline="", encoding="utf-8") as out_f:
        writer = csv.DictWriter(out_f, fieldnames=fieldnames)
        if write_header:
            writer.writeheader()

        with ThreadPoolExecutor(max_workers=args.max_workers) as pool:
            futures = {
                pool.submit(
                    classify_one, client, args.model, system_prompt, schema,
                    row["text"], args.reasoning_effort, topic_ids,
                ): row
                for row in rows
            }
            for i, future in enumerate(as_completed(futures), start=1):
                row = futures[future]
                try:
                    result, prompt_tokens, completion_tokens = future.result()
                except Exception as e:
                    print(f"  FAILED comment_id={row['comment_id']}: {e}", file=sys.stderr)
                    continue
                total_prompt_tokens += prompt_tokens
                total_completion_tokens += completion_tokens
                result["comment_id"] = row["comment_id"]
                result["source"] = "webform+attachment"
                result["char_count_webform"] = row["char_count_webform"]
                result["char_count_attachment"] = row["char_count_attachment"]
                writer.writerow(result)

                if i % 25 == 0 or i == len(rows):
                    out_f.flush()
                    elapsed = time.time() - start
                    rate = i / elapsed if elapsed > 0 else 0
                    print(f"  {i}/{len(rows)} reclassified ({rate:.2f}/s)")

    print(f"\nDone. Results in {args.output}.")
    print(f"Token usage: {total_prompt_tokens:,} prompt + {total_completion_tokens:,} completion tokens.")
    if args.price_in_per_1m is not None and args.price_out_per_1m is not None:
        cost = (total_prompt_tokens / 1e6) * args.price_in_per_1m + (total_completion_tokens / 1e6) * args.price_out_per_1m
        print(f"Estimated cost at given rates: ${cost:.2f}")
    print("Next: run R/18_join_attachment_reclassification.R to merge these back with an audit trail.")


if __name__ == "__main__":
    main()
