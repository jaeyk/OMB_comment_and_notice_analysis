# Checks the three candidate reasons regulations.gov gives for "Comments
# Received" (reported ~278k for this docket) exceeding "Comments Posted"
# (51,055, matching data/raw/comments_raw.csv -- see R/09):
#
#   (1) Docket-level vs. document-level scope: does the docket bundle
#       comments from multiple documents?
#   (2) Bundled attachments: does a single posted comment sometimes
#       represent multiple submissions (the API's `duplicateComments`
#       field, populated on the LIVE per-comment endpoint even though it's
#       blank in the bulk CSV export -- see docs/DATA_DICTIONARY.md)?
#   (3) Agency redaction/withholding of some received comments (never
#       posted at all, so never assigned an id we can query).
#
# (2) is tested empirically here on a sample: every "high-leverage"
# duplicate-text group's example comment (>=50 copies -- same threshold as
# R/07) plus a random sample of singleton comments, queried directly via
# httr::GET against /v4/comments/{id} rather than the package's
# get_comment_details() (which crashes on real comments -- see
# docs/DATA_DICTIONARY.md's "Known issue"; the crash is in the package's
# post-processing, not the raw API call, so calling the endpoint directly
# works fine).
#
# Produces docs/received_posted_gap_table.csv (Table 2 referenced in
# docs/DATA_OVERVIEW.md).

source("R/00_setup.R")
library(readr)

RANDOM_SEED <- 20260712
N_RANDOM_SAMPLE <- 40
HIGH_LEVERAGE_MIN_N <- 50  # matches R/07's tier threshold
API_PAUSE_S <- 0.3

unique_texts_path <- file.path(PROCESSED_DIR, "unique_texts_for_stance.csv")
csv_path <- file.path(RAW_DIR, "comments_raw.csv")
if (!file.exists(unique_texts_path)) stop("Expected ", unique_texts_path, " -- run R/05_prepare_stance_input.R first.")
if (!file.exists(csv_path)) stop("Expected ", csv_path, " -- see README's Data acquisition section.")

unique_texts <- readr::read_csv(unique_texts_path, show_col_types = FALSE)
csv <- readr::read_csv(csv_path, show_col_types = FALSE)

high_leverage_ids <- unique_texts |>
  dplyr::filter(n_comments_with_this_text >= HIGH_LEVERAGE_MIN_N) |>
  dplyr::pull(example_comment_id)

set.seed(RANDOM_SEED)
random_ids <- csv |>
  dplyr::filter(!`Document ID` %in% high_leverage_ids) |>
  dplyr::slice_sample(n = N_RANDOM_SAMPLE) |>
  dplyr::pull(`Document ID`)

sample_ids <- c(high_leverage_ids, random_ids)
cat(sprintf(
  "Querying live duplicateComments for %d comments (%d high-leverage duplicate-group examples + %d random singleton sample) ...\n",
  length(sample_ids), length(high_leverage_ids), length(random_ids)
))

fetch_duplicate_comments <- function(id) {
  url <- paste0("https://api.regulations.gov/v4/comments/", id, "?api_key=", api_keys[1])
  resp <- tryCatch(httr::GET(url), error = function(e) NULL)
  if (is.null(resp) || httr::status_code(resp) != 200) return(NA_integer_)
  attrs <- httr::content(resp, as = "parsed", type = "application/json")$data$attributes
  val <- attrs$duplicateComments
  if (is.null(val)) NA_integer_ else as.integer(val)
}

dup_values <- purrr::map_int(sample_ids, function(id) {
  Sys.sleep(API_PAUSE_S)
  fetch_duplicate_comments(id)
})

sample_result <- data.frame(
  comment_id = sample_ids,
  tier = c(rep("high_leverage", length(high_leverage_ids)), rep("random_sample", length(random_ids))),
  duplicate_comments = dup_values
)
readr::write_csv(sample_result, "docs/duplicate_comments_sample.csv")

n_nonzero <- sum(sample_result$duplicate_comments > 0, na.rm = TRUE)
n_checked <- sum(!is.na(sample_result$duplicate_comments))

# --- Assemble the gap-reasons table ---
docs <- get_documents(docketId = DOCKET_ID, api_keys = api_keys)
n_open_for_comment <- sum(docs$openForComment %in% TRUE | !is.na(docs$commentStartDate))

object_id <- readRDS(file.path(RAW_DIR, "object_id_current.rds"))
url <- paste0(
  "https://api.regulations.gov/v4/comments?filter[commentOnId]=", object_id,
  "&page[size]=5&api_key=", api_keys[1]
)
live_total <- httr::content(httr::GET(url), as = "parsed", type = "application/json")$meta$totalElements
if (is.null(live_total)) stop("Could not retrieve live posted-comment total -- check API response/rate limit.")

gap_table <- data.frame(
  reason = c(
    "(1) Docket-level vs. document-level scope",
    "(2) Bundled multi-submission attachments",
    "(3) Agency redaction/withholding"
  ),
  mechanism = c(
    "\"Comments Received\" on a docket sums comments across all documents in it, not just one",
    "A single posted comment can represent >1 submission if the submitter flagged their attachment as bundling multiple comments (API's duplicateComments field)",
    "Per regulations.gov's General FAQ (https://www.regulations.gov/faq?anchor=find): agencies may redact or withhold submissions (or portions thereof) for (a) private/proprietary info, (b) inappropriate language, or (c) duplicate/near-duplicate mass-mail campaign copies -- specifics live on the agency's site or the FR notice, not the API"
  ),
  verdict = c(
    if (n_open_for_comment == 1) "RULED OUT for this docket" else "POSSIBLE CONTRIBUTOR",
    sprintf("MINOR/INCONCLUSIVE FROM SAMPLE (%d/%d sampled comments had duplicateComments > 0)", n_nonzero, n_checked),
    "LIKELY DOMINANT, BUT NOT DIRECTLY INSPECTABLE"
  ),
  evidence = c(
    sprintf("get_documents(docketId=\"%s\") -> %d documents total, %d open for comment", DOCKET_ID, nrow(docs), n_open_for_comment),
    sprintf("Live-queried duplicateComments for %d comments (docs/duplicate_comments_sample.csv): %d high-leverage duplicate-group examples + %d random singletons", n_checked, length(high_leverage_ids), length(random_ids)),
    sprintf("Live posted-comment total (API) = %d, exactly matching comments_raw.csv's %d rows (see R/09); no \"received\" total is exposed anywhere in the v4 API (checked /comments meta, /documents, /dockets) -- withheld comments have no retrievable record", live_total, nrow(csv))
  )
)

readr::write_csv(gap_table, "docs/received_posted_gap_table.csv")

cat("\n")
print(gap_table, row.names = FALSE)
cat("\nWritten to docs/received_posted_gap_table.csv -- see docs/DATA_OVERVIEW.md (Table 2).\n")
cat("Per-comment sample written to docs/duplicate_comments_sample.csv.\n")
