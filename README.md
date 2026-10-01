# OMB-2026-0034 Public Comment Analysis

Analysis of public comments submitted on [regulations.gov](https://www.regulations.gov/document/OMB-2026-0034-0001) in response to OMB's proposed rewrite of the Uniform Guidance (2 CFR Part 200), formally titled *"Regulation for Federal Financial Assistance."*

## Authors

- **Jae Yeon Kim** — Assistant Professor, Department of Public Policy, UNC-Chapel Hill. **Technical point of contact for this repo** — reach out at <jaekim@unc.edu> with questions about the code, pipeline, or reproducing results.
- **Maria Folino Gallo** — Professor, Department of Epidemiology, UNC-Chapel Hill.
- **Betsy Pleasants** — Postdoctoral Associate, Carolina Population Center, UNC-Chapel Hill.

**On AI use**: we used AI assistance to build the data and analytic pipelines in this repo efficiently, but the code and results were checked manually, not taken as-is — e.g. reading through classification results directly, and making minor corrections using our own substantive/domain knowledge where the automated output missed something a subject-matter reader would catch.

## Docket context

| Field | Value |
| --- | --- |
| Docket | OMB-2026-0034 |
| Document | OMB-2026-0034-0001 |
| Published | Federal Register, 2026-05-29 |
| Comment deadline | 2026-07-13 |
| Proposed effective date | 2026-10-01 |
| Nature | Largest revision to the Uniform Guidance since its 2013 introduction; reclassifies OMB's government-wide guidance in 2 CFR Subtitle A from non-binding "guidance" to a binding regulation, and implements several 2025 executive orders (DEI restrictions, "gold standard science," international-collaboration limits, etc.) |

This is a live docket — the comment count grows until the 2026-07-13 deadline, so any analysis must record the **snapshot date** and comment count it was run against (see Reproducibility below).

> **Update (2026-09-23): the final docket export supersedes `comments_raw.csv` as the primary data source.** OMB kept posting comments long after the deadline. The final regulations.gov export (`data/raw/Public-comments_12Sept2026_FINAL.csv`, exported 2026-09-12) has **167,874 rows**, and a full re-run on it is now this project's headline analysis. See "Final-docket re-run" under Classification pipeline below. Everything that follows about `comments_raw.csv` (51,055 rows, 2026-07-09 snapshot) is kept as the record of the earlier snapshot analysis.

## Data acquisition

**Earlier primary raw data source: `data/raw/comments_raw.csv`** (superseded by the final export, see the update above) — the official regulations.gov bulk export (51,055 rows, one per comment, Title-Case columns), provided directly rather than pulled by the pipeline below. Field-by-field documentation and how it maps to the API schema the `R/` scripts target: [`docs/DATA_DICTIONARY.md`](docs/DATA_DICTIONARY.md). That doc also has real numbers on campaign/form-letter activity in this docket (13% of comments are exact-duplicate submissions; largest form letter appears 2,383 times) that are relevant to both tasks below.

Comments were *also* pulled via the [`regulationsdotgov`](https://github.com/judgelord/regulationsdotgov) R package ([docs](https://judgelord.github.io/regulationsdotgov/)), which wraps the regulations.gov API in a hierarchy mirroring the site's own structure (agency → docket → document → comments → comment detail), as an independent cross-check and because it's the tool of record for future re-pulls (e.g. catching comments filed after this CSV was generated, up to the 2026-07-13 deadline). **`R/03` (full comment-text fetch) does not currently work** — see the bug noted below and detailed in `docs/DATA_DICTIONARY.md`. `R/01`–`R/02` (document/comment-ID resolution) do work and were used to confirm the CSV's completeness (51,050 vs. 51,055 rows, consistent with the snapshot-time difference). The extraction pipeline is implemented in [`R/`](R/):

| Script | Does |
| --- | --- |
| `R/00_setup.R` | Shared config: loads the API key(s), package constants, output dirs. Sourced by every other script. |
| `R/01_get_document.R` | `get_document_details(id = "OMB-2026-0034-0001", ...)` → resolves the document's internal `objectId` (distinct from the human-readable document ID; `get_commentsOnId()` requires the former). |
| `R/02_get_comments.R` | `get_commentsOnId(objectId = ..., ...)` → comment metadata/IDs for the document. |
| `R/03_get_comment_details.R` | `get_comment_details(id = ..., ...)` per comment → full text (`comment` field), submitter metadata, attachment metadata. Batched, paced, and resumable — see notes below. **Not run by `run_pipeline.R`** (see below); kept for manual cross-checks/future fix attempts. |
| `R/04_prepare_analysis_dataset.R` | Reads `data/raw/comments_raw.csv` directly (not `R/03`'s output — see above), flags attachment-only (no webform text) and exact-duplicate-text comments, writes RDS + CSV to `data/processed/`. |
| `R/05_prepare_stance_input.R` | Reduces the Goal 1/2 input from one row per comment to one row per **distinct comment text**, so the classification step (below) doesn't re-score the same form letter thousands of times. |
| `R/09_check_data_scope.R` | Checks the CSV's scope against the *live* API (row count, id set, docket structure) — not part of `run_pipeline.R`, meant to be re-run manually before treating a snapshot as current. Produces Table 1 in [`docs/DATA_OVERVIEW.md`](docs/DATA_OVERVIEW.md). |
| `R/10_check_received_posted_gap.R` | Checks regulations.gov's "Comments Received" vs. "Comments Posted" gap for this docket against the three reasons regulations.gov itself gives for it. Produces Table 2 in [`docs/DATA_OVERVIEW.md`](docs/DATA_OVERVIEW.md). |
| `R/11_commenter_profile.R` | Goal 3 descriptive: classifies commenter type (individual/organization/anonymous) and cross-tabs it against attachment usage. Produces Table 3 in [`docs/DATA_OVERVIEW.md`](docs/DATA_OVERVIEW.md). |
| `R/12_length_and_citations.R` | Goal 3 descriptive: character count (effort proxy, per Wasow 2026) and citation-based sophistication (rule-section cites vs. other legal/procedural cites — adapted from Carpenter et al., see `docs/METHODS_NOTES.md`), by commenter type, raw and deduplicated. Produces Table 4 in [`docs/DATA_OVERVIEW.md`](docs/DATA_OVERVIEW.md). |
| `R/13_organization_types.R` | Goal 3 descriptive: classifies the 349 distinct organizational commenters into a 10-type taxonomy (`docs/CODEBOOK.md`'s Task 3 section, via `docs/organization_type_lookup.csv`) and cross-tabs against length/effort/citations. Produces Table 5 in [`docs/DATA_OVERVIEW.md`](docs/DATA_OVERVIEW.md) and the join-ready deliverable `data/processed/commenter_classification.csv` (comment_id, commenter_type, org_type — tracked in git despite living under `data/processed/`, see `.gitignore`). |
| `R/14_geographic_mentions.R` | Goal 3 descriptive: since the structured location columns are entirely blank (see below), checks whether individual comments mention a US state *by name in the comment text*, tallied by state and by Census region (`docs/state_region_lookup.csv`). Text-mention signal only, not confirmed residency. Produces Table 6 in [`docs/DATA_OVERVIEW.md`](docs/DATA_OVERVIEW.md). |
| `R/15_recode_classification_results.R` | Recodes Betsy Pleasants's classification run (`data/processed/classification_results.csv`, not tracked in git) per a post-hoc review — adds topic #20 and broadens topics #9/#19 (`docs/CODEBOOK.md`'s Recoding log), stance tied to each comment's own `rule_stance` rather than hardcoded. Writes `data/processed/classification_results_combined.csv` (original columns unchanged, recoded version in new `_recoded` columns alongside); see [`docs/CLASSIFICATION_RESULTS.md`](docs/CLASSIFICATION_RESULTS.md). |
| `R/16_join_recoded_classification.R` | Propagates the distinct-text classification (both original and recoded topics) onto every raw comment sharing that text, joins commenter/org type. Excludes the 10 duplicate-Document-ID comment_ids explicitly (see `docs/DATA_DICTIONARY.md`). Writes `data/processed/classification_joined_raw.csv` (not tracked in git). |
| `R/17_stance_topic_figures.R` | Builds the stance-by-commenter-type bar chart, the (original vs. recoded) topic-by-commenter-type heatmaps, and two more heatmaps split by each topic's own stance (oppose-only, support-only — the combined heatmap mostly just shows the oppose pattern since it dominates every group), plus their source tables. Tracked under `outputs/classification_results/` (small aggregates, unlike the large per-comment files upstream). See [`docs/CLASSIFICATION_RESULTS.md`](docs/CLASSIFICATION_RESULTS.md)'s Findings section. |
| `R/run_pipeline.R` | Runs 01, 02, 04, 05 in order (03 is excluded — see above; 09 through 17 are manual/on-demand checks, not part of the regular pipeline). |

**Setup**: copy `.Renviron.example` to `.Renviron`, add a key from `open.gsa.gov/api/regulationsgov` (`.Renviron` is gitignored), then `Rscript R/run_pipeline.R` from the repo root.

**Is the CSV still current, and what explains regulations.gov's much larger "Comments Received" count for this docket (~278k vs. ~51k posted)?** See [`docs/DATA_OVERVIEW.md`](docs/DATA_OVERVIEW.md) — as of the last check (2026-07-12), the CSV's scope exactly matches the live API (same row count, no new comments posted since the snapshot), and the received/posted gap is likely mostly agency withholding of mass-mail duplicates (one of three reasons regulations.gov's own [General FAQ](https://www.regulations.gov/faq?anchor=find) gives for such a gap), which is structurally invisible to this project (checked and ruled out/in against the other two candidate explanations).

Notes from actually running this against the live API (regulations.gov's `DEMO_KEY`, low rate limit) and reading the package source, not just its docs:

- **No CRAN release.** Installed with `remotes::install_github("judgelord/regulationsdotgov@<commit-sha>")` pinned to a specific commit (currently `cc454774a4e0c45e9a5983d46da7c38fc764be90`), not `@main` — recorded in `R/00_setup.R` and written into the raw-data manifest so a pull is reproducible against the same package behavior.
- **`get_commentsOnId()` pagination is real and correct.** It loops internally, re-windowing by `lastModifiedDate` past the API's normal 500-record page cap, so `R/02` does not need to paginate manually.
- **`get_comment_details()`'s rate-limit retry is broken.** Confirmed by triggering a live 429: it references an undefined `api_key` variable in its retry branch, so a rate-limited call throws `object 'api_key' not found` instead of backing off — and because that error is swallowed by the function's own outer `tryCatch`, once you're rate-limited the rest of a batch fails almost instantly with no pause, silently dropping those comment ids. `R/01` and `R/03` work around this with their own retry/pacing (small batches, inter-batch sleep) and resumability (each comment is cached to its own file, so a rerun only fetches what's still missing) rather than trusting the package's internal retry.
- **`get_comment_details()` is also broken independent of rate limits, for essentially all real comments.** Its internal `extract_attrs()` calls `tidyr::nest()` unconditionally on a document-only attribute (`fileFormats`) that's `NULL` for ordinary comments, and `tidyr::nest(NULL)` throws rather than skipping. Found while pulling a 2-comment live sample for `docs/DATA_DICTIONARY.md`. This is why `data/raw/comments_raw.csv` (see above) is the primary data source rather than `R/03`'s output.
- **Attachment file download/text extraction (`python/extract_attachments.py`, added 2026-07-13).** The CSV's `Attachment Files` column has URLs but not content; comments with no `Comment` text likely carry their substantive argument only in an attachment (1,712 of 51,055 rows have one) — a confirmed, not hypothetical, gap: a full manual read of all 53 organization comments classified `unclear` (`CLASSIFICATION_RESULTS.md`) found the large majority were pure "see attached" boilerplate with the real argument in an unextracted PDF. Two things verified empirically before writing this script, not assumed: (1) `downloads.regulations.gov` file URLs need no API key — the 403 a bare `curl`/`requests` call gets back is a CloudFront User-Agent block, not auth, and goes away with a normal browser User-Agent string; (2) `Attachment Files` frequently lists the same attachment twice under different extensions (e.g. `attachment_1.pdf,attachment_1.docx`), which the script dedupes by attachment number, preferring the format most likely to have a clean embedded text layer (docx/txt over pdf; images and rtf/wpd are skipped — no OCR). See "Attachment-informed reclassification" below for how this feeds back into stance labels.
- **10 `Document ID` values are duplicated across two entirely separate, complete comments** (`OMB-2026-0034-19395` through `-19404`) — two different people's real submissions sharing one id, not text corruption (confirmed by checking the raw CSV directly; an earlier diagnosis mistook this for concatenated text due to a `cat()` display artifact). Separately, one row (`OMB-2026-0034-1017`) genuinely does have spliced-together text within a single cell. `comment_id` is not a reliable unique key for the 10 duplicated values — see `docs/DATA_DICTIONARY.md`'s two "Known issue" sections for detail and how this project's scripts (e.g. `R/16_join_recoded_classification.R`) handle it (excluded explicitly from id-keyed joins, not guessed).

## Classification pipeline (Goal 1 / Goal 2)

Stance and theme classification (see Objectives below, and the methodology in [`docs/METHODS_NOTES.md`](docs/METHODS_NOTES.md)) is implemented as an R → Python → R handoff. There are two interchangeable Python classification backends (both read `R/05`'s output and produce output `R/06` can join back the same way); **OpenAI is primary**, the local NLI model is the secondary/fallback plan.

**Betsy Pleasants independently ran a full OpenAI classification** over this docket (~8 hours, ~$50, `gpt-5-mini` — see [`docs/CLASSIFICATION_RESULTS.md`](docs/CLASSIFICATION_RESULTS.md)) ahead of this repo's own pipeline finishing a full run. That doc covers the run's structure, a post-hoc recoding based on Maria Folino Gallo's review of the classification results (`R/15`–`R/17`, new topic #20 plus broadened topics #9/#19 — see `docs/CODEBOOK.md`'s Recoding log), the stance/theme findings (tables + figures in `outputs/classification_results/`), and the data-quality issues found along the way (duplicate Document IDs, the attachment-text gap). Treat it as a parallel, real analysis of this docket, not just a pipeline test.

### Primary: OpenAI (in-context classification)

`python/classify_stance_openai.py` — Burnham (2024)'s "in-context classification" approach (see `docs/METHODS_NOTES.md`): one structured-output API call per text, asking the model directly for rule-level stance plus which of the 19 codebook topics are discussed and their stance, returned as JSON validated against a schema (`response_format` with `json_schema`). Chosen as primary over the local model because the local NLI model's full-run time (~5+ days even on this machine's GPU, see below) was judged too slow for this project's timeline.

| Step | Does |
| --- | --- |
| `R/05_prepare_stance_input.R` | Writes `data/processed/unique_texts_for_stance.csv`, one row per distinct comment text (shared by both backends). |
| `python/classify_stance_openai.py` | One structured-output call per text (not 40 hypothesis checks) → `data/processed/stance_classifications_openai.csv`. Resumable; supports `--sample N`, `--max-workers` (concurrent requests, default 8), `--model` (default `gpt-5-mini`), and `--price-in-per-1m`/`--price-out-per-1m` for a live cost estimate after each run (check current pricing at platform.openai.com/pricing — not hardcoded, since it changes). |
| `R/06_join_and_summarize_stance.R` | Joins classifications back onto every comment sharing that text, writes the rule-level stance summary (raw and deduplicated) to `outputs/stance_summary/` and the theme × stance cross-tab (with a contested-vs-one-sided flag per topic) to `outputs/theme_summary/`. |

**Setup**: `pip install -r python/requirements-openai.txt`, then set `OPENAI_API_KEY` (env var or `.Renviron`, same convention as the regulations.gov key — see `.Renviron.example`). Run in order: `Rscript R/run_pipeline.R` (covers 05), then `python python/classify_stance_openai.py`, then `Rscript R/06_join_and_summarize_stance.R`.

Two things to weigh before treating its output as final:

- **Output has no probability columns** (`rule_support_prob`/`rule_oppose_prob`) — the model returns a discrete label directly, so there's nothing to threshold-calibrate. `R/08_validate_stance.R` auto-detects this and reports plain accuracy/MCC instead of a threshold sweep.
- **Reproducibility is weaker than a pinned local model** (Burnham's own caveat about in-context classification) — a proprietary model can't be archived the way an open checkpoint can. The script prints the exact model string, full system prompt, and run timestamp to stdout every run; copy that into a run log alongside any results you report.

### Secondary/fallback: local NLI model

`python/classify_stance.py` — a zero-shot NLI classifier (default: `MoritzLaurer/deberta-v3-large-zeroshot-v2.0`) tested against support/oppose entailment hypotheses for the rule overall and each of the 19 codebook topics (`python/codebook_hypotheses.json`), writing `data/processed/stance_classifications.csv` in the same shape `R/06` expects, plus `rule_support_prob`/`rule_oppose_prob` columns the OpenAI backend doesn't have. Useful as a free, fully-reproducible, no-API-key cross-check, or if the OpenAI approach becomes cost- or rate-limit-prohibitive at full scale.

**Setup**: `pip install -r python/requirements.txt` (first run downloads the model from Hugging Face — no API key needed). Supports `--sample N` and `--device` (`cpu`/`mps`/`cuda:0`) — see the script's own docstring for full CLI options.

Built first, before the OpenAI backend, so the two concrete lessons below came from it — but they generalize to any hypothesis-based or prompt-based classifier, so they're recorded here rather than discarded:

- **Hypothesis phrasing matters a lot in practice, not just in theory.** An early version of the rule-level hypothesis used compound phrasing ("...OMB's proposed rewrite of the Uniform Guidance (2 CFR Part 200), formally the 'Regulation for Federal Financial Assistance'") and scored a known, unambiguous pro-rule form letter at only 0.30 support probability (-> misclassified "unclear"). Simplifying to a short single-clause hypothesis ("OMB's proposed rule") raised that same score to 0.999. `python/codebook_hypotheses.json`'s descriptions are deliberately short/single-clause for this reason — see `docs/METHODS_NOTES.md`.
- **Runtime is a real constraint at this docket's scale.** Benchmarked on this machine: ~72s/text on CPU vs. ~10.5s/text on Apple Silicon GPU (`--device mps`), for a single forward pass across all 40 hypotheses. Even with MPS, a full run over ~44,227 unique texts is on the order of **5+ days** — the reason OpenAI is the primary backend above.

### Validating a classifier before trusting its output

Applies to either backend above.

| Step | Does |
| --- | --- |
| `R/07_draw_validation_sample.R` | Draws a hand-coding sample: every unique text shared by ≥50 comments ("high_leverage" tier — errors here are expensive, they're wrong for an entire duplicate group at once) plus a random sample of the rest sized to a 7% margin of error at 95% confidence (Burnham's rule of thumb). Writes `data/validation/stance_validation_sample.csv` with blank `human_stance`/`human_notes` columns and a `manifest.json` recording the random seed. |
| *(manual step)* | Hand-code `human_stance` for every row (`support`/`oppose`/`mixed`/`unclear`) — this has to be done by a person, not automated, or it isn't validation. |
| `python python/classify_stance_openai.py --input data/validation/stance_validation_sample.csv --output data/validation/stance_validation_classifications_openai.csv` (or `classify_stance.py`, writing to `..._classifications.csv`) | Classifies just the validation sample (fast — minutes, not days/full-cost). |
| `R/08_validate_stance.R [path/to/classifications.csv]` | Compares hand-coded labels against the classifier's output. With the local NLI backend's probability columns present, sweeps the entailment threshold and reports accuracy/MCC per threshold (writing `data/validation/threshold_sweep.csv`); with the OpenAI backend's discrete labels, reports accuracy/MCC directly with no sweep. Both report a per-tier breakdown. Auto-detects which classifications file exists if run with no argument (preferring the OpenAI path first, since it's primary — pass an explicit path to check the local-NLI output instead, or to compare both backends against the same hand-labels). |

### Attachment-informed reclassification (added 2026-07-13)

A targeted backfill, not a full re-run: of the 1,395 raw comments `classification_joined_raw.csv` (R/16's output) currently labels `rule_stance == "unclear"`, only 262 have an attachment — the rest have no attachment at all (either genuinely thin webform text, or a real classifier miss/no-position comment per `docs/CLASSIFICATION_RESULTS.md`'s manual read), so attachment extraction can't help them and isn't expected to.

| Step | Does |
| --- | --- |
| `python/extract_attachments.py --scope unclear` | Downloads and extracts text from the attachment(s) on each of those 262 comments → `data/processed/attachment_text.csv`. Dedupes same-file-multiple-formats, prefers docx/txt over pdf, skips images/rtf/wpd (no OCR), flags empty extraction (e.g. a scanned-image PDF) distinctly from a genuine download/parse error. `--scope all` processes every attachment-bearing comment (1,712) instead, if ever needed for a different purpose. |
| `python/classify_stance_attachments.py` | Combines webform text (if any) + extracted attachment text and reclassifies through the *same* prompt/schema/model as `classify_stance_openai.py` (imported directly, not reimplemented) → `data/processed/attachment_reclassification.csv`. |
| `R/18_join_attachment_reclassification.R` | Joins the new labels onto `classification_joined_raw.csv` → `data/processed/classification_joined_with_attachments.csv`. Keeps `rule_stance_original` and `rule_stance_attachment` side by side (nothing overwritten), adds `rule_stance_final` (attachment label where available, else original) and prints a before → after flip breakdown. |
| `R/19_finalize_attachment_topics.R` | Completes the topic-level (Goal 2) side R/18 left undone: packs the reclassification's per-topic output into `topics_invoked`, then re-applies R/15's exact topic-20/9/19 phrase-matching rules (copied verbatim, not reimplemented) so `topics_invoked_recoded` stays on the same scheme as the rest of the corpus → `data/processed/classification_joined_final.csv`, a drop-in replacement (same column shape) for `R/17`'s input. |

**Setup**: `pip install -r python/requirements-attachments.txt` (adds `requests`, `pdfplumber`, `python-docx` on top of the OpenAI backend's requirements). Verified empirically (2026-07-13): `downloads.regulations.gov` needs no API key, just a normal browser User-Agent (the bare 403 is a CloudFront bot block, not auth). Once R/19 has run, `R/17_stance_topic_figures.R` automatically picks up `classification_joined_final.csv` instead of the pre-attachment file — rerun it to refresh the figures/tables under `outputs/classification_results/`.

### Post-comment-period update: comments received after the 2026-07-13 deadline (added 2026-07-14)

`comments_raw.csv` (above) is a snapshot taken 2026-07-09, before the docket's 2026-07-13 comment deadline. Re-checking the live docket via the API on 2026-07-14 found it had grown to 52,322 comments — **1,267 new comments**, mostly posted in the final rush before the deadline, not yet in `comments_raw.csv` or any of the classification results above. Rather than re-pulling/overwriting the provided snapshot, this batch was fetched and classified as a separate, additive side-pipeline — nothing above this section was rerun or changed.

| Step | Does |
| --- | --- |
| `R/20_fetch_new_comments.R` | Diffs the live docket's comment-id list against `comments_raw.csv`, fetches each new id directly via the API (bypassing `get_comment_details()`'s known bug above), and writes `data/raw/comments_new_<timestamp>.csv` in the exact same schema as `comments_raw.csv` — kept as a separate file, not appended into it. |
| `R/21_prepare_new_comments_for_stance.R` | Scoped copy of `R/04`+`R/05`'s text_hash/dedup logic, run against just the new-comments file → `data/processed/unique_texts_for_stance_new.csv` (1,267 new comments → 969 unique texts). |
| `python/classify_stance_openai_v2.py` | Classifies those 969 unique texts using `python/codebook_hypotheses_v2.json` — the same 19-topic list, but topic 19 broadened to the general "OMB oversight" concern and a new topic 20 ("waste, fraud, and abuse protections") defined natively in the prompt, rather than via `R/15`'s post-hoc regex recode (see `docs/CODEBOOK.md`'s Recoding log for why those two changes existed in the first place). ~$1.63, `gpt-5-mini`. |
| `R/22_join_new_comments_classification.R` | Joins the classifications back onto all 1,267 new comments and compares against the existing corpus's `classification_joined_final.csv` — results below. |
| `R/23_combined_topic_heatmaps.R` | Rebuilds R/17's topic × commenter-type heatmap over the combined (original + new) corpus, for a direct visual consistency check against the original-only heatmaps — see `docs/CLASSIFICATION_RESULTS.md` for the figures and cell-by-cell diff. |

**Rule-level stance, raw comment basis** ([`new_comments_v2_stance_comparison.csv`](outputs/classification_results/new_comments_v2_stance_comparison.csv)):

| Stance | Original (n=50,022) | New batch only (n=1,267) | Combined (n=51,289) |
| --- | --- | --- | --- |
| oppose | 91.63% | 92.50% | 91.65% |
| support | 5.77% | 1.34% | 5.66% |
| unclear | 2.30% | 5.92% | 2.39% |
| mixed | 0.30% | 0.24% | 0.29% |

**Reading this**: the combined picture barely moves — the new batch is only ~2.5% of the total, so it can't shift the headline numbers much. But the new batch's *own* composition looks different from the rest of the corpus: support is more than 4x lower (1.34% vs. 5.77%) and unclear is more than 2.5x higher (5.92% vs. 2.30%). Plausible read: the dominant pro-rule form letter (2,383 copies) was likely submitted earlier in the comment period as an organized push, while the final-days rush skews toward individually-written, less-organized opposition — consistent with, though not proof of, the higher `unclear` rate.

**Topic 19/20 invocation rate** ([`new_comments_v2_topic19_20_comparison.csv`](outputs/classification_results/new_comments_v2_topic19_20_comparison.csv)):

| Topic | Original (recoded, n=50,022) | New batch (v2 native, n=1,267) |
| --- | --- | --- |
| Topic 19 (OMB oversight) | 10.70% | 41.36% |
| Topic 20 (waste, fraud, abuse) | 5.47% | 4.89% |

**Topic 20 is a clean, comparable read** — the two methods (old regex recode, new native prompt definition) land within a point of each other. **Topic 19 is not** — the 4x jump is almost certainly a methodology artifact, not a real change in what commenters discuss: the original number comes from a narrow literal-phrase regex match, while the new number comes from the v2 script's much broader description ("OMB gaining greater oversight, authority, or control over federal grant-making and recipients generally") being judged directly by the model. Spot-checking the new batch: only 9 of the 524 topic-19-invoked comments also invoke topic 10 ("OMB direct binding authority"), and reading several topic-19-only examples shows fairly generic opposition to "OMB's proposed rule" without a distinct oversight-specific argument. **Open question, not resolved**: topic 19's v2 description may be too broad to be a meaningfully distinct category (almost any comment opposing an OMB-issued rule can be read as touching "OMB gaining more control") — worth tightening `codebook_hypotheses_v2.json`'s topic 19 wording before treating its rate as comparable across runs.

**Combined topic × commenter-type heatmaps** (`R/23_combined_topic_heatmaps.R`, see `docs/CLASSIFICATION_RESULTS.md` for the figures): rebuilding the full topic-invocation heatmap over all 51,289 comments (original + new) and diffing it cell-by-cell against the original-only version shows the pattern is consistent — max shift 1.82 percentage points across all 60 (topic × commenter-type) cells, mean absolute shift 0.30pp, none shifting by ≥2pp. Adding the post-deadline batch doesn't change which topics dominate for which commenter type.

### Final-docket re-run (167,874 comments, added 2026-09-23)

Betsy Pleasants re-ran the full classification on the **final regulations.gov export** (`data/raw/Public-comments_12Sept2026_FINAL.csv`, exported 2026-09-12). It has 167,874 rows: 167,872 public submissions plus 2 supporting-material documents, posted 2026-05-29 through 2026-08-17. It is a strict superset of both earlier inputs: every id in `comments_raw.csv` and in the 1,267-comment post-deadline batch is in it. About 107k comments were posted in August, after the deadline, as OMB worked through its posting backlog (see `docs/DATA_OVERVIEW.md`'s Table 2 update).

The run is a single notebook, [`python/OMB-rule-stance-analysis_v4.ipynb`](python/OMB-rule-stance-analysis_v4.ipynb), rather than the R → Python → R handoff above. It uses the same method (`gpt-5-mini`, structured output, one call per distinct text) with `python/codebook_hypotheses_v2.json`'s 20 topics. It also downloads and classifies the attachments of every "see attached" comment (4,384 comments recovered, up from the 262 `unclear`-only backfill above), and it adds a national-vs-institution organization split, coordination signals, and a supporters-vs-opponents argument contrast. Full write-up: the "Final-docket re-run" section of [`docs/CLASSIFICATION_RESULTS.md`](docs/CLASSIFICATION_RESULTS.md).

**Corrected attachments (v5, added 2026-09-30).** v4 read attachments only for comments whose text *starts* with "see attached", so 1,736 "Please see attached…" comments were left `unclear`. Betsy's [`python/OMB-rule-stance-analysis_v5.ipynb`](python/OMB-rule-stance-analysis_v5.ipynb) re-ran only the attachment step. It reads the attachments of every comment that has one, and lets an attachment's label replace an `unclear` text label. The comment-text classifications are identical to v4's. **v5 is the headline run.** Its main effect is on organizations: 84.7% oppose and 2.5% unclear, against 67.2% and 24.0% in v4. 79 comments whose attachments are scans stay `unclear`, because we decided not to OCR them. Details: the v5 section of `docs/CLASSIFICATION_RESULTS.md` and section 5 of [`data_update.md`](data_update.md).

| Stance | Raw comments (n=167,687 classified) | Distinct texts (n=141,728) |
| --- | --- | --- |
| oppose | 94.06% | 96.30% |
| support | 3.34% | 1.03% |
| unclear | 2.01% | 2.18% |
| mixed | 0.59% | 0.49% |

Sources (v5): [`stance_summary_latest.csv`](outputs/final_run_v5/stance_summary/stance_summary_latest.csv) and [`per_topic_table_latest.csv`](outputs/final_run_v5/theme_summary/per_topic_table_latest.csv). The v4 equivalents are under `outputs/final_run/`.

**Reading this**:

- **The new run replicates the old one.** On the original 51k comments, the two runs agree on 98.89% of rule-level labels (49,453 / 50,006; 98.43% in v4). Most disagreements are oppose → unclear (291).
- **Support fell from ~5.7% to 3.3% because of who was posted later, not because of reclassification.** The original 51k still show 5.69% support under the new run. The ~115k comments posted after 2026-07-14 show 2.32% ([`stance_by_posting_period.csv`](outputs/final_run_v5/stance_summary/stance_by_posting_period.csv), from `python/final_run_posting_period.py`).
- **Support is mostly one form letter.** The single largest form letter (pro-rule, 3,801 copies) accounts for 68% of all support labels. On the distinct-text basis, support is 1%.
- **On topics**: 18 of 20 topics are ≥96% oppose. Only two meet the notebook's "contested" rule (both sides ≥10%): topic 9 (E-Verify, 20% support) and topic 20 (waste, fraud, and abuse protections, 55% support). Topic 20's split is mostly a definitional artifact. 79% of the texts supporting it oppose the rule overall: commenters endorse anti-fraud *goals* while rejecting the rule.

**Replicating**: bring your own OpenAI API key. None is distributed with this repo, and the notebook prompts for one if `OPENAI_API_KEY` isn't set in the environment or `.Renviron`. A full run costs API money (~141k + ~11k calls); set `SAMPLE` for a test first. Also `pip install datasketch`: without it, §9c silently skips near-duplicate detection, as happened in the delivered run. Put the export at `data/raw/Public-comments_12Sept2026_FINAL.csv` and run the notebook top to bottom from `python/`. Classification cells are resumable. Large per-text outputs go to `data/processed/final_run_v5/` (gitignored), and aggregate tables and figures go to `outputs/final_run_v5/` (tracked); v4 uses `final_run/`. Afterwards, `python python/final_run_labels.py` rebuilds per-comment labels, and the two `final_run_*.py` scripts rebuild the posting-period and snapshot-vs-remainder tables (pass `v4` for the v4 run).

## Objectives

Three goals:

### Goal 1 — Stance: support / opposed / mixed / unclear

Classify each public comment into one of these stance categories and report counts and proportions. (Originally scoped as 3 categories at planning time — see "Open questions" below for why `unclear` was added as an explicit 4th once the pipeline was actually built, not folded into `mixed` or excluded.)

**Methodology, per Burnham (2024) — see [`docs/METHODS_NOTES.md`](docs/METHODS_NOTES.md):** stance and sentiment are distinct constructs (his running example: "So excited to see Trump out of the White House!" is negative stance, positive sentiment) — **do not use sentiment analysis (VADER, polarity dictionaries) as a stance classifier or proxy for one.** Instead, treat stance detection as entailment classification against explicit hypotheses (e.g. "the author supports OMB's proposed rewrite of the Uniform Guidance"). Recommended default: an NLI zero-shot classifier (e.g. DeBERTaV3 Large) — our comments are long-form and name the docket/rule directly, so context should generally be sufficient, unlike his short-document Twitter examples. Validate against multiple synonymous hypothesis phrasings (not just one) and a hand-labeled sample sized for a target confidence interval.

Open questions from early planning, both resolved once the pipeline was actually built (kept here for the history, not because they're still open):

- **A fourth bucket for off-topic/unclassifiable comments?** **Resolved as `unclear`** — a 4th category, not a pre-classification exclusion as originally proposed here. Both backends produce `support`/`oppose`/`mixed`/`unclear`; see the exact definition each backend uses below.
- **"Mixed" needs a working definition before coding starts.** **Resolved, but differently per backend** — not a single answer. `classify_stance.py` (local NLI, secondary) operationalizes it from entailment scores as originally proposed here (entails both hypotheses, or scores ambiguously between them). `classify_stance_openai.py` (OpenAI, **primary** — the backend that produced this project's actual results) doesn't use scores at all; it asks the model directly for a discrete label against an explicit one-line definition per category, written into its system prompt. **Exact definitions actually used**, verbatim from that prompt:

  ```text
  support: the author supports the rule (or the specific topic).
  oppose: the author opposes the rule (or the specific topic).
  mixed: the author expresses both support and opposition.
  unclear: (rule-level only) the comment does not express a clear position -- e.g. purely procedural text, or no substantive content.
  ```

  See `docs/METHODS_NOTES.md`'s Burnham section and `docs/CLASSIFICATION_RESULTS.md`'s Run details for more on why the two backends' definitions differ mechanically while answering the same question.

Known complications (see `docs/DATA_DICTIONARY.md` for the actual numbers in this docket):

- **Mass-comment / form-letter campaigns.** ~13% of comments are exact-duplicate text; the largest single form letter (pro-rule) appears 2,383 times, the largest opposition form letter 358 times. Report both raw counts and deduplicated/campaign-adjusted counts.
- **Attachments vs. webform text.** 1,712 of 51,055 comments (3.4%) carry an attachment; 767 comments' entire webform text is "see attached file(s)." A stance pipeline that only reads the webform field will misclassify or lose these as empty/unclassifiable.
- **Non-individual commenters.** Institutional comments (universities, associations, agencies) may warrant being tracked separately from individual commenters — see Goal 3.

### Goal 2 — Content: topics/themes *within* each stance group

Rather than a single "primary arguments for and against" list, cross **theme × stance**: for each theme, how is it distributed across support/opposed/mixed, and does that vary — e.g., is a topic mentioned by both sides (disputed) or almost entirely by one side (one-sided)?

Starting taxonomy: the 19 key debate points from Elizabeth Ginexi's ["Summary of Key Changes in OMB's Proposed..."](https://elizabethginexi.substack.com/p/summary-of-key-changes-in-ombs-proposed) Substack post ([full list in `docs/CODEBOOK.md`](docs/CODEBOOK.md)), each mapped to the specific 2 CFR 200 section it concerns.

Notes on using that codebook:

- It is a **secondary, opinionated summary** (framed critically of the rule), not the rule text itself — validate categories against the actual NPRM section text where precision matters.
- Code **(theme, stance) pairs per comment, multi-label** — a comment can invoke several themes, and the same theme can appear in a "support" and an "opposed" comment with opposite framing. This is what makes the theme × stance cross-tab meaningful rather than assuming each theme belongs to one side.
- Keep an "other/emergent theme" bucket for arguments outside the 19 (e.g., process objections like comment-period length) rather than forcing every comment into the existing frame.
- **Dedup before computing theme frequency**, per Carpenter et al. below — otherwise the 2,383-copy form letter's theme(s) will dominate the ranking and misrepresent how many *distinct* commenters actually raised each point.
- **Feeds back into Goal 1, not just Goal 2**: per `docs/METHODS_NOTES.md`'s Burnham section, the 19 points double as a per-topic hypothesis set for entailment-based stance classification. Whether a topic's stance *converges* (nearly everyone invoking it takes the same side) or *diverges* (invoked by both supporters and opponents) is this section's core output, but it's also a validity check on rule-level stance — a comment's aggregate topic-level stance should be consistent with its own rule-level label, and mismatches are worth flagging rather than discarding.

### Goal 3 — Descriptives for other metadata

Not stance- or theme-specific: characterize the comment population itself. `comments_raw.csv` already supports most of this without new data collection (see `docs/DATA_DICTIONARY.md` for exact column names):

- **Commenter type — done.** Individual vs. organization vs. anonymous, using `Organization Name`/`First Name`/`Last Name` (`Government Agency` is populated in 0 rows for this docket, so there's no government bucket to report — see `docs/DATA_OVERVIEW.md`'s Table 3). Organizational commenters are further typed into a 10-category taxonomy (professional/scientific society, university, research institute, disease/patient advocacy, industry/trade association, government/quasi-government, company/consultancy, general nonprofit, coalition/joint letter, unclear/other) by reading all 349 distinct organization names directly — see `docs/CODEBOOK.md`'s Task 3 section and Table 5. Carpenter et al.'s analogous approach (Figures 2–3: bank/credit union/industry association/etc.) uses external wealth-database matching that doesn't apply here; this docket's organizations skew scientific-society/disease-advocacy, not finance, so the categories themselves differ from theirs too.
- **Campaign share**: what fraction of volume comes from identified form-letter campaigns, how many distinct campaigns, and their size distribution (2,383 / 767 / 358 / 228 / 228 are the top five in this docket) — directly Carpenter et al.'s footnote-4 point that mass campaigns should be characterized as their own phenomenon, separate from organic individual commenting. Not yet built as its own table.
- **Attachment usage — done.** Share of comments with an attachment, cross-tabbed by commenter type (`docs/DATA_OVERVIEW.md`'s Table 3) and by organization type (Table 5) — the latter turned out to be essential context, not just a side note: attachment-heavy org types (e.g. professional societies, 85.5% attached) have their real argument in an unextracted PDF, which materially confounds any length/effort comparison across groups (see Table 5's reading notes and `docs/METHODS_NOTES.md`'s Wasow section).
- **Comment length / sophistication — done, but not via Carpenter et al.'s exact method.** Length (as an effort proxy) follows Wasow (2026) instead: character count, deskewed via inverse hyperbolic sine and normalized to a 0–1 "effort score" — see `docs/METHODS_NOTES.md`'s Wasow section. Sophistication keeps Carpenter et al.'s citation-counting idea but swaps their finance/banking dictionary (doesn't apply to a grants rule) for citation regex only, split into rule-specific (2 CFR 200.xxx section cites) and other legal/procedural cites (U.S.C., CFR outside Part 200, Executive Orders, Federal Register) — the rule-specific category doubles as a fast, high-precision (if not exhaustive) signal for which Goal-2 theme a comment discusses, since `docs/CODEBOOK.md` already maps each of the 19 themes to a section number. See `docs/DATA_OVERVIEW.md`'s Tables 4–5.
- **Geography — not possible from structured data, partially recoverable from comment text.** `City`, `State/Province`, `Zip/Postal Code`, and `Country` are entirely blank for all 51,055 rows in this docket's export (verified directly, not a parsing artifact), so there's no submitted-location field. Instead, `docs/DATA_OVERVIEW.md`'s Table 6 checks whether individual comments *mention* a US state by name in the text (5.0% do) and tallies by state/Census region — a text-mention signal only, not confirmed residency (a comment mentioning "California" may be discussing California's universities, not claiming to live there).
- **Timing**: submission volume over the comment period (`Posted Date`) — e.g., whether volume spikes near the 2026-07-13 deadline or clusters on specific days consistent with an organized push. Not yet built as its own table.

Full writeup of what's transferable from Carpenter et al. and what isn't (e.g., their text-reuse "lobbying success" measure needs a final rule that doesn't exist yet): [`docs/METHODS_NOTES.md`](docs/METHODS_NOTES.md).

## Reproducibility requirements

- **Data snapshot**: record the retrieval date/time and total comment count at retrieval for every run. Since the docket is open until 2026-07-13, results are only meaningful pinned to a snapshot.
- **Raw data provenance**: keep a manifest of what was pulled (docket/document ID, objectId, query parameters, `regulationsdotgov` commit SHA used, retrieved comment count vs. docket-reported total) even if raw comment text itself is excluded from version control (size/PII considerations).
- **Environment pinning**: pin dependency versions — `renv.lock` for the R environment (including the pinned `regulationsdotgov` commit SHA) — so the pipeline is re-runnable. *(Not yet generated — run `renv::init()` / `renv::snapshot()` once the analysis-side R dependencies are finalized, so the lockfile captures everything in one pass rather than being re-snapshotted repeatedly.)*
- **Deterministic classification**: if using an LLM or ML model for stance/theme classification, record model name + version, prompt/instructions, temperature/seed, and run date — classification behavior can drift across model versions.
- **Validation sample**: manually review and hand-code a random sample of comments to report agreement/accuracy against the automated stance and theme classifications, rather than reporting automated output unvalidated.
- **Exclusion criteria**: document any comments dropped (duplicates, spam, off-topic, empty) and how many, so reported totals are auditable.

## Repo layout

```text
data/
  raw/
    Public-comments_12Sept2026_FINAL.csv  # PRIMARY DATA SOURCE (since 2026-09-23) -- final regulations.gov export, 167,874 rows
    attachments_final/           # attachments of every "see attached" comment in the final export (v4 notebook, §5)
    attachments_final_v5/        # attachments of every comment with one (v5 notebook, §5; not delivered, re-download to rerun)
    comments_raw.csv             # earlier primary source -- 2026-07-09 snapshot export, 51,055 rows
    document_<stamp>.rds         # regulationsdotgov cross-check pulls + manifests (gitignored, see .gitignore)
    object_id_current.rds
    comments_meta_<stamp>.rds
    manifest_comments_meta_<stamp>.json
    comment_details/<id>.rds     # not currently populated -- R/03 is broken, see Data acquisition above
    comments_new_<stamp>.csv     # R/20 output -- comments posted after the comments_raw.csv snapshot, same schema, NOT merged in
    comments_raw_pre_<date>_backup.csv  # timestamped backup taken before appending anything into comments_raw.csv
  processed/                     # analysis-ready output (gitignored)
    comments_latest.rds/.csv           # R/04 output
    unique_texts_for_stance.csv        # R/05 output
    stance_classifications.csv         # python/classify_stance.py output (local NLI)
    stance_classifications_openai.csv  # python/classify_stance_openai.py output (LLM)
    comments_with_stance_<stamp>.rds/.csv  # R/06 output (full join)
    length_and_citations.csv           # R/12 output (per-comment values backing Table 4's summary)
    commenter_classification.csv       # R/13 output (comment_id, commenter_type, org_type -- TRACKED in git, see .gitignore)
    new_comments_latest.rds/.csv           # R/21 output -- R/04's logic scoped to just the post-deadline batch
    unique_texts_for_stance_new.csv        # R/21 output -- R/05's logic scoped to just the post-deadline batch
    stance_classifications_openai_v2_new.csv  # python/classify_stance_openai_v2.py output, new batch only
    new_comments_with_stance_v2.rds/.csv   # R/22 output (full join, new batch only)
    final_run/                             # v4 notebook's per-text files: unique_texts_for_stance, stance_classifications_openai,
                                           #   attachment_{manifest,texts,classifications,download_failures}, review/, coordination_signals
    final_run_v5/                          # v5 notebook's per-text files (same names; comment-text files identical to v4's)
                                           #   + comment_labels.csv (python/final_run_labels.py: per-comment stance + stance_source)
  validation/                    # hand-coding sample + results (tracked, NOT gitignored -- small, documents validation)
    stance_validation_sample.csv       # R/07 output; human_stance/human_notes filled in by hand
    manifest.json                      # R/07's random seed + sampling parameters
    stance_validation_classifications.csv         # classify_stance.py run against the sample only
    stance_validation_classifications_openai.csv  # classify_stance_openai.py run against the sample only
    threshold_sweep.csv                # R/08 output (local NLI backend only)
docs/
  CODEBOOK.md                    # 19-point argument taxonomy (task 2) + organization type taxonomy (task 3 reference)
  DATA_DICTIONARY.md             # comments_raw.csv field-by-field, mapped to the API schema
  METHODS_NOTES.md               # Burnham (2024) + Carpenter et al. (2026) + Wasow (2026) takeaways, applied to this project
  DATA_OVERVIEW.md               # raw data explainer + Table 1 (scope) / Table 2 (received-vs-posted gap) / Table 3 (commenter type x attachment) / Table 4 (length + citations) / Table 5 (org type x length/effort) / Table 6 (geographic mentions), generated by R/09-R/14
  data_scope_table.csv           # R/09 output (Table 1 source)
  received_posted_gap_table.csv  # R/10 output (Table 2 source)
  duplicate_comments_sample.csv  # R/10 output (per-comment duplicateComments sample backing Table 2)
  commenter_attachment_crosstab.csv  # R/11 output (Table 3 source)
  length_citation_table.csv      # R/12 output (Table 4 source)
  organization_type_lookup.csv   # hand-classified reference: all 349 distinct organization names -> org_type (task 3 codebook)
  org_type_length_table.csv      # R/13 output (Table 5 source)
  state_region_lookup.csv        # US Census Bureau state -> 4-region reference (Northeast/Midwest/South/West)
  geographic_mentions_by_state.csv   # R/14 output (Table 6 source)
  geographic_mentions_by_region.csv  # R/14 output (Table 6 source)
R/                                # extraction + analysis-input pipeline (see Data acquisition / Classification pipeline above)
  00_setup.R … 19_finalize_attachment_topics.R, run_pipeline.R
  20_fetch_new_comments.R          # fetches comments posted after the comments_raw.csv snapshot, via the API directly
  21_prepare_new_comments_for_stance.R  # R/04+R/05's logic, scoped to just that new batch
  22_join_new_comments_classification.R # joins v2 classifications back onto the new batch, compares vs. the original corpus
python/                           # stance/theme classification (Goal 1/2) -- see Classification pipeline above
  codebook_hypotheses.json       # support/oppose hypothesis text per codebook topic (local NLI backend); 19 topics, original scheme
  codebook_hypotheses_v2.json    # topic 19 broadened + new topic 20 defined directly in-prompt, see docs/CODEBOOK.md's Recoding log
  classify_stance.py             # local NLI backend
  classify_stance_openai.py      # OpenAI (in-context) backend -- alternative, see README above
  classify_stance_openai_v2.py   # same as above, pointed at codebook_hypotheses_v2.json -- used for the post-deadline batch
  OMB-rule-stance-analysis_v4.ipynb  # Betsy Pleasants's final-docket re-run (167,874 comments), end to end -- bring your own API key
  OMB-rule-stance-analysis_v5.ipynb  # v4 with the attachment step fixed (reads every attachment; replaces `unclear`) -- headline run
  final_run_labels.py            # per-comment labels for the v4 or v5 run + stance_source; shared by the two scripts below (no API calls)
  final_run_posting_period.py    # stance by posting month/batch + agreement with the earlier run (no API calls; arg v4|v5)
  final_run_snapshot_vs_remainder.py  # 51k snapshot vs. later-posted comments, same classifications (see data_update.md; arg v4|v5)
  requirements.txt                # local NLI backend deps (transformers, torch)
  requirements-openai.txt         # OpenAI backend deps (openai)
misc/
  burnham 2024.pdf                     # "Stance detection: a practical guide..." -- see docs/METHODS_NOTES.md
  carpenter et al working paper.pdf   # "Inequality in Agency Rulemaking" -- see docs/METHODS_NOTES.md
  wasow 2026.pdf                       # "Text as Behavior" -- see docs/METHODS_NOTES.md
outputs/                          # task 1/2 results, written by R/06
  stance_summary/
  theme_summary/
  classification_results/         # R/17 output -- tables + figures from Betsy Pleasants's classification run (docs/CLASSIFICATION_RESULTS.md)
    stance_by_commenter_type.csv
    topic_by_commenter_type_original.csv
    topic_by_commenter_type_recoded.csv
    topic_by_commenter_type_recoded_oppose.csv   # topic invocation rate, oppose-stance invocations only
    topic_by_commenter_type_recoded_support.csv  # topic invocation rate, support-stance invocations only
    new_comments_v2_stance_comparison.csv        # R/22 output -- original vs. new-batch vs. combined rule_stance
    new_comments_v2_topic19_20_comparison.csv    # R/22 output -- topic 19/20 invocation rate, original vs. new batch
    figures/
      stance_by_commenter_type.png
      topic_by_commenter_type_original.png
      topic_by_commenter_type_recoded.png
      topic_by_commenter_type_recoded_oppose.png
      topic_by_commenter_type_recoded_support.png
  final_run/                      # final-docket re-run (v4 notebook) -- see docs/CLASSIFICATION_RESULTS.md
    stance_summary/               # rule stance (raw + distinct), by commenter type, by org subtype, by posting period
    theme_summary/                # per-topic stance tables, distinct-text and raw bases
    figures/                      # fig1 rule stance, fig2 topic frequency, fig3 stance within topic
    snapshot_vs_remainder/        # python/final_run_snapshot_vs_remainder.py output
  final_run_v5/                   # same layout for the v5 notebook (corrected attachments) -- the headline numbers
                                  #   stance_summary/ also has final_run_labels.py's *_repo.csv tables, stance_source.csv, unread_attachments.csv
data_update.md / data_update.pdf   # plain-language summary of the final-docket re-run (v4 -> v5), for collaborators
.Renviron.example                 # template for API key env vars (actual .Renviron gitignored)
.gitignore                        # excludes .Renviron and data/{raw,processed} contents
renv.lock                         # not yet generated — pinned R package versions, incl. regulationsdotgov commit SHA
README.md
```

## Deliverables

1. **Stance summary** (Goal 1): counts and proportions support / opposed / mixed, reported both raw and deduplicated, with methodology notes on campaign handling and how edge cases (empty text, off-topic) were resolved.
2. **Theme × stance summary** (Goal 2): prevalence of each of the 19 codebook themes broken out by stance, plus emergent themes not captured by the codebook, with representative quotes/citations back to comment IDs. Flag which themes are contested (appear on both sides) vs. one-sided.
3. **Descriptive profile** (Goal 3): commenter-type breakdown, campaign share, attachment usage, comment length/sophistication, geography, and submission timing over the comment period.
4. Snapshot metadata (retrieval date, comment count, exclusions) accompanying all three.

## Miscellaneous analyses

Side analyses not scoped to this docket, kept in [`misc_analysis/`](misc_analysis/) rather than `R/`/`python/` so they don't get mistaken for part of the OMB-2026-0034 pipeline above.

- **[`docs/RULE_DISTRIBUTION.md`](docs/RULE_DISTRIBUTION.md)** — site-wide (all agencies) distribution of posted comment counts across every `Proposed Rule`/`Rule` with a closed comment period, at both a 3-month and 12-month window, via `misc_analysis/rule_comment_distribution.py`. Write-up lives in `docs/` (with the rest of this repo's methodology docs) while the script/data stay in `misc_analysis/`, unlinked from the OMB-2026-0034 pipeline. Confirms the same "Comments Received is unavailable via the API" limitation documented in this project's own `docs/DATA_OVERVIEW.md` Table 2 generalizes to every rule, not just this docket's — only posted counts are obtainable. Also documents two real bugs found and fixed while building it: a server-side "closed comment period" date filter that has a boundary flaw (caught by rerunning the OMB-2026-0034 sanity check a day later), and a resume/retry bug that silently baked in rate-limit failures as "done." Reproducible: `pip install -r misc_analysis/requirements.txt && python misc_analysis/rule_comment_distribution.py --months 3` (or `--months 12`); each run writes a `_manifest.json` recording the exact date range/params alongside the CSV, and reruns are resumable/idempotent. `api.data.gov`'s 1,000-requests/hour limit means the 12-month pull needs 1-2 reruns spaced a few minutes apart to fully complete.

## Documentation reference

Everything under [`docs/`](docs/), plus the top-level `data_update.md`, in the order a new reader would generally want to encounter them — from raw-data provenance, to methodology, to actual results:

- **[`docs/DATA_DICTIONARY.md`](docs/DATA_DICTIONARY.md)** — what `data/raw/comments_raw.csv` actually is: field-by-field mapping from its Title-Case columns to the regulations.gov API schema the `R/` pipeline otherwise targets, plus the two data-quality issues found by inspecting it directly (10 duplicated `Document ID` values covering two unrelated real comments each, and one genuinely spliced-text row) and the reasoning for using the CSV over `R/03`'s (currently broken) live API pull. Also covers the final export (`Public-comments_12Sept2026_FINAL.csv`) and the file schemas of the v4/v5 notebook runs, including `comment_labels.csv`.
- **[`docs/DATA_OVERVIEW.md`](docs/DATA_OVERVIEW.md)** — the one-stop explainer tying the raw data to the Goal 1/2 classification output, structured as a sequence of numbered tables: scope verification against the live API (Table 1), the "Comments Received" vs. "Comments Posted" gap and which of regulations.gov's own explanations for it actually hold up here (Table 2), commenter-type × attachment usage (Table 3), comment length/citation-based sophistication (Table 4), the same broken out by organization type (Table 5), and text-based geographic mentions (Table 6). The most-referenced doc for "what do we actually know about this dataset."
- **[`docs/CODEBOOK.md`](docs/CODEBOOK.md)** — the 19-point (now 20, see its Recoding log) topic taxonomy used for Goal 2, sourced from Elizabeth Ginexi's ["Summary of Key Changes in OMB's Proposed..."](https://elizabethginexi.substack.com/p/summary-of-key-changes-in-ombs-proposed) Substack post — a secondary, opposition-framed summary of the docket (explicitly flagged as such, not treated as ground truth), each point mapped to the specific 2 CFR 200 section it concerns. Also documents the 10-category organization-type taxonomy used in Table 5/3.
- **[`docs/METHODS_NOTES.md`](docs/METHODS_NOTES.md)** — how three external reference papers (kept in `misc/`) map onto this project's specific design choices: Burnham (2024) for why stance is treated as entailment classification rather than sentiment analysis (Goal 1), Carpenter et al. (2026) for dedup/campaign-handling and comment-sophistication measurement (Goal 3, and the dedup convention shared with Goal 2), and Wasow (2026) for using character count (not word count) as an effort proxy. The "why this design decision, not some other one" doc.
- **[`docs/CLASSIFICATION_RESULTS.md`](docs/CLASSIFICATION_RESULTS.md)** — the record of the actual classification run that produced this project's real Goal 1/2 results: run details (model, exact category definitions used in the system prompt), file structure, a post-hoc recoding based on Maria Folino Gallo's review, the later attachment-informed reclassification of `unclear` comments, and data-quality issues found while working with the output (duplicated ids, in-cell text corruption). It continues with the 1,267-comment post-deadline batch and the final-docket re-runs on all 167,874 comments: v4, then v5 with corrected attachments, which is the headline run. The doc to check for "what do these numbers actually mean and how were they produced."
- **[`data_update.md`](data_update.md)** ([PDF](data_update.pdf)) — plain-language summary of the final-docket re-run for collaborators: how the ~117k comments posted after the 51k snapshot differ from it, which earlier findings hold, and the attachment problem in v4 and its fix in v5 (section 5), including the scanned attachments left unread. Start here for the current headline numbers; `docs/CLASSIFICATION_RESULTS.md` has the full tables.
- **[`docs/RULE_DISTRIBUTION.md`](docs/RULE_DISTRIBUTION.md)** — see "Miscellaneous analyses" above; not part of the OMB-2026-0034 analysis, kept here because docs for a script live with the rest of this project's docs by convention.
