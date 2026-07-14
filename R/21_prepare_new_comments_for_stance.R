# Scoped version of R/04 + R/05, for classifying just the new comments
# fetched by R/20_fetch_new_comments.R (data/raw/comments_new_*.csv) with
# the v2 codebook (classify_stance_openai_v2.py) -- WITHOUT merging them
# into comments_raw.csv or touching the main comments_latest.rds/
# unique_texts_for_stance.csv the rest of the pipeline reads.
#
# Same text_hash convention as R/04 (lowercase, whitespace-collapsed, md5)
# so these hashes stay comparable if this batch is ever merged into the
# main corpus later. Dedup is WITHIN this new batch only, not cross-checked
# against the existing corpus's already-classified texts -- classify_stance_
# openai_v2.py's own resume logic (keyed on text_hash in its output file)
# already prevents re-billing a text if this script/that classifier are
# re-run, and this is the first-ever v2 run, so there's nothing upstream to
# skip against yet regardless.
#
# Usage: Rscript R/21_prepare_new_comments_for_stance.R data/raw/comments_new_20260714T151838Z.csv

source("R/00_setup.R")
library(readr)
library(digest)

args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 1) {
  stop("Usage: Rscript R/21_prepare_new_comments_for_stance.R <path to comments_new_*.csv>")
}
csv_path <- args[1]
if (!file.exists(csv_path)) stop("File not found: ", csv_path)

new_raw <- readr::read_csv(csv_path, show_col_types = FALSE)

required_cols <- c("Document ID", "Comment", "Attachment Files")
missing_cols <- setdiff(required_cols, names(new_raw))
if (length(missing_cols) > 0) {
  stop(csv_path, " is missing expected column(s): ", paste(missing_cols, collapse = ", "))
}

new_clean <- new_raw |>
  dplyr::rename(comment_id = `Document ID`) |>
  dplyr::mutate(
    text_norm = tolower(trimws(gsub("\\s+", " ", Comment))),
    text_hash = vapply(text_norm, digest::digest, character(1), algo = "md5", USE.NAMES = FALSE),
    has_text = !is.na(Comment) & nchar(trimws(Comment)) > 0,
    has_attachment = !is.na(`Attachment Files`) & nchar(trimws(`Attachment Files`)) > 0
  ) |>
  dplyr::group_by(text_hash) |>
  dplyr::mutate(
    exact_dup_group_size = dplyr::n(),
    is_exact_duplicate = has_text & exact_dup_group_size > 1
  ) |>
  dplyr::ungroup()

saveRDS(new_clean, file.path(PROCESSED_DIR, "new_comments_latest.rds"))
readr::write_csv(new_clean, file.path(PROCESSED_DIR, "new_comments_latest.csv"))

unique_texts <- new_clean |>
  dplyr::filter(has_text) |>
  dplyr::group_by(text_hash) |>
  dplyr::summarise(
    comment_text = dplyr::first(Comment),
    n_comments_with_this_text = dplyr::n(),
    example_comment_id = dplyr::first(comment_id),
    .groups = "drop"
  ) |>
  dplyr::arrange(dplyr::desc(n_comments_with_this_text))

out_path <- file.path(PROCESSED_DIR, "unique_texts_for_stance_new.csv")
readr::write_csv(unique_texts, out_path)

cat(sprintf(
  "%d new comments (%d with text, %d text-empty/attachment-only) -> %d unique texts.\n",
  nrow(new_clean), sum(new_clean$has_text), sum(!new_clean$has_text), nrow(unique_texts)
))
cat(sprintf("Wrote %s and data/processed/new_comments_latest.rds.\n", out_path))
cat("Next: python python/classify_stance_openai_v2.py --input data/processed/unique_texts_for_stance_new.csv --output data/processed/stance_classifications_openai_v2_new.csv\n")
cat("Then: R/22_join_new_comments_classification.R to join results back per-comment.\n")
