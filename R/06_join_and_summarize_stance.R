# Joins python/classify_stance.py's per-unique-text output back onto every
# comment sharing that text (via text_hash), then produces the Goal 1/Goal 2
# summary tables: rule-level stance counts (raw and deduplicated), and the
# theme x stance cross-tab with a contested-vs-one-sided flag per topic
# (see README Goal 2, docs/METHODS_NOTES.md's Burnham section).
#
# Deduplication convention (Carpenter et al., docs/METHODS_NOTES.md): raw
# counts are the right number for "how many comments took position X"
# (Goal 1); counts by DISTINCT TEXT are the right number for "how common is
# this theme" (Goal 2), so a single form letter doesn't dominate a ranking.
# This script reports both, never just one.

source("R/00_setup.R")
library(readr)

comments_path <- file.path(PROCESSED_DIR, "comments_latest.rds")
classifications_path <- file.path(PROCESSED_DIR, "stance_classifications.csv")

if (!file.exists(comments_path)) {
  stop("Expected ", comments_path, " -- run R/04_prepare_analysis_dataset.R first.")
}
if (!file.exists(classifications_path)) {
  stop(
    "Expected ", classifications_path, " -- run R/05_prepare_stance_input.R ",
    "then python python/classify_stance.py first."
  )
}

comments <- readRDS(comments_path)
classifications <- readr::read_csv(classifications_path, show_col_types = FALSE) |>
  dplyr::select(-dplyr::any_of("n_comments_with_this_text"))

topic_cols <- grep("^topic\\d+_stance$", names(classifications), value = TRUE)
topic_ids <- as.integer(gsub("topic(\\d+)_stance", "\\1", topic_cols))

n_classified <- dplyr::n_distinct(classifications$text_hash)
n_unique_texts <- dplyr::n_distinct(comments$text_hash[comments$has_text])
if (n_classified < n_unique_texts) {
  warning(sprintf(
    "Only %d of %d unique texts have been classified -- results below are partial. Re-run classify_stance.py to completion for final numbers.",
    n_classified, n_unique_texts
  ))
}

comments_with_stance <- comments |>
  dplyr::left_join(classifications, by = "text_hash")

stamp <- snapshot_stamp()
stance_dir <- file.path("outputs", "stance_summary")
theme_dir <- file.path("outputs", "theme_summary")
dir.create(stance_dir, recursive = TRUE, showWarnings = FALSE)
dir.create(theme_dir, recursive = TRUE, showWarnings = FALSE)

saveRDS(comments_with_stance, file.path(PROCESSED_DIR, paste0("comments_with_stance_", stamp, ".rds")))
readr::write_csv(comments_with_stance, file.path(PROCESSED_DIR, paste0("comments_with_stance_", stamp, ".csv")))

## --- Goal 1: rule-level stance summary (raw and deduplicated) -------------

summarize_stance <- function(df, stance_col) {
  df |>
    dplyr::filter(!is.na(.data[[stance_col]])) |>
    dplyr::count(stance = .data[[stance_col]], name = "n") |>
    dplyr::mutate(pct = round(100 * n / sum(n), 2)) |>
    dplyr::arrange(dplyr::desc(n))
}

stance_raw <- summarize_stance(comments_with_stance, "rule_stance") |>
  dplyr::mutate(basis = "raw_comments")

stance_dedup <- comments_with_stance |>
  dplyr::filter(has_text) |>
  dplyr::distinct(text_hash, .keep_all = TRUE) |>
  summarize_stance("rule_stance") |>
  dplyr::mutate(basis = "distinct_texts")

stance_summary <- dplyr::bind_rows(stance_raw, stance_dedup)
readr::write_csv(stance_summary, file.path(stance_dir, paste0("stance_summary_", stamp, ".csv")))
readr::write_csv(stance_summary, file.path(stance_dir, "stance_summary_latest.csv"))

## --- Goal 2: theme x stance cross-tab, contested vs one-sided -------------

theme_stance <- purrr::map_dfr(topic_ids, function(tid) {
  col <- paste0("topic", tid, "_stance")
  comments_with_stance |>
    dplyr::filter(has_text, .data[[col]] %in% c("support", "oppose", "mixed")) |>
    dplyr::distinct(text_hash, .keep_all = TRUE) |>
    dplyr::count(stance = .data[[col]], name = "n_distinct_texts") |>
    dplyr::mutate(topic_id = tid)
})

theme_summary <- theme_stance |>
  tidyr::pivot_wider(names_from = stance, values_from = n_distinct_texts, values_fill = 0)

# pivot_wider only creates a support/oppose/mixed column if that stance
# actually occurred among invoked topics -- guarantee all three exist (as
# all-zero if absent) so a small/uneven sample doesn't break the sum below.
for (stance_col in c("support", "oppose", "mixed")) {
  if (!stance_col %in% names(theme_summary)) theme_summary[[stance_col]] <- 0L
}

theme_summary <- theme_summary |>
  dplyr::mutate(
    n_invoking = support + oppose + mixed,
    pct_support = round(100 * support / n_invoking, 1),
    pct_oppose = round(100 * oppose / n_invoking, 1),
    # Contested if both sides are meaningfully represented (>=10% and >=2
    # distinct texts each), not just technically nonzero -- a topic invoked
    # by 400 opponents and 1 supporter is one-sided, not contested.
    contested = n_invoking > 0 &
      pmin(support, oppose) >= 2 &
      pmin(pct_support, pct_oppose) >= 10
  ) |>
  dplyr::arrange(dplyr::desc(n_invoking))

readr::write_csv(theme_summary, file.path(theme_dir, paste0("theme_summary_", stamp, ".csv")))
readr::write_csv(theme_summary, file.path(theme_dir, "theme_summary_latest.csv"))

cat(sprintf(
  "Joined stance classifications onto %d comments (%d/%d unique texts classified).\n",
  nrow(comments_with_stance), n_classified, n_unique_texts
))
cat("Rule-level stance (raw vs. distinct-text) -> ", file.path(stance_dir, "stance_summary_latest.csv"), "\n")
cat("Theme x stance cross-tab (distinct-text basis) -> ", file.path(theme_dir, "theme_summary_latest.csv"), "\n")
