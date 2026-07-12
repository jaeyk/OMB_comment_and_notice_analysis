# Goal 3 descriptive: comment length (character count, a proxy for effort
# per Wasow 2026 -- see docs/METHODS_NOTES.md) and citation-based
# sophistication -- adapted from Carpenter et al.'s comment-sophistication
# measure (see docs/METHODS_NOTES.md), but swapping their Oxford
# Finance/Banking dictionary (doesn't apply to a grants-admin rule) for
# citation counting only, split into two categories per this project's
# specific interest.
#
# Length is measured in CHARACTERS, not words, per Wasow's own argument for
# why: "each keystroke or character is the most granular measure of
# exertion expended by a subject... counting terms necessarily discard[s]
# information when word lengths differ across terms" (e.g. "jobs" vs.
# "unemployment" are both one word, very different effort). Not yet
# applying his IHS-transform/normalization step -- this reports raw
# character counts and their medians/means, which is simpler to read but
# more sensitive to unusually long comments than a transformed measure
# would be.
#
#   rule_citation_count: cites to this rule itself -- either a specific 2
#     CFR 200.xxx section number (directly maps to docs/CODEBOOK.md's 19
#     topics, each tagged with a section) or a general "2 CFR (Part) 200"
#     mention without a section number.
#   other_legal_citation_count: cites to things OTHER than this rule --
#     other CFR titles/parts (e.g. a different Title 2 part, or a wholly
#     different title), U.S.C. sections, Executive Orders, or the Federal
#     Register. Signals broader legal/procedural fluency, not just
#     familiarity with this one rule.
#
# Regex patterns were calibrated against real matches in comments_raw.csv
# (not written blind) -- e.g. "2 CFR Part 200" is excluded from
# other_legal_citation_count specifically (title 2 AND part 200), not all
# of Title 2, so a cite to a *different* Title 2 CFR part (a different
# agency's grants rule) still counts as an "other" citation.
#
# Unlike Carpenter et al., counts are NOT summed across attachments (this
# pipeline doesn't extract attachment text -- see README) and are reported
# as both a raw count and a per-10,000-characters rate, since raw counts
# conflate length and citation density (their own measure doesn't
# normalize by length; ours does too, alongside the raw count, since our
# comments vary far more in length than theirs).
#
# Produces Table 4 in docs/DATA_OVERVIEW.md, on both a raw (all comments)
# and distinct-text (deduplicated) basis -- same raw/dedup convention as
# the rest of this project (see docs/METHODS_NOTES.md's Carpenter section).

source("R/00_setup.R")
library(readr)
library(stringr)

comments_path <- file.path(PROCESSED_DIR, "comments_latest.rds")
if (!file.exists(comments_path)) stop("Expected ", comments_path, " -- run R/04_prepare_analysis_dataset.R first.")
comments <- readRDS(comments_path)

# --- Citation extraction, calibrated against real examples in the CSV ---

count_rule_citations <- function(text) {
  # Specific section numbers (200.205, 200.205(d), Sec. 200.340...) OR a
  # general "2 CFR (Part) 200" mention with no section number attached.
  stringr::str_count(text, stringr::regex(
    "\\b200\\.\\d{1,3}[a-z]?\\b|\\b2\\s*C\\.?F\\.?R\\.?\\s*(?:Part\\s*)?200\\b",
    ignore_case = TRUE
  ))
}

count_other_cfr_citations <- function(text) {
  # Any "<title> CFR <part>" citation EXCEPT title 2 / part 200 specifically
  # (that's a rule citation, counted above) -- a different part of Title 2
  # (a different agency's grants rule) still counts here.
  m <- stringr::str_match_all(text, stringr::regex("\\b(\\d{1,3})\\s*C\\.?F\\.?R\\.?\\s*(?:Part\\s*)?(\\d+)", ignore_case = TRUE))
  vapply(m, function(x) {
    if (nrow(x) == 0) return(0L)
    sum(!(x[, 2] == "2" & x[, 3] == "200"))
  }, integer(1))
}

count_usc_citations <- function(text) {
  stringr::str_count(text, stringr::regex("\\b\\d{1,3}\\s*U\\.?S\\.?C\\.?\\s*§?\\s*\\d+", ignore_case = TRUE))
}

count_eo_citations <- function(text) {
  stringr::str_count(text, stringr::regex("Executive Order\\s*\\d{4,5}|E\\.?O\\.?\\s*\\d{4,5}", ignore_case = TRUE))
}

