# Completes R/18's attachment-informed reclassification for TOPIC-level
# (Goal 2) data, not just rule_stance -- so R/17's figures can be rebuilt
# from a single, fully-consistent file instead of mixing pre- and
# post-attachment topic data.
#
# Why this is a separate step from R/18: the 258 attachment-reclassified
# comments (R/18) came back with topic{n}_stance_from_attachment columns in
# python/codebook_hypotheses.json's ORIGINAL 19-topic numbering -- but
# classification_joined_raw.csv's topics_invoked_recoded column (R/15/R/16)
# uses a RECODED scheme (topic #20 added, #9/#19 broadened via phrase
# matching against the full comment text). Those weren't comparable as-is
# (R/18's own header comment flagged this explicitly). This script closes
# that gap by:
#   1. Packing topic{n}_stance_from_attachment into the same
#      "N. Label [stance]; ..." string format as topics_invoked, for the 258
#      reclassified comments (their ORIGINAL topics_invoked was empty/NA --
#      they were "unclear" with nothing to invoke a topic from).
#   2. Re-running R/15's EXACT recode rules (topic 20/9/19 phrase patterns)
#      against webform+attachment text for those same 258 comments, so
#      topics_invoked_recoded is built the same way for old and new data --
#      not reimplemented from scratch, copied verbatim from R/15 to avoid
#      silent drift between the two.
# For every other comment, topics_invoked/topics_invoked_recoded pass
# through unchanged from R/16's output.
#
# Output: data/processed/classification_joined_final.csv, same column shape
# as classification_joined_raw.csv (rule_stance, topics_invoked,
# n_topics_invoked, topics_invoked_recoded, n_topics_invoked_recoded,
# commenter_type, org_type) but with rule_stance = rule_stance_final and
# both topic columns reflecting the attachment update -- a drop-in
# replacement for R/17's input, needing no changes to R/17's own logic.

source("R/00_setup.R")
library(readr)
library(stringr)

joined_path <- file.path(PROCESSED_DIR, "classification_joined_with_attachments.csv")
attachment_text_path <- file.path(PROCESSED_DIR, "attachment_text.csv")
comments_raw_path <- file.path(RAW_DIR, "comments_raw.csv")
codebook_path <- "python/codebook_hypotheses.json"

if (!file.exists(joined_path)) stop("Expected ", joined_path, " -- run R/18_join_attachment_reclassification.R first.")
if (!file.exists(attachment_text_path)) stop("Expected ", attachment_text_path, " -- run python/extract_attachments.py first.")

d <- readr::read_csv(joined_path, show_col_types = FALSE)
attachment_text <- readr::read_csv(attachment_text_path, show_col_types = FALSE) |>
  dplyr::select(comment_id, attachment_text)
comments_raw <- readr::read_csv(comments_raw_path, show_col_types = FALSE) |>
  dplyr::rename(comment_id = `Document ID`) |>
  dplyr::select(comment_id, webform_text = Comment)
codebook <- jsonlite::fromJSON(codebook_path)$topics

topic_labels <- setNames(codebook$label, codebook$id)
topic_stance_cols <- grep("^topic\\d+_stance_from_attachment$", names(d), value = TRUE)
topic_ids <- as.integer(gsub("topic(\\d+)_stance_from_attachment", "\\1", topic_stance_cols))

## --- Step 1: pack topic{n}_stance_from_attachment into a topics_invoked-style string ---

pack_topics_from_wide <- function(row) {
  invoked <- character(0)
  for (tid in topic_ids) {
    stance <- row[[paste0("topic", tid, "_stance_from_attachment")]]
    if (!is.na(stance) && stance %in% c("support", "oppose", "mixed")) {
      invoked <- c(invoked, sprintf("%d. %s [%s]", tid, topic_labels[[as.character(tid)]], stance))
    }
  }
  if (length(invoked) == 0) return(list(topics_invoked = NA_character_, n_topics_invoked = 0L))
  list(topics_invoked = paste(invoked, collapse = "; "), n_topics_invoked = length(invoked))
}

## --- Step 2: R/15's exact recode rules (topic 20/9/19 phrase matching), copied verbatim ---

