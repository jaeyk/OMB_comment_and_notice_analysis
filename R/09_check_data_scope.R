# Verifies data/raw/comments_raw.csv's scope against the LIVE regulations.gov
# API -- does the CSV's row count, id set, and date range still match what
# the API reports right now? The docket is open until 2026-07-13, so this
# is meant to be re-run before any final analysis, not just once.
#
# Produces docs/data_scope_table.csv (Table 1 referenced in
# docs/DATA_OVERVIEW.md): one row per scoping condition, each with its
# checked value and a pass/fail-style status.
#
# Requires a working REGULATIONS_GOV_API_KEYS (see R/00_setup.R) -- this
# hits the live API, unlike R/04 which only reads the local CSV.

source("R/00_setup.R")
library(readr)

csv_path <- file.path(RAW_DIR, "comments_raw.csv")
if (!file.exists(csv_path)) stop("Expected ", csv_path, " -- see README's Data acquisition section.")
csv <- readr::read_csv(csv_path, show_col_types = FALSE)

object_id_path <- file.path(RAW_DIR, "object_id_current.rds")
if (!file.exists(object_id_path)) stop("Expected ", object_id_path, " -- run R/01_get_document.R first.")
object_id <- readRDS(object_id_path)

rows <- list()
add_row <- function(condition, value, status) {
  rows[[length(rows) + 1]] <<- data.frame(condition = condition, value = as.character(value), status = status)
}

# --- Docket/document scope: does the docket contain other documents that
# also accept comments (which would mean CSV's single-document scope misses
# some of the docket's total comment activity)? ---
docs <- get_documents(docketId = DOCKET_ID, api_keys = api_keys)
n_docs <- nrow(docs)
n_open_for_comment <- sum(docs$openForComment %in% TRUE | !is.na(docs$commentStartDate))
add_row("Documents in docket", n_docs, "info")
add_row(
  "Documents open for comment",
  n_open_for_comment,
  if (n_open_for_comment == 1) "OK: only the target document accepts comments" else "CHECK: more than one document accepts comments -- CSV may not cover full docket activity"
)

# --- Live posted-comment total vs. CSV row count ---
url <- paste0(
  "https://api.regulations.gov/v4/comments?filter[commentOnId]=", object_id,
  "&sort=-postedDate&page[size]=5&api_key=", api_keys[1]
)
resp <- httr::GET(url)
live <- httr::content(resp, as = "parsed", type = "application/json")
live_total <- live$meta$totalElements
live_most_recent_posted <- live$data[[1]]$attributes$postedDate

add_row("CSV row count", nrow(csv), "info")
add_row("Live posted-comment total (API, right now)", live_total, if (live_total == nrow(csv)) "MATCH" else "MISMATCH -- CSV is stale, re-pull")
add_row("CSV max Posted Date", max(csv$`Posted Date`, na.rm = TRUE), "info")
add_row("Live most recent postedDate (API, right now)", live_most_recent_posted, "info")
add_row("Withdrawn comments in CSV", sum(csv$`Is Withdrawn?` %in% TRUE), "info")

# --- ID-level cross-check against the earlier R/02 API pull, if cached ---
meta_file <- latest_file(RAW_DIR, "^comments_meta_.*\\.rds$")
if (!is.na(meta_file)) {
  meta <- readRDS(meta_file)
  csv_ids <- csv$`Document ID`
  meta_only <- setdiff(meta$id, csv_ids)
  csv_only <- setdiff(csv_ids, meta$id)
  add_row(
    paste0("IDs in ", basename(meta_file), " but not CSV"),
    length(meta_only),
    if (length(meta_only) == 0) "OK" else "CHECK"
  )
  add_row(
    paste0("IDs in CSV but not ", basename(meta_file)),
    length(csv_only),
    "info (expected if CSV was generated after that API pull -- see README)"
  )
} else {
  add_row("ID-level cross-check vs cached API pull", "no cached comments_meta_*.rds found", "skipped")
}

scope_table <- dplyr::bind_rows(rows)
dir.create("docs", showWarnings = FALSE)
readr::write_csv(scope_table, "docs/data_scope_table.csv")

cat("Checked at:", format(Sys.time(), "%Y-%m-%d %H:%M:%S %Z"), "\n\n")
print(scope_table, row.names = FALSE)
cat("\nWritten to docs/data_scope_table.csv -- see docs/DATA_OVERVIEW.md (Table 1).\n")
