# Builds the stance and theme results tables/figures for
# docs/CLASSIFICATION_RESULTS.md, from R/19's raw-comment-level join (R/16's
# join plus R/18/R/19's attachment-informed reclassification folded in --
# see R/19's header comment for why a separate finalize step was needed
# before topic-level figures could use the reclassified data, not just
# rule_stance). Falls back to R/16's pre-attachment file if R/19 hasn't been
# run yet, so this script still works before that step exists.
#
#   Figure 1 (bar chart): rule_stance x commenter_type, 100%-stacked.
#   Figure 2a/2b (heatmaps): topic invocation rate x commenter_type, one
#     using the ORIGINAL topics_invoked and one using the recoded version
#     (topics_invoked_recoded, R/15) -- side by side for direct comparison
#     of what the recoding changed.
#
# Colors follow the dataviz skill's reference palette
# (references/palette.md): stance is genuinely valence-like
# (support/oppose/mixed/unclear), so it uses the STATUS palette rather than
# arbitrary categorical hues (good/critical/warning + a muted neutral for
# "unclear", which isn't a status the palette defines). The heatmaps use
# the default single-hue sequential blue ramp, light->dark, since cell
# values are a magnitude (invocation rate), not a category.
#
# Tables and figures are saved under outputs/classification_results/ (per
# request) and ARE tracked in git -- they're small aggregate summaries, not
# the large per-comment classification data itself (which stays untracked,
# same as its classification_results.csv source).

source("R/00_setup.R")
library(readr)
library(stringr)
library(ggplot2)

joined_path <- file.path(PROCESSED_DIR, "classification_joined_final.csv")
using_final <- file.exists(joined_path)
if (!using_final) {
  joined_path <- file.path(PROCESSED_DIR, "classification_joined_raw.csv")
  if (!file.exists(joined_path)) stop("Expected ", joined_path, " -- run R/16_join_recoded_classification.R first.")
  message("Note: classification_joined_final.csv not found -- using pre-attachment R/16 output instead. Run R/18-19 to include the attachment-informed reclassification.")
}

d <- readr::read_csv(joined_path, show_col_types = FALSE)

out_dir <- "outputs/classification_results"
fig_dir <- file.path(out_dir, "figures")
dir.create(fig_dir, recursive = TRUE, showWarnings = FALSE)

## --- Palette (dataviz skill reference palette.md) ---

STANCE_COLORS <- c(
  support = "#0ca30c", # status: good
  oppose  = "#d03b3b", # status: critical
  mixed   = "#fab219", # status: warning
  unclear = "#898781" # muted ink (no defined status fits "unclear")
)
SEQUENTIAL_BLUE <- c("#cde2fb", "#9ec5f4", "#5598e7", "#2a78d6", "#104281")
SURFACE_LIGHT <- "#fcfcfb"
INK_PRIMARY <- "#0b0b0b"
INK_SECONDARY <- "#52514e"
INK_MUTED <- "#898781"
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
      plot.title = element_text(color = INK_PRIMARY, face = "bold"),
      plot.subtitle = element_text(color = INK_SECONDARY),
      legend.text = element_text(color = INK_SECONDARY),
      legend.title = element_text(color = INK_SECONDARY)
    )
}

commenter_type_labels <- c(individual = "Individual", anonymous = "Anonymous", organization = "Organization")

## === Figure 1: rule_stance x commenter_type (100% stacked bar) ===

stance_table <- d |>
  dplyr::filter(!is.na(commenter_type), !is.na(rule_stance)) |>
  dplyr::count(commenter_type, rule_stance) |>
  dplyr::group_by(commenter_type) |>
  dplyr::mutate(pct = round(100 * n / sum(n), 2), total_in_group = sum(n)) |>
  dplyr::ungroup() |>
  dplyr::arrange(commenter_type, rule_stance)

readr::write_csv(stance_table, file.path(out_dir, "stance_by_commenter_type.csv"))

stance_table_plot <- stance_table |>
  dplyr::mutate(
    commenter_type_label = factor(commenter_type_labels[commenter_type], levels = commenter_type_labels),
    rule_stance = factor(rule_stance, levels = c("support", "mixed", "unclear", "oppose"))
  )

p1 <- ggplot(stance_table_plot, aes(x = commenter_type_label, y = pct, fill = rule_stance)) +
  geom_col(width = 0.6, color = SURFACE_LIGHT, linewidth = 0.5) +
  scale_fill_manual(values = STANCE_COLORS, name = "Stance", labels = stringr::str_to_title) +
  scale_y_continuous(labels = function(x) paste0(x, "%"), expand = expansion(mult = c(0, 0.02))) +
  labs(
    title = "Stance by commenter type",
    subtitle = sprintf(
      "Raw comments, n = %s%s",
      format(nrow(d), big.mark = ","),
      if (using_final) " (incl. attachment-informed reclassification)" else ""
    ),
    x = NULL, y = "Share of comments"
  ) +
  theme_viz() +
  theme(panel.grid.major.x = element_blank())

