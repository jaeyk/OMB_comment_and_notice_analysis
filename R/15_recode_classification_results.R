# Recodes data/processed/classification_results.csv (Betsy Pleasants's OpenAI-
# based classification run -- see docs/CLASSIFICATION_RESULTS.md) per Maria
# Folino Gallo's post-hoc review of the output, adding three phrase-based
# topic rules:
#
#   Topic #20 (NEW, see docs/CODEBOOK.md's Task 2 addendum): "waste, fraud,
#     or abuse" protections -- a primary pro-rule argument not covered by
#     the original 19-point codebook, which was built from an
#     opposition-framed source and under-specifies the "for" side (see
#     CODEBOOK.md's own "Using this codebook" note).
#   Topic #9 (E-Verify mandate): broadened to also match "strengthening
#     verification requirements" phrasing, not just literal "E-Verify"
#     mentions.
#   Topic #19 (OMB institutional oversight authority): broadened to match
#     the general phrase "OMB oversight", wider than the narrow original
#     Substack-sourced definition -- an intentional, documented departure
#     (see docs/CODEBOOK.md).
#
# Stance for each newly-added topic is set to the COMMENT'S OWN overall
# rule_stance, not hardcoded to "support" -- checked empirically before
# implementing (docs/CLASSIFICATION_RESULTS.md's Recoding section): topic
# 20 matches split 217 support/120 oppose/4 mixed, and topic 19's matches
# were 18 oppose/1 unclear/0 support, the reverse of the "cited by
# supporters" premise the recoding request was based on. Hardcoding
# [support] would have been wrong for a large share of topic 20 and
# backwards for nearly all of topic 19. Rows with rule_stance == "unclear"
# are left un-recoded for that topic (no valid support/oppose/mixed value
# to assign) and flagged in recode_notes instead.
#
# Reads the full (untruncated) comment text from comments_latest.rds via
# example_comment_id -> comment_id, rather than classification_results.csv's
# own `preview` column, which is truncated at 5,000 characters.
#
# Writes data/processed/classification_results_combined.csv: every original
# column UNCHANGED (topics_invoked/n_topics_invoked stay exactly as the
# source classification run produced them), plus three new columns holding
# the recoded version -- topics_invoked_recoded, n_topics_invoked_recoded,
# recode_notes -- so both versions sit side by side in one file rather than
# overwriting the original or requiring a diff across two separate files.
# Neither file is tracked in git (both live under the gitignored
# data/processed/, see .gitignore).

source("R/00_setup.R")
library(readr)
library(stringr)

results_path <- "data/processed/classification_results.csv"
comments_path <- file.path(PROCESSED_DIR, "comments_latest.rds")
if (!file.exists(results_path)) stop("Expected ", results_path, " -- see docs/CLASSIFICATION_RESULTS.md.")
if (!file.exists(comments_path)) stop("Expected ", comments_path, " -- run R/04_prepare_analysis_dataset.R first.")

d <- readr::read_csv(results_path, show_col_types = FALSE)
comments <- readRDS(comments_path)

full_text <- comments$Comment[match(d$example_comment_id, comments$comment_id)]
if (any(is.na(full_text))) {
  warning(sum(is.na(full_text)), " example_comment_id value(s) had no match in comments_latest.rds -- see docs/CLASSIFICATION_RESULTS.md's known-issues section (duplicated ids).")
}

## --- Phrase patterns, calibrated against real matches (see docs/CLASSIFICATION_RESULTS.md) ---

RULES <- list(
  list(id = 20, label = "Waste, fraud, and abuse protections",
       pattern = regex("waste,?\\s*fraud,?\\s*(or|and)?\\s*abuse", ignore_case = TRUE)),
  list(id = 9, label = "E-Verify mandate",
       pattern = regex("strengthen(ing)?\\s+(identity\\s+)?verification\\s+requirements?", ignore_case = TRUE)),
  list(id = 19, label = "OMB institutional oversight authority",
       pattern = regex("\\bOMB\\s+oversight\\b", ignore_case = TRUE))
)

## --- Parse the existing packed "topics_invoked" string into id/label/stance rows ---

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
  notes <- character(0)

  for (rule in RULES) {
    already_present <- rule$id %in% topics$id
    matched <- !is.na(text) && str_detect(text, rule$pattern)
    if (matched && !already_present) {
      if (is.na(rule_stance) || rule_stance == "unclear") {
        notes <- c(notes, sprintf("topic%d_matched_but_rule_stance_unclear_skipped", rule$id))
        next
      }
      topics <- rbind(topics, data.frame(id = rule$id, label = rule$label, stance = rule_stance))
      notes <- c(notes, sprintf("topic%d_added[%s]", rule$id, rule_stance))
    }
  }

  list(
    topics_invoked = format_topics(topics),
    n_topics_invoked = nrow(topics),
    recode_notes = if (length(notes) == 0) NA_character_ else paste(notes, collapse = "; ")
  )
}

recoded <- purrr::pmap(
  list(d$topics_invoked, d$rule_stance, full_text),
  recode_row
)

# Original topics_invoked/n_topics_invoked columns are left exactly as read
# in -- only new columns are added, so this file is "the original plus the
# recoded version," not a replacement of it.
d_combined <- d |>
  dplyr::mutate(
    topics_invoked_recoded = purrr::map_chr(recoded, "topics_invoked"),
    n_topics_invoked_recoded = purrr::map_int(recoded, "n_topics_invoked"),
    recode_notes = purrr::map_chr(recoded, "recode_notes")
  )

readr::write_csv(d_combined, "data/processed/classification_results_combined.csv")

## --- Summary ---

n_changed <- sum(!is.na(d_combined$recode_notes) & grepl("_added\\[", d_combined$recode_notes))
cat(sprintf("Recoded %d of %d distinct texts (at least one topic added).\n", n_changed, nrow(d)))
for (rule in RULES) {
  added <- grepl(sprintf("topic%d_added", rule$id), d_combined$recode_notes)
  skipped <- grepl(sprintf("topic%d_matched_but_rule_stance_unclear_skipped", rule$id), d_combined$recode_notes)
  cat(sprintf(
    "  Topic %d (%s): %d distinct texts added (%d raw comments via n_copies), %d skipped (rule_stance unclear)\n",
    rule$id, rule$label, sum(added), sum(d_combined$n_copies[added]), sum(skipped)
  ))
}
cat("\nWritten to data/processed/classification_results_combined.csv -- original topics_invoked/n_topics_invoked columns unchanged, recoded version in topics_invoked_recoded/n_topics_invoked_recoded.\n")
