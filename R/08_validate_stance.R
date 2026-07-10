# Compares hand-coded stance labels (data/validation/stance_validation_sample.csv,
# human_stance column filled in by hand -- see R/07's instructions) against
# an automated classifier's output for the same texts. Works with either
# backend's output:
#   - python/classify_stance.py (local NLI): has rule_support_prob/
#     rule_oppose_prob columns -> sweeps the entailment threshold to find
#     the value that best matches human judgment, rather than trusting the
#     0.5 default (Burnham 2024's validation practice -- see
#     docs/METHODS_NOTES.md).
#   - python/classify_stance_openai.py (LLM): only has a discrete
#     rule_stance column, no probability to threshold -> direct comparison,
#     no sweep.
# Reports accuracy and multiclass MCC (Chicco & Jurman 2023, cited in
# Burnham as the more robust metric) overall and split by tier
# (high_leverage vs random_sample -- see R/07), since a miscalibration on a
# high-leverage/campaign text is far more consequential than one on a
# singleton comment.
#
# Usage:
#   Rscript R/08_validate_stance.R                                  # auto-detects which classifications file exists
#   Rscript R/08_validate_stance.R path/to/classifications.csv      # explicit path (e.g. to compare both backends)

source("R/00_setup.R")
library(readr)

sample_path <- "data/validation/stance_validation_sample.csv"

args <- commandArgs(trailingOnly = TRUE)
if (length(args) >= 1) {
  classifications_path <- args[1]
} else {
  # OpenAI is the primary backend (see README) -- prefer its output when
  # auto-detecting; pass an explicit path to check the local-NLI output
  # instead, or to compare both backends against the same hand-labels.
  openai_path <- "data/validation/stance_validation_classifications_openai.csv"
  local_path <- "data/validation/stance_validation_classifications.csv"
  if (file.exists(openai_path)) {
    classifications_path <- openai_path
  } else if (file.exists(local_path)) {
    classifications_path <- local_path
  } else {
    classifications_path <- openai_path # for the error message below
  }
}

if (!file.exists(sample_path)) stop("Expected ", sample_path, " -- run R/07_draw_validation_sample.R first.")
if (!file.exists(classifications_path)) {
  stop(
    "Expected ", classifications_path, " -- classify the validation sample first, e.g.:\n",
    "  python python/classify_stance.py --input ", sample_path,
    " --output data/validation/stance_validation_classifications.csv\n",
    "  # or: python python/classify_stance_openai.py --input ", sample_path,
    " --output data/validation/stance_validation_classifications_openai.csv"
  )
}

sample_df <- readr::read_csv(sample_path, show_col_types = FALSE)
n_unlabeled <- sum(is.na(sample_df$human_stance) | trimws(sample_df$human_stance) == "")
if (n_unlabeled > 0) {
  stop(
    n_unlabeled, " of ", nrow(sample_df), " rows still have an empty human_stance. ",
    "Fill in ", sample_path, " (support/oppose/mixed/unclear) before validating."
  )
}

valid_labels <- c("support", "oppose", "mixed", "unclear")
bad_labels <- setdiff(unique(trimws(sample_df$human_stance)), valid_labels)
if (length(bad_labels) > 0) {
  stop("Unrecognized human_stance value(s): ", paste(bad_labels, collapse = ", "), ". Must be one of: ", paste(valid_labels, collapse = ", "))
}

classifications <- readr::read_csv(classifications_path, show_col_types = FALSE)
has_probs <- all(c("rule_support_prob", "rule_oppose_prob") %in% names(classifications))

joined <- sample_df |>
  dplyr::select(text_hash, tier, human_stance) |>
  dplyr::mutate(human_stance = trimws(human_stance)) |>
  dplyr::inner_join(classifications, by = "text_hash")

if (nrow(joined) < nrow(sample_df)) {
  warning(sprintf(
    "Only %d of %d hand-labeled rows had a matching classification in %s.",
    nrow(joined), nrow(sample_df), classifications_path
  ))
}

