# Methods notes: source papers applied to this project

Three reference papers in `misc/`, each mapped to a different part of this
project: Burnham (2024) to Goal 1 (stance), Carpenter et al. (2026) to
Goal 3 (commenter descriptives) and the dedup logic shared with Goal 2, and
Wasow (2026) to Goal 3's length-as-effort measure specifically (Table 4 in
`DATA_OVERVIEW.md`).

## Wasow (2026), "Text as Behavior"

Source: `misc/wasow 2026.pdf` (*Political Analysis*, doi:10.1017/pan.2026.10041).
A methods paper arguing that simple text metadata — character counts,
nonresponse, response time — should be treated as **behavior** (a costly,
effortful action), not mined for content the way sentiment/topic analysis
does. Directly targets the length side of Table 4 (character count as an
effort proxy); Carpenter et al. remains the source for the citation side.

**Core argument**: writing is cognitively, affectively, and temporally
"costly" for the person doing it — so *how much* someone writes is itself
a meaningful signal of engagement/effort, independent of what they say.
Because respondents are typically unaware metadata like length is being
measured (unlike content, which people can consciously shape for social
desirability), Wasow calls this "metric opacity" — length is harder to
game than what the text actually says.

**Application to Table 4 (`R/12_length_and_citations.R`)**:

- **Character count, not word/term count.** Wasow specifically argues for
  this: "each keystroke or character is the most granular measure of
  exertion expended by a subject... counting terms necessarily discard[s]
  information when word lengths differ across terms" (e.g. "jobs" vs.
  "unemployment" are both one word, very different effort). `R/12` uses
  `char_count` (`nchar()` on the webform `Comment` text) for this reason,
  not a word count.
- **Blank/zero-length responses are informative, not missing.** His
  character-count transform is built to handle zero gracefully (see
  below) rather than treating it as a data gap. This maps loosely onto
  our own `has_text == FALSE` comments (8 rows, entirely blank) and the
  767 "see attached file(s)" rows — under Wasow's framing these are a
  meaningful behavioral signal (minimal webform effort), not just
  exclusions, though our case differs from his survey-nonresponse setting
  since these commenters likely did put effort into an attachment instead.
- **Attachments are a real, confirmed blind spot for this measure here —
  not just at the zero/blank extreme, but generally.** Wasow's ANES/
  Afrobarometer surveys fully capture each response's text; this pipeline
  does not extract attachment text at all (see README's Data acquisition
  section), so `char_count`/`effort_score` only measure the *webform*
  portion of a submission's effort. This isn't hypothetical: Table 5 in
  `DATA_OVERVIEW.md` shows organization types with high attachment rates
  (professional_scientific_society, 85.5% attached) have implausibly low
  median `char_count` (66 characters) next to low-attachment types like
  company_or_consultancy (18.8% attached, 1,578 median characters) — the
  actual argument is very likely in the unmeasured PDF, not absent. Read
  any `char_count`/`effort_score` comparison across groups (commenter
  type, org type, or otherwise) alongside their attachment rate (Table 3's
  `has_attachment`), not on its own — a low score can mean "wrote little"
  or "wrote it in the attachment instead," and this pipeline cannot
  currently tell those apart.
- **Full 3-step transform applied**: (1) count raw characters
  (`char_count`), (2) deskew via inverse hyperbolic sine, `asinh(char_count)`
  (`ihs_char_count`; handles zero gracefully, unlike `log`), (3) normalize
  by dividing by the max observed (`effort_score`, 0–1 scale). Step 3 is
  adapted: Wasow normalizes within *survey mode* (e.g. face-to-face vs.
  web, which impose different response-length ceilings) — this corpus has
  no equivalent discrete mode (every comment is the same regulations.gov
  webform), so normalization uses the single overall max instead of a
  per-mode one, i.e. treating the whole corpus as one mode rather than
  skipping the step. `R/12` reports both the raw `char_count` (more
  interpretable) and `effort_score` (less sensitive to a handful of very
  long comments) side by side, not just one — see Table 4's own reading
  notes for a concrete case where they tell different stories (organization
  comments' raw mean length is pulled up by a few very long ones, but the
  deskewed effort-score gap vs. individuals/anonymous is much smaller than
  the raw character-count gap implies).

