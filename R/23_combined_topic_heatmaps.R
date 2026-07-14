# Rebuilds R/17's topic x commenter_type heatmap (recoded scheme, plus its
# oppose-only/support-only splits) over the COMBINED corpus -- original
# 50,022 text-bearing comments (classification_joined_final.csv) PLUS the
# 1,267 post-deadline comments classified in R/22 -- so the original-only
# heatmaps already in outputs/classification_results/ can be compared
# directly against a same-shape "with new data" version. Nothing existing
# is overwritten; new files get a "_combined" suffix.
#
# The new batch only has ONE classification (python/classify_stance_openai_v2.py's
# native output), which already includes the broadened topic 19 + native
# topic 20 -- there's no separate "original, un-recoded" version of it to
# build an "original scheme" combined heatmap from, so this script only
# produces combined versions of the RECODED-scheme heatmaps (R/17's 2b/2c/2d),
# not a combined 2a.
#
# Plotting code (palette, theme_viz, TOPIC_LABELS, build_topic_heatmap_table*,
# plot_topic_heatmap) is copied verbatim from R/17_stance_topic_figures.R
# rather than sourced, matching the precedent R/19 already set for the same
# reason: R/17 is a top-to-bottom script (reads/writes files as a side
# effect of loading), not a function library, so re-running it via source()
# to reach its helpers isn't safe here.
#
# IMPORTANT CAVEAT (see docs/CLASSIFICATION_RESULTS.md's "Post-comment-period
# update" section): topic 19's rate is NOT directly comparable between the
# original (regex-recoded) and new (v2 native) methodology -- the new
# batch's topic 19 rate (41.36%) is roughly 4x the original's (10.70%),
# very likely a methodology artifact (an over-broad prompt description),
# not a real substantive difference. This script still includes topic 19 in
# the combined heatmap for completeness, but read that row with that
# caveat in mind -- don't treat a shift there as evidence of anything.

source("R/00_setup.R")
suppressPackageStartupMessages({
  library(readr)
  library(stringr)
  library(ggplot2)
})

original_path <- file.path(PROCESSED_DIR, "classification_joined_final.csv")
if (!file.exists(original_path)) {
  original_path <- file.path(PROCESSED_DIR, "classification_joined_raw.csv")
  if (!file.exists(original_path)) stop("Expected classification_joined_final.csv or classification_joined_raw.csv -- run R/16 (and R/18-19) first.")
}
new_path <- file.path(PROCESSED_DIR, "new_comments_with_stance_v2.rds")
if (!file.exists(new_path)) stop("Expected ", new_path, " -- run R/20-22 first.")

original <- readr::read_csv(original_path, show_col_types = FALSE) |>
  dplyr::select(commenter_type, rule_stance, topics_invoked_recoded)

new_with_stance <- readRDS(new_path)
new_with_stance$commenter_type <- classify_commenter_type(new_with_stance)

## --- Pack new batch's wide topic{id}_stance columns into the same
## "id. Label [stance]; ..." string format as topics_invoked_recoded ------

TOPIC_LABELS <- c(
  "1" = "Political control of awards", "2" = "Peer review non-binding",
  "3" = "\"Gold standard science\"", "4" = "Mid-award termination",
  "5" = "DEI/gender restrictions", "6" = "Int'l collaboration limits",
  "7" = "Domestic-first framework", "8" = "Org. affiliation disqualification",
  "9" = "E-Verify mandate", "10" = "OMB direct binding authority",
  "11" = "Conference pre-approval", "12" = "Professional membership restr.",
  "13" = "Publication costs unallowable", "14" = "Public communication restricted",
  "15" = "Issue advocacy prohibition", "16" = "Align w/ admin. policies",
  "17" = "Posting exemptions", "18" = "Nonprofit eligibility restr.",
  "19" = "OMB oversight*",
  "20" = "Waste/fraud/abuse protections"
)

topic_stance_cols <- grep("^topic\\d+_stance$", names(new_with_stance), value = TRUE)
topic_ids <- as.integer(gsub("topic(\\d+)_stance", "\\1", topic_stance_cols))

pack_topics <- function(row) {
  invoked <- character(0)
  for (tid in topic_ids) {
    stance <- row[[paste0("topic", tid, "_stance")]]
    if (!is.na(stance) && stance != "not_invoked") {
      label <- unname(TOPIC_LABELS[as.character(tid)])
      invoked <- c(invoked, sprintf("%d. %s [%s]", tid, label, stance))
    }
  }
  if (length(invoked) == 0) return(NA_character_)
  paste(invoked, collapse = "; ")
}

