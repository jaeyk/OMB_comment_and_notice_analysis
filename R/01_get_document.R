# Resolve OMB-2026-0034-0001's internal objectId, which get_commentsOnId()
# requires and which is not the same as the human-readable document ID.
#
# Wrapped in a manual retry because get_document_details()'s own 429 handling
# is broken -- see the note in R/00_setup.R.

source("R/00_setup.R")

fetch_document <- function(max_attempts = 5, pause_s = 65) {
  for (attempt in seq_len(max_attempts)) {
    result <- tryCatch(
      get_document_details(id = DOCUMENT_ID, api_keys = api_keys),
      error = function(e) {
        message("Attempt ", attempt, "/", max_attempts, " failed: ", conditionMessage(e))
        NULL
      }
    )
    if (!is.null(result) && DOCUMENT_ID %in% result$id) return(result)
    if (attempt < max_attempts) {
      message("Retrying in ", pause_s, "s (likely rate-limited).")
      Sys.sleep(pause_s)
    }
  }
  stop("Could not fetch ", DOCUMENT_ID, " after ", max_attempts, " attempts.")
}

document <- fetch_document()

row <- document[document$id == DOCUMENT_ID, , drop = FALSE][1, ]
if (nrow(row) == 0 || is.na(row$objectId)) {
  stop("Could not resolve objectId for ", DOCUMENT_ID, " from the API response.")
}

stamp <- snapshot_stamp()
saveRDS(document, file.path(RAW_DIR, paste0("document_", stamp, ".rds")))
saveRDS(row$objectId, file.path(RAW_DIR, "object_id_current.rds"))

cat(sprintf(
  "%s -> objectId=%s | comment window %s to %s | openForComment=%s\n",
  DOCUMENT_ID, row$objectId, row$commentStartDate, row$commentEndDate, row$openForComment
))
