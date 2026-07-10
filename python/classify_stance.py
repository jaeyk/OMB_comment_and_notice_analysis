"""Zero-shot NLI stance classification for OMB-2026-0034 comments.

Implements Burnham (2024)'s entailment-classification framing of stance
detection (see docs/METHODS_NOTES.md): for each unique comment text, test
whether it entails a support hypothesis and/or an oppose hypothesis, both
for the rule overall and for each of the 19 codebook topics
(python/codebook_hypotheses.json). Four possible outcomes per hypothesis
pair: support only, oppose only, both (-> "mixed"), neither (-> topic not
invoked / rule-level stance unclear).

Input:  data/processed/unique_texts_for_stance.csv (R/05's output) --
        one row per DISTINCT comment text, not one row per comment. This
        keeps the expensive model call from re-scoring the same form-letter
        text thousands of times over (see R/05's header comment).
Output: data/processed/stance_classifications.csv -- one row per text_hash,
        with a {support_prob, oppose_prob, stance} triple for "rule" and
        for each topic id. R/06 joins this back onto every comment sharing
        that text.

Usage:
    python python/classify_stance.py
    python python/classify_stance.py --sample 200   # quick test run first
    python python/classify_stance.py --model MoritzLaurer/deberta-v3-large-zeroshot-v2.0

Model default is MoritzLaurer/deberta-v3-large-zeroshot-v2.0 -- a DeBERTaV3
Large model tuned specifically for zero-shot classification (Laurer et al.
2024, cited in Burnham 2024 as producing strong zero-shot NLI classifiers),
matching the paper's recommended default approach for documents that
already contain sufficient context (ours do -- see docs/METHODS_NOTES.md).

Runtime note: this is the expensive step in the pipeline. Burnham's own
benchmarking (his Table 4) put DeBERTaV3 Large inference in minutes on GPU
and closer to 15-20x that on CPU for his (much smaller) test set -- run
--sample first to sanity check output and estimate total runtime on your
hardware before committing to a full run over ~44k unique texts.
"""

import argparse
import csv
import json
import sys
import time
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_INPUT = REPO_ROOT / "data" / "processed" / "unique_texts_for_stance.csv"
DEFAULT_OUTPUT = REPO_ROOT / "data" / "processed" / "stance_classifications.csv"
DEFAULT_CODEBOOK = Path(__file__).resolve().parent / "codebook_hypotheses.json"
DEFAULT_MODEL = "MoritzLaurer/deberta-v3-large-zeroshot-v2.0"
FLUSH_EVERY = 25


def load_hypotheses(codebook_path):
    """Returns an ordered list of (key, support_hypothesis, oppose_hypothesis)."""
    with open(codebook_path, encoding="utf-8") as f:
        codebook = json.load(f)

    pairs = []
    pairs.append((
        "rule",
        f"The author of this comment supports {codebook['rule']['description']}.",
        f"The author of this comment opposes {codebook['rule']['description']}.",
    ))
    for topic in codebook["topics"]:
        key = f"topic{topic['id']}"
        pairs.append((
            key,
            f"The author of this comment supports {topic['description']}.",
            f"The author of this comment opposes {topic['description']}.",
        ))
    return pairs, codebook


