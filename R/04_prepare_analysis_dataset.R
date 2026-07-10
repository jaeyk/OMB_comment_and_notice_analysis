# Analysis-ready dataset built from data/raw/comments_raw.csv, the
# authoritative regulations.gov bulk export (see docs/DATA_DICTIONARY.md) --
# NOT from R/03's output, which cannot currently retrieve real comment text
# (tidyr::nest bug in regulationsdotgov, documented in
# docs/DATA_DICTIONARY.md's "Known issue" section). Flags comments with no
# webform text (attachment-only) and exact-duplicate text (a floor for
# form-letter/campaign detection -- near-duplicate clustering across
# paraphrased campaign text is a separate follow-on step, not attempted
# here). Writes both a full RDS and a CSV under data/processed/.

source("R/00_setup.R")
library(readr)
library(digest)

csv_path <- file.path(RAW_DIR, "comments_raw.csv")
if (!file.exists(csv_path)) {
  stop(
    "Expected ", csv_path, " -- this is the primary raw data source, ",
    "provided directly rather than pulled by this pipeline. See README's ",
    "Data acquisition section."
  )
}

comments_raw <- readr::read_csv(csv_path, show_col_types = FALSE)

required_cols <- c("Document ID", "Comment", "Attachment Files")
missing_cols <- setdiff(required_cols, names(comments_raw))
if (length(missing_cols) > 0) {
  stop("comments_raw.csv is missing expected column(s): ", paste(missing_cols, collapse = ", "))
}

comments_clean <- comments_raw |>
  dplyr::rename(comment_id = `Document ID`) |>
  dplyr::mutate(
    text_norm = tolower(trimws(gsub("\\s+", " ", Comment))),
    text_hash = vapply(text_norm, digest::digest, character(1), algo = "md5", USE.NAMES = FALSE),
    has_text = !is.na(Comment) & nchar(trimws(Comment)) > 0,
    has_attachment = !is.na(`Attachment Files`) & nchar(trimws(`Attachment Files`)) > 0
  ) |>
  dplyr::group_by(text_hash) |>
  dplyr::mutate(
    # Grouping empty-text rows together would count them as a "duplicate
    # group" of each other, which isn't meaningful -- has_text gates that out.
    exact_dup_group_size = dplyr::n(),
    is_exact_duplicate = has_text & exact_dup_group_size > 1
  ) |>
  dplyr::ungroup()

stamp <- snapshot_stamp()

saveRDS(comments_clean, file.path(PROCESSED_DIR, paste0("comments_", stamp, ".rds")))
readr::write_csv(comments_clean, file.path(PROCESSED_DIR, paste0("comments_", stamp, ".csv")))

file.copy(
  file.path(PROCESSED_DIR, paste0("comments_", stamp, ".rds")),
  file.path(PROCESSED_DIR, "comments_latest.rds"),
  overwrite = TRUE
)
file.copy(
  file.path(PROCESSED_DIR, paste0("comments_", stamp, ".csv")),
  file.path(PROCESSED_DIR, "comments_latest.csv"),
  overwrite = TRUE
)

manifest <- list(
  built_at = stamp,
  source_csv = csv_path,
  n_total = nrow(comments_clean),
  n_with_text = sum(comments_clean$has_text),
  n_without_text = sum(!comments_clean$has_text),
  n_with_attachment = sum(comments_clean$has_attachment),
  n_flagged_exact_duplicates = sum(comments_clean$is_exact_duplicate),
  n_exact_duplicate_groups = dplyr::n_distinct(comments_clean$text_hash[comments_clean$is_exact_duplicate]),
  n_unique_texts = dplyr::n_distinct(comments_clean$text_hash[comments_clean$has_text])
)
write(
  jsonlite::toJSON(manifest, auto_unbox = TRUE, pretty = TRUE),
  file.path(PROCESSED_DIR, paste0("manifest_", stamp, ".json"))
)

cat(sprintf(
  "Built analysis-ready dataset: %d comments (%d with text, %d text-empty/attachment-only, %d with attachments; %d flagged as exact-duplicate text across %d duplicate groups; %d unique texts).\n",
  manifest$n_total, manifest$n_with_text, manifest$n_without_text,
  manifest$n_with_attachment, manifest$n_flagged_exact_duplicates,
  manifest$n_exact_duplicate_groups, manifest$n_unique_texts
))
cat("Note: has_text == FALSE comments likely carry their substantive content only in an\n")
cat("attachment (PDF/Word). This pipeline does not extract attachment text -- see README.\n")
