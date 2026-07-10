# Reduces comments_latest to one row per distinct comment text, for handoff
# to python/classify_stance.py. Classifying only unique texts (not all
# 51,055 raw rows) matters for both cost and correctness: the NLI model call
# is the expensive step, and per Carpenter et al. (see docs/METHODS_NOTES.md),
# a single form letter shouldn't be scored thousands of times over -- one
# classification per distinct text is later joined back onto every comment
# that shares it (R/06), so no comment goes unlabeled.

source("R/00_setup.R")
library(readr)

comments_path <- file.path(PROCESSED_DIR, "comments_latest.rds")
if (!file.exists(comments_path)) {
  stop("Expected ", comments_path, " -- run R/04_prepare_analysis_dataset.R first.")
}

comments <- readRDS(comments_path)

unique_texts <- comments |>
  dplyr::filter(has_text) |>
  dplyr::group_by(text_hash) |>
  dplyr::summarise(
    comment_text = dplyr::first(Comment),
    n_comments_with_this_text = dplyr::n(),
    example_comment_id = dplyr::first(comment_id),
    .groups = "drop"
  ) |>
  dplyr::arrange(dplyr::desc(n_comments_with_this_text))

out_path <- file.path(PROCESSED_DIR, "unique_texts_for_stance.csv")
readr::write_csv(unique_texts, out_path)

cat(sprintf(
  "Wrote %d unique texts (from %d text-bearing comments) to %s.\n",
  nrow(unique_texts), sum(comments$has_text), out_path
))
cat("Next: run `python python/classify_stance.py` to classify these, then R/06 to join results back.\n")
