#!/usr/bin/env Rscript
# Runs EVERY chunk of the notebook in order with real = FALSE, deliberately ignoring chunk options
# such as eval = real. This is the worst case for interactive use in RStudio ("Run All"), and it is
# how two bugs were caught (a missing function, an unguarded real-data chunk).
#   Rscript tests/run_all_chunks.R           # default synthetic inputs (6 zones)
#   Rscript tests/run_all_chunks.R scale     # county-sized zone count (120 zones in 24 groups)
# Run from the repository root.
args <- commandArgs(TRUE); scale <- "scale" %in% args
rmd <- normalizePath("analysis/wetland_robustness.Rmd")
wd <- tempfile("chunktest_"); dir.create(wd); setwd(wd)   # outputs go to a scratch folder
lines <- readLines(rmd)
params <- rmarkdown::yaml_front_matter(rmd)$params; params$draws <- 300
starts <- grep("^```\\{r", lines); ends <- grep("^```\\s*$", lines); n <- 0
for (s in starts) {
  e <- ends[ends > s][1]; label <- sub("^```\\{r ([^,}]*).*", "\\1", lines[s])
  res <- tryCatch({ capture.output(eval(parse(text = lines[(s + 1):(e - 1)]), envir = globalenv())); NULL },
                  error = function(err) conditionMessage(err))
  if (!is.null(res)) { cat("FAILED in chunk", label, ":", res, "\n"); quit(status = 1) }
  n <- n + 1
  if (scale && label == "synthetic") {
    base_syn <- synthetic_inputs
    synthetic_inputs <- function() { x <- base_syn(seed = 3, n = 600, Z = 120); x$group <- sprintf("Watershed %02d", rep(1:24, each = 5)); x }
  }
}
cat(sprintf("PASS: all %d chunks ran in order (eval options ignored)%s\n", n,
            if (scale) sprintf(", Z = %d zones in %d groups", Z, length(unique(inp$group))) else ""))
