# Goal 3 descriptive: since comments_raw.csv's structured geographic
# fields (City/State/Province/Zip/Country) are entirely blank for this
# docket (see docs/DATA_DICTIONARY.md), this checks whether individual
# commenters mention a US state BY NAME in their comment TEXT instead, and
# tallies mentions by state and by US Census Bureau region
# (docs/state_region_lookup.csv, the standard 4-region Northeast/Midwest/
# South/West classification).
#
# Scope: commenter_type == "individual" only (per project request), not
# anonymous or organization comments.
#
# This is a text-mention signal, NOT a confirmed self-identified home
# state -- a comment mentioning "California" may be discussing California's
# universities, not claiming residency there. Report accordingly: "N
# individual comments mention state X," not "N individual commenters are
# from state X." Full-state-name matching only (word-boundary, case-
# insensitive) -- 2-letter abbreviations (e.g. "IN", "OR", "ME", "HI") are
# deliberately NOT matched, since they collide constantly with ordinary
# English words in free text and would swamp real signal with noise.
#
# Special case: "Washington" is excluded from bare-name matching and
# requires the explicit phrase "Washington State" instead. Calibrated
# empirically while building this: of 300 comments with a bare "Washington"
# mention, only 16 use the explicit "Washington State" phrase and 80 are
# clearly "Washington, DC" / federal-government references (spot-checked
# directly) -- the remaining ~200 are things like "University of
# Washington" or "Washington" as shorthand for the federal government, not
# the state. No other state name showed this scale of ambiguity on
# spot-checking, though residual noise likely remains for a few others
# (e.g. "Georgia" the country vs. the state, "Virginia" as a first name,
# "Mississippi" the river vs. the state) -- not specially handled, treat
# as a known limitation, not corrected for.
#
# Produces Table 6 in docs/DATA_OVERVIEW.md:
#   docs/geographic_mentions_by_state.csv -- state, region, n comments
#     mentioning, % of individual comments.
#   docs/geographic_mentions_by_region.csv -- region rollup (a comment
#     mentioning states in >1 region counts toward each -- noted, not
#     deduplicated away).

source("R/00_setup.R")
library(readr)
library(stringr)

comments_path <- file.path(PROCESSED_DIR, "comments_latest.rds")
lookup_path <- "docs/state_region_lookup.csv"
if (!file.exists(comments_path)) stop("Expected ", comments_path, " -- run R/04_prepare_analysis_dataset.R first.")
if (!file.exists(lookup_path)) stop("Expected ", lookup_path, ".")

comments <- readRDS(comments_path)
state_lookup <- readr::read_csv(lookup_path, show_col_types = FALSE)

individuals <- comments |>
  dplyr::mutate(commenter_type = classify_commenter_type(comments)) |>
  dplyr::filter(commenter_type == "individual", has_text)

n_individual <- nrow(individuals)

state_pattern <- function(state) {
  if (state == "Washington") {
    return(stringr::regex("\\bWashington State\\b", ignore_case = TRUE))
  }
  stringr::regex(paste0("\\b", state, "\\b"), ignore_case = TRUE)
}

mentions_matrix <- vapply(
  state_lookup$state,
  function(state) stringr::str_detect(individuals$Comment, state_pattern(state)),
  logical(n_individual)
)
colnames(mentions_matrix) <- state_lookup$state

n_any_state <- sum(rowSums(mentions_matrix) > 0)

state_table <- data.frame(
  state = state_lookup$state,
  region = state_lookup$census_region,
  n_comments_mentioning = colSums(mentions_matrix)
) |>
  dplyr::mutate(pct_of_individual_comments = round(100 * n_comments_mentioning / n_individual, 3)) |>
  dplyr::arrange(dplyr::desc(n_comments_mentioning))

readr::write_csv(state_table, "docs/geographic_mentions_by_state.csv")

region_table <- purrr::map_dfr(unique(state_lookup$census_region), function(region) {
  states_in_region <- state_lookup$state[state_lookup$census_region == region]
  any_in_region <- rowSums(mentions_matrix[, states_in_region, drop = FALSE]) > 0
  data.frame(region = region, n_comments_mentioning = sum(any_in_region))
}) |>
  dplyr::mutate(pct_of_individual_comments = round(100 * n_comments_mentioning / n_individual, 3)) |>
  dplyr::arrange(dplyr::desc(n_comments_mentioning))

readr::write_csv(region_table, "docs/geographic_mentions_by_region.csv")

cat(sprintf(
  "Individual comments: %d total, %d (%.1f%%) mention at least one US state by name in the comment text.\n",
  n_individual, n_any_state, 100 * n_any_state / n_individual
))
cat("\nBy state (top 15):\n")
print(head(state_table, 15), row.names = FALSE)
cat("\nBy region:\n")
print(region_table, row.names = FALSE)
cat("\nWritten to docs/geographic_mentions_by_state.csv and docs/geographic_mentions_by_region.csv -- see docs/DATA_OVERVIEW.md (Table 6).\n")