RECODE_RULES <- list(
  list(id = 20, label = "Waste, fraud, and abuse protections",
       pattern = regex("waste,?\\s*fraud,?\\s*(or|and)?\\s*abuse", ignore_case = TRUE)),
  list(id = 9, label = "E-Verify mandate",
       pattern = regex("strengthen(ing)?\\s+(identity\\s+)?verification\\s+requirements?", ignore_case = TRUE)),
  list(id = 19, label = "OMB institutional oversight authority",
       pattern = regex("\\bOMB\\s+oversight\\b", ignore_case = TRUE))
)

parse_topics <- function(s) {
  if (is.na(s) || trimws(s) == "") return(data.frame(id = integer(0), label = character(0), stance = character(0)))
  entries <- str_split(s, ";\\s*")[[1]]
  m <- str_match(entries, "^(\\d+)\\.\\s*(.+?)\\s*\\[(\\w+)\\]$")
  data.frame(id = as.integer(m[, 2]), label = m[, 3], stance = m[, 4])
}

format_topics <- function(df) {
  if (nrow(df) == 0) return(NA_character_)
  df <- df[order(df$id), ]
  paste(sprintf("%d. %s [%s]", df$id, df$label, df$stance), collapse = "; ")
}

recode_row <- function(topics_invoked_str, rule_stance, text) {
  topics <- parse_topics(topics_invoked_str)
  for (rule in RECODE_RULES) {
    already_present <- rule$id %in% topics$id
    matched <- !is.na(text) && str_detect(text, rule$pattern)
    if (matched && !already_present && !is.na(rule_stance) && rule_stance != "unclear") {
      topics <- rbind(topics, data.frame(id = rule$id, label = rule$label, stance = rule_stance))
    }
  }
  list(topics_invoked = format_topics(topics), n_topics_invoked = nrow(topics))
}

## --- Apply both steps to the 258 reclassified rows only ---

to_update <- d |>
  dplyr::filter(attachment_reclassified) |>
  dplyr::left_join(attachment_text, by = "comment_id") |>
  dplyr::left_join(comments_raw, by = "comment_id") |>
  dplyr::mutate(full_text = paste(dplyr::coalesce(webform_text, ""), dplyr::coalesce(attachment_text, "")))

packed <- purrr::map(seq_len(nrow(to_update)), function(i) pack_topics_from_wide(to_update[i, ]))
to_update$topics_invoked_new <- purrr::map_chr(packed, "topics_invoked")
to_update$n_topics_invoked_new <- purrr::map_int(packed, "n_topics_invoked")

recoded <- purrr::pmap(
  list(to_update$topics_invoked_new, to_update$rule_stance_final, to_update$full_text),
  recode_row
)
to_update$topics_invoked_recoded_new <- purrr::map_chr(recoded, "topics_invoked")
to_update$n_topics_invoked_recoded_new <- purrr::map_int(recoded, "n_topics_invoked")

updates <- to_update |>
  dplyr::select(
    comment_id, topics_invoked_new, n_topics_invoked_new,
    topics_invoked_recoded_new, n_topics_invoked_recoded_new
  )

## --- Merge back: reclassified rows get the new topic columns, everyone else unchanged ---

final <- d |>
  dplyr::left_join(updates, by = "comment_id") |>
  dplyr::mutate(
    rule_stance = rule_stance_final,
    topics_invoked = dplyr::coalesce(topics_invoked_new, topics_invoked),
    n_topics_invoked = dplyr::coalesce(n_topics_invoked_new, n_topics_invoked),
    topics_invoked_recoded = dplyr::coalesce(topics_invoked_recoded_new, topics_invoked_recoded),
    n_topics_invoked_recoded = dplyr::coalesce(n_topics_invoked_recoded_new, n_topics_invoked_recoded)
  ) |>
  dplyr::select(
    comment_id, commenter_type, org_type, rule_stance,
    topics_invoked, n_topics_invoked, topics_invoked_recoded, n_topics_invoked_recoded
  )

out_path <- file.path(PROCESSED_DIR, "classification_joined_final.csv")
readr::write_csv(final, out_path)

cat(sprintf(
  "Finalized topic data for %d attachment-reclassified comments (of %d total). Written to %s.\n",
  sum(d$attachment_reclassified), nrow(final), out_path
))
cat("Same column shape as classification_joined_raw.csv -- drop-in replacement for R/17's input.\n")
