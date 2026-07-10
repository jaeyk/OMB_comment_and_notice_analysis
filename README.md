# OMB-2026-0034 Public Comment Analysis

Analysis of public comments submitted on [regulations.gov](https://www.regulations.gov/document/OMB-2026-0034-0001) in response to OMB's proposed rewrite of the Uniform Guidance (2 CFR Part 200), formally titled *"Regulation for Federal Financial Assistance."*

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

## Data acquisition

**Primary raw data source: `data/raw/comments_raw.csv`** — the official regulations.gov bulk export (51,055 rows, one per comment, Title-Case columns), provided directly rather than pulled by the pipeline below. Field-by-field documentation and how it maps to the API schema the `R/` scripts target: [`docs/DATA_DICTIONARY.md`](docs/DATA_DICTIONARY.md). That doc also has real numbers on campaign/form-letter activity in this docket (13% of comments are exact-duplicate submissions; largest form letter appears 2,383 times) that are relevant to both tasks below.

Comments were *also* pulled via the [`regulationsdotgov`](https://github.com/judgelord/regulationsdotgov) R package ([docs](https://judgelord.github.io/regulationsdotgov/)), which wraps the regulations.gov API in a hierarchy mirroring the site's own structure (agency → docket → document → comments → comment detail), as an independent cross-check and because it's the tool of record for future re-pulls (e.g. catching comments filed after this CSV was generated, up to the 2026-07-13 deadline). **`R/03` (full comment-text fetch) does not currently work** — see the bug noted below and detailed in `docs/DATA_DICTIONARY.md`. `R/01`–`R/02` (document/comment-ID resolution) do work and were used to confirm the CSV's completeness (51,050 vs. 51,055 rows, consistent with the snapshot-time difference). The extraction pipeline is implemented in [`R/`](R/):

| Script | Does |
| --- | --- |
| `R/00_setup.R` | Shared config: loads the API key(s), package constants, output dirs. Sourced by every other script. |
| `R/01_get_document.R` | `get_document_details(id = "OMB-2026-0034-0001", ...)` → resolves the document's internal `objectId` (distinct from the human-readable document ID; `get_commentsOnId()` requires the former). |
| `R/02_get_comments.R` | `get_commentsOnId(objectId = ..., ...)` → comment metadata/IDs for the document. |
| `R/03_get_comment_details.R` | `get_comment_details(id = ..., ...)` per comment → full text (`comment` field), submitter metadata, attachment metadata. Batched, paced, and resumable — see notes below. **Not run by `run_pipeline.R`** (see below); kept for manual cross-checks/future fix attempts. |
| `R/04_prepare_analysis_dataset.R` | Reads `data/raw/comments_raw.csv` directly (not `R/03`'s output — see above), flags attachment-only (no webform text) and exact-duplicate-text comments, writes RDS + CSV to `data/processed/`. |
| `R/05_prepare_stance_input.R` | Reduces the Goal 1/2 input from one row per comment to one row per **distinct comment text**, so the classification step (below) doesn't re-score the same form letter thousands of times. |
| `R/run_pipeline.R` | Runs 01, 02, 04, 05 in order (03 is excluded — see above). |

**Setup**: copy `.Renviron.example` to `.Renviron`, add a key from `open.gsa.gov/api/regulationsgov` (`.Renviron` is gitignored), then `Rscript R/run_pipeline.R` from the repo root.

Notes from actually running this against the live API (regulations.gov's `DEMO_KEY`, low rate limit) and reading the package source, not just its docs:

- **No CRAN release.** Installed with `remotes::install_github("judgelord/regulationsdotgov@<commit-sha>")` pinned to a specific commit (currently `cc454774a4e0c45e9a5983d46da7c38fc764be90`), not `@main` — recorded in `R/00_setup.R` and written into the raw-data manifest so a pull is reproducible against the same package behavior.
- **`get_commentsOnId()` pagination is real and correct.** It loops internally, re-windowing by `lastModifiedDate` past the API's normal 500-record page cap, so `R/02` does not need to paginate manually.
- **`get_comment_details()`'s rate-limit retry is broken.** Confirmed by triggering a live 429: it references an undefined `api_key` variable in its retry branch, so a rate-limited call throws `object 'api_key' not found` instead of backing off — and because that error is swallowed by the function's own outer `tryCatch`, once you're rate-limited the rest of a batch fails almost instantly with no pause, silently dropping those comment ids. `R/01` and `R/03` work around this with their own retry/pacing (small batches, inter-batch sleep) and resumability (each comment is cached to its own file, so a rerun only fetches what's still missing) rather than trusting the package's internal retry.
- **`get_comment_details()` is also broken independent of rate limits, for essentially all real comments.** Its internal `extract_attrs()` calls `tidyr::nest()` unconditionally on a document-only attribute (`fileFormats`) that's `NULL` for ordinary comments, and `tidyr::nest(NULL)` throws rather than skipping. Found while pulling a 2-comment live sample for `docs/DATA_DICTIONARY.md`. This is why `data/raw/comments_raw.csv` (see above) is the primary data source rather than `R/03`'s output.
- **Attachment file download/text extraction is out of scope for this pipeline.** The CSV's `Attachment Files` column has URLs but not content; comments with no `Comment` text likely carry their substantive argument only in an attachment (1,712 of 51,055 rows have one) — treat that as a known gap, not a silent exclusion, until a follow-on attachment-processing step is added.

## Classification pipeline (Goal 1 / Goal 2)

Stance and theme classification (see Objectives below, and the methodology in [`docs/METHODS_NOTES.md`](docs/METHODS_NOTES.md)) is implemented as an R → Python → R handoff. There are two interchangeable Python classification backends (both read `R/05`'s output and produce output `R/06` can join back the same way); **OpenAI is primary**, the local NLI model is the secondary/fallback plan.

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

## Objectives

Three goals (brainstormed, open to revision):

### Goal 1 — Stance: support / opposed / mixed

Classify each public comment into one of three stance categories and report counts and proportions.

**Methodology, per Burnham (2024) — see [`docs/METHODS_NOTES.md`](docs/METHODS_NOTES.md):** stance and sentiment are distinct constructs (his running example: "So excited to see Trump out of the White House!" is negative stance, positive sentiment) — **do not use sentiment analysis (VADER, polarity dictionaries) as a stance classifier or proxy for one.** Instead, treat stance detection as entailment classification against explicit hypotheses (e.g. "the author supports OMB's proposed rewrite of the Uniform Guidance"). Recommended default: an NLI zero-shot classifier (e.g. DeBERTaV3 Large) — our comments are long-form and name the docket/rule directly, so context should generally be sufficient, unlike his short-document Twitter examples. Validate against multiple synonymous hypothesis phrasings (not just one) and a hand-labeled sample sized for a target confidence interval.

Open questions, now with a recommended resolution (still to confirm):

- **A fourth bucket for off-topic/unclassifiable comments?** The 3-category frame (support/opposed/mixed) has no home for spam or genuinely off-topic submissions (8 of 51,055 rows in `comments_raw.csv` have no comment text at all — see `docs/DATA_DICTIONARY.md`). **Recommended: exclude pre-classification with a documented count** — under the entailment framing these are comments that entail neither the support nor the oppose hypothesis, which is a distinct case from "mixed" (see below), not a variant of it.
- **"Mixed" needs a working definition before coding starts.** **Recommended: operationalize directly from entailment scores** rather than an impressionistic definition — a comment that entails *both* the support and oppose hypotheses (or scores ambiguously between them near the decision threshold) is "mixed." This is a byproduct of the two-hypothesis NLI setup rather than a separately hand-defined category.

Known complications (see `docs/DATA_DICTIONARY.md` for the actual numbers in this docket):

- **Mass-comment / form-letter campaigns.** ~13% of comments are exact-duplicate text; the largest single form letter (pro-rule) appears 2,383 times, the largest opposition form letter 358 times. Report both raw counts and deduplicated/campaign-adjusted counts.
- **Attachments vs. webform text.** 1,712 of 51,055 comments (3.4%) carry an attachment; 767 comments' entire webform text is "see attached file(s)." A stance pipeline that only reads the webform field will misclassify or lose these as empty/unclassifiable.
- **Non-individual commenters.** Institutional comments (universities, associations, agencies) may warrant being tracked separately from individual commenters — see Goal 3.

### Goal 2 — Content: topics/themes *within* each stance group

Rather than a single "primary arguments for and against" list, cross **theme × stance**: for each theme, how is it distributed across support/opposed/mixed, and does that vary — e.g., is a topic mentioned by both sides (disputed) or almost entirely by one side (one-sided)?

Starting taxonomy: the 19 key debate points from Elizabeth Ginexi's Substack summary ([full list in `docs/CODEBOOK.md`](docs/CODEBOOK.md)), each mapped to the specific 2 CFR 200 section it concerns.

Notes on using that codebook:

- It is a **secondary, opinionated summary** (framed critically of the rule), not the rule text itself — validate categories against the actual NPRM section text where precision matters.
- Code **(theme, stance) pairs per comment, multi-label** — a comment can invoke several themes, and the same theme can appear in a "support" and an "opposed" comment with opposite framing. This is what makes the theme × stance cross-tab meaningful rather than assuming each theme belongs to one side.
- Keep an "other/emergent theme" bucket for arguments outside the 19 (e.g., process objections like comment-period length) rather than forcing every comment into the existing frame.
- **Dedup before computing theme frequency**, per Carpenter et al. below — otherwise the 2,383-copy form letter's theme(s) will dominate the ranking and misrepresent how many *distinct* commenters actually raised each point.
- **Feeds back into Goal 1, not just Goal 2**: per `docs/METHODS_NOTES.md`'s Burnham section, the 19 points double as a per-topic hypothesis set for entailment-based stance classification. Whether a topic's stance *converges* (nearly everyone invoking it takes the same side) or *diverges* (invoked by both supporters and opponents) is this section's core output, but it's also a validity check on rule-level stance — a comment's aggregate topic-level stance should be consistent with its own rule-level label, and mismatches are worth flagging rather than discarding.

### Goal 3 — Descriptives for other metadata

Not stance- or theme-specific: characterize the comment population itself. `comments_raw.csv` already supports most of this without new data collection (see `docs/DATA_DICTIONARY.md` for exact column names):

- **Commenter type**: individual vs. organization vs. government entity, using `Organization Name` / `Government Agency` (populated vs. blank). Carpenter et al.'s Figures 2–3 go further and bucket organizational commenters into named types (bank, credit union, industry association, other company, other nonprofit) to see who participates — an analogous typology here (e.g., academic/research institution, scientific/professional association, advocacy/nonprofit, industry/company, government entity, individual) would need to be built from `Organization Name` text + light manual coding, since there's no external database to match against the way their wealth-data matching did.
- **Campaign share**: what fraction of volume comes from identified form-letter campaigns, how many distinct campaigns, and their size distribution (2,383 / 767 / 358 / 228 / 228 are the top five in this docket) — directly Carpenter et al.'s footnote-4 point that mass campaigns should be characterized as their own phenomenon, separate from organic individual commenting.
- **Attachment usage**: share of comments with an attachment; whether attachment-only comments differ systematically (by commenter type, stance where classifiable) from webform-text comments.
- **Comment length / sophistication**: Carpenter et al. score comment sophistication via technical-term and legal-citation counts (dictionary/regex-based, no ML). Directly reusable idea, swapping their finance/banking dictionary for a small federal-grants-administration term list (e.g., "indirect cost rate," "de minimis rate," "cooperative agreement," "period of performance," "single audit"). A citation-regex counting references to specific 2 CFR 200 section numbers is a nice double-use here: it's both a sophistication proxy *and* a fast, high-precision (if not exhaustive) signal for which Goal-2 theme a comment is discussing, since `docs/CODEBOOK.md` already maps each of the 19 themes to a specific section number — worth cross-checking against the full-text theme classification as a sanity check.
- **Geography / timing**: state/country distribution (`State/Province`, `Country`); submission volume over the comment period (`Posted Date`) — e.g., whether volume spikes near the 2026-07-13 deadline or clusters on specific days consistent with an organized push.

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
    comments_raw.csv             # PRIMARY DATA SOURCE -- official regulations.gov bulk export, provided directly
    document_<stamp>.rds         # regulationsdotgov cross-check pulls + manifests (gitignored, see .gitignore)
    object_id_current.rds
    comments_meta_<stamp>.rds
    manifest_comments_meta_<stamp>.json
    comment_details/<id>.rds     # not currently populated -- R/03 is broken, see Data acquisition above
  processed/                     # analysis-ready output (gitignored)
    comments_latest.rds/.csv           # R/04 output
    unique_texts_for_stance.csv        # R/05 output
    stance_classifications.csv         # python/classify_stance.py output (local NLI)
    stance_classifications_openai.csv  # python/classify_stance_openai.py output (LLM)
    comments_with_stance_<stamp>.rds/.csv  # R/06 output (full join)
  validation/                    # hand-coding sample + results (tracked, NOT gitignored -- small, documents validation)
    stance_validation_sample.csv       # R/07 output; human_stance/human_notes filled in by hand
    manifest.json                      # R/07's random seed + sampling parameters
    stance_validation_classifications.csv         # classify_stance.py run against the sample only
    stance_validation_classifications_openai.csv  # classify_stance_openai.py run against the sample only
    threshold_sweep.csv                # R/08 output (local NLI backend only)
docs/
  CODEBOOK.md                    # 19-point argument taxonomy (task 2 reference)
  DATA_DICTIONARY.md             # comments_raw.csv field-by-field, mapped to the API schema
  METHODS_NOTES.md               # Burnham (2024) + Carpenter et al. (2026) takeaways, applied to this project
R/                                # extraction + analysis-input pipeline (see Data acquisition / Classification pipeline above)
  00_setup.R … 08_validate_stance.R, run_pipeline.R
python/                           # stance/theme classification (Goal 1/2) -- see Classification pipeline above
  codebook_hypotheses.json       # support/oppose hypothesis text per codebook topic (local NLI backend)
  classify_stance.py             # local NLI backend
  classify_stance_openai.py      # OpenAI (in-context) backend -- alternative, see README above
  requirements.txt                # local NLI backend deps (transformers, torch)
  requirements-openai.txt         # OpenAI backend deps (openai)
misc/
  burnham 2024.pdf                     # "Stance detection: a practical guide..." -- see docs/METHODS_NOTES.md
  carpenter et al working paper.pdf   # "Inequality in Agency Rulemaking" -- see docs/METHODS_NOTES.md
outputs/                          # task 1/2 results, written by R/06
  stance_summary/
  theme_summary/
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