**Not directly applicable here**: Wasow's other two contributions —
*informative nonresponse* (treating a blank survey answer as a codeable
"no") and cross-language/cross-mode validation — are built for closed
prompt-response survey designs, not open-ended rulemaking comments where
everyone chose to submit something. The core length-as-effort logic is
what transfers, not the full survey-methods apparatus around it.

## Burnham (2024), "Stance detection: a practical guide to classifying political beliefs in text"

Source: `misc/burnham 2024.pdf` (*Political Science Research and Methods*
13:611–628). A methods paper on how to do stance detection correctly, not a
substantive study of any docket. Directly targets Goal 1.

**Core argument: stance and sentiment are different constructs, and
conflating them is a real source of measurement error.** Definitions used
throughout (Section 1.1):

- **Stance**: how an individual would answer a proposition.
- **Sentiment**: positive or negative emotional valence.

His example: "So excited to see Trump out of the White House!" is a
*negative* stance toward Trump expressed with *positive* sentiment. Sentiment
tools (VADER, dictionary-based polarity, etc.) measure emotional valence, not
agreement/disagreement with a proposition — using them as a stance proxy
answers a different question than the one we're asking.

**Application to Goal 1:**

- **Do not use sentiment analysis (VADER, polarity dictionaries, etc.) as a
  stance classifier or a proxy for it.** If a sentiment/emotion measure is
  wanted at all, it should be reported as a separate, clearly-labeled
  variable, not substituted for the support/oppose/mixed classification.
- **Stance detection = entailment classification** (Section 1.2): does the
  comment text entail a hypothesis like *"the author supports OMB's proposed
  rewrite of the Uniform Guidance"*? This forces us to write down the
  proposition explicitly rather than inferring stance impressionistically.
  Concretely, this means defining separate hypotheses to test per comment,
  e.g.:
  - H_support: "The author of this text supports OMB's proposed rewrite of
    the Uniform Guidance (2 CFR Part 200)."
  - H_oppose: "The author of this text opposes OMB's proposed rewrite of the
    Uniform Guidance (2 CFR Part 200)."
- **This gives a principled operational definition for "mixed"** — one of
  the README's open questions. Rather than guessing at what "mixed" means,
  operationalize it directly from the two-hypothesis entailment scores: a
  comment that entails *both* H_support and H_oppose (or scores ambiguously
  between them, e.g. both near the decision threshold) is "mixed." Comments
  that entail neither (no stance expressed, e.g. purely procedural or
  off-topic text) are the separate not-classifiable bucket the README also
  asks about — this is a different case from "mixed" and should stay a
  distinct category, not be folded in.
  **This score-based definition applies to `classify_stance.py` (the local
  NLI backend) specifically — it's not how the actually-used primary
  backend works.** `classify_stance_openai.py` doesn't compute an entailment
  score at all; it asks the model directly for a discrete label against an
  explicit one-line definition per category (support/oppose/mixed/unclear),
  written into its system prompt. Both designs answer README's "mixed"
  open question, just via different mechanisms — see
  `docs/CLASSIFICATION_RESULTS.md`'s Run details section for the exact
  definitions actually used to produce this project's real results.
- **Context sufficiency should be less of a problem for us than for his
  Twitter examples.** His ambiguity cases arise from short documents that
  don't name the target (e.g., a tweet about Trump that never says "Trump").
  Our comments are long-form submissions to a named docket about a named
  rule, so most should contain enough context for a classifier to work from
  the text alone — worth spot-checking on a sample rather than assuming.
