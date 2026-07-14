# Shared config sourced by every extraction script. Run scripts from the repo root
# (e.g. `Rscript R/01_get_document.R`), not from inside R/.
#
# Known regulationsdotgov bug (commit cc454774, still present as of this writing):
# get_comment_details_content() and get_document_details_content() reference an
# undefined `api_key` variable in their 429-retry branch, so a rate-limited call
# throws "object 'api_key' not found" instead of backing off and retrying. In
# get_comment_details() that crash is swallowed by an outer tryCatch and the id
# is dropped with no pause -- so once you're rate-limited, the rest of a batch
# fails almost instantly rather than backing off gracefully. R/01 and R/03 in
# this pipeline work around it with their own retry/pacing/resumability instead
# of relying on the package's internal retry. get_commentsOnId() does not have
# this bug (its own api_key variable is initialized before the retry branch).

suppressPackageStartupMessages({
  library(dplyr)
  library(purrr)
  library(jsonlite)
  library(regulationsdotgov)
})

if (file.exists(".Renviron")) readRenviron(".Renviron")

# Key resolution order:
#   1. macOS Keychain via keyring (encrypted at rest; `keyring::key_set_with_value(
#      service = "regulationsdotgov_api_key", username = "default", password = "...")`
#      to (re)store one -- never commit a real key to a script or to .Renviron).
#   2. REGULATIONS_GOV_API_KEYS env var (from .Renviron, gitignored) -- comma-separated
#      for multiple keys. Portable fallback for machines without Keychain (e.g. CI).
api_keys <- character(0)
if (requireNamespace("keyring", quietly = TRUE)) {
  api_keys <- tryCatch(
    keyring::key_get("regulationsdotgov_api_key", "default"),
    error = function(e) character(0)
  )
}
if (length(api_keys) == 0 || identical(api_keys, "")) {
  api_keys <- Sys.getenv("REGULATIONS_GOV_API_KEYS")
  if (identical(api_keys, "")) {
    stop(
      "No API key found. Either store one in Keychain (see comment above) or ",
      "copy .Renviron.example to .Renviron and fill in a key from ",
      "https://open.gsa.gov/api/regulationsgov/."
    )
  }
}
# Comma-separated keys are supported from either source (Keychain or env
# var) so multiple keys can be cycled through to raise the effective
# per-docket rate-limit budget.
api_keys <- trimws(strsplit(api_keys, ",")[[1]])

DOCKET_ID   <- "OMB-2026-0034"
DOCUMENT_ID <- "OMB-2026-0034-0001"

# Pinned commit of judgelord/regulationsdotgov (no CRAN release exists).
# Reinstall with: remotes::install_github(paste0("judgelord/regulationsdotgov@", REGULATIONSDOTGOV_COMMIT))
REGULATIONSDOTGOV_COMMIT <- "cc454774a4e0c45e9a5983d46da7c38fc764be90"

RAW_DIR       <- "data/raw"
PROCESSED_DIR <- "data/processed"
dir.create(RAW_DIR, recursive = TRUE, showWarnings = FALSE)
dir.create(PROCESSED_DIR, recursive = TRUE, showWarnings = FALSE)

# UTC timestamp used to name every snapshot this pipeline writes, so raw pulls
# and the manifests describing them always share a retrieval timestamp.
snapshot_stamp <- function() format(Sys.time(), "%Y%m%dT%H%M%SZ", tz = "UTC")

latest_file <- function(dir, pattern) {
  files <- list.files(dir, pattern = pattern, full.names = TRUE)
  if (length(files) == 0) return(NA_character_)
  files[order(files, decreasing = TRUE)][1]
}

# Shared commenter-type classification (used by R/11 and R/12) -- see R/11's
# header comment for the full rationale. Government Agency is entirely
# empty in this docket (0 rows), so there is no "government" bucket here;
# a docket where that's populated would need a 4th category added.
classify_commenter_type <- function(df) {
  is_blank <- function(x) is.na(x) | trimws(x) == ""
  full_name <- trimws(paste(dplyr::coalesce(df$`First Name`, ""), dplyr::coalesce(df$`Last Name`, "")))
  dplyr::case_when(
    !is_blank(df$`Organization Name`) ~ "organization",
    grepl("\\banon\\w*\\b", full_name, ignore.case = TRUE) | is_blank(full_name) ~ "anonymous",
    TRUE ~ "individual"
  )
}