def classify_text(classifier, text, hypothesis_pairs, threshold):
    """Runs one zero-shot call with all hypotheses as candidate labels
    (hypothesis_template="{}" makes the pipeline use each candidate label
    string directly as the NLI hypothesis, rather than slotting a bare
    label word into a canned template), then maps scores back to
    per-key support/oppose probabilities and a derived stance.
    """
    all_hypotheses = [h for pair in hypothesis_pairs for h in pair[1:]]
    result = classifier(
        text,
        candidate_labels=all_hypotheses,
        hypothesis_template="{}",
        multi_label=True,
    )
    score_by_hypothesis = dict(zip(result["labels"], result["scores"]))

    row = {}
    for key, support_h, oppose_h in hypothesis_pairs:
        support_p = score_by_hypothesis[support_h]
        oppose_p = score_by_hypothesis[oppose_h]
        supports = support_p > threshold
        opposes = oppose_p > threshold
        if supports and opposes:
            stance = "mixed"
        elif supports:
            stance = "support"
        elif opposes:
            stance = "oppose"
        else:
            stance = "not_invoked" if key != "rule" else "unclear"
        row[f"{key}_support_prob"] = round(support_p, 4)
        row[f"{key}_oppose_prob"] = round(oppose_p, 4)
        row[f"{key}_stance"] = stance
    return row


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--input", type=Path, default=DEFAULT_INPUT)
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--codebook", type=Path, default=DEFAULT_CODEBOOK)
    parser.add_argument("--model", default=DEFAULT_MODEL)
    parser.add_argument("--threshold", type=float, default=0.5, help="Entailment probability above which a hypothesis is considered to hold.")
    parser.add_argument("--sample", type=int, default=None, help="Classify only the first N unique texts -- use for a quick test/runtime estimate before a full run.")
    parser.add_argument("--device", default=None, help="Passed to transformers pipeline(device=...), e.g. 'cuda:0' or 'mps'. Default: let transformers pick.")
    args = parser.parse_args()

    if not args.input.exists():
        sys.exit(f"Expected {args.input} -- run R/05_prepare_stance_input.R first.")

    hypothesis_pairs, _codebook = load_hypotheses(args.codebook)
    print(f"Loaded {len(hypothesis_pairs)} hypothesis pairs (1 rule-level + {len(hypothesis_pairs) - 1} topics) from {args.codebook}")

    # Imported after arg parsing so --help doesn't pay the torch/transformers
    # import cost.
    from transformers import pipeline

    print(f"Loading model {args.model} (this downloads on first run) ...")
    classifier = pipeline("zero-shot-classification", model=args.model, device=args.device)

    already_done = set()
    write_header = True
    if args.output.exists():
        with open(args.output, newline="", encoding="utf-8") as f:
            reader = csv.DictReader(f)
            for existing_row in reader:
                already_done.add(existing_row["text_hash"])
        write_header = False
        print(f"Resuming: {len(already_done)} texts already classified in {args.output}")

    with open(args.input, newline="", encoding="utf-8") as f:
        rows = list(csv.DictReader(f))
    if args.sample is not None:
        rows = rows[: args.sample]
    rows = [r for r in rows if r["text_hash"] not in already_done]
    print(f"Classifying {len(rows)} unique texts ...")

    fieldnames = None
    buffer = []
    start = time.time()
    with open(args.output, "a", newline="", encoding="utf-8") as out_f:
        writer = None
        for i, row in enumerate(rows, start=1):
            result = classify_text(classifier, row["comment_text"], hypothesis_pairs, args.threshold)
            result["text_hash"] = row["text_hash"]
            result["n_comments_with_this_text"] = row["n_comments_with_this_text"]

            if writer is None:
                fieldnames = ["text_hash", "n_comments_with_this_text"] + [
                    k for k in result if k not in ("text_hash", "n_comments_with_this_text")
                ]
                writer = csv.DictWriter(out_f, fieldnames=fieldnames)
                if write_header:
                    writer.writeheader()

            writer.writerow(result)
            buffer.append(result)

            if i % FLUSH_EVERY == 0 or i == len(rows):
                out_f.flush()
                elapsed = time.time() - start
                rate = i / elapsed if elapsed > 0 else 0
                remaining = (len(rows) - i) / rate if rate > 0 else float("inf")
                print(f"  {i}/{len(rows)} classified ({rate:.2f}/s, ~{remaining / 60:.1f} min remaining)")

    print(f"Done. Results in {args.output}. Next: run R/06 to join back and summarize.")


if __name__ == "__main__":
    main()
