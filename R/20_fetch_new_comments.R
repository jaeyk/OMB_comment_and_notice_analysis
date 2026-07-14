# Check the live docket against the comments_raw.csv snapshot, fetch only
# the comments posted/found since then, and write them in the exact same
# Title-Case schema as comments_raw.csv so they can be reviewed and appended.
#
# Why per-comment API calls instead of a bulk re-download: regulations.gov's
# bulk CSV export (what comments_raw.csv is) is a website-only feature --
# there's no api.regulations.gov endpoint for it, so it can't be scripted
# against the public API key. Per-comment GET /comments/{id} calls are the
# only scriptable path, but at this docket's gap sizes (low thousands, not
# 50k+) that comfortably finishes inside the ~1,000 req/hour/key budget, so
# there's no real speed problem to solve with a bulk mechanism.
#
# This bypasses get_comment_details() entirely (see R/00_setup.R and
# docs/DATA_DICTIONARY.md for why it's broken -- tidyr::nest() on a NULL
# fileFormats for ordinary comments) and calls the API directly instead.
#
# A handful of CSV columns are document-level, not comment-level (e.g. CFR,
# Related RIN(s), Comment Start/Due Date) -- the live per-comment endpoint
# doesn't return them at all. These are inherited from comments_raw.csv's
# own first row rather than re-derived, since they're constant for every
# comment on this docket and the existing data already has them right.
#
# Resumable like R/03: one cached .rds per new comment id, safe to
# interrupt and rerun. Never touches comments_raw.csv itself -- writes a
# separate delta file for review before anyone appends it.

source("R/00_setup.R")
suppressPackageStartupMessages({
  library(httr)
  library(readr)
})

BASE_URL  <- "https://api.regulations.gov/v4"
CSV_PATH  <- file.path(RAW_DIR, "comments_raw.csv")
NEW_DIR   <- file.path(RAW_DIR, "comment_details_new")
dir.create(NEW_DIR, showWarnings = FALSE)

# get_commentsOnId() (R/02, and step 1 below) fires requests back-to-back with
# no artificial delay and comfortably does hundreds/minute, so the real
# constraint is the rolling ~1,000/hour-per-key quota, not request speed.
# Match that here instead of spreading requests evenly across the whole
# hour: fire at full speed and let an actual 429 trigger the backoff.
REQUEST_PAUSE_S <- 0.2
STALL_BACKOFF_S <- 20 * 60
MAX_PASSES      <- 100000

log_line <- function(...) {
  cat(sprintf("[%s] ", format(Sys.time(), "%Y-%m-%d %H:%M:%S %Z")), sprintf(...), "\n", sep = "")
  flush(stdout())
}

if (!file.exists(CSV_PATH)) stop("data/raw/comments_raw.csv not found -- nothing to diff against.")

# ---- 1. Full current comment-id/metadata list from the live docket -------
# get_commentsOnId() already works around the API's page-cap via
# lastModifiedDate windowing (see R/02's header comment) -- reuse it rather
# than reimplementing pagination.
object_id_file <- file.path(RAW_DIR, "object_id_current.rds")
if (!file.exists(object_id_file)) stop("Run R/01_get_document.R first.")
object_id <- readRDS(object_id_file)

log_line("Pulling current comment-id list for the docket (this covers all comments, not just new ones)...")
comments_meta <- get_commentsOnId(objectId = object_id, api_keys = api_keys)
if (is.null(comments_meta) || nrow(comments_meta) == 0) {
  stop("get_commentsOnId() returned no comments -- check object_id and API key.")
}

stamp <- snapshot_stamp()
saveRDS(comments_meta, file.path(RAW_DIR, paste0("comments_meta_", stamp, ".rds")))

# ---- 2. Diff against the authoritative CSV --------------------------------
existing <- read_csv(CSV_PATH, col_types = cols(.default = "c"), progress = FALSE)
reference_row <- existing[1, , drop = FALSE]

new_ids <- setdiff(comments_meta$id, existing[["Document ID"]])

log_line(
  "Live docket: %d comments. CSV snapshot: %d rows. Gap: %d new comment(s).",
  nrow(comments_meta), nrow(existing), length(new_ids)
)

manifest <- list(
  retrieved_at = stamp,
  docket_id = DOCKET_ID,
  n_live = nrow(comments_meta),
  n_csv_snapshot = nrow(existing),
  n_new = length(new_ids)
)
write(
  jsonlite::toJSON(manifest, auto_unbox = TRUE, pretty = TRUE),
  file.path(RAW_DIR, paste0("manifest_new_comments_", stamp, ".json"))
)

if (length(new_ids) == 0) {
  log_line("Nothing to fetch -- CSV is already current.")
  quit(save = "no")
}

