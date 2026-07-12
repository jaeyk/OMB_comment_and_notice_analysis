# Goal 3 descriptive profile (see README): classifies each comment's
# submitter type and cross-tabs it against attachment usage. Produces
# Table 3 in docs/DATA_OVERVIEW.md.
#
# Commenter type (individual / organization / anonymous), derived from
# comments_raw.csv's Organization Name / Government Agency / First Name /
# Last Name columns -- no external database matching (Carpenter et al.'s
# wealth-data matching doesn't apply here, see docs/METHODS_NOTES.md):
#
#   organization: Organization Name is populated. (Government Agency is
#     entirely empty for this docket -- 0 rows -- so there is no separate
#     "government" bucket to report; noted rather than fabricated.)
#   anonymous: not organization, AND either (a) First/Last Name matches an
#     "anon*" pattern (e.g. "Anonymous Anonymous", "Anonymous Citizen") or
#     (b) both First and Last Name are entirely blank. Fold these into one
#     bucket -- functionally, the submitter provided no identifying name
#     either way.
#   individual: everything else (a real personal name, no organization).
#
# This is a coding rule, not a database join, so it can misclassify an edge
# case (e.g. a literal surname "Anon") -- rare enough in this docket to be
# a documented simplification rather than a known problem (checked: 0 rows
# have both an organization name and an anon-pattern name, so there's no
# overlap ambiguity to resolve between those two rules).

source("R/00_setup.R")
library(readr)

comments_path <- file.path(PROCESSED_DIR, "comments_latest.rds")
if (!file.exists(comments_path)) stop("Expected ", comments_path, " -- run R/04_prepare_analysis_dataset.R first.")
comments <- readRDS(comments_path)

comments <- comments |>
  dplyr::mutate(commenter_type = classify_commenter_type(comments))

is_blank <- function(x) is.na(x) | trimws(x) == ""
n_government <- sum(!is_blank(comments$`Government Agency`))
if (n_government > 0) {
  warning(n_government, " comment(s) have a non-blank Government Agency -- ",
          "this docket was assumed to have none; consider adding a 'government' ",
          "commenter_type bucket if this is non-trivial.")
}

crosstab <- comments |>
  dplyr::count(commenter_type, has_attachment) |>
  tidyr::pivot_wider(names_from = has_attachment, values_from = n, values_fill = 0) |>
  dplyr::rename(no_attachment = `FALSE`, has_attachment = `TRUE`) |>
  dplyr::mutate(
    total = no_attachment + has_attachment,
    pct_with_attachment = round(100 * has_attachment / total, 1)
  ) |>
  dplyr::arrange(dplyr::desc(total))

totals_row <- data.frame(
  commenter_type = "TOTAL",
  no_attachment = sum(crosstab$no_attachment),
  has_attachment = sum(crosstab$has_attachment),
  total = sum(crosstab$total),
  pct_with_attachment = round(100 * sum(crosstab$has_attachment) / sum(crosstab$total), 1)
)
crosstab_with_total <- dplyr::bind_rows(crosstab, totals_row)

dir.create("docs", showWarnings = FALSE)
readr::write_csv(crosstab_with_total, "docs/commenter_attachment_crosstab.csv")

cat("Commenter type x attachment usage (Table 3):\n")
print(crosstab_with_total, row.names = FALSE)
cat("\nWritten to docs/commenter_attachment_crosstab.csv -- see docs/DATA_OVERVIEW.md (Table 3).\n")
