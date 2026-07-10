# Runs the data-acquisition + analysis-input pipeline in order. Safe to
# re-run: each step is idempotent (01, 02 just take a new snapshot) or
# rebuilds from whatever's on disk (04, 05).
#
# R/03 is NOT sourced here: it's broken for real comments (see
# docs/DATA_DICTIONARY.md's "Known issue") and, being a fetch loop with no
# real convergence condition against that bug, would run indefinitely rather
# than erroring out. It's still useful to run manually as an independent
# comment-ID cross-check (R/01-02) or to attempt a fix later; it is not part
# of the default run since data/raw/comments_raw.csv is the authoritative
# source (04 reads that directly).
#
# Stance/theme classification (Goal 1/2) is a separate step after this,
# since it runs in Python, not R -- see R/05's own message for the next
# commands once this finishes.
#
#   Rscript R/run_pipeline.R

source("R/01_get_document.R")
source("R/02_get_comments.R")
source("R/04_prepare_analysis_dataset.R")
source("R/05_prepare_stance_input.R")