new_with_stance$topics_invoked_recoded <- vapply(
  seq_len(nrow(new_with_stance)),
  function(i) pack_topics(new_with_stance[i, , drop = FALSE]),
  character(1)
)

new_packed <- new_with_stance |>
  dplyr::select(commenter_type, rule_stance, topics_invoked_recoded)

combined <- dplyr::bind_rows(original, new_packed)

cat(sprintf(
  "Combined corpus: %d comments (%d original + %d new).\n",
  nrow(combined), nrow(original), nrow(new_packed)
))

## --- Copied verbatim from R/17_stance_topic_figures.R (see header note) ---

out_dir <- "outputs/classification_results"
fig_dir <- file.path(out_dir, "figures")
dir.create(fig_dir, recursive = TRUE, showWarnings = FALSE)

SEQUENTIAL_BLUE <- c("#cde2fb", "#9ec5f4", "#5598e7", "#2a78d6", "#104281")
SURFACE_LIGHT <- "#fcfcfb"
INK_PRIMARY <- "#0b0b0b"
INK_SECONDARY <- "#52514e"
GRIDLINE <- "#e1e0d9"

theme_viz <- function() {
  theme_minimal(base_family = "sans") +
    theme(
      plot.background = element_rect(fill = SURFACE_LIGHT, color = NA),
      panel.background = element_rect(fill = SURFACE_LIGHT, color = NA),
      panel.grid.major = element_line(color = GRIDLINE, linewidth = 0.3),
      panel.grid.minor = element_blank(),
      axis.text = element_text(color = INK_SECONDARY),
      axis.title = element_text(color = INK_SECONDARY),
      plot.title = element_text(color = INK_PRIMARY, face = "bold", hjust = 0),
      plot.subtitle = element_text(color = INK_SECONDARY, hjust = 0),
      legend.text = element_text(color = INK_SECONDARY),
      legend.title = element_text(color = INK_SECONDARY)
    )
}

commenter_type_labels <- c(individual = "Individual", anonymous = "Anonymous", organization = "Organization")

parse_topic_ids <- function(s) {
  if (is.na(s) || trimws(s) == "") return(integer(0))
  entries <- str_split(s, ";\\s*")[[1]]
  as.integer(str_match(entries, "^(\\d+)\\.")[, 2])
}

parse_topic_entries <- function(s) {
  if (is.na(s) || trimws(s) == "") {
    return(data.frame(topic_id = integer(0), topic_stance = character(0)))
  }
  entries <- str_split(s, ";\\s*")[[1]]
  m <- str_match(entries, "^(\\d+)\\.\\s*.+?\\s*\\[(\\w+)\\]$")
  data.frame(topic_id = as.integer(m[, 2]), topic_stance = m[, 3])
}

build_topic_heatmap_table <- function(df, topics_col) {
  topic_lists <- purrr::map(df[[topics_col]], parse_topic_ids)
  n_topics_per_row <- purrr::map_int(topic_lists, length)
  long <- data.frame(
    row_idx = rep(seq_len(nrow(df)), times = n_topics_per_row),
    topic_id = unlist(topic_lists)
  )
  long$commenter_type <- df$commenter_type[long$row_idx]

  group_totals <- df |>
    dplyr::filter(!is.na(commenter_type)) |>
    dplyr::count(commenter_type, name = "group_total")

  long |>
    dplyr::filter(!is.na(commenter_type)) |>
    dplyr::count(commenter_type, topic_id, name = "n") |>
    dplyr::left_join(group_totals, by = "commenter_type") |>
    dplyr::mutate(
      pct = round(100 * n / group_total, 2),
      topic_label = TOPIC_LABELS[as.character(topic_id)]
    )
}

build_topic_heatmap_table_by_stance <- function(df, topics_col, stance_filter) {
  entry_lists <- purrr::map(df[[topics_col]], parse_topic_entries)
  n_per_row <- purrr::map_int(entry_lists, nrow)
  long <- dplyr::bind_rows(entry_lists)
  long$row_idx <- rep(seq_len(nrow(df)), times = n_per_row)
  long$commenter_type <- df$commenter_type[long$row_idx]
  long <- long[long$topic_stance == stance_filter & !is.na(long$topic_stance), ]

  group_totals <- df |>
    dplyr::filter(!is.na(commenter_type)) |>
    dplyr::count(commenter_type, name = "group_total")

  long |>
    dplyr::filter(!is.na(commenter_type)) |>
    dplyr::count(commenter_type, topic_id, name = "n") |>
    dplyr::left_join(group_totals, by = "commenter_type") |>
    dplyr::mutate(
      pct = round(100 * n / group_total, 2),
      topic_label = TOPIC_LABELS[as.character(topic_id)]
    )
}

