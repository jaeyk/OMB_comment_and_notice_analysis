# Fetch full comment text + attachment metadata for every comment id found by
# R/02_get_comments.R. One id = one API call, so for a docket this size
# (51,050 comments as of the 2026-07-09 snapshot) this is rate-limited over
# many hours/days at a single key's ~1000 requests/hour.
#
# get_comment_details()'s own rate-limit retry is broken (see R/00_setup.R),
# so instead of trusting it we: fetch in small batches, cache one file per
# comment id (safely resumable/interruptible), and detect stalls -- if a full
# pass over all remaining ids saves zero new files, we're rate-limited, so
# back off for STALL_BACKOFF_S rather than spinning through the whole
# remaining set pointlessly. Designed to be started once (e.g. via nohup) and
# left running unattended until it converges or is interrupted; if
# interrupted, just rerun it -- already-fetched ids are skipped.

source("R/00_setup.R")

meta_file <- latest_file(RAW_DIR, "^comments_meta_.*\\.rds$")
if (is.na(meta_file)) stop("No comments metadata found. Run R/02_get_comments.R first.")
comments_meta <- readRDS(meta_file)

details_dir <- file.path(RAW_DIR, "comment_details")
dir.create(details_dir, showWarnings = FALSE)

BATCH_SIZE       <- 20
BATCH_PAUSE_S    <- 3
STALL_BACKOFF_S  <- 20 * 60
MAX_PASSES       <- 100000 # safety ceiling; convergence is the real stop condition

log_line <- function(...) {
  cat(sprintf("[%s] ", format(Sys.time(), "%Y-%m-%d %H:%M:%S %Z")), sprintf(...), "\n", sep = "")
  flush(stdout())
}

for (pass in seq_len(MAX_PASSES)) {
  already_fetched <- tools::file_path_sans_ext(list.files(details_dir, pattern = "\\.rds$"))
  to_fetch <- setdiff(comments_meta$id, already_fetched)

  log_line(
    "pass %d | %d of %d comments fetched | %d remaining",
    pass, length(already_fetched), nrow(comments_meta), length(to_fetch)
  )

  if (length(to_fetch) == 0) {
    log_line("All comments fetched.")
    break
  }

  n_before <- length(already_fetched)
  batches <- split(to_fetch, ceiling(seq_along(to_fetch) / BATCH_SIZE))

  for (i in seq_along(batches)) {
    batch_ids <- batches[[i]]

    batch_details <- tryCatch(
      get_comment_details(id = batch_ids, api_keys = api_keys),
      error = function(e) {
        message("  batch failed: ", conditionMessage(e))
        NULL
      }
    )

    if (!is.null(batch_details) && nrow(batch_details) > 0) {
      for (cid in unique(batch_details$id)) {
        saveRDS(
          batch_details[batch_details$id == cid, , drop = FALSE],
          file.path(details_dir, paste0(cid, ".rds"))
        )
      }
    }

    if (i %% 10 == 0 || i == length(batches)) {
      n_now <- length(list.files(details_dir, pattern = "\\.rds$"))
      log_line("  batch %d/%d | %d fetched so far this run-wide", i, length(batches), n_now)
    }

    Sys.sleep(BATCH_PAUSE_S)
  }

  n_after <- length(list.files(details_dir, pattern = "\\.rds$"))
  if (n_after == n_before) {
    log_line(
      "No progress this pass (likely rate-limited) -- backing off %d min before retrying.",
      STALL_BACKOFF_S / 60
    )
    Sys.sleep(STALL_BACKOFF_S)
  }
}

n_done <- length(list.files(details_dir, pattern = "\\.rds$"))
n_missing <- nrow(comments_meta) - n_done
log_line("Done: %d/%d comments fetched.", n_done, nrow(comments_meta))
if (n_missing > 0) {
  log_line("%d still missing -- rerun this script to keep retrying.", n_missing)
}
