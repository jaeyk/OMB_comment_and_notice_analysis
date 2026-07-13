# Joins python/classify_stance_attachments.py's output back onto
# classification_joined_raw.csv (R/16's output), for the subset of comments
# that were rule_stance == "unclear" on webform text alone and had
# extractable attachment text (python/extract_attachments.py --scope
# unclear). See docs/DATA_OVERVIEW.md's attachment-extraction discussion for
# why this is a targeted backfill, not a re-run of the whole corpus.
#
# Nothing gets silently overwritten: rule_stance_original (R/16's label) and
# rule_stance_attachment (the new one, NA where not reclassified) are both
# kept, alongside rule_stance_final (attachment label where available, else
# original) and a flip summary -- "how often did reading the attachment
# actually change the label" is itself worth reporting, not just the final
# count.
#
# Topic-level columns from the reclassification (topic{n}_stance, using
# python/codebook_hypotheses.json's ORIGINAL 19-topic numbering) are carried
# through as their own columns, kept separate from classification_joined_raw
# .csv's topics_invoked_recoded string -- reproducing R/15's recoding logic
# for this small attachment-only batch wasn't attempted, so don't merge the
# two topic representations as if they were on the same numbering.

source("R/00_setup.R")
library(readr)

joined_path <- file.path(PROCESSED_DIR, "classification_joined_raw.csv")
reclass_path <- file.path(PROCESSED_DIR, "attachment_reclassification.csv")

if (!file.exists(joined_path)) stop("Expected ", joined_path, " -- run R/16_join_recoded_classification.R first.")
if (!file.exists(reclass_path)) {
  stop(
    "Expected ", reclass_path, " -- run python/extract_attachments.py --scope unclear ",
    "then python/classify_stance_attachments.py first."
  )
}

joined <- readr::read_csv(joined_path, show_col_types = FALSE)
reclass <- readr::read_csv(reclass_path, show_col_types = FALSE)

topic_cols <- grep("^topic\\d+_stance$", names(reclass), value = TRUE)

reclass_renamed <- reclass |>
  dplyr::rename(rule_stance_attachment = rule_stance) |>
  dplyr::rename_with(~ paste0(.x, "_from_attachment"), dplyr::all_of(topic_cols))

result <- joined |>
  dplyr::rename(rule_stance_original = rule_stance) |>
  dplyr::left_join(reclass_renamed, by = "comment_id") |>
  dplyr::mutate(
    attachment_reclassified = !is.na(rule_stance_attachment),
    rule_stance_final = dplyr::coalesce(rule_stance_attachment, rule_stance_original)
  ) |>
  dplyr::relocate(rule_stance_final, rule_stance_original, rule_stance_attachment, attachment_reclassified, .after = comment_id)

out_path <- file.path(PROCESSED_DIR, "classification_joined_with_attachments.csv")
readr::write_csv(result, out_path)

flips <- result |>
  dplyr::filter(attachment_reclassified) |>
  dplyr::count(rule_stance_original, rule_stance_attachment, name = "n") |>
  dplyr::arrange(dplyr::desc(n))

cat(sprintf(
  "Joined attachment reclassification onto %d comments (%d were reclassified from attachment text).\n",
  nrow(result), sum(result$attachment_reclassified)
))
cat("Original unclear -> new label breakdown:\n")
print(flips)
cat("Written to", out_path, "(not tracked in git).\n")
cat("Note: topic{n}_stance_from_attachment columns use codebook_hypotheses.json's ORIGINAL topic\n")
cat("numbering, not R/15's recoded scheme -- don't merge with topics_invoked_recoded directly.\n")
