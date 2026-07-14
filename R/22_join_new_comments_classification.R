# Joins python/classify_stance_openai_v2.py's output (one row per distinct
# text in the NEW-comments batch, see R/21) back onto all 1,267 new raw
# comments, then compares stance/topic distributions against the existing
# corpus's final classification (data/processed/classification_joined_final.csv)
# to see whether adding the new batch shifts the overall picture -- same
# raw-vs-distinct-text convention as R/06, not a replacement for it (this
# stays entirely separate from the main comments_latest.rds/
# classification_joined_final.csv pipeline).
#
# Baseline ("original") comparison uses classification_joined_final.csv's
# topics_invoked_recoded (parsed the same way R/15/R/19 do) for topics 19/20,
# since that's the only column in the original corpus with topic 20 present
# at all (the un-recoded topics_invoked never had it). This is the fairest
# apples-to-apples comparison available -- not perfect, since the original
# recoded 19/20 via regex phrase-match and the new batch gets them from the
# model's own judgment (that methodology difference is exactly what
# codebook_hypotheses_v2.json's header comment documents), but both are
# reasonable-best estimates of the same underlying question.

source("R/00_setup.R")
library(readr)
library(stringr)

new_comments_path <- file.path(PROCESSED_DIR, "new_comments_latest.rds")
new_classifications_path <- file.path(PROCESSED_DIR, "stance_classifications_openai_v2_new.csv")
original_path <- file.path(PROCESSED_DIR, "classification_joined_final.csv")

if (!file.exists(new_comments_path)) stop("Expected ", new_comments_path, " -- run R/21 first.")
if (!file.exists(new_classifications_path)) stop("Expected ", new_classifications_path, " -- run python/classify_stance_openai_v2.py first.")
if (!file.exists(original_path)) stop("Expected ", original_path, " -- run R/19_finalize_attachment_topics.R first (or point this script at whatever the current canonical joined file is).")

new_comments <- readRDS(new_comments_path)
new_classifications <- readr::read_csv(new_classifications_path, show_col_types = FALSE) |>
  dplyr::select(-dplyr::any_of("n_comments_with_this_text"))

new_with_stance <- new_comments |>
  dplyr::left_join(new_classifications, by = "text_hash")

n_classified <- dplyr::n_distinct(new_classifications$text_hash)
n_unique_texts <- dplyr::n_distinct(new_comments$text_hash[new_comments$has_text])
if (n_classified < n_unique_texts) {
  warning(sprintf(
    "Only %d of %d unique new-batch texts have been classified -- results below are partial.",
    n_classified, n_unique_texts
  ))
}

saveRDS(new_with_stance, file.path(PROCESSED_DIR, "new_comments_with_stance_v2.rds"))
readr::write_csv(new_with_stance, file.path(PROCESSED_DIR, "new_comments_with_stance_v2.csv"))

topic_cols <- grep("^topic\\d+_stance$", names(new_with_stance), value = TRUE)
topic_ids <- as.integer(gsub("topic(\\d+)_stance", "\\1", topic_cols))

## --- Rule-level stance: new batch (raw + distinct-text) -------------------

summarize_stance <- function(df, stance_col) {
  df |>
    dplyr::filter(!is.na(.data[[stance_col]])) |>
    dplyr::count(stance = .data[[stance_col]], name = "n") |>
    dplyr::mutate(pct = round(100 * n / sum(n), 2)) |>
    dplyr::arrange(dplyr::desc(n))
}

new_stance_raw <- summarize_stance(new_with_stance, "rule_stance") |> dplyr::mutate(basis = "raw_comments", set = "new_only")
new_stance_dedup <- new_with_stance |>
  dplyr::filter(has_text) |>
  dplyr::distinct(text_hash, .keep_all = TRUE) |>
  summarize_stance("rule_stance") |>
  dplyr::mutate(basis = "distinct_texts", set = "new_only")

## --- Rule-level stance: original corpus (raw only -- one row per comment) -

original <- readr::read_csv(original_path, show_col_types = FALSE)
original_stance_raw <- summarize_stance(original, "rule_stance") |> dplyr::mutate(basis = "raw_comments", set = "original")

## --- Rule-level stance: combined (original + new, raw basis) --------------

combined_raw <- dplyr::bind_rows(
  original |> dplyr::transmute(rule_stance),
  new_with_stance |> dplyr::transmute(rule_stance)
)
combined_stance_raw <- summarize_stance(combined_raw, "rule_stance") |> dplyr::mutate(basis = "raw_comments", set = "combined")

stance_comparison <- dplyr::bind_rows(original_stance_raw, new_stance_raw, combined_stance_raw, new_stance_dedup)
comparison_dir <- file.path("outputs", "classification_results")
dir.create(comparison_dir, recursive = TRUE, showWarnings = FALSE)
readr::write_csv(stance_comparison, file.path(comparison_dir, "new_comments_v2_stance_comparison.csv"))

## --- Topic 19/20 invocation rate: original (parsed from topics_invoked_recoded) vs new (native columns) ---

parse_topic_present <- function(s, id) {
  if (is.na(s) || trimws(s) == "") return(NA_character_)
  entries <- str_split(s, ";\\s*")[[1]]
  m <- str_match(entries, "^(\\d+)\\.\\s*(.+?)\\s*\\[(\\w+)\\]$")
  hit <- which(as.integer(m[, 2]) == id)
  if (length(hit) == 0) return(NA_character_)
  m[hit[1], 4]
}

original_topic19 <- vapply(original$topics_invoked_recoded, parse_topic_present, character(1), id = 19)
original_topic20 <- vapply(original$topics_invoked_recoded, parse_topic_present, character(1), id = 20)

topic_rate <- function(x, n_total) {
  n_invoked <- sum(!is.na(x))
  sprintf("%d/%d (%.2f%%)", n_invoked, n_total, 100 * n_invoked / n_total)
}

topic_comparison <- data.frame(
  topic = c("Topic 19 (OMB oversight)", "Topic 20 (waste/fraud/abuse)"),
  original_rate = c(
    topic_rate(original_topic19, nrow(original)),
    topic_rate(original_topic20, nrow(original))
  ),
  new_batch_rate = c(
    topic_rate(new_with_stance$topic19_stance[new_with_stance$topic19_stance != "not_invoked"], nrow(new_with_stance)),
    topic_rate(new_with_stance$topic20_stance[new_with_stance$topic20_stance != "not_invoked"], nrow(new_with_stance))
  )
)
readr::write_csv(topic_comparison, file.path(comparison_dir, "new_comments_v2_topic19_20_comparison.csv"))

## --- Summary printed to console --------------------------------------------

cat(sprintf("Joined v2 stance classifications onto %d new comments (%d/%d unique new-batch texts classified).\n",
            nrow(new_with_stance), n_classified, n_unique_texts))
cat("\nRule-level stance (raw comment basis):\n")
print(dplyr::bind_rows(
  original_stance_raw |> dplyr::select(stance, n, pct),
  new_stance_raw |> dplyr::select(stance, n, pct),
  combined_stance_raw |> dplyr::select(stance, n, pct)
) |> dplyr::mutate(set = rep(c("original", "new_only", "combined"), each = dplyr::n() / 3)), n = 30)
cat("\nTopic 19/20 invocation rate, original corpus vs. new batch:\n")
print(topic_comparison)
cat("\nWritten to outputs/classification_results/new_comments_v2_stance_comparison.csv and new_comments_v2_topic19_20_comparison.csv.\n")