# ---- 3. Fetch full details for each new id, directly against the API -----
`%||%` <- function(x, y) if (is.null(x)) y else x

key_index <- 0
next_key <- function() {
  key_index <<- (key_index %% length(api_keys)) + 1
  api_keys[key_index]
}

# Comment-level API attribute -> CSV column (Title Case). Anything not
# listed here is document-level and comes from reference_row instead --
# see docs/DATA_DICTIONARY.md's mapping table.
strip_seconds <- function(x) {
  if (is.null(x) || length(x) == 0 || is.na(x)) return(NA_character_)
  sub(":\\d{2}Z$", "Z", x)
}
collapse <- function(x) if (is.null(x) || length(x) == 0) NA_character_ else paste(x, collapse = ",")

# Live comments come back as raw webform HTML (verified empirically: a
# 2026-07-13 comment's `comment` attribute contained "<br/>" and "&#39;"),
# while comments_raw.csv's existing 51,055 rows are plain text with zero
# HTML markup anywhere (verified directly, not assumed). Clean new rows the
# same way so old/new rows stay consistent for dedup/classification.
clean_html_text <- function(x) {
  if (is.null(x) || length(x) == 0 || is.na(x)) return(NA_character_)
  x <- gsub("<br\\s*/?>", "\n", x, ignore.case = TRUE)
  x <- gsub("</p>", "\n\n", x, ignore.case = TRUE)
  x <- gsub("<[^>]+>", "", x)
  x <- xml2::xml_text(xml2::read_html(paste0("<x>", x, "</x>")))
  trimws(x)
}

fetch_one <- function(id, key) {
  resp <- httr::GET(
    paste0(BASE_URL, "/comments/", id),
    query = list(include = "attachments"),
    httr::add_headers(`X-Api-Key` = key)
  )
  status <- httr::status_code(resp)
  if (status != 200) return(list(status = status))
  list(status = 200, body = httr::content(resp, as = "parsed", type = "application/json"))
}

comment_to_row <- function(parsed) {
  a <- parsed$data$attributes
  id <- parsed$data$id

  attachment_urls <- character(0)
  for (inc in parsed$included %||% list()) {
    if (identical(inc$type, "attachments")) {
      formats <- inc$attributes$fileFormats %||% list()
      for (f in formats) attachment_urls <- c(attachment_urls, f$fileUrl)
    }
  }

  display_props <- NA_character_
  if (!is.null(a$displayProperties) && length(a$displayProperties) > 0) {
    display_props <- paste(
      vapply(a$displayProperties, function(d) paste(d$name, d$label, d$tooltip, sep = ", "), character(1)),
      collapse = "; "
    )
  }

  tibble::tibble(
    `Document ID` = id,
    `Agency ID` = a$agencyId %||% NA_character_,
    `Docket ID` = a$docketId %||% NA_character_,
    `Tracking Number` = a$trackingNbr %||% NA_character_,
    `Document Type` = a$documentType %||% NA_character_,
    `Posted Date` = strip_seconds(a$postedDate),
    `Is Withdrawn?` = isTRUE(a$withdrawn),
    `Federal Register Number` = reference_row[["Federal Register Number"]],
    `FR Citation` = reference_row[["FR Citation"]],
    `Title` = clean_html_text(a$title),
    `Comment Start Date` = reference_row[["Comment Start Date"]],
    `Comment Due Date` = reference_row[["Comment Due Date"]],
    `Allow Late Comments` = reference_row[["Allow Late Comments"]],
    `Comment on Document ID` = a$commentOnDocumentId %||% NA_character_,
    `Effective Date` = reference_row[["Effective Date"]],
    `Implementation Date` = reference_row[["Implementation Date"]],
    `Postmark Date` = strip_seconds(a$postmarkDate),
    `Received Date` = strip_seconds(a$receiveDate),
    `Author Date` = reference_row[["Author Date"]],
    `Related RIN(s)` = reference_row[["Related RIN(s)"]],
    `Authors` = reference_row[["Authors"]],
    `CFR` = reference_row[["CFR"]],
    `Abstract` = a$docAbstract %||% NA_character_,
    `Legacy ID` = a$legacyId %||% NA_character_,
    `Media` = reference_row[["Media"]],
    `Document Subtype` = a$subtype %||% NA_character_,
    `Exhibit Location` = reference_row[["Exhibit Location"]],
    `Exhibit Type` = reference_row[["Exhibit Type"]],
    `Additional Field 1` = a$field1 %||% NA_character_,
    `Additional Field 2` = a$field2 %||% NA_character_,
    `Topics` = reference_row[["Topics"]],
    # Left blank to match comments_raw.csv precedent (see docs/DATA_DICTIONARY.md:
    # this column doesn't reflect real duplicate-campaign counts even when populated).
    `Duplicate Comments` = NA_character_,
    `OMB/PRA Approval Number` = reference_row[["OMB/PRA Approval Number"]],
    `Page Count` = if (is.null(a$pageCount)) NA_character_ else as.character(a$pageCount),
    `Page Length` = reference_row[["Page Length"]],
    `Paper Width` = reference_row[["Paper Width"]],
    `Special Instructions` = reference_row[["Special Instructions"]],
    `Source Citation` = reference_row[["Source Citation"]],
    `Start End Page` = reference_row[["Start End Page"]],
    `Subject` = reference_row[["Subject"]],
    `First Name` = a$firstName %||% NA_character_,
    `Last Name` = a$lastName %||% NA_character_,
    `City` = a$city %||% NA_character_,
    `State/Province` = a$stateProvinceRegion %||% NA_character_,
    `Zip/Postal Code` = a$zip %||% NA_character_,
    `Country` = a$country %||% NA_character_,
    `Organization Name` = clean_html_text(a$organization),
    `Submitter Representative` = a$submitterRep %||% NA_character_,
    `Representative's Address` = a$submitterRepAddress %||% NA_character_,
    `Representative's City, State & Zip` = a$submitterRepCityState %||% NA_character_,
    `Government Agency` = a$govAgency %||% NA_character_,
    `Government Agency Type` = a$govAgencyType %||% NA_character_,
    `Comment` = clean_html_text(a$comment),
    `Category` = a$category %||% NA_character_,
    `Restrict Reason Type` = a$restrictReasonType %||% NA_character_,
    `Restrict Reason` = a$restrictReason %||% NA_character_,
    `Reason Withdrawn` = a$reasonWithdrawn %||% NA_character_,
    `Content Files` = NA_character_,
    `Attachment Files` = collapse(attachment_urls),
    `Display Properties (Name, Label, Tooltip)` = display_props
  )
}