- **Model choice (Section 2.2, Fig. 1 decision tree)**: when documents aren't
  missing necessary context (our likely case), an **NLI (natural language
  inference) zero-shot classifier** (he recommends DeBERTaV3 Large) is the
  suggested default — no labeled training data required, cheap and fast on a
  single GPU, and high reproducibility since the exact model can be
  archived/pinned. Supervised classifiers need ~1,000–2,000 labeled examples
  per class (Section 3.1) — a real option if we build a validation-sample
  labeling effort large enough, but more upfront cost. In-context/LLM
  classifiers (GPT-4 etc.) score highest in his benchmarks but are the least
  reproducible (proprietary, can't archive the exact model) and cost scales
  badly at our volume — his test set cost $12.52 to classify 2,135 short
  documents with the cheapest setup; extrapolating to 51,055 longer comments
  would be substantially more, on the order of what he estimates for
  1M tweets (~$6,260).
- **Hypothesis-wording robustness**: don't validate against a single
  hypothesis phrasing. He tested 9 synonymous phrasings of a support
  hypothesis and reports the range (MCC 0.62–0.66) alongside the average —
  do the same here before trusting a single wording's output.
  **Confirmed empirically while building this pipeline** (`python/classify_stance.py`
  scaffolding, 2026-07-09): the known 2,383-copy pro-rule form letter scored
  support_prob 0.30 (-> misclassified "unclear") under a compound rule-level
  hypothesis ("...OMB's proposed rewrite of the Uniform Guidance (2 CFR Part
  200), formally the 'Regulation for Federal Financial Assistance'") but
  0.999 under a short single-clause hypothesis ("OMB's proposed rule") on
  the exact same text with everything else held constant. Same pattern
  expected in the 19 topic hypotheses -- `python/codebook_hypotheses.json`'s
  `description` fields were rewritten short/single-clause for this reason,
  not just for readability.
- **Validation**: label a random sample sized for a target confidence
  interval (his rule of thumb: 5–10% margin of error at 95% confidence,
  achievable in a few hours of manual coding) — consistent with, and more
  concrete than, the README's existing "Validation sample" requirement.

**Extension specific to this project — use the 19-point codebook as the
hypothesis set, not just a single rule-level hypothesis.** Burnham's own
examples use one hypothesis per document ("supports Trump" / "supports the
proposition"), but `docs/CODEBOOK.md`'s 19 debate points (sourced from
Elizabeth Ginexi's ["Summary of Key Changes in OMB's Proposed..."](https://elizabethginexi.substack.com/p/summary-of-key-changes-in-ombs-proposed)
Substack post) give us a natural
per-topic hypothesis set instead of (or in addition to) a single
rule-level support/oppose hypothesis — e.g. "the author supports restricting
international research collaboration (§200.220)" alongside the generic
"the author supports OMB's proposed rewrite" hypothesis. This matters for
both goals at once, not just Goal 2:

- It **is** Goal 2's theme × stance cross-tab — coding (topic, stance) pairs
  per the codebook's own "Using this codebook" notes directly produces the
  contested-vs-one-sided measure the README already asks for (does a topic's
  stance *converge* — nearly everyone who invokes it takes the same side —
  or *diverge* — invoked by both supporters and opponents with opposite
  framing).
- It also **strengthens and cross-validates overall stance (Goal 1)**: a
  comment's rule-level stance should be consistent with (an aggregate of)
  its topic-level stances where topics are invoked, so the two goals aren't
  independent classification passes — topic-level convergence/divergence is
  both the Goal 2 output and a validity check on the Goal 1 labels, and
  disagreements between the two are worth flagging (e.g. a comment whose
  rule-level stance is "support" but which only invokes topics with
  opposing framing).

## Carpenter, Dagonel, Judge-Lord, Kenny, Libgober, Rashin, Waggoner & Yackee, "Inequality in Agency Rulemaking" (2026)

Source: `misc/carpenter et al working paper.pdf`. Studies 264,709 public
comments on Dodd-Frank rulemaking across 7 financial regulators, testing
whether wealthier organizations participate more and lobby more successfully.
Not about this docket, but directly relevant methodologically — one of the
co-authors (Devin Judge-Lord) also wrote the `regulationsdotgov` package
we're using, which is presumably why it ended up in this project's `misc/`.

What's applicable here and how, mapped to the three current project goals
(stance / theme-within-stance / other-metadata descriptives — see README):

## 1. Separate campaign/form comments from the comments that matter for theme analysis (Goal 2)

The paper's footnote 4: they exclude individual-submitted form comments from
their org-level analysis entirely, because prior research (Judge-Lord's own
2021 dissertation) establishes that "form comments are almost always part of
a larger 'campaign' orchestrated by an organization, and that the
organizations that mobilize mass comment campaigns also submit technical
comments on the same rules." Their data *keep* those technical/organizing
comments — they just don't double-count the thousands of identical form
copies as independent data points when the unit of analysis is "did this
organization succeed at lobbying."

**Application:** this directly validates the dedup approach already built
into `R/04_prepare_analysis_dataset.R` (`is_exact_duplicate` flagging) and
confirmed empirically in `docs/DATA_DICTIONARY.md` (2,383-copy pro-rule
form letter, 358/228/228-copy opposition form letters). The implication for
Goal 2 specifically: when computing "how common is theme X," count
**unique texts**, not raw comments, or a single form letter's theme(s) will
swamp the frequency ranking of every other theme. Goal 1 (raw stance tally)
is the opposite case — there, the raw count *is* the thing being measured
(that's what "51,055 comments, X% opposed" means), so don't dedup there;
report both raw and deduplicated counts side by side, as already noted in
the README. Goal 3 (descriptives) should report campaign share as its own
number rather than silently folding it into either the raw or deduplicated
view — see point 3 below.

## 2. Dictionary-based "sophistication" scoring — adaptable, optional enrichment

Section 3.4: they measure comment sophistication two ways, both simple
dictionary/regex counts summed across all attachments in a submission:
- **Technical terms**: count matches against the Oxford Dictionary of Finance
  and Banking (5,260 terms).
- **Legal citations**: regex count of cites to the U.S. Code, Supreme Court/
  appellate/district cases, the CFR, and the Federal Register.

No ML, fully reproducible, and it's a real predictor in their models (Table
2: +10 technical terms → +1 word reused in the final rule; each legal
citation → +14 words).

**Application:** not one of our two stated goals, but a cheap, transparent
enrichment worth considering if we want to distinguish "who is making which
argument" (e.g., cross-tabulate the 19-point codebook against a
sophistication score to see whether institutional/expert comments cluster on
different arguments than individual/lay comments). Would need a
domain-appropriate dictionary swap — the Oxford finance/banking dictionary
doesn't apply here; the equivalent for this docket would be a small list of
federal-grants-administration terms (e.g., "indirect cost rate," "de minimis
rate," "cooperative agreement," "period of performance," "single audit,"
"F&A costs") plus a citation regex for 2 CFR 200 sections / executive orders
/ U.S.C. cites. Low priority relative to the two stated goals — flagging as
an optional follow-on, not a recommendation to build now.

