"""OpenAI-based stance/theme classification -- alternative to classify_stance.py.

Burnham (2024) calls this the "in-context" classification approach (see
docs/METHODS_NOTES.md): a generative model classifies directly from a task
description, rather than testing entailment against separate hypotheses
(what classify_stance.py does with a local NLI model). Burnham found this
approach most accurate in his own benchmarks, but flagged two real costs
that apply here too:

  - Reproducibility: proprietary models can't be archived/pinned the way an
    open NLI checkpoint can. Record the exact model string, prompt, and run
    date (printed to stdout and worth copying into a run log) so results
    are at least attributable to a specific configuration.
  - Cost at scale: unlike the NLI approach's 40 separate hypothesis checks
    per text, this makes ONE structured-output call per text (rule stance +
    which of the 19 codebook topics are invoked and their stance, all in
    one JSON response) -- cheaper than replicating the 40-hypothesis design
    would have been, but still 44,227 calls for a full run. Use
    --price-in-per-1m/--price-out-per-1m for a live cost estimate (current
    pricing isn't hardcoded here -- check platform.openai.com/pricing,
    prices change).

Input/output shapes match classify_stance.py's where possible so R/06 and
R/08 work with either backend's output:
  Input:  data/processed/unique_texts_for_stance.csv (R/05's output)
  Output: one row per text_hash with rule_stance and topic{1..19}_stance
          columns (no *_prob columns -- the model returns a discrete label
          directly, not an entailment score, so there's no threshold to
          calibrate; R/08 detects this and skips the threshold sweep).

Usage:
    export OPENAI_API_KEY=...   # or set it in .Renviron (auto-loaded below)
    python python/classify_stance_openai.py --sample 20
    python python/classify_stance_openai.py --model gpt-5-mini --max-workers 8
"""

import argparse
import csv
import json
import os
import sys
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_INPUT = REPO_ROOT / "data" / "processed" / "unique_texts_for_stance.csv"
DEFAULT_OUTPUT = REPO_ROOT / "data" / "processed" / "stance_classifications_openai.csv"
DEFAULT_CODEBOOK = Path(__file__).resolve().parent / "codebook_hypotheses.json"
DEFAULT_MODEL = "gpt-5-mini"
FLUSH_EVERY = 25

VALID_RULE_STANCES = ["support", "oppose", "mixed", "unclear"]
VALID_TOPIC_STANCES = ["support", "oppose", "mixed"]


def load_env_from_renviron():
    """Mirrors R/00_setup.R's convention: pull OPENAI_API_KEY from .Renviron
    (gitignored) if it's not already in the environment, so this project's
    one API-key file covers both R and Python entry points."""
    if os.environ.get("OPENAI_API_KEY"):
        return
    renviron_path = REPO_ROOT / ".Renviron"
    if not renviron_path.exists():
        return
    for line in renviron_path.read_text().splitlines():
        line = line.strip()
        if line.startswith("OPENAI_API_KEY="):
            os.environ["OPENAI_API_KEY"] = line.split("=", 1)[1].strip().strip("'\"")
            return


def build_system_prompt(codebook):
    topic_lines = "\n".join(
        f"  {t['id']}. {t['label']} ({t['description']})" for t in codebook["topics"]
    )
    n_topics = len(codebook["topics"])
    return f"""You are classifying a public comment submitted on regulations.gov about {codebook['rule']['description']}.

Definitions (stance is NOT the same as sentiment/tone -- classify what position the author is taking, not how they say it):
- support: the author supports the rule (or the specific topic).
- oppose: the author opposes the rule (or the specific topic).
- mixed: the author expresses both support and opposition.
- unclear: (rule-level only) the comment does not express a clear position -- e.g. purely procedural text, or no substantive content.

The {n_topics} topics this rule covers:
{topic_lines}

Task: read the comment and return:
1. rule_stance: the author's overall stance toward the rule as a whole (support/oppose/mixed/unclear).
2. topics: a list of ONLY the topics above that this specific comment actually discusses, each with its own stance (support/oppose/mixed). Omit any topic the comment doesn't address -- do not include a topic just because it's related to the rule in general.

Base this only on what the comment text says, not on outside knowledge about the rule."""


def build_response_schema():
    return {
        "type": "json_schema",
        "json_schema": {
            "name": "stance_classification",
            "strict": True,
            "schema": {
                "type": "object",
                "properties": {
                    "rule_stance": {"type": "string", "enum": VALID_RULE_STANCES},
                    "topics": {
                        "type": "array",
                        "items": {
                            "type": "object",
                            "properties": {
                                "topic_id": {"type": "integer"},
                                "stance": {"type": "string", "enum": VALID_TOPIC_STANCES},
                            },
                            "required": ["topic_id", "stance"],
                            "additionalProperties": False,
                        },
                    },
                },
                "required": ["rule_stance", "topics"],
                "additionalProperties": False,
            },
        },
    }


MAX_RATE_LIMIT_RETRIES = 6


def classify_one(client, model, system_prompt, schema, text, reasoning_effort, topic_ids):
    kwargs = {}
    if reasoning_effort:
        kwargs["reasoning_effort"] = reasoning_effort

    from openai import RateLimitError

    for attempt in range(1, MAX_RATE_LIMIT_RETRIES + 1):
        try:
            response = client.chat.completions.create(
                model=model,
                messages=[
                    {"role": "system", "content": system_prompt},
                    {"role": "user", "content": text},
                ],
                response_format=schema,
                **kwargs,
            )
            break
        except RateLimitError:
            # Low-tier accounts (e.g. RPM 10) hit this routinely, not just under
            # genuine overload -- back off and retry rather than dropping the
            # text, since a silent drop here means a comment never gets
            # (re)classified without a separate manual rerun.
            if attempt == MAX_RATE_LIMIT_RETRIES:
                raise
            time.sleep(min(5 * 2 ** (attempt - 1), 60))

    parsed = json.loads(response.choices[0].message.content)
    usage = response.usage

    row = {"rule_stance": parsed["rule_stance"]}
    for tid in topic_ids:
        row[f"topic{tid}_stance"] = "not_invoked"
    for topic in parsed["topics"]:
        tid = topic["topic_id"]
        if tid in topic_ids:
            row[f"topic{tid}_stance"] = topic["stance"]
    return row, usage.prompt_tokens, usage.completion_tokens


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

    print(f"Model: {args.model} | run date: {time.strftime('%Y-%m-%d %H:%M:%S %Z')}")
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
    print("Next: run R/06 to join back and summarize (works with this output the same as the local-model one).")


if __name__ == "__main__":
    main()
