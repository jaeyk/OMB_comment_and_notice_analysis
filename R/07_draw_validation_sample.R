# Draws a hand-coding sample for validating the Goal 1 stance classifier
# (Burnham 2024's recommended practice -- see docs/METHODS_NOTES.md -- and
# this project's own "Validation sample" reproducibility requirement).
# Stratified into two tiers:
#
#   Tier A ("high_leverage"): every unique text shared by at least
#   HIGH_LEVERAGE_MIN_N comments. A misclassification here is expensive --
#   it's wrong for every comment in that duplicate group at once, not just
#   one comment -- so these are checked exhaustively rather than by chance.
#   In this docket that's the ~10 known campaign form letters
#   (2,383/767/358/228/228/... copies, docs/DATA_DICTIONARY.md).
#
#   Tier B ("random_sample"): a simple random sample of the remaining
#   (mostly singleton) unique texts, sized to hit TARGET_MARGIN_OF_ERROR at
#   95% confidence (Burnham's rule of thumb; conservative p=0.5 worst case).
#
# Writes data/validation/stance_validation_sample.csv with blank
# human_stance/human_notes columns for hand-coding, plus a manifest
# recording the random seed so this draw is reproducible.

source("R/00_setup.R")
library(readr)

HIGH_LEVERAGE_MIN_N     <- 50
TARGET_MARGIN_OF_ERROR  <- 0.07  # -> ~196 at 95% CI, conservative p=0.5; a few hours of coding per Burnham
RANDOM_SEED             <- 20260709

input_path <- file.path(PROCESSED_DIR, "unique_texts_for_stance.csv")
if (!file.exists(input_path)) {
  stop("Expected ", input_path, " -- run R/05_prepare_stance_input.R first.")
}

unique_texts <- readr::read_csv(input_path, show_col_types = FALSE)

z <- 1.96
target_n <- ceiling((z^2 * 0.25) / TARGET_MARGIN_OF_ERROR^2)

tier_a <- unique_texts |>
  dplyr::filter(n_comments_with_this_text >= HIGH_LEVERAGE_MIN_N) |>
  dplyr::mutate(tier = "high_leverage")

remaining <- unique_texts |>
  dplyr::filter(n_comments_with_this_text < HIGH_LEVERAGE_MIN_N)

set.seed(RANDOM_SEED)
tier_b <- remaining |>
  dplyr::slice_sample(n = min(target_n, nrow(remaining))) |>
  dplyr::mutate(tier = "random_sample")

sample_df <- dplyr::bind_rows(tier_a, tier_b) |>
  dplyr::slice_sample(prop = 1) |>  # shuffle so tier isn't visible/order-coded during hand labeling
  dplyr::mutate(human_stance = NA_character_, human_notes = NA_character_) |>
  dplyr::select(text_hash, tier, n_comments_with_this_text, example_comment_id, comment_text, human_stance, human_notes)

dir.create("data/validation", recursive = TRUE, showWarnings = FALSE)
out_path <- "data/validation/stance_validation_sample.csv"
readr::write_csv(sample_df, out_path)

manifest <- list(
  built_at = snapshot_stamp(),
  random_seed = RANDOM_SEED,
  high_leverage_min_n = HIGH_LEVERAGE_MIN_N,
  target_margin_of_error = TARGET_MARGIN_OF_ERROR,
  target_n_random_sample = target_n,
  n_tier_high_leverage = nrow(tier_a),
  n_tier_random_sample = nrow(tier_b),
  n_total = nrow(sample_df)
)
write(
  jsonlite::toJSON(manifest, auto_unbox = TRUE, pretty = TRUE),
  "data/validation/manifest.json"
)

cat(sprintf(
  "Wrote %d texts to hand-label (%d high-leverage + %d random-sample, target margin of error %.0f%% at 95%% CI) -> %s\n",
  nrow(sample_df), nrow(tier_a), nrow(tier_b), TARGET_MARGIN_OF_ERROR * 100, out_path
))
cat("Next: fill in the human_stance column (support/oppose/mixed/unclear) by hand, then run R/08_validate_stance.R.\n")