count_fr_citations <- function(text) {
  stringr::str_count(text, stringr::regex("\\d{2,3}\\s*(?:Fed\\.?\\s*Reg\\.?|F\\.?R\\.?)\\s*\\d{3,6}", ignore_case = TRUE))
}

comments <- comments |>
  dplyr::mutate(
    commenter_type = classify_commenter_type(comments),
    # Wasow's 3-step transform: (1) Count, (2) Deskew via inverse
    # hyperbolic sine (handles zero gracefully, unlike log), (3) Normalize
    # by the max observed within mode. Step 3 is adapted here: Wasow
    # normalizes within survey mode (e.g. face-to-face vs. web) because
    # different modes impose different response-length ceilings; this
    # corpus has no equivalent discrete mode (every comment comes through
    # the same regulations.gov webform), so normalization uses the single
    # overall max instead of a per-mode one -- equivalent to treating the
    # whole corpus as one mode, not skipping the step.
    char_count = ifelse(has_text, nchar(Comment), NA_integer_),
    ihs_char_count = ifelse(has_text, asinh(char_count), NA_real_),
    rule_citation_count = ifelse(has_text, count_rule_citations(Comment), NA_integer_),
    other_legal_citation_count = ifelse(
      has_text,
      count_other_cfr_citations(Comment) + count_usc_citations(Comment) + count_eo_citations(Comment) + count_fr_citations(Comment),
      NA_integer_
    ),
    total_citation_count = rule_citation_count + other_legal_citation_count,
    citations_per_10000_chars = ifelse(char_count > 0, round(10000 * total_citation_count / char_count, 2), NA_real_)
  ) |>
  dplyr::mutate(effort_score = round(ihs_char_count / max(ihs_char_count, na.rm = TRUE), 4))

dir.create(PROCESSED_DIR, showWarnings = FALSE)
readr::write_csv(
  dplyr::select(
    comments, comment_id, commenter_type, has_text, char_count, ihs_char_count, effort_score,
    rule_citation_count, other_legal_citation_count, total_citation_count, citations_per_10000_chars
  ),
  file.path(PROCESSED_DIR, "length_and_citations.csv")
)

summarize_group <- function(df, basis) {
  df |>
    dplyr::filter(has_text) |>
    dplyr::group_by(commenter_type) |>
    dplyr::summarise(
      n = dplyr::n(),
      median_char_count = median(char_count),
      mean_char_count = round(mean(char_count), 1),
      median_effort_score = round(median(effort_score), 4),
      mean_effort_score = round(mean(effort_score), 4),
      median_total_citations = median(total_citation_count),
      mean_total_citations = round(mean(total_citation_count), 2),
      pct_with_any_citation = round(100 * mean(total_citation_count > 0), 1),
      mean_citations_per_10000_chars = round(mean(citations_per_10000_chars), 2),
      .groups = "drop"
    ) |>
    dplyr::mutate(basis = basis)
}

raw_summary <- summarize_group(comments, "raw_comments")

dedup_summary <- comments |>
  dplyr::filter(has_text) |>
  dplyr::distinct(text_hash, .keep_all = TRUE) |>
  summarize_group("distinct_texts")

totals <- function(df, basis) {
  df |>
    dplyr::filter(has_text) |>
    dplyr::summarise(
      commenter_type = "TOTAL",
      n = dplyr::n(),
      median_char_count = median(char_count),
      mean_char_count = round(mean(char_count), 1),
      median_effort_score = round(median(effort_score), 4),
      mean_effort_score = round(mean(effort_score), 4),
      median_total_citations = median(total_citation_count),
      mean_total_citations = round(mean(total_citation_count), 2),
      pct_with_any_citation = round(100 * mean(total_citation_count > 0), 1),
      mean_citations_per_10000_chars = round(mean(citations_per_10000_chars), 2)
    ) |>
    dplyr::mutate(basis = basis)
}

length_citation_table <- dplyr::bind_rows(
  raw_summary, totals(comments, "raw_comments"),
  dedup_summary, totals(dplyr::distinct(comments, text_hash, .keep_all = TRUE), "distinct_texts")
)

readr::write_csv(length_citation_table, "docs/length_citation_table.csv")

cat("Comment length and citation-based sophistication (Table 4):\n")
print(length_citation_table, n = Inf)
cat("\nPer-comment values written to data/processed/length_and_citations.csv (gitignored).\n")
cat("Summary written to docs/length_citation_table.csv -- see docs/DATA_OVERVIEW.md (Table 4).\n")