cat("Classifications file:", classifications_path, "\n")
cat("Backend:", if (has_probs) "local NLI (probability-based, threshold sweep)" else "LLM (discrete label, direct comparison)", "\n\n")

# Multiclass MCC (Gorodkin 2004 / Chicco & Jurman 2023's R_K statistic),
# computed directly from the confusion matrix -- more robust than accuracy
# alone when classes are imbalanced (support/oppose dominate; mixed/unclear
# are rare), which is exactly our situation.
multiclass_mcc <- function(truth, pred, levels) {
  truth <- factor(truth, levels = levels)
  pred <- factor(pred, levels = levels)
  C <- table(truth, pred)
  s <- sum(C)
  c_correct <- sum(diag(C))
  t_k <- rowSums(C)  # true class counts
  p_k <- colSums(C)  # predicted class counts
  numerator <- c_correct * s - sum(p_k * t_k)
  denom <- sqrt(s^2 - sum(p_k^2)) * sqrt(s^2 - sum(t_k^2))
  if (denom == 0) return(NA_real_)
  numerator / denom
}

report_confusion_and_tier <- function(df, pred) {
  cat("\nConfusion matrix (rows = human, cols = automated):\n")
  print(table(human = df$human_stance, automated = pred))

  cat("\nBy tier:\n")
  df |>
    dplyr::mutate(pred = pred) |>
    dplyr::group_by(tier) |>
    dplyr::summarise(n = dplyr::n(), accuracy = round(mean(pred == human_stance), 4), .groups = "drop") |>
    print()
}

if (has_probs) {
  stance_at_threshold <- function(support_p, oppose_p, threshold) {
    dplyr::case_when(
      support_p > threshold & oppose_p > threshold ~ "mixed",
      support_p > threshold ~ "support",
      oppose_p > threshold ~ "oppose",
      TRUE ~ "unclear"
    )
  }

  evaluate_threshold <- function(df, threshold) {
    pred <- stance_at_threshold(df$rule_support_prob, df$rule_oppose_prob, threshold)
    data.frame(
      threshold = threshold,
      accuracy = round(mean(pred == df$human_stance), 4),
      mcc = round(multiclass_mcc(df$human_stance, pred, valid_labels), 4)
    )
  }

  sweep <- purrr::map_dfr(seq(0.1, 0.9, by = 0.05), evaluate_threshold, df = joined)
  best <- sweep[which.max(sweep$mcc), ]

  cat("Threshold sweep (accuracy and multiclass MCC vs. hand-coded labels):\n")
  print(sweep, row.names = FALSE)
  cat(sprintf(
    "\nBest by MCC: threshold = %.2f (accuracy = %.1f%%, MCC = %.3f)\n",
    best$threshold, best$accuracy * 100, best$mcc
  ))
  cat(sprintf(
    "Current default (0.5): accuracy = %.1f%%, MCC = %.3f\n",
    evaluate_threshold(joined, 0.5)$accuracy * 100, evaluate_threshold(joined, 0.5)$mcc
  ))

  report_confusion_and_tier(joined, stance_at_threshold(joined$rule_support_prob, joined$rule_oppose_prob, best$threshold))

  out_path <- "data/validation/threshold_sweep.csv"
  readr::write_csv(sweep, out_path)
  cat("\nFull sweep written to", out_path, "\n")
  cat("If this threshold differs meaningfully from 0.5, update --threshold in classify_stance.py calls accordingly before treating full-run results as final.\n")
} else {
  accuracy <- round(mean(joined$rule_stance == joined$human_stance), 4)
  mcc <- round(multiclass_mcc(joined$human_stance, joined$rule_stance, valid_labels), 4)
  cat(sprintf("Accuracy = %.1f%%, MCC = %.3f (no threshold to calibrate -- discrete labels)\n", accuracy * 100, mcc))
  report_confusion_and_tier(joined, joined$rule_stance)
}