## 3. Organization vs. individual commenter distinction, operationalized simply

The paper's org-matching pipeline (custom TF-IDF + Jaccard token matching
against 6 external wealth databases, hand-validated for 30,000+ comments) is
overkill for us — we don't need to link commenters to external wealth data.
But it reinforces a distinction already flagged in the README's "Known
complications" (institutional vs. individual commenters warrant separate
tracking): the CSV already gives us this for free via the `Organization
Name` / `Government Agency` columns (populated vs. blank), no matching
algorithm required. Cheap to add as a `commenter_type` flag in
`R/04`/its CSV-based replacement.

## 4. Text-reuse-into-final-rule as a "lobbying success" measure — not usable yet, but worth banking for later

Section 3.5: they measure whether an organization's specific language shows
up in the agency's *final* rule, via 10-word n-gram overlap between comment
text and (final rule text minus proposed rule text) — i.e., which phrases
are new in the final rule and also present in a given comment.

**Not applicable now** — OMB-2026-0034 is still a proposed rule (comment
period closes 2026-07-13); there is no final rule text yet to compare
against. Worth documenting as a **future extension**: if/when OMB issues a
final rule, this same technique could measure which of the 19 codebook
arguments actually shaped the final regulatory text, turning this from a
comment-analysis project into an actual influence-and-outcome study.

## 5. General rigor practices worth carrying over

- **Validate the automated measure against hand-coded cases**, not just in
  aggregate — their Appendix I is entirely qualitative case studies of the
  highest-scoring comments, checking that the quantitative measure's top
  hits are plausible on inspection. Directly matches the "Validation sample"
  requirement already in the README; the paper is a concrete example of what
  that validation write-up should look like (spot-check the extremes, not
  just a random sample).
- **Report simple descriptive comparisons (Welch t-tests, distribution
  plots) before/alongside any modeling** — most of the paper's core findings
  are conveyed through Figure 5-style paired density plots and t-tests, with
  regression as confirmation, not as the primary evidence. Suggests leading
  the eventual write-up with clear descriptive stance/theme breakdowns
  rather than jumping straight to a model.
- **State thresholds and decisions explicitly** (their match-score threshold,
  which comments count as "individual" vs. "organization," how ties are
  broken) so the pipeline is auditable — consistent with this repo's existing
  Reproducibility requirements section in the README.
