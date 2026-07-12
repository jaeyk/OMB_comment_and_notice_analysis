# Propagates data/processed/classification_results_combined.csv (one row
# per DISTINCT TEXT, keyed by example_comment_id -- see
# docs/CLASSIFICATION_RESULTS.md) onto every RAW comment that shares that
# text, then joins commenter_type/org_type (R/13's output). Implements the
# two-hop join CLASSIFICATION_RESULTS.md's "Combining with the rest of this
# project's data" section describes:
#
#   1. example_comment_id -> comment_id finds the representative comment's
#      row, which carries this project's own (32-char) text_hash.
#   2. That text_hash is joined back onto ALL of comments_latest.rds to
#      propagate the classification to every comment sharing that exact
#      text (mirroring R/06_join_and_summarize_stance.R's pattern for the
#      other classification backends).
#
# Output is one row per RAW comment (comment_id, commenter_type, org_type,
# rule_stance, topics_invoked, n_topics_invoked, topics_invoked_recoded,
# n_topics_invoked_recoded) -- both the ORIGINAL and recoded topic columns
# are carried through, so downstream tables/figures (R/17) can compare
# before/after the recoding rather than only seeing the recoded version.
# Kept OUT of git like its classification_results.csv source
# (data/processed/ is gitignored by default; no exception added here,
# unlike commenter_classification.csv). Only the small aggregate
# tables/figures built from this in R/17 are tracked.

source("R/00_setup.R")
library(readr)

results_path <- "data/processed/classification_results_combined.csv"
comments_path <- file.path(PROCESSED_DIR, "comments_latest.rds")
commenter_path <- file.path(PROCESSED_DIR, "commenter_classification.csv")

if (!file.exists(results_path)) stop("Expected ", results_path, " -- run R/15_recode_classification_results.R first.")
if (!file.exists(comments_path)) stop("Expected ", comments_path, " -- run R/04_prepare_analysis_dataset.R first.")
if (!file.exists(commenter_path)) stop("Expected ", commenter_path, " -- run R/13_organization_types.R first.")

results <- readr::read_csv(results_path, show_col_types = FALSE)
comments <- readRDS(comments_path)
commenter <- readr::read_csv(commenter_path, show_col_types = FALSE)

# Step 1: recover OUR text_hash for each classified distinct text, via its
# representative comment id.
#
# 10 comment_ids in comments_raw.csv (OMB-2026-0034-19395 through -19404)
# are a genuine DUPLICATE-ID bug -- two entirely different people's
# complete, uncorrupted comments sharing one Document ID (confirmed
# directly; see docs/DATA_DICTIONARY.md's "Known issue: duplicate Document
# ID values"). There's no way to tell, from example_comment_id alone, which
# of the two same-id rows a given classification_results_combined.csv row
# is meant to represent, so these are dropped from the join here rather
# than guessed -- excluded explicitly, not silently.
dup_ids <- comments$comment_id[duplicated(comments$comment_id) | duplicated(comments$comment_id, fromLast = TRUE)]
dup_ids <- unique(dup_ids)

# Renamed to avoid colliding with results' own (16-char, incompatible)
# text_hash column -- both frames having a column literally named
# "text_hash" would silently produce text_hash.x/text_hash.y instead of
# erroring, which is worse than a rename here.
representative <- comments |>
  dplyr::filter(comment_id %in% results$example_comment_id, !comment_id %in% dup_ids) |>
  dplyr::select(comment_id, our_text_hash = text_hash)

results_with_hash <- results |>
  dplyr::inner_join(representative, by = c("example_comment_id" = "comment_id"))

missing_ids <- unique(setdiff(results$example_comment_id, representative$comment_id))
n_missing_dup <- sum(missing_ids %in% dup_ids)
n_missing_other <- length(missing_ids) - n_missing_dup
if (length(missing_ids) > 0) {
  cat(sprintf(
    "Note: %d distinct example_comment_id value(s) excluded from the join -- %d are the known duplicate-Document-ID cases (%s), %d have no match in comments_latest.rds at all (see docs/CLASSIFICATION_RESULTS.md's known-issues section).\n",
    length(missing_ids), n_missing_dup, paste(intersect(missing_ids, dup_ids), collapse = ", "), n_missing_other
  ))
}

# Step 2: propagate via our own text_hash onto every raw comment sharing
# that text. The 10 duplicate-Document-ID comment_ids are excluded here
# too (not just from `representative` above) -- commenter_classification.csv
# also has 2 rows for each of them (built from the same comments_latest.rds),
# so leaving them in would create the same unresolvable ambiguity at the
# final join, not just the text_hash lookup.
joined <- comments |>
  dplyr::filter(has_text, !comment_id %in% dup_ids) |>
  dplyr::select(comment_id, text_hash) |>
  dplyr::inner_join(
    dplyr::select(
      results_with_hash, our_text_hash, rule_stance,
      topics_invoked, n_topics_invoked, topics_invoked_recoded, n_topics_invoked_recoded
    ),
    by = c("text_hash" = "our_text_hash")
  ) |>
  dplyr::left_join(commenter, by = "comment_id") |>
  dplyr::select(
    comment_id, commenter_type, org_type, rule_stance,
    topics_invoked, n_topics_invoked, topics_invoked_recoded, n_topics_invoked_recoded
  )

readr::write_csv(joined, file.path(PROCESSED_DIR, "classification_joined_raw.csv"))

cat(sprintf(
  "Propagated classifications onto %d of %d raw comments (has_text). Missing comments trace back to the 167 unclassified distinct texts documented in docs/CLASSIFICATION_RESULTS.md.\n",
  nrow(joined), sum(comments$has_text)
))
cat("Written to data/processed/classification_joined_raw.csv (not tracked in git).\n")
