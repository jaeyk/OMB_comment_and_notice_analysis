"""classify_stance_openai.py, pointed at codebook_hypotheses_v2.json.

docs/CODEBOOK.md's "Recoding log" added two changes to the topic scheme
post-hoc, applied by R/15_recode_classification_results.R as a regex over
already-classified output (cheaper than a full re-run, but a keyword match
standing in for the model's own judgment): topic 19 broadened from the
narrow "OMB institutional oversight authority" framing to the general "OMB
oversight" concern comments actually raise, and a new topic 20 for
"waste, fraud, and abuse protections" -- the primary pro-rule argument the
original 19-point list (built from an opposition-framed source) doesn't
cover at all.

This script bakes both changes directly into the topic list a fresh
classification run sees, so the model weighs them as first-class topics
during its own reasoning rather than via a post-hoc phrase match. See
codebook_hypotheses_v2.json's own header comment for exactly what changed
and why one of the three recoding-log rules (the E-Verify phrasing
broadening) was deliberately NOT carried over.

Reuses classify_stance_openai.py's prompt/schema/request logic unchanged
(same pattern as classify_stance_attachments.py) so output stays in the
same shape -- just with topic19_stance redefined and a new topic20_stance
column -- rather than introducing a second methodology.

Usage:
    python python/classify_stance_openai_v2.py --sample 20
    python python/classify_stance_openai_v2.py --model gpt-5-mini --max-workers 8
"""

import argparse
import csv
import json
import os
import sys
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from classify_stance_openai import (  # noqa: E402
    build_response_schema, build_system_prompt, classify_one, load_env_from_renviron,
)

REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_INPUT = REPO_ROOT / "data" / "processed" / "unique_texts_for_stance.csv"
DEFAULT_OUTPUT = REPO_ROOT / "data" / "processed" / "stance_classifications_openai_v2.csv"
DEFAULT_CODEBOOK = Path(__file__).resolve().parent / "codebook_hypotheses_v2.json"
DEFAULT_MODEL = "gpt-5-mini"
FLUSH_EVERY = 25


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--input", type=Path, default=DEFAULT_INPUT)
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--codebook", type=Path, default=DEFAULT_CODEBOOK)
    parser.add_argument("--model", default=DEFAULT_MODEL)
    parser.add_argument("--reasoning-effort", default=None, choices=[None, "low", "medium", "high"], help="Only meaningful for reasoning models (e.g. gpt-5 family). Default: omitted (model's own default).")
    parser.add_argument("--sample", type=int, default=None)
    parser.add_argument("--max-workers", type=int, default=8, help="Concurrent API requests.")
    parser.add_argument("--price-in-per-1m", type=float, default=None, help="USD per 1M input tokens, for a live cost estimate -- check platform.openai.com/pricing, not hardcoded here.")
    parser.add_argument("--price-out-per-1m", type=float, default=None, help="USD per 1M output tokens.")
    args = parser.parse_args()

    if not args.input.exists():
        sys.exit(f"Expected {args.input} -- run R/05_prepare_stance_input.R first.")

    load_env_from_renviron()
    if not os.environ.get("OPENAI_API_KEY"):
        sys.exit("No OPENAI_API_KEY found in the environment or .Renviron. See .Renviron.example.")

    from openai import OpenAI
    client = OpenAI()

    with open(args.codebook, encoding="utf-8") as f:
        codebook = json.load(f)
    topic_ids = [t["id"] for t in codebook["topics"]]
    system_prompt = build_system_prompt(codebook)
    schema = build_response_schema()

    print(f"Model: {args.model} | codebook: {args.codebook.name} | run date: {time.strftime('%Y-%m-%d %H:%M:%S %Z')}")
    print("System prompt (record this alongside results for reproducibility):")
    print(system_prompt)
    print("---")

    already_done = set()
    write_header = True
    if args.output.exists():
        with open(args.output, newline="", encoding="utf-8") as f:
            for existing_row in csv.DictReader(f):
                already_done.add(existing_row["text_hash"])
        write_header = False
        print(f"Resuming: {len(already_done)} texts already classified in {args.output}")

    with open(args.input, newline="", encoding="utf-8") as f:
        rows = list(csv.DictReader(f))
    if args.sample is not None:
        rows = rows[: args.sample]
    rows = [r for r in rows if r["text_hash"] not in already_done]
    print(f"Classifying {len(rows)} unique texts with {args.max_workers} concurrent workers ...")

    fieldnames = ["text_hash", "n_comments_with_this_text", "rule_stance"] + [f"topic{tid}_stance" for tid in topic_ids]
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
                    row["comment_text"], args.reasoning_effort, topic_ids,
                ): row
                for row in rows
            }
            for i, future in enumerate(as_completed(futures), start=1):
                row = futures[future]
                try:
                    result, prompt_tokens, completion_tokens = future.result()
                except Exception as e:
                    print(f"  FAILED text_hash={row['text_hash']}: {e}", file=sys.stderr)
                    continue
                total_prompt_tokens += prompt_tokens
                total_completion_tokens += completion_tokens
                result["text_hash"] = row["text_hash"]
                result["n_comments_with_this_text"] = row["n_comments_with_this_text"]
                writer.writerow(result)

                if i % FLUSH_EVERY == 0 or i == len(rows):
                    out_f.flush()
                    elapsed = time.time() - start
                    rate = i / elapsed if elapsed > 0 else 0
                    remaining = (len(rows) - i) / rate if rate > 0 else float("inf")
                    print(f"  {i}/{len(rows)} classified ({rate:.2f}/s, ~{remaining / 60:.1f} min remaining)")

    print(f"\nDone. Results in {args.output}.")
    print(f"Token usage: {total_prompt_tokens:,} prompt + {total_completion_tokens:,} completion tokens.")
    if args.price_in_per_1m is not None and args.price_out_per_1m is not None:
        cost = (total_prompt_tokens / 1e6) * args.price_in_per_1m + (total_completion_tokens / 1e6) * args.price_out_per_1m
        print(f"Estimated cost at given rates: ${cost:.2f}")
    else:
        print("Pass --price-in-per-1m/--price-out-per-1m (check platform.openai.com/pricing) for a cost estimate.")
    print("Next: run R/06 to join back and summarize (works with this output the same as the original backend's).")


if __name__ == "__main__":
    main()