`%||%` <- function(x, y) if (is.null(x)) y else x

for (pass in seq_len(MAX_PASSES)) {
  already_fetched <- tools::file_path_sans_ext(list.files(NEW_DIR, pattern = "\\.rds$"))
  to_fetch <- setdiff(new_ids, already_fetched)

  log_line("pass %d | %d of %d new comments fetched | %d remaining",
           pass, length(already_fetched), length(new_ids), length(to_fetch))

  if (length(to_fetch) == 0) {
    log_line("All new comments fetched.")
    break
  }

  n_before <- length(already_fetched)

  for (id in to_fetch) {
    result <- tryCatch(fetch_one(id, next_key()), error = function(e) {
      message("  ", id, " failed: ", conditionMessage(e))
      list(status = -1)
    })

    if (isTRUE(result$status == 200)) {
      row <- tryCatch(comment_to_row(result$body), error = function(e) {
        message("  ", id, " parse failed: ", conditionMessage(e))
        NULL
      })
      if (!is.null(row)) saveRDS(row, file.path(NEW_DIR, paste0(id, ".rds")))
    } else if (isTRUE(result$status == 429)) {
      log_line("  rate-limited on %s -- backing off %d min.", id, STALL_BACKOFF_S / 60)
      Sys.sleep(STALL_BACKOFF_S)
    } else {
      message("  ", id, " returned HTTP ", result$status)
    }

    Sys.sleep(REQUEST_PAUSE_S)
  }

  n_after <- length(list.files(NEW_DIR, pattern = "\\.rds$"))
  if (n_after == n_before) {
    log_line("No progress this pass -- backing off %d min before retrying.", STALL_BACKOFF_S / 60)
    Sys.sleep(STALL_BACKOFF_S)
  }
}

# ---- 4. Assemble the delta CSV in the same schema as comments_raw.csv ----
fetched_files <- list.files(NEW_DIR, pattern = "\\.rds$", full.names = TRUE)
if (length(fetched_files) == 0) {
  log_line("No new comment files to assemble.")
  quit(save = "no")
}

new_rows <- dplyr::bind_rows(lapply(fetched_files, readRDS))
new_rows <- new_rows[, names(existing)]  # enforce identical column order

out_path <- file.path(RAW_DIR, paste0("comments_new_", stamp, ".csv"))
write_csv(new_rows, out_path, na = "")

n_missing <- length(new_ids) - nrow(new_rows)
log_line("Wrote %d new comment row(s) to %s.", nrow(new_rows), out_path)
if (n_missing > 0) {
  log_line("%d new comment(s) still missing -- rerun this script to keep retrying.", n_missing)
}
log_line("comments_raw.csv was NOT modified -- review %s and append manually.", out_path)
