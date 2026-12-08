#!/usr/bin/env Rscript
# Render the analysis notebook from the command line. Run from the repository root.
# (Do not run the .Rmd itself with Rscript: R reads its YAML header as code and fails with
#  "Error in -title : invalid argument to unary operator".)
#
#   Rscript run.R                                                    # synthetic self-test (no downloads)
#   Rscript run.R mode=real study=hcfcd                              # all HCFCD watersheds, HUC12 units
#   Rscript run.R mode=real study=hcfcd zone_level=watershed         # the 23 HCFCD watersheds as units
#   Rscript run.R mode=real study=paper15 huc12_codes=huc12_codes.csv
#
# Any notebook parameter can be passed as name=value. File paths are relative to analysis/.
args <- commandArgs(TRUE)
kv <- strsplit(args, "=", fixed = TRUE)
if (any(lengths(kv) != 2)) stop("arguments must look like name=value, e.g. mode=real")
p <- setNames(lapply(kv, `[`, 2), vapply(kv, `[`, "", 1))
for (k in intersect(names(p), c("restored_class", "draws", "cn_rel", "min_overlap_km2", "wet_unc_max", "wet_cn_anchor"))) p[[k]] <- as.numeric(p[[k]])
for (k in intersect(names(p), c("huc12_clip", "socio"))) p[[k]] <- as.logical(p[[k]])
known <- names(rmarkdown::yaml_front_matter("analysis/wetland_robustness.Rmd")$params)
bad <- setdiff(names(p), known)
if (length(bad)) stop("unknown parameter(s): ", paste(bad, collapse = ", "), ". Known: ", paste(known, collapse = ", "))
out <- rmarkdown::render("analysis/wetland_robustness.Rmd", params = p, quiet = TRUE,
                         output_file = if (identical(p$mode, "real")) "wetland_robustness.html" else "wetland_robustness_SYNTHETIC.html")
cat("rendered:", out, "\n")