ggsave(file.path(fig_dir, "stance_by_commenter_type.png"), p1, width = 8, height = 5, dpi = 200, bg = SURFACE_LIGHT)

## === Figures 2a/2b: topic invocation rate x commenter_type (heatmaps) ===

parse_topic_ids <- function(s) {
  if (is.na(s) || trimws(s) == "") {
    return(integer(0))
  }
  entries <- str_split(s, ";\\s*")[[1]]
  as.integer(str_match(entries, "^(\\d+)\\.")[, 2])
}

# Like parse_topic_ids, but also keeps each entry's own per-topic stance
# (support/oppose/mixed), so heatmaps can be filtered to "only this topic's
# oppose invocations" etc., not just topic presence regardless of stance.
parse_topic_entries <- function(s) {
  if (is.na(s) || trimws(s) == "") {
    return(data.frame(topic_id = integer(0), topic_stance = character(0)))
  }
  entries <- str_split(s, ";\\s*")[[1]]
  m <- str_match(entries, "^(\\d+)\\.\\s*.+?\\s*\\[(\\w+)\\]$")
  data.frame(topic_id = as.integer(m[, 2]), topic_stance = m[, 3])
}

# Codebook labels (short form for axis labels) -- ids 1-19 from
# docs/CODEBOOK.md's Task 2 table, 20 from the Recoding log addition.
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
  "19" = "OMB institutional oversight", "20" = "Waste/fraud/abuse protections"
)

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

# Same idea, but restricted to invocations where the TOPIC'S OWN stance
# equals `stance_filter` (support/oppose) -- "sort by stance." The
# denominator stays the full commenter-type group size (not the
# stance-restricted subset), so oppose-only and support-only cells for the
# same topic/group are directly comparable to each other and to the
# unfiltered heatmap.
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
      x = NULL, y = NULL
    ) +
    theme_viz() +
    theme(panel.grid = element_blank(), axis.text.y = element_text(size = 8))
}

topic_table_original <- build_topic_heatmap_table(d, "topics_invoked")
topic_table_recoded <- build_topic_heatmap_table(d, "topics_invoked_recoded")

readr::write_csv(topic_table_original, file.path(out_dir, "topic_by_commenter_type_original.csv"))
readr::write_csv(topic_table_recoded, file.path(out_dir, "topic_by_commenter_type_recoded.csv"))

p2a <- plot_topic_heatmap(topic_table_original, "original classification")
p2b <- plot_topic_heatmap(topic_table_recoded, "recoded classification")

ggsave(file.path(fig_dir, "topic_by_commenter_type_original.png"), p2a, width = 8, height = 7, dpi = 200, bg = SURFACE_LIGHT)
ggsave(file.path(fig_dir, "topic_by_commenter_type_recoded.png"), p2b, width = 8, height = 7, dpi = 200, bg = SURFACE_LIGHT)

## === Figures 2c/2d: same heatmap, but "sorted by stance" -- one version
## restricted to each topic's OPPOSE invocations, one to SUPPORT (recoded
## classification only; mixed/unclear are too small a share to warrant
## their own heatmap -- see docs/CLASSIFICATION_RESULTS.md) ===

topic_table_recoded_oppose <- build_topic_heatmap_table_by_stance(d, "topics_invoked_recoded", "oppose")
topic_table_recoded_support <- build_topic_heatmap_table_by_stance(d, "topics_invoked_recoded", "support")

readr::write_csv(topic_table_recoded_oppose, file.path(out_dir, "topic_by_commenter_type_recoded_oppose.csv"))
readr::write_csv(topic_table_recoded_support, file.path(out_dir, "topic_by_commenter_type_recoded_support.csv"))

p2c <- plot_topic_heatmap(topic_table_recoded_oppose, "oppose-stance only")
p2d <- plot_topic_heatmap(topic_table_recoded_support, "support-stance only")

ggsave(file.path(fig_dir, "topic_by_commenter_type_recoded_oppose.png"), p2c, width = 8, height = 7, dpi = 200, bg = SURFACE_LIGHT)
ggsave(file.path(fig_dir, "topic_by_commenter_type_recoded_support.png"), p2d, width = 8, height = 7, dpi = 200, bg = SURFACE_LIGHT)

cat("Wrote tables to", out_dir, "\n")
cat("Wrote figures to", fig_dir, ":\n")
cat("  stance_by_commenter_type.png\n")
cat("  topic_by_commenter_type_original.png\n")
cat("  topic_by_commenter_type_recoded.png\n")
cat("  topic_by_commenter_type_recoded_oppose.png\n")
cat("  topic_by_commenter_type_recoded_support.png\n")
