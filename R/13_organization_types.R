# Goal 3 descriptive: classifies organization commenters into a type
# taxonomy (professional/scientific society, university, research
# institute, disease/patient advocacy, industry/trade association,
# government/quasi-government, company/consultancy, general nonprofit,
# coalition/joint letter, unclear/other -- see docs/CODEBOOK.md's Task 3
# section for the full taxonomy and rationale). Joins
# docs/organization_type_lookup.csv (all 349 distinct organization names in
# this docket, classified by reading each one, not a keyword/regex
# classifier or external database match) onto every comment by
# Organization Name.
#
# Produces:
#   docs/org_type_length_table.csv -- Table 5 in docs/DATA_OVERVIEW.md:
#     per org_type, n comments and char_count/effort_score summary stats
#     (reuses R/12's per-comment output).
#   data/processed/commenter_classification.csv -- the join-ready
#     deliverable: comment_id, commenter_type (individual/anonymous/
#     organization), org_type (populated only when commenter_type ==
#     "organization"). Tracked in git despite living under data/processed/
#     (see .gitignore's explicit exception) since it's meant to be combined
#     with a teammate's own classification results via comment_id.

source("R/00_setup.R")
library(readr)

comments_path <- file.path(PROCESSED_DIR, "comments_latest.rds")
lookup_path <- "docs/organization_type_lookup.csv"
length_citations_path <- file.path(PROCESSED_DIR, "length_and_citations.csv")

if (!file.exists(comments_path)) stop("Expected ", comments_path, " -- run R/04_prepare_analysis_dataset.R first.")
if (!file.exists(lookup_path)) stop("Expected ", lookup_path, " -- see docs/CODEBOOK.md's Task 3 section.")
if (!file.exists(length_citations_path)) stop("Expected ", length_citations_path, " -- run R/12_length_and_citations.R first.")

comments <- readRDS(comments_path)
lookup <- readr::read_csv(lookup_path, show_col_types = FALSE)
length_citations <- readr::read_csv(length_citations_path, show_col_types = FALSE)

if (anyDuplicated(lookup$organization_name) != 0) {
  stop("docs/organization_type_lookup.csv has duplicate organization_name values -- fix before proceeding.")
}

comments <- comments |>
  dplyr::mutate(commenter_type = classify_commenter_type(comments)) |>
  dplyr::left_join(
    dplyr::select(lookup, organization_name, org_type),
    by = c("Organization Name" = "organization_name")
  ) |>
  dplyr::mutate(org_type = ifelse(commenter_type == "organization", org_type, NA_character_))

n_unclassified_orgs <- sum(comments$commenter_type == "organization" & is.na(comments$org_type))
if (n_unclassified_orgs > 0) {
  warning(
    n_unclassified_orgs, " organization comment(s) had no match in ", lookup_path,
    " -- likely a new organization name not yet classified there. Add it and re-run."
  )
}

## --- Table 5: org type x length/effort (reuses R/12's per-comment output) ---

comments_with_length <- comments |>
  dplyr::filter(commenter_type == "organization") |>
  dplyr::inner_join(length_citations, by = "comment_id") |>
  dplyr::filter(has_text.x)

org_type_table <- comments_with_length |>
  dplyr::group_by(org_type) |>
  dplyr::summarise(
    n = dplyr::n(),
    pct_with_attachment = round(100 * mean(has_attachment), 1),
    median_char_count = median(char_count),
    mean_char_count = round(mean(char_count), 1),
    median_effort_score = round(median(effort_score), 4),
    mean_effort_score = round(mean(effort_score), 4),
    median_total_citations = median(total_citation_count),
    mean_total_citations = round(mean(total_citation_count), 2),
    pct_with_any_citation = round(100 * mean(total_citation_count > 0), 1),
    .groups = "drop"
  ) |>
  dplyr::arrange(dplyr::desc(n))

readr::write_csv(org_type_table, "docs/org_type_length_table.csv")

cat("Organization type x length/effort (Table 5):\n")
print(org_type_table, n = Inf)
cat("\nWritten to docs/org_type_length_table.csv -- see docs/DATA_OVERVIEW.md (Table 5).\n")

## --- Deliverable: comment_id + commenter_type + org_type, for a teammate
## to join against their own classification results ---

commenter_classification <- comments |>
  dplyr::select(comment_id, commenter_type, org_type)

readr::write_csv(commenter_classification, file.path(PROCESSED_DIR, "commenter_classification.csv"))

cat(sprintf(
  "\nWrote %d rows to %s (comment_id, commenter_type, org_type) for joining with other classification results.\n",
  nrow(commenter_classification), file.path(PROCESSED_DIR, "commenter_classification.csv")
))
