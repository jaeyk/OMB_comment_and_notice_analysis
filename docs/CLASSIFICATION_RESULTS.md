# Classification results: OpenAI-based stance/theme classification run

Documents `data/processed/classification_results.csv` — a full stance/theme classification run over this docket's comments, produced using the OpenAI API (per `python/classify_stance_openai.py`'s approach, see `docs/METHODS_NOTES.md`'s Burnham section for the underlying methodology). This file is **not tracked in git** (it lives under `data/processed/`, which is gitignored except for `commenter_classification.csv` — see `.gitignore`), so this doc is the record of what it is and how to use it.

*(Sections marked **TODO** are for you to fill in — this scaffold documents the objective, re-derivable facts about the file; it doesn't speak to methodology choices, validation, or findings that only the person who ran the classification knows.)*

## Run details

**TODO**: fill in —

- Exact script/version used to generate this (if not `python/classify_stance_openai.py` as committed, note what differs — the column shape below doesn't exactly match that script's documented output, so this was likely a modified/teammate version)
- Model name + version (e.g. `gpt-5-mini`) and run date, per the project's "Deterministic classification" reproducibility requirement (README)
- Whether/how the hypothesis wording or prompt differs from `python/codebook_hypotheses.json`
- Cost incurred, if tracked

## File structure

One row per **distinct comment text** (not one row per raw comment — see "Combining with other data" below), 44,060 rows, 8 columns:

| Column | Description |
| --- | --- |
| `n_copies` | How many raw comments share this exact text (campaign/form-letter duplicate count) |
| `rule_stance` | Overall stance toward the rule: `support` / `oppose` / `mixed` / `unclear` |
| `n_topics_invoked` | Count of the 19 `CODEBOOK.md` topics this text was classified as invoking |
| `topics_invoked` | Semicolon-separated list of invoked topics with their per-topic stance, e.g. `"4. Mid-award grant termination [support]; 9. E-Verify mandate [support]"` — packed as one string, not one column per topic (unlike `python/classify_stance_openai.py`'s documented output shape) |
| `flags` | QA flags this run's pipeline attached to certain rows (see "Flags" below); blank for most rows |
| `example_comment_id` | One representative raw `comment_id` for this text — **the join key to the rest of this project's data, see below** |
| `preview` | A preview of the comment text (max observed length 5,000 characters — likely truncated at that length for very long comments; not necessarily the full text) |
| `text_hash` | **A 16-character hash, computed with a different scheme than this project's own `text_hash`** (32-character MD5 in `R/04_prepare_analysis_dataset.R`/`R/05_prepare_stance_input.R`) — confirmed zero overlap between the two hash sets. Do not join on `text_hash` against this project's other files; it will silently match nothing. |

## Quick facts (computed directly from the file, 2026-07-12)

- **44,060 rows** — vs. **44,227** unique texts in `data/processed/unique_texts_for_stance.csv` (this project's own dedup pass over the same underlying `comments_raw.csv`). **167 unique texts have no classification here.** Checked directly (2026-07-12), and it's not one clean explanation:
  - **26 of 167 are trivially short** ("See attached," "see attached file," etc.) — plausibly skipped intentionally or by an API/length filter. This bucket includes the single **767-copy "See attached file(s)" cluster** (the docket's second-largest duplicate group after the 2,383-copy pro-rule letter) — so while only 1 *distinct text* is affected here, it's 767 *raw comments*.
  - **99 of 167 are substantial** (≥200 characters, up to ~4,958) — **not explained by length at all**. Something else caused these to be skipped (API failure, rate limit, an incomplete/interrupted run, an unrelated filter). **TODO**: check whatever run log/checkpoint this pipeline kept; don't assume these 99 are a safe omission without checking.
  - Sum of `n_comments_with_this_text` across all 167 missing: **1,005 raw comments** affected in total.
- `rule_stance` distribution (**by distinct text, not raw comment count** — see Table 2's raw-vs-dedup distinction in `DATA_OVERVIEW.md` before treating this as "X% of comments oppose"):

  | Stance | n distinct texts |
  | --- | --- |
  | oppose | 42,160 |
  | support | 483 |
  | unclear | 1,287 |
  | mixed | 130 |

  This is heavily oppose-dominated on a *distinct-text* basis — consistent with the known pattern from `DATA_DICTIONARY.md` that the largest pro-rule form letter is one single (very high-`n_copies`) text, while opposition is spread across many more distinct individual comments. Don't read this table as the final Goal 1 answer without also computing the *raw* (comment-weighted) distribution — see "Combining with other data" below.
- `n_topics_invoked`: median 2, mean 2.27, max 19 (one comment invoking every codebook topic).
- **`flags` column** (1,153 of 44,060 rows flagged):

  | Flag | n rows | Likely meaning |
  | --- | --- | --- |
  | `long comment, stance set, no topics invoked` | 1,124 | A substantive comment that got an overall stance but matched none of the 19 codebook topics — candidates for the "other/emergent theme" bucket `CODEBOOK.md` calls for, or possible under-recall in topic detection |
  | `rule=oppose but all topics support` | 19 | Internal inconsistency: overall stance disagrees with every invoked topic's stance — worth spot-checking as potential misclassifications |
  | `rule=support but all topics oppose` | 10 | Same inconsistency, opposite direction |

  **TODO**: decide how to handle the 29 internally-inconsistent rows and the 1,124 topic-less long comments before treating Goal 2 theme frequencies as final.

## ⚠️ Data-quality issue found and diagnosed: 5 duplicated `example_comment_id` values

5 `example_comment_id` values each appear on **two different rows** (two different `text_hash`/distinct texts assigned the same representative comment id):

| example_comment_id | row A text_hash | row A n_topics_invoked | row B text_hash | row B n_topics_invoked |
| --- | --- | --- | --- | --- |
| OMB-2026-0034-19395 | 0f7c20536595334d | 1 | 715453ed43f802e6 | 5 |
| OMB-2026-0034-19396 | 20edce32db5c4547 | 1 | a3aff23470802c81 | 0 |
| OMB-2026-0034-19397 | 3b0bf28024f157d2 | 3 | 23abd8e2e3f04a1f | 2 |
| OMB-2026-0034-19398 | 0b9c2395b23e926b | 1 | b8692aef1b2c6f27 | 2 |
| OMB-2026-0034-19403 | 1631257dde9c6aa1 | 2 | b66420180766ec8c | 1 |

**Root cause found (2026-07-12), and it's upstream of both classification pipelines**: checked the actual raw `Comment` text for all 5 comment ids directly against `comments_raw.csv`. **Every one of them is two entirely unrelated comments concatenated into a single row, with no separator** — e.g. `OMB-2026-0034-19395`'s raw text reads "...The changes you propose appear to h**These proposed changes will destroy science**..." (cut off mid-word, then a second, unrelated argument starts immediately). Same pattern in all 5: `19396` (a First Amendment/viewpoint-discrimination argument glued to an unrelated organic-farmer grant comment), `19397` (a researcher's comment glued to an unrelated "Re: Docket USDA_FRDOC_0001" comment), `19398` (a NASA/space-exploration comment glued to a separate science-values comment), `19403` (a UC San Diego oncologist tribute glued to an unrelated "Do not pass this rule!!" comment).

**This is a `comments_raw.csv` data-quality bug, not a bug in either classification pipeline.** Whatever run produced `classification_results.csv` handled it reasonably — it detected two distinct arguments in the merged text and classified them separately, both correctly tagged with the one `comment_id` available for that row (since the raw CSV only has one row, one id, for what is genuinely two people's comments). The row-level output isn't wrong; the input it was given was already corrupted upstream.

**Practical implications**:

- A naive join on `example_comment_id` → `comment_id` will double-match these 5 raw comments — pick one row or handle both explicitly, don't silently take "the first match."
- **Broader scan done (2026-07-12) — resolved to "6 confirmed, true total unknown," not "5 total."** A heuristic pass over all 51,055 `comments_raw.csv` rows found one more genuine case, `OMB-2026-0034-1017` (a messier 3-way splice, an unrelated paragraph inserted mid-sentence rather than appended at the end) — but the heuristic itself proved unreliable as an exhaustive detector (257 of 258 flagged candidates were false positives). Full writeup, including why the scan isn't trustworthy beyond what it already found: `docs/DATA_DICTIONARY.md`'s "Known issue: some rows contain two (or more) unrelated comments concatenated together." Treat the true prevalence as an open question, not "just these 6."

## Combining with the rest of this project's data

**Join key: `example_comment_id` → `comment_id`, not `text_hash`.** Verified: 44,055 of 44,060 `example_comment_id` values match a `comment_id` in `comments_latest.rds`/`comments_raw.csv` directly (the other 5 are exactly the duplicated ids above, not missing ids).

Because this file has one row per **distinct text** (like this project's own `R/05_prepare_stance_input.R` output) rather than one row per raw comment, propagating a classification to *every* comment that shares that text (e.g. all 2,383 copies of the top form letter) requires one extra hop through this project's own `text_hash`, not this file's:

1. Join `classification_results.csv$example_comment_id` → `comments_latest.rds$comment_id` to find that representative comment's row, which carries this project's own (32-char) `text_hash`.
2. Join that `text_hash` back onto **all** of `comments_latest.rds` to propagate the classification to every comment sharing that exact text (mirroring what `R/06_join_and_summarize_stance.R` does for `python/classify_stance.py`'s output — same pattern, different source file).
3. Only then compute raw (comment-weighted) stance/theme summaries — the "Quick facts" distribution above is distinct-text-weighted only.

**TODO**: build this as a small R script (e.g. `R/15_join_classification_results.R`) once the 167-row gap and 5 duplicate-id issue above are resolved, following `R/06`'s existing raw-vs-distinct-text reporting convention.

## Validation

**TODO**: has this run been checked against `R/07_draw_validation_sample.R`'s hand-labeled sample (`data/validation/stance_validation_sample.csv`)? If so, record the accuracy/MCC here (same format as `R/08_validate_stance.R`'s output) — the project's reproducibility requirements (README) call for this before treating classification output as final, not just for the local NLI backend.

## Recoding (2026-07-12)

A colleague's review of this run's output identified three phrase-based recoding rules — full rationale, exact patterns, and the empirical stance-split findings that shaped the design are in [`CODEBOOK.md`](CODEBOOK.md)'s "Recoding log" section (added there since it's about the topic taxonomy, not this specific run). Applied by [`R/15_recode_classification_results.R`](../R/15_recode_classification_results.R), which reads the **full, untruncated** comment text via `example_comment_id` → `comment_id` (not this file's own `preview` column, truncated at 5,000 characters) and writes a new file, leaving `classification_results.csv` itself untouched:

- **New topic #20** ("Waste, fraud, and abuse protections") — 341 distinct texts matched (2,738 raw comments via `n_copies`).
- **Topic #9 broadened** (verification-requirements phrasing) — 84 distinct texts newly added (92 raw comments); the other matches already had topic 9 coded by the original run.
- **Topic #19 broadened** ("OMB oversight" phrasing) — only 2 distinct texts newly added; the original run had already caught most of these 19 matches on its own.

**Output**: `data/processed/classification_results_combined.csv` (also not tracked in git — same gitignore status as the source file). Every original column is **unchanged** (`topics_invoked`/`n_topics_invoked` stay exactly as the source run produced them); three new columns hold the recoded version — `topics_invoked_recoded`, `n_topics_invoked_recoded`, and `recode_notes` (which rule(s) fired per row, e.g. `topic20_added[support]; topic9_added[oppose]`, `NA` if none did). Original and recoded sit side by side in one file for direct comparison, rather than overwriting the source or requiring a diff across two separate files.

**Important**: stance for all three rules is tied to each comment's own `rule_stance`, not hardcoded — see `CODEBOOK.md`'s Recoding log for why (the "OMB oversight" premise turned out to be empirically backwards: matches were 18 oppose/0 support, not "cited by supporters" as originally described).

## Findings

**TODO**: your write-up of what this classification run actually shows for Goal 1 (stance) and Goal 2 (theme × stance), once the issues above are resolved. Should incorporate the recoded topics (20, and broadened 9/19) once you've reviewed `classification_results_combined.csv`'s `topics_invoked_recoded` column.
