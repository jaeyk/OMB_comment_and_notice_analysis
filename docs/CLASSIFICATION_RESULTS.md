# Classification results: OpenAI-based stance/theme classification run

Documents `data/processed/classification_results.csv` — a full stance/theme classification run over this docket's comments, produced using the OpenAI API (per `python/classify_stance_openai.py`'s approach, see `docs/METHODS_NOTES.md`'s Burnham section for the underlying methodology). This file is **not tracked in git** (it lives under `data/processed/`, which is gitignored except for `commenter_classification.csv` — see `.gitignore`), so this doc is the record of what it is and how to use it.

*(Sections marked **TODO** are for you to fill in — this scaffold documents the objective, re-derivable facts about the file; it doesn't speak to methodology choices, validation, or findings that only the person who ran the classification knows.)*

## Run details

- **Model**: `gpt-5-mini`, per the project's "Deterministic classification" reproducibility requirement (README).
- **Category definitions, verbatim from `python/classify_stance_openai.py`'s system prompt** (the actual text sent to the model for every classification in this file — not the entailment-score-based definition in `docs/METHODS_NOTES.md`'s Burnham section, which describes the *other* backend, `classify_stance.py`; see that doc's note for why the two differ):

  ```text
  support: the author supports the rule (or the specific topic).
  oppose: the author opposes the rule (or the specific topic).
  mixed: the author expresses both support and opposition.
  unclear: (rule-level only) the comment does not express a clear position -- e.g. purely procedural text, or no substantive content.
  ```

  `unclear` is rule-level only by design — the per-topic `topics_invoked` stance values are restricted to support/oppose/mixed (a topic isn't "invoked unclearly"; if a topic isn't discussed clearly enough to have a stance, it's simply not counted as invoked at all).
- **Runtime / cost**: ~8 hours, ~$50 in OpenAI API costs for the initial classification run.
- **Attachment/PDF text is not included in this run.** Comments whose webform text is exclusively non-meaningful boilerplate ("see attached," and equivalent variants) were **excluded pre-classification** rather than sent to the model with no real content to classify — this is the explanation for a chunk of the "167 missing texts" noted below, not an unexplained gap. See "Attachment-informed reclassification" below for the separate, later run that addresses this for the `rule_stance == "unclear"` subset.
- **TODO**: exact script/version if not `python/classify_stance_openai.py` as committed (the column shape doesn't exactly match that script's documented output, so this was likely a modified/teammate version), hypothesis/prompt wording if it differs from `python/codebook_hypotheses.json`, and the run date.

## Attachment-informed reclassification (2026-07-13)

A separate, later, much smaller run — not part of the original run above, and not a re-run of it. Targets only the comments the original run left `rule_stance == "unclear"` (via `classification_joined_raw.csv`, R/16's propagation of the run above) that have an attachment: 262 of 1,395 `unclear` comments qualified (the other 1,133 have no attachment at all, so this effort can't and doesn't touch them — see README's "Attachment-informed reclassification" section).

- **Model**: `gpt-5-mini` — **same model as the original run above**, and the exact same system prompt/response schema, imported directly from `python/classify_stance_openai.py` rather than reimplemented (`python/classify_stance_attachments.py`). Not a different methodology, just a different (webform + extracted attachment text) input.
- **Scope / yield**: attachment text was extracted for 258 of 262 comments (`python/extract_attachments.py --scope unclear`; the other 4 had no extractable text, most likely scanned-image PDFs with no embedded text layer — flagged, not silently dropped, in `data/processed/attachment_text.csv`). All 258 were successfully reclassified — an initial batch of 247 hit this account's daily request cap for `gpt-5-mini` (`RPD: Limit 50` — a real account-tier limit, not a code bug) for the last 11, which cleared and completed on a same-day rerun (~1 hour later).
- **Result**: of the 258 reclassified, **243 (94%) flipped from `unclear` to a real stance** once the attachment was read (223 oppose, 11 mixed, 9 support) — strong confirmation that "see attached"-style webform text really was hiding a real position for most of this bucket, not that these were genuinely no-position comments. The remaining 15 stayed `unclear` even with the attachment text included (legitimate no-position content, e.g. comment-period extension requests — see the "reading `unclear`" discussion below).
- **Run date**: 2026-07-12/2026-07-13. **Cost**: ~$0.78 total across all three API-call batches combined.
- **Output**: `data/processed/attachment_reclassification.csv` (raw per-comment reclassification, 258 rows) → joined by `R/18_join_attachment_reclassification.R` onto `classification_joined_raw.csv`, producing `data/processed/classification_joined_with_attachments.csv` with `rule_stance_original`/`rule_stance_attachment`/`rule_stance_final` kept side by side (nothing overwritten) plus a flip-count summary printed to console. Neither file is tracked in git (same `data/processed/` gitignore convention as everything else in this doc).
- **Topic-level (Goal 2) data completed by `R/19_finalize_attachment_topics.R`.** R/18 only updated `rule_stance`; the 258 reclassified comments' `topics_invoked`/`topics_invoked_recoded` were still empty (an `unclear` comment invokes no topics). R/19 packs the reclassification's per-topic output into the same string format as the rest of the corpus, then re-runs R/15's *exact* topic-20/9/19 phrase-matching rules against the webform+attachment text for just these 258 rows — not reimplemented, copied verbatim, so the recoded scheme stays consistent across old and new data. Writes `data/processed/classification_joined_final.csv`, same column shape as `classification_joined_raw.csv`, a drop-in replacement `R/17_stance_topic_figures.R` now uses automatically (falls back to the pre-attachment file with a printed note if R/19 hasn't been run). **All figures/tables in `outputs/classification_results/` were regenerated from this file** — Figure 1's "unclear" share visibly shrinks, most noticeably for organizations (which have the highest attachment rate, Table 3 in `DATA_OVERVIEW.md`).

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

The "19 topics" above are [`CODEBOOK.md`](CODEBOOK.md)'s taxonomy, sourced from Elizabeth Ginexi's ["Summary of Key Changes in OMB's Proposed..."](https://elizabethginexi.substack.com/p/summary-of-key-changes-in-ombs-proposed) Substack post (a secondary, opposition-framed summary — see that doc for the full caveat).

## Quick facts (computed directly from the file, 2026-07-12)

- **44,060 rows** — vs. **44,227** unique texts in `data/processed/unique_texts_for_stance.csv` (this project's own dedup pass over the same underlying `comments_raw.csv`). **167 unique texts have no classification here.** Checked directly (2026-07-12); two different explanations, not one:
  - **26 of 167 are trivially short** ("See attached," "see attached file," etc.) — **confirmed (2026-07-13), not just plausible**: these are exactly the "exclusively non-meaningful text" comments the Run details section above describes being excluded on purpose, not an API failure or incomplete run. This bucket includes the single **767-copy "See attached file(s)" cluster** (the docket's second-largest duplicate group after the 2,383-copy pro-rule letter) — so while only 1 *distinct text* is affected here, it's 767 *raw comments*. Expect these to gain real classifications once the in-progress PDF-extraction effort lands.
  - **99 of 167 are substantial** (≥200 characters, up to ~4,958) — **still not explained by length, and not covered by the "non-meaningful text" exclusion**, since that only applies to boilerplate-only comments. Something else caused these 99 specifically to be skipped. **TODO**: check whatever run log/checkpoint this pipeline kept; don't assume these are a safe omission without checking.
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

## ⚠️ Data-quality issue found and diagnosed: duplicated `example_comment_id` values

**Correction (2026-07-13): an earlier version of this section misdiagnosed the root cause as "concatenated text within a single row." It is not** — that was an artifact of printing two separate R character-vector elements through a single `cat()` call, which joins them with a space and makes two distinct rows look like one garbled one. Checked properly against the raw CSV directly: **10 comment_ids in `comments_raw.csv` (`OMB-2026-0034-19395` through `-19404`, a contiguous block, confirmed via an exhaustive scan of all 51,055 `Document ID` values) are each duplicated across exactly 2 separate, complete, uncorrupted rows** — two different people's real submissions sharing one Document ID (e.g. `-19395` has one full comment from "Michael Randolph" and a second, entirely unrelated full comment from "Michael Rosenfeld"). Full write-up: `docs/DATA_DICTIONARY.md`'s "Known issue: 10 comment_ids are duplicated."

Separately, `OMB-2026-0034-1017` **is** a genuine single-row text corruption (confirmed directly, not a `cat()` artifact) — a three-way splice where an unrelated paragraph was inserted into the middle of a sentence, within one comment_id's `Comment` field. See `docs/DATA_DICTIONARY.md`'s second "Known issue" section for detail. This is a different bug from the 10 duplicate ids above, not another instance of it.

**Practical implications for this file**:

- A naive join on `example_comment_id` → `comment_id` will double-match the 10 duplicate-id comments — `R/16_join_recoded_classification.R` handles this by excluding all 10 from id-keyed joins explicitly (see that script's comments), rather than arbitrarily picking one row.
- A broader heuristic scan of all 51,055 rows for the `OMB-2026-0034-1017`-style splice pattern found no other confirmed cases (258 candidates flagged, 257 were false positives — see `DATA_DICTIONARY.md`) — but the heuristic's poor precision means the true prevalence of that specific bug beyond this one row is still an open question, not resolved to zero.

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

Maria's review of this run's output identified three phrase-based recoding rules — full rationale, exact patterns, and the empirical stance-split findings that shaped the design are in [`CODEBOOK.md`](CODEBOOK.md)'s "Recoding log" section (added there since it's about the topic taxonomy, not this specific run). Applied by [`R/15_recode_classification_results.R`](../R/15_recode_classification_results.R), which reads the **full, untruncated** comment text via `example_comment_id` → `comment_id` (not this file's own `preview` column, truncated at 5,000 characters) and writes a new file, leaving `classification_results.csv` itself untouched:

- **New topic #20** ("Waste, fraud, and abuse protections") — 341 distinct texts matched (2,738 raw comments via `n_copies`).
- **Topic #9 broadened** (verification-requirements phrasing) — 84 distinct texts newly added (92 raw comments); the other matches already had topic 9 coded by the original run.
- **Topic #19 broadened** ("OMB oversight" phrasing) — only 2 distinct texts newly added; the original run had already caught most of these 19 matches on its own.

**Output**: `data/processed/classification_results_combined.csv` (also not tracked in git — same gitignore status as the source file). Every original column is **unchanged** (`topics_invoked`/`n_topics_invoked` stay exactly as the source run produced them); three new columns hold the recoded version — `topics_invoked_recoded`, `n_topics_invoked_recoded`, and `recode_notes` (which rule(s) fired per row, e.g. `topic20_added[support]; topic9_added[oppose]`, `NA` if none did). Original and recoded sit side by side in one file for direct comparison, rather than overwriting the source or requiring a diff across two separate files.

**Important**: stance for all three rules is tied to each comment's own `rule_stance`, not hardcoded — see `CODEBOOK.md`'s Recoding log for why (the "OMB oversight" premise turned out to be empirically backwards: matches were 18 oppose/0 support, not "cited by supporters" as originally described).

## Findings

Built by [`R/16_join_recoded_classification.R`](../R/16_join_recoded_classification.R) (propagates the distinct-text classification onto every raw comment, joins commenter type) and [`R/17_stance_topic_figures.R`](../R/17_stance_topic_figures.R) (tables + figures). Tables and figures are tracked in git under `outputs/classification_results/` (small aggregates — unlike the large per-comment classification files, which stay untracked). Base: 50,022 of 51,047 text-bearing raw comments (the 167 unclassified distinct texts and the 10 duplicate-Document-ID comment_ids — see known issues above — are excluded; both are small enough not to change the overall picture).

### Stance by commenter type

![Stance by commenter type](../outputs/classification_results/figures/stance_by_commenter_type.png)

| Commenter type | n | % oppose | % support | % mixed | % unclear |
| --- | --- | --- | --- | --- | --- |
| Individual | 38,265 | 89.72% | 7.27% | 0.25% | 2.77% |
| Anonymous | 11,484 | 96.39% | 0.79% | 0.36% | 2.46% |
| Organization | 273 | 77.66% | 2.20% | 0.73% | **19.41%** |

Raw source: [`stance_by_commenter_type.csv`](../outputs/classification_results/stance_by_commenter_type.csv).

**Reading this**: opposition dominates every commenter type — "no surprise, the majority of comments oppose" (a collaborator's reaction on first seeing this table, worth recording as the plain-language headline before the more granular reads below). Two things stand out beyond that headline. First, individuals support the rule at a meaningfully higher rate (7.27%) than anonymous commenters (0.79%) despite both being non-institutional — consistent with the docket's known campaign structure (the single largest pro-rule form letter, 2,383 copies, is submitted with real names attached, not anonymously). Second, **organizations' "unclear" share (19.41%) is roughly 7-8x every other group's** — this is very likely the attachment confound documented elsewhere in this project (`DATA_OVERVIEW.md`'s Table 5, `METHODS_NOTES.md`'s Wasow section): organizations attach files at a much higher rate (51.7%, Table 3) than individuals/anonymous (~3%), and a webform entry that's just "see attached" gives the classifier no substantive text to assign a stance to. Read "organization support is low" cautiously for the same reason — some share of that 19.41% "unclear" is very likely support or oppose hiding in an unextracted PDF, not genuine ambivalence. A close read of all 53 organization "unclear" comments (2026-07-13) confirms this is real but only part of the story — see "Organization 'unclear' comments, read individually" below.

### Organization "unclear" comments, read individually (2026-07-13)

All 53 organization comments classified `unclear` were read directly (webform text + attachment URL where present), since the group is small enough for a full manual pass rather than a sample. The attachment confound (above) is real but is only part of the picture — four distinct patterns are mixed together under one label:

1. **Genuine attachment-hidden stance (the majority, ~30+ of 53)** — pure boilerplate webform text ("Please see attached," "Comment uploaded on behalf of...") with zero substantive content; the real argument is in a PDF this pipeline doesn't have text for (e.g. Grantmakers in the Arts, Hellma USA, NTEA, SPIE, Stevens Institute, The Society of Thoracic Surgeons). This is the case the in-progress PDF-extraction effort (Run details, above) should resolve directly.
2. **Legitimate "no stance" — comment-period extension requests, not about the rule's substance (~7 of 53)** — e.g. **Optica**'s webform text is a complete, substantive letter, but it's entirely a request for a 60-day extension, not a position on the rule. Same pattern for the Society for Healthcare Epidemiology of America (×2), Lawyers for Good Government, the National Association of State Boards of Geology, Southern Environmental Law Center. These are **correctly** unclear — there's no missing data here, they genuinely don't take a position. PDF extraction won't change these (the extension request *is* the full content), and they shouldn't be read as "attachment problem" cases.
3. **Off-topic/genuinely neutral organizational statements (~3 of 53)** — Gardner Historical Museum and Wornall/Majors House Museums both describe an unrelated grant program, one explicitly stating it "does not take political sides"; correctly unclear.
4. **At least one real classification miss** — **Vet Voice Foundation**'s webform text reads, in full: *"The Vet Voice Foundation comment **opposing** this draft rule is attached."* The stance is stated explicitly in the webform text itself; the classifier still returned `unclear`. This is a recall bug in the run, not a data-availability problem, and isn't fixed by attachment extraction — it needs a re-check of the classification itself.

**Practical implication**: don't treat "attach PDF text and re-run" as a complete fix for the organization "unclear" rate — it should resolve category 1 (the majority) but won't touch categories 2-3 (correctly unclear) and won't catch category 4 (needs separate spot-checking, e.g. re-running organization `unclear` rows specifically and comparing).

### Topics by commenter type (original vs. recoded classification)

![Topic invocation rate by commenter type — original](../outputs/classification_results/figures/topic_by_commenter_type_original.png)

![Topic invocation rate by commenter type — recoded](../outputs/classification_results/figures/topic_by_commenter_type_recoded.png)

Raw sources: [`topic_by_commenter_type_original.csv`](../outputs/classification_results/topic_by_commenter_type_original.csv), [`topic_by_commenter_type_recoded.csv`](../outputs/classification_results/topic_by_commenter_type_recoded.csv).

**Reading this**: "Political control of grant awards" (topic 1) and "Peer review non-binding" (topic 2) dominate for individuals and anonymous commenters alike (~63-66% and ~33% respectively) — the two most-invoked objections by a wide margin, both squarely in the opposition frame. Organizations invoke topic 1 less (45.05%) but "Mid-award grant termination" (topic 4) more (39.19% vs. ~25-28%) — a plausible institutional concern (multi-year grant continuity matters more to an organization managing active awards than to an individual commenter). The recoding's visible effect is small and localized to exactly the cells it targeted: topic 20 (new) appears at 7.03% for individuals but under 1% for anonymous/organization — consistent with the new topic's regex match being dominated by one large pro-rule form letter (see `CODEBOOK.md`'s Recoding log) that's submitted under real names, the same pattern noted in the stance table above. Topics 9 and 19 shifted by less than 0.3 percentage points anywhere — the original classification had already caught nearly all of what the recoding rules were designed to catch.

### Topics split by stance — oppose-only vs. support-only

The combined heatmap above mixes all four stances into one number per cell, which — since oppose is ~90%+ of every commenter type (first table above) — mostly just shows the opposition pattern and **hides whatever the minority support/mixed views look like**. Splitting by each topic's own stance (recoded classification only; mixed/unclear are too small a share to warrant their own heatmap) makes this explicit instead of implicit:

![Topic invocation rate by commenter type — oppose-stance only](../outputs/classification_results/figures/topic_by_commenter_type_recoded_oppose.png)

![Topic invocation rate by commenter type — support-stance only](../outputs/classification_results/figures/topic_by_commenter_type_recoded_support.png)

Raw sources: [`topic_by_commenter_type_recoded_oppose.csv`](../outputs/classification_results/topic_by_commenter_type_recoded_oppose.csv), [`topic_by_commenter_type_recoded_support.csv`](../outputs/classification_results/topic_by_commenter_type_recoded_support.csv). Denominator is each commenter type's **full** size (same as the combined heatmap), not the oppose/support subset — so a cell here is directly comparable to the same cell in the combined heatmap, and the two stance-split heatmaps sum to (approximately) it.

**Reading this**: the oppose-only heatmap is nearly identical to the unfiltered one above (topic 1: 65.55%/63.21%/45.05% vs. 65.63%/63.33%/45.05%) — confirming that the combined heatmap was already, in effect, an oppose-only heatmap, just not labeled as one. The support-only heatmap tells a completely different, much sparser story: for individuals, exactly four topics stand out — **Mid-award termination (6.81%), E-Verify mandate (6.78%), OMB institutional oversight (6.81%), and Waste/fraud/abuse protections (6.82%)** — all landing at almost exactly the same rate. That's not a coincidence: these are the four topics the dominant 2,383-copy pro-rule form letter invokes together (see the stance table's read above), so they rise and fall as a single block, submitted under real names rather than anonymously. Anonymous support-stance invocations are uniformly under 0.3% across every topic — anonymous commenters essentially never invoke a specific topic in support. Organization support-stance cells (0.37% each on a handful of topics) reflect a single organization (1 of 273) invoking each — too small a sample to read as a pattern, not evidence of a systematic organizational position.

### Caveats carried over from earlier sections (don't re-derive, just remember)

- These are **distinct-text classifications propagated to raw comments**, not independently classified per raw comment — a single misclassified form letter affects every one of its `n_copies` raw comments at once.
- The 1,153 QA-flagged rows (internal inconsistencies, topic-less long comments — "Quick facts" above) are included in these figures as-is, not excluded or corrected.
- **TODO**: cross-check against `R/08_validate_stance.R`'s hand-labeled validation sample once available (see "Validation" section above) before treating these percentages as final.

## Post-comment-period update: 1,267 late-arriving comments classified with the v2 codebook (2026-07-14)

Everything above this section describes the run over `comments_raw.csv`'s original snapshot (taken 2026-07-09, 51,055 rows) and is **unchanged by this update** — nothing above was rerun, recomputed, or overwritten. This section documents a separate, additive analysis of comments that arrived *after* that snapshot, run through a new/parallel pipeline, not a correction to anything above.

**Why this exists**: the docket's comment deadline was 2026-07-13. Re-checking the live docket via the regulations.gov API on 2026-07-14 found it had grown to 52,322 comments — 1,267 more than `comments_raw.csv`'s snapshot, almost entirely from the final rush before the deadline. `R/20_fetch_new_comments.R` fetched these directly via the API (bypassing the broken `get_comment_details()` documented in `docs/DATA_DICTIONARY.md`) and wrote them to `data/raw/comments_new_20260714T151838Z.csv`, in the exact same Title-Case schema as `comments_raw.csv` — verified column-for-column, HTML-entity-decoded to match the existing plain-text convention (live webform comments come back from the API as raw HTML; the original bulk export doesn't). **This file was deliberately kept separate from `comments_raw.csv`, not appended into it.**

### Run details for this update

- **Codebook**: `python/codebook_hypotheses_v2.json`, not the original `python/codebook_hypotheses.json` used for the run above. Same 19-topic base list, plus two changes matching `docs/CODEBOOK.md`'s Recoding log: topic 19 broadened from "OMB institutional oversight authority" to the general "OMB oversight" concern, and a new topic 20 ("waste, fraud, and abuse protections") — both defined **directly in the classification prompt** this time, rather than added post-hoc by `R/15`'s regex recode. See that JSON file's own header comment for exactly what changed and why the recoding log's third rule (E-Verify phrasing) wasn't carried over.
- **Model**: `gpt-5-mini`, same as the original run — via `python/classify_stance_openai_v2.py`, which reuses `classify_stance_openai.py`'s prompt-building/schema/request logic unchanged (imported, not reimplemented), so results stay methodologically comparable except for the topic 19/20 definitions themselves.
- **Scope**: 1,267 new raw comments → 969 unique texts (`R/21_prepare_new_comments_for_stance.R`, a scoped copy of `R/04`+`R/05`'s text_hash/dedup logic run against just this batch). All 969 classified in one pass, no retries needed.
- **Cost**: 914,908 prompt + 699,088 completion tokens, ≈**$1.63** at $0.25/$2.00 per 1M tokens (in/out) — small, since this is ~2.9% the size of the original 44,227-text run.
- **Output**: `data/processed/stance_classifications_openai_v2_new.csv` (969 rows, one per unique text) → joined onto all 1,267 raw comments by `R/22_join_new_comments_classification.R` → `data/processed/new_comments_with_stance_v2.csv`/`.rds`. Comparison tables below written to `outputs/classification_results/new_comments_v2_stance_comparison.csv` and `new_comments_v2_topic19_20_comparison.csv` (both tracked in git, same convention as this project's other small aggregate outputs).

### Rule-level stance: original vs. new batch vs. combined

| Stance | Original (n=50,022) | New batch only (n=1,267) | Combined (n=51,289) |
| --- | --- | --- | --- |
| oppose | 91.63% | 92.50% | 91.65% |
| support | 5.77% | 1.34% | 5.66% |
| unclear | 2.30% | 5.92% | 2.39% |
| mixed | 0.30% | 0.24% | 0.29% |

(Distinct-text basis for the new batch alone, 969 unique texts: 94.63% oppose / 3.72% unclear / 1.34% support / 0.31% mixed — see the raw CSV for both bases side by side.)

**Reading this**: the combined totals barely move — 1,267 comments is only ~2.5% of the combined 51,289, so it can't shift the headline numbers much regardless of its own composition. But the new batch's *own* composition is notably different from the rest of the corpus: support is more than 4x lower (1.34% vs. 5.77%) and unclear is more than 2.5x higher (5.92% vs. 2.30%). A plausible explanation, not a proven one: the single dominant pro-rule form letter (2,383 copies, `docs/DATA_DICTIONARY.md`) reads as an organized campaign push, more likely front-loaded earlier in the comment period than submitted in a last-minute rush, while final-days submissions skew toward individually-written opposition that's more likely to land as `unclear` (thinner text, less polished argument). This is a hypothesis worth checking against submission-timing data (`Received Date`), not a conclusion.

### Topic 19/20 invocation rate: original (recoded) vs. new batch (native v2)

| Topic | Original (recoded, n=50,022) | New batch (v2 native, n=1,267) |
| --- | --- | --- |
| Topic 19 (OMB oversight) | 5,351 (10.70%) | 524 (41.36%) |
| Topic 20 (waste, fraud, abuse) | 2,736 (5.47%) | 62 (4.89%) |

**Topic 20 is a clean, comparable result** — 5.47% vs. 4.89% is well within the range you'd expect from ordinary sampling variation between two different subsets of comments, using two methodologically different but reasonable approaches (regex recode vs. native prompt definition).

**Topic 19 is not comparable, and the 4x gap should not be read as "the new batch discusses OMB oversight four times as often."** It's much more likely a methodology artifact:

- The **original** 10.70% comes from `R/15`'s narrow, literal regex match (`\bOMB\s+oversight\b`) applied to `topics_invoked_recoded`.
- The **new batch**'s 41.36% comes from the v2 script's much broader prompt description — "OMB gaining greater oversight, authority, or control over federal grant-making and recipients generally" — judged directly, semantically, by the model.
- **Spot-check (2026-07-14)**: of the 524 new-batch comments with topic 19 invoked, only 9 also invoke topic 10 ("OMB direct binding authority") — so this isn't simply topic 10/19 conflation. But reading several topic-19-only examples (e.g. `OMB-2026-0034-51084`, `-51086`, `-51087`) shows fairly generic opposition to "OMB's proposed rule" as a whole, without a distinct argument specifically about oversight/authority beyond opposing the rule in general.
- **Open question, not resolved**: topic 19's v2 description may simply be too broad to function as a distinct category — since the entire docket is comments on an OMB-issued rule, almost any opposition comment can plausibly be read as touching "OMB gaining more control." Recommend tightening `codebook_hypotheses_v2.json`'s topic 19 wording (e.g. back toward the specific new-reporting-authority provision, or requiring the comment to name oversight/authority as its own point rather than as a byproduct of opposing the rule) before treating a future full-corpus v2 run's topic 19 numbers as meaningful, or before comparing them again against the original recoded numbers.

### Combined heatmaps: is the topic x commenter-type pattern consistent with the original? (2026-07-14)

`R/23_combined_topic_heatmaps.R` rebuilds R/17's topic × commenter-type heatmap (recoded scheme, plus oppose-only/support-only splits) over the **combined** corpus — the original 50,022 text-bearing comments plus the 1,267 new ones (51,289 total) — so the shape of the pattern can be checked directly against the original-only heatmaps already in this doc, not just the two headline topics above.

![Topic invocation rate by commenter type — combined](../outputs/classification_results/figures/topic_by_commenter_type_combined.png)

Raw source: [`topic_by_commenter_type_combined.csv`](../outputs/classification_results/topic_by_commenter_type_combined.csv). Compare directly against the original-only version above (`topic_by_commenter_type_recoded.png`) — same axes, same scale.

**Consistency check, cell by cell**: [`topic_by_commenter_type_original_vs_combined_diff.csv`](../outputs/classification_results/topic_by_commenter_type_original_vs_combined_diff.csv) computes original-pct minus combined-pct for every (commenter type × topic) cell. Across all 60 cells: **max shift 1.82 percentage points, mean absolute shift 0.30pp, zero cells shift by ≥2pp**, and only 4 of 60 shift by ≥1pp at all (all four are `organization`-type cells — expected, since that group is smallest (n=273 originally) and most sensitive to a handful of new comments). **The pattern is consistent** — adding the post-deadline batch does not change which topics dominate for which commenter type.

The oppose-only and support-only splits tell the same story. Most notably, the support-only heatmap's known "four-topic block" — Mid-award termination, E-Verify mandate, OMB oversight, and Waste/fraud/abuse protections all landing within a point of each other for individual supporters (originally ~6.8% each, attributed to the single dominant 2,383-copy pro-rule form letter) — **reproduces intact in the combined data** (6.64%, 6.61%, 6.65%, 6.72% respectively):

![Topic invocation rate by commenter type — combined, support only](../outputs/classification_results/figures/topic_by_commenter_type_combined_support.png)

Raw sources: [`topic_by_commenter_type_combined_oppose.csv`](../outputs/classification_results/topic_by_commenter_type_combined_oppose.csv), [`topic_by_commenter_type_combined_support.csv`](../outputs/classification_results/topic_by_commenter_type_combined_support.csv).

**Same topic-19 caveat as above applies here too** (footnoted directly on each figure) — don't read the "OMB oversight" row's shift as meaningful, for the same methodology-artifact reason.

### What this update does and doesn't do

- Does **not** modify `comments_raw.csv`, `classification_results.csv`, `classification_results_combined.csv`, `classification_joined_raw.csv`, `classification_joined_with_attachments.csv`, or `classification_joined_final.csv` — every number in every section above this one is exactly as it was before this update.
- Does **not** merge the 1,267 new comments into the main `comments_latest.rds`/pipeline — they live in their own parallel files (`data/processed/new_comments_latest.rds`, `new_comments_with_stance_v2.csv`) pending a decision on whether/how to fold them into the main corpus.
- Does **not** overwrite the original heatmaps (`topic_by_commenter_type_recoded.png` etc.) — `R/23_combined_topic_heatmaps.R` writes new `*_combined*` files alongside them.
- **TODO**: if the new comments are later merged into `comments_raw.csv`, this batch would need to be reclassified with the *original* `codebook_hypotheses.json` (or the whole corpus reclassified with v2) to keep one consistent scheme end to end — right now old and new comments are classified under two different topic-19/20 definitions, which is fine for this exploratory comparison but not for a final combined dataset.

## Final-docket re-run: 167,874 comments (2026-09-18)

**Update 2026-09-30:** the attachment numbers in this section (v4) are superseded by the corrected run in the next section, "Final-docket re-run, corrected attachments: notebook v5". This section stays as the record of v4.

This supersedes both analyses above as the project's headline Goal 1/2 result. They stay as the record of the 2026-07-09 snapshot and the 2026-07-14 post-deadline batch. Nothing in the sections above was changed.

**Why this exists**: OMB kept posting comments well after the 2026-07-13 deadline, clearing much of the "Comments Received" backlog (see `DATA_OVERVIEW.md`'s Table 2 update). The final regulations.gov export, `data/raw/Public-comments_12Sept2026_FINAL.csv` (exported 2026-09-12), has 167,874 rows: 167,872 public submissions plus 2 supporting-material documents, posted 2026-05-29 through 2026-08-17. It is a strict superset of both earlier inputs (all 51,045 unique ids of `comments_raw.csv` and all 1,267 of `comments_new_20260714T151838Z.csv`). Betsy Pleasants re-ran the whole classification on it.

### Run details for the final re-run

- **Code**: [`python/OMB-rule-stance-analysis_v4.ipynb`](../python/OMB-rule-stance-analysis_v4.ipynb), a single notebook in place of the `R/04`→`R/05`→Python→`R/06` handoff. It ports the same logic: the `text_hash` normalization, dedup to distinct texts, and raw vs. distinct-text bases for Goal 1 vs. Goal 2. "v4, corrected build": an earlier version had a broken merge cell that silently reused a stale object and reported 51,468 rows. v4 rebuilds the merge and asserts the row count after every join. Its saved outputs confirm 167,874 rows in and out.
- **Model / codebook**: `gpt-5-mini`, structured output, one call per distinct text. It uses `python/codebook_hypotheses_v2.json` (20 topics, with topics 19 and 20 defined natively; see the post-deadline section above). The prompt text still says "The 19 topics" while listing 20. That's cosmetic, since the schema lists all 20.
- **Scope**: 167,820 text-bearing comments (54 empty). 4,517 are "see attached" stubs, and the remaining 163,303 comments collapse to **141,434 distinct texts**. All distinct texts were classified.
- **Attachments**: for every "see attached" stub, all attached files were downloaded: 6,169 listed, 8 failed with 403, and 6,161 saved to `data/raw/attachments_final/`. Text was extracted from pdf/docx/txt/rtf (no OCR), leaving 5,943 files with more than 50 characters. Each was classified with the same prompt. When a comment had several attachments, the longest one's label was kept. **4,384 comments got their stance from an attachment.** That compares with 262 comments in the earlier `unclear`-only backfill.
- **Coverage**: 163,303 stances from comment text + 4,384 from attachments + 187 unclassified (54 empty, 133 see-attached with no usable attachment text) = 167,874.
- **Cost / tokens**: not recorded in the notebook's saved outputs, because the final execution resumed with 0 new calls.

### Rule-level stance

| Stance | Raw comments (n=167,687) | Distinct texts (n=141,728) |
| --- | --- | --- |
| oppose | 156,337 (93.23%) | 135,358 (95.51%) |
| support | 5,574 (3.32%) | 1,434 (1.01%) |
| unclear | 4,984 (2.97%) | 4,417 (3.12%) |
| mixed | 792 (0.47%) | 519 (0.37%) |

Source: [`stance_summary_latest.csv`](../outputs/final_run/stance_summary/stance_summary_latest.csv). The distinct-text basis counts each `text_hash` once. That includes one row for the shared "see attached file(s)" hash, so attachment-recovered stances are nearly absent from this column.

![Rule-level stance, raw vs. distinct](../outputs/final_run/figures/fig1_rule_stance_20260918T141200Z.png)

**Support is mostly one form letter.** The most-copied text, "I support the Office of Management and Budget's proposed reforms to strengthen oversight…", has 3,801 copies, which is 68% of all 5,574 support labels. The largest opposition form letter has 856 copies. Overall, 15.8% of text-bearing comments share their exact text with at least one other comment (25,860 of 163,303), and 46 texts appear 50 or more times.

### Is the new run consistent with the earlier one? Yes

`python/final_run_posting_period.py` rebuilds per-comment labels from the notebook's saved classifications, with no API calls. Its totals match the notebook's within ±3 comments, due to the attachment tie-break. It then compares them against the earlier run's `classification_joined_final.csv` on the original 51k comments. The 10 duplicated Document IDs are excluded.

- **Agreement: 98.43%** (49,220 / 50,006). The largest disagreement is oppose → unclear (511), followed by unclear → oppose (126) and oppose → mixed (42). Support ↔ oppose flips are rare (13 + 4).

### Why support fell from ~5.7% to 3.3%: who got posted later, not reclassification

| Batch | n | oppose | support | unclear | mixed |
| --- | --- | --- | --- | --- | --- |
| Original 51k snapshot (in `comments_raw.csv`) | 51,055 | 90.83% | 5.68% | 3.06% | 0.37% |
| 1,267 post-deadline batch | 1,267 | 95.82% | 1.26% | 2.60% | 0.32% |
| Posted after 2026-07-14 | 115,552 | 94.11% | 2.30% | 2.94% | 0.51% |

| Posted month | n | oppose | support | unclear | mixed |
| --- | --- | --- | --- | --- | --- |
| 2026-05 | 104 | 93.27% | 1.92% | 1.92% | 0.96% |
| 2026-06 | 44,032 | 90.18% | 6.33% | 3.09% | 0.35% |
| 2026-07 | 16,292 | 95.83% | 1.20% | 2.52% | 0.41% |
| 2026-08 | 107,446 | 93.92% | 2.41% | 2.99% | 0.53% |

Source: [`stance_by_posting_period.csv`](../outputs/final_run/stance_summary/stance_by_posting_period.csv). Unclassified rows are included in n; the shares above omit that column, which is ≤0.14% except in May.

The original snapshot's composition under the new run (5.68% support) is nearly the same as under the old run (5.77%). The drop in the headline number comes from the ~115k later-posted comments, which are less supportive (2.30%). "Posted" is the agency's posting date, not the submission date, so August reflects OMB's backlog processing, not when people wrote. This does confirm the earlier section's hypothesis that the pro-rule campaign was front-loaded: June, when the 3,801-copy letter was posted, is the only month above 2.5% support.

Note that the 1,267-batch's `unclear` rate falls from 5.92% (v2 script, no attachments) to 2.60% here. That's consistent with attachment recovery resolving most of that batch's "see attached" stubs.

### Stance by commenter type and organization subtype

| Commenter type | n | oppose | support | mixed | unclear |
| --- | --- | --- | --- | --- | --- |
| individual | 163,394 | 93.99% | 3.35% | 0.27% | 2.39% |
| organization | 3,002 | 67.22% | 2.90% | 5.93% | 23.95% |
| anonymous | 1,291 | 57.86% | 1.16% | 13.01% | 27.96% |

| Org subtype | n | oppose | support | mixed | unclear |
| --- | --- | --- | --- | --- | --- |
| institution | 1,917 | 69.38% | 3.18% | 6.26% | 21.18% |
| national | 875 | 63.66% | 2.51% | 5.37% | 28.46% |
| unknown | 210 | 62.38% | 1.90% | 5.24% | 30.48% |

Sources: [`stance_by_commenter_type_20260918T141200Z.csv`](../outputs/final_run/stance_summary/stance_by_commenter_type_20260918T141200Z.csv), [`stance_by_org_subtype_20260918T141200Z.csv`](../outputs/final_run/stance_summary/stance_by_org_subtype_20260918T141200Z.csv). Organizations' `unclear` rate was 37.65% in a 2026-09-16 run before attachments were merged, and 23.95% after. The earlier finding that organizational "unclear" is mostly unextracted-attachment boilerplate (see "Organization 'unclear' comments, read individually" above) holds up at scale.

**Caveats on these two tables**:

- `commenter_type` here comes from `Organization Name` / `First Name` / `Last Name` only, the same rule as `R/11`. It is **not** `R/13`'s hand-built 10-type org taxonomy. `data/processed/commenter_classification.csv` still covers only the original 51,055 comments, and the 2,600+ organizations new since then haven't been typed.
- The notebook adds a national-body vs. single-institution split (§9b), inferred from keyword rules on the organization name. **1,784 of 3,023 organizations were flagged low-confidence and haven't been hand-reviewed**, because no corrected `org_subtype_for_review.csv` exists. Treat the national-vs-institution gap as suggestive only.

### Theme × stance (20 topics, distinct-text basis)

| # | Topic | Invoking texts | Support | Oppose | Mixed | Reading |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | Political control of grant awards | 103,325 | 0.1% | 99.9% | 0.0% | leans oppose |
| 2 | Peer review loses binding status | 57,509 | 1.0% | 99.0% | 0.0% | leans oppose |
| 19 | OMB oversight | 47,399 | 1.8% | 97.9% | 0.3% | leans oppose |
| 4 | Mid-award grant termination | 39,034 | 1.1% | 98.9% | 0.0% | leans oppose |
| 16 | Program goals must align with administration policies | 25,225 | 0.6% | 99.2% | 0.2% | leans oppose |
| 6 | International collaboration limits | 23,002 | 0.7% | 99.1% | 0.2% | leans oppose |
| 5 | DEI and gender research restrictions | 19,723 | 1.5% | 98.5% | 0.0% | leans oppose |
| 14 | Public communication restricted | 16,688 | 0.1% | 99.9% | 0.0% | leans oppose |
| 11 | Conference attendance pre-approval | 14,391 | 0.2% | 99.7% | 0.1% | leans oppose |
| 13 | Publication costs presumptively unallowable | 13,996 | 0.3% | 99.5% | 0.2% | leans oppose |
| 8 | Organizational affiliation disqualification | 11,381 | 0.5% | 99.5% | 0.0% | leans oppose |
| 20 | Waste, fraud, and abuse protections | 11,118 | 56.1% | 38.8% | 5.1% | **contested** |
| 12 | Professional membership restrictions | 6,365 | 0.4% | 99.6% | 0.1% | leans oppose |
| 15 | Issue advocacy prohibition | 6,363 | 3.3% | 96.6% | 0.1% | leans oppose |
| 18 | Nonprofit eligibility restrictions | 5,489 | 1.7% | 98.3% | 0.0% | leans oppose |
| 3 | "Gold standard science" undefined test | 3,926 | 3.4% | 96.4% | 0.3% | leans oppose |
| 7 | Domestic-first research framework | 2,087 | 2.7% | 96.8% | 0.5% | leans oppose |
| 10 | OMB direct binding authority | 1,727 | 1.2% | 98.7% | 0.1% | leans oppose |
| 17 | Funding opportunity posting exemptions | 1,316 | 1.4% | 98.5% | 0.1% | leans oppose |
| 9 | E-Verify mandate | 671 | 24.6% | 74.1% | 1.3% | **contested** |

Sources: [`per_topic_table_latest.csv`](../outputs/final_run/theme_summary/per_topic_table_latest.csv) (distinct texts) and [`per_topic_table_raw_20260918T141200Z.csv`](../outputs/final_run/theme_summary/per_topic_table_raw_20260918T141200Z.csv) (raw comments). "Contested" is the notebook's rule: at least 2 texts on each side and each side at least 10%.

![Topic frequency, raw vs. distinct](../outputs/final_run/figures/fig2_topic_freq_20260918T141200Z.png)

![Stance within each topic, raw vs. distinct](../outputs/final_run/figures/fig3_stance_by_topic_20260918T141200Z.png)

**Reading this**:

- **Topic 20's "contested" label is mostly a definitional artifact.** Of the distinct texts that support topic 20, 79% oppose the rule overall (4,893 of 6,195 in the text classifications). Commenters endorse the *goal* of fraud protection while rejecting the rule as the way to get it. A topic-level "support" here doesn't mean support for the rule's provision. Consider rewording topic 20's hypothesis in `codebook_hypotheses_v2.json` so its stance means the provision, as the other topics do.
- **Topic 9 (E-Verify) is the one substantively divided topic**, but it's rare (671 texts).
- **Topic 19's breadth problem from the post-deadline section is confirmed at scale.** It is the 3rd most-invoked topic (47,399 texts). That fits the concern that its v2 wording catches generic opposition to "OMB's rule" rather than a distinct argument about oversight.

### Other notebook outputs, not carried into the repo

- **Coordination signals (§9c)**: 19,995 comments (11.9%) have at least one signal: 19,086 are in an exact-duplicate cluster of 50 or more, and 3,197 are part of a sequential-ID burst. Near-duplicate (MinHash) detection **did not run** because `datasketch` wasn't installed in Betsy's environment. The per-text `coordination_signals.csv` wasn't included with the delivered files.
- **Review exports (§13)**: an xlsx and html listing all 141,434 texts, with 1,968 flagged as suspect (e.g. `unclear` on a text copied 50+ times, or rule-level stance contradicting every topic stance). Not included with the delivered files. Rerun §13 to regenerate them under `data/processed/final_run/review/`.
- **Subgroup argument contrast (§15)**: "Fightin' Words" log-odds terms, representative comments, and LLM-synthesized arguments for supporters vs. opponents on the top-5 topics. Not included with the delivered files.

### Known limitations

- **Fixed in v5 (next section).** "See attached" detection only matches comment text that *starts* with "see attach…". A comment with some webform text *and* a substantive attachment is classified on the webform text alone. The export has 8,624 comments with attachments, while only 4,517 are stubs. Attachments were downloaded for just 4,503 comments. Notably, **1,736 comments classified `unclear` have an attachment that was never downloaded**, mostly "Please see attached…" text (1,477 in the post-snapshot remainder, 682 from organizations). Widening the regex and re-running §5–§9 for these would recover most of them. See `data_update.md`.
- Attachments that are images or wpd/xlsx files weren't read (no OCR).
- The 10 duplicated Document IDs (see `DATA_DICTIONARY.md`) are still present in the final export. The notebook merges on `text_hash` first, which is safe, and uses `comment_id` only for the attachment join.
- No new hand-validation was done for this run. `R/07`/`R/08`'s validation sample was drawn from the 51k snapshot, so the 98.4% agreement with the earlier run is consistency, not accuracy.

## Final-docket re-run, corrected attachments: notebook v5 (2026-09-25)

This supersedes the v4 numbers in the section above wherever attachments matter, which means stance overall, by commenter type and by organization subtype. The v4 section stays as the record of that run. Plain-language summary: `data_update.md`, section 5.

### What changed from v4

Betsy Pleasants re-ran only the attachment step, in [`python/OMB-rule-stance-analysis_v5.ipynb`](../python/OMB-rule-stance-analysis_v5.ipynb). The comment-text classifications (`stance_classifications_openai.csv`, 141,434 texts) are identical to v4's, so no comment text was re-classified.

- **Which attachments are read**: every comment with an attachment file (`has_attachment`: 8,624 comments, 12,053 files), not just comments whose text starts with "see attached". 11 files failed (HTTP 403, 7 comments). Text was extracted from pdf/docx/txt/rtf only. Images, wpd and xlsx files were skipped, and there was no OCR. 10,881 files gave more than 50 characters, and 10,880 were classified, covering 8,065 comments. On the 4,384 comments both runs read, the attachment labels agree 99.7%.
- **How an attachment label is used**: it fills a blank text label (as in v4) **and replaces an `unclear` text label**, along with all topic labels. The longest attachment's label is kept, as before.
- **Coverage**: 161,646 stances from comment text + 4,384 from an attachment (blank text label) + 1,657 from an attachment (replacing `unclear`) + 187 unclassified = 167,874.
- **Paths**: per-text files are in `data/processed/final_run_v5/` (gitignored), and aggregates and figures in `outputs/final_run_v5/`. The notebook as delivered hard-coded an OpenAI key and local paths. Both were removed on 2026-09-30, and the notebook now reads the key from the environment or `.Renviron`, as v4 does.
- **Per-comment labels outside the notebook**: [`python/final_run_labels.py`](../python/final_run_labels.py) rebuilds them from the saved files for either run (`v4` or `v5`), with no API calls. It adds `stance_source` (`comment_text` / `attachment_fill` / `attachment_replaces_unclear` / `unclassified`) and `attachment_status`. It writes `data/processed/final_run_v5/comment_labels.csv`. Its v5 totals match the notebook's exactly. `final_run_posting_period.py` and `final_run_snapshot_vs_remainder.py` now use it and take `v4` or `v5` as an argument (default `v5`).

### Rule-level stance (v5)

| Stance | Raw comments (n=167,687) | Distinct texts (n=141,728) |
| --- | --- | --- |
| oppose | 157,725 (94.06%) | 136,482 (96.30%) |
| support | 5,603 (3.34%) | 1,459 (1.03%) |
| unclear | 3,374 (2.01%) | 3,090 (2.18%) |
| mixed | 985 (0.59%) | 697 (0.49%) |

Source: [`stance_summary_latest.csv`](../outputs/final_run_v5/stance_summary/stance_summary_latest.csv).

![Rule-level stance, raw vs. distinct (v5)](../outputs/final_run_v5/figures/fig1_rule_stance_20260925T222901Z.png)

Opposition rises 0.8 points and `unclear` falls by a third. Support is unchanged (3.34%), and the 3,801-copy pro-rule form letter is still 68% of it. **Agreement with the earlier run** on the original 51k comments rises to **98.89%** (49,453 / 50,006). Most of v4's oppose → unclear disagreements (511 → 291) were unread attachments.

### Stance by posting period (v5)

| Batch | n | oppose | support | unclear | mixed |
| --- | --- | --- | --- | --- | --- |
| Original 51k snapshot | 51,055 | 91.26% | 5.69% | 2.59% | 0.40% |
| 1,267 post-deadline batch | 1,267 | 96.37% | 1.26% | 2.05% | 0.32% |
| Posted after 2026-07-14 | 115,552 | 95.12% | 2.32% | 1.75% | 0.67% |

| Posted month | n | oppose | support | unclear | mixed |
| --- | --- | --- | --- | --- | --- |
| 2026-05 | 104 | 94.23% | 1.92% | 0.96% | 0.96% |
| 2026-06 | 44,032 | 90.57% | 6.35% | 2.66% | 0.37% |
| 2026-07 | 16,292 | 96.41% | 1.21% | 1.90% | 0.45% |
| 2026-08 | 107,446 | 94.97% | 2.43% | 1.76% | 0.70% |

Source: [`stance_by_posting_period.csv`](../outputs/final_run_v5/stance_summary/stance_by_posting_period.csv). Support by period is unchanged from v4, so the "who got posted later" explanation stands.

### Stance by commenter type and organization subtype (v5)

| Commenter type (R/00 rule) | n | oppose | support | mixed | unclear |
| --- | --- | --- | --- | --- | --- |
| individual | 123,688 | 93.63% | 4.19% | 0.25% | 1.93% |
| anonymous | 40,997 | 96.03% | 0.79% | 0.95% | 2.23% |
| organization | 3,002 | **84.68%** | 3.36% | **9.46%** | **2.50%** |

| Org subtype | n | oppose | support | mixed | unclear |
| --- | --- | --- | --- | --- | --- |
| institution | 1,917 | 84.61% | 3.70% | 9.23% | 2.45% |
| national | 875 | 84.91% | 2.97% | 9.49% | 2.63% |
| unknown | 210 | 84.29% | 1.90% | 11.43% | 2.38% |

Sources: [`stance_by_commenter_type_repo.csv`](../outputs/final_run_v5/stance_summary/stance_by_commenter_type_repo.csv) and [`stance_by_org_subtype_repo.csv`](../outputs/final_run_v5/stance_summary/stance_by_org_subtype_repo.csv), from `final_run_labels.py`. The notebook's own [`stance_by_commenter_type_20260925T222901Z.csv`](../outputs/final_run_v5/stance_summary/stance_by_commenter_type_20260925T222901Z.csv) uses its blank-name rule for "anonymous" (1,291 rows) and puts `anon*` names under individual. Its organization row is identical.

- **Organizations' `unclear` falls from 23.95% to 2.50%.** The v4 figure was unread attachments, so organizations are not unusually ambivalent. They oppose at 85%, against 94% for individuals. The gap is mostly `mixed` (9.5% vs. 0.3%), which hasn't been hand-checked.
- **The national-vs-institution gap disappears** (84.9% vs. 84.6% oppose). v4's gap (63.7% vs. 69.4%) came from national bodies' letters being more often unread. The subtype is still keyword-based and unreviewed (see the v4 caveats).
- **Organizations' topic emphasis sharpens.** In the comments posted after the snapshot, 67.7% of organization comments raise mid-award termination (topic 4), against 36.2% of individuals (v4: 48.5%). For organizations it now edges out topic 1 (58.1%). Source: [`topics_by_commenter_type.csv`](../outputs/final_run_v5/snapshot_vs_remainder/topics_by_commenter_type.csv).

### Theme × stance (v5)

Every topic's support and oppose shares are within one point of v4, except topic 9 (E-Verify): 839 invoking texts (671 in v4), with support falling from 24.6% to 20.4%. Topics 9 and 20 (55.3% support) are still the only "contested" topics, and the v4 reading of both still applies. Invocation counts rise 1–8% for most topics, and topics 10 and 7 rise most (+19% and +9%). Source: [`per_topic_table_latest.csv`](../outputs/final_run_v5/theme_summary/per_topic_table_latest.csv).

![Topic frequency (v5)](../outputs/final_run_v5/figures/fig2_topic_freq_20260925T222901Z.png)

![Stance within each topic (v5)](../outputs/final_run_v5/figures/fig3_stance_by_topic_20260925T222901Z.png)

### Known limitations (v5)

- **Scanned attachments are not read (no OCR, by decision on 2026-09-30).** 552 comments' attachments gave no extractable text: image-only PDFs, PNG/JPG scans, and WordPerfect files, all 0–46 characters. Another 7 comments' downloads failed with HTTP 403. Of these 559 comments, **79 stay `unclear`** (55 anonymous, 17 organizations, 7 individuals) and 124 stay unclassified. The other 356 keep their text label. Together that is 0.12% of comments, so no headline figure moves by more than about 0.1 point. The list is in [`unread_attachments.csv`](../outputs/final_run_v5/stance_summary/unread_attachments.csv).
- **Attachments override only `unclear` or missing text labels.** For the 2,024 comments whose text already says oppose, support or mixed and whose attachment was also classified, the attachment is ignored. Their topics raised only in the attachment are not counted. Re-tabulating those would need no API calls; it hasn't been done.
- The coordination-signal, review-export and subgroup-argument outputs (§9c, §13, §15) were not delivered with v5 either. The delivery held only earlier timestamped summary tables and figures besides the 2026-09-25 ones.
- The other v4 limitations still apply: no new hand-validation, unreviewed org subtypes, the 10 duplicated Document IDs, and topic 20's definitional artifact.
