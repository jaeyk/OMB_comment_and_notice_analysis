# Pull comment metadata/IDs for the document. get_commentsOnId() handles
# pagination past the API's 500-record page cap internally (it windows
# repeated calls by lastModifiedDate), so no manual pagination is needed here.

source("R/00_setup.R")

object_id_file <- file.path(RAW_DIR, "object_id_current.rds")
if (!file.exists(object_id_file)) stop("Run R/01_get_document.R first.")
object_id <- readRDS(object_id_file)

comments_meta <- get_commentsOnId(objectId = object_id, api_keys = api_keys)
if (is.null(comments_meta) || nrow(comments_meta) == 0) {
  stop("get_commentsOnId() returned no comments -- check object_id and API key.")
}

stamp <- snapshot_stamp()
saveRDS(comments_meta, file.path(RAW_DIR, paste0("comments_meta_", stamp, ".rds")))

manifest <- list(
  retrieved_at = stamp,
  docket_id = DOCKET_ID,
  document_id = DOCUMENT_ID,
  object_id = object_id,
  n_comments_retrieved = nrow(comments_meta),
  regulationsdotgov_commit = REGULATIONSDOTGOV_COMMIT
)
write(
  jsonlite::toJSON(manifest, auto_unbox = TRUE, pretty = TRUE),
  file.path(RAW_DIR, paste0("manifest_comments_meta_", stamp, ".json"))
)

cat(sprintf("Retrieved metadata for %d comments as of %s.\n", nrow(comments_meta), stamp))
cat("Cross-check this count against the docket's reported comment total on regulations.gov ")
cat("before proceeding to R/03_get_comment_details.R.\n")