plot_topic_heatmap <- function(table, title_suffix) {
  table_plot <- table |>
    dplyr::mutate(
      commenter_type_label = factor(commenter_type_labels[commenter_type], levels = commenter_type_labels),
      topic_label = factor(topic_label, levels = rev(TOPIC_LABELS))
    )
  ggplot(table_plot, aes(x = commenter_type_label, y = topic_label, fill = pct)) +
    geom_tile(color = SURFACE_LIGHT, linewidth = 1) +
    geom_text(aes(label = paste0(pct, "%")), size = 2.8, color = INK_PRIMARY) +
    scale_fill_gradientn(colors = SEQUENTIAL_BLUE, name = "% of group\ninvoking topic") +
    labs(
      title = paste("Topic invocation rate by commenter type —", title_suffix),
      subtitle = "Cell = % of that commenter type's classified comments invoking the topic (multi-label)",
      caption = "* Topic 19's rate isn't directly comparable pre/post -- likely a methodology artifact, see docs/CLASSIFICATION_RESULTS.md",
      x = NULL, y = NULL
    ) +
    theme_viz() +
    theme(
      panel.grid = element_blank(), axis.text.y = element_text(size = 8),
      plot.caption = element_text(color = INK_SECONDARY, hjust = 0, size = 7)
    )
}

## --- Combined heatmaps: recoded scheme (all), oppose-only, support-only --

topic_table_combined <- build_topic_heatmap_table(combined, "topics_invoked_recoded")
topic_table_combined_oppose <- build_topic_heatmap_table_by_stance(combined, "topics_invoked_recoded", "oppose")
topic_table_combined_support <- build_topic_heatmap_table_by_stance(combined, "topics_invoked_recoded", "support")

readr::write_csv(topic_table_combined, file.path(out_dir, "topic_by_commenter_type_combined.csv"))
readr::write_csv(topic_table_combined_oppose, file.path(out_dir, "topic_by_commenter_type_combined_oppose.csv"))
readr::write_csv(topic_table_combined_support, file.path(out_dir, "topic_by_commenter_type_combined_support.csv"))

p_combined <- plot_topic_heatmap(topic_table_combined, "combined")
p_combined_oppose <- plot_topic_heatmap(topic_table_combined_oppose, "combined, oppose only")
p_combined_support <- plot_topic_heatmap(topic_table_combined_support, "combined, support only")

ggsave(file.path(fig_dir, "topic_by_commenter_type_combined.png"), p_combined, width = 8, height = 7, dpi = 200, bg = SURFACE_LIGHT)
ggsave(file.path(fig_dir, "topic_by_commenter_type_combined_oppose.png"), p_combined_oppose, width = 8, height = 7, dpi = 200, bg = SURFACE_LIGHT)
ggsave(file.path(fig_dir, "topic_by_commenter_type_combined_support.png"), p_combined_support, width = 8, height = 7, dpi = 200, bg = SURFACE_LIGHT)

## --- Print a direct before/after diff (recoded original vs. combined) ----

topic_table_original_recoded <- build_topic_heatmap_table(original, "topics_invoked_recoded")

diff_table <- topic_table_original_recoded |>
  dplyr::select(commenter_type, topic_id, topic_label, pct_original = pct) |>
  dplyr::full_join(
    topic_table_combined |> dplyr::select(commenter_type, topic_id, pct_combined = pct),
    by = c("commenter_type", "topic_id")
  ) |>
  dplyr::mutate(diff_pct = round(pct_combined - pct_original, 2)) |>
  dplyr::arrange(dplyr::desc(abs(diff_pct)))

readr::write_csv(diff_table, file.path(out_dir, "topic_by_commenter_type_original_vs_combined_diff.csv"))

cat("\nLargest original -> combined shifts (by commenter type x topic, percentage points):\n")
print(head(diff_table, 10))
cat(sprintf(
  "\nWrote combined heatmap tables/figures to %s / %s.\nSee topic_by_commenter_type_original_vs_combined_diff.csv for the full original vs. combined diff.\n",
  out_dir, fig_dir
))
