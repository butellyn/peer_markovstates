#!/usr/bin/env Rscript
# =============================================================================
# determine_block_order.R
#
# For each subject and session, works out which feedback block came first in
# the Chatroom Interact task, from the BIDS events.tsv files.
#
# Input : bids/sub-*/ses-*/func/sub-*_ses-*_task-chat_events.tsv
# Output: /ix/cladouceur/studies/girls_brain/data/raw/neuroimaging/tabulated/chat_block_order.csv
#   subid, sesid, first_block, second_block
#   e.g.  22004, 1, reject-10_accept-5, reject-5_accept-10
#
# The feedback trials (feedback_rejection / feedback_acceptance rows) are put
# in onset order and split into consecutive blocks of 15. Counts are what is
# in the file, so a run that went wrong shows up as something other than
# 10/5 and 5/10 (e.g. reject-7_accept-3), with a warning printed.
#
# Uses base R only.
# =============================================================================

bids_root  <- "/ix/cladouceur/studies/girls_brain/data/raw/neuroimaging/bids"
out_file   <- "/ix/cladouceur/studies/girls_brain/data/raw/neuroimaging/tabulated/chat_block_order.csv"
block_size <- 15
expected   <- c("reject-10_accept-5", "reject-5_accept-10")

block_label <- function(tt) sprintf("reject-%d_accept-%d",
                                    sum(tt == "feedback_rejection"), sum(tt == "feedback_acceptance"))

files <- Sys.glob(file.path(bids_root, "sub-*", "ses-*", "func", "sub-*_ses-*_task-chat*_events.tsv"))
if (length(files) == 0) stop("No chat events.tsv files found under ", bids_root)

rows <- list()
for (f in files) {
  subid <- sub("^sub-([^_]+)_.*", "\\1", basename(f))
  sesid <- sub(".*_ses-([^_]+)_.*", "\\1", basename(f))

  ev <- read.delim(f, na.strings = "n/a", stringsAsFactors = FALSE)
  fb <- ev[ev$trial_type %in% c("feedback_rejection", "feedback_acceptance"), ]
  fb <- fb[order(fb$onset), ]

  blk    <- ceiling(seq_len(nrow(fb)) / block_size)
  first  <- if (any(blk == 1)) block_label(fb$trial_type[blk == 1]) else NA
  second <- if (any(blk == 2)) block_label(fb$trial_type[blk == 2]) else NA

  problems <- character(0)
  if (nrow(fb) != 2 * block_size)
    problems <- c(problems, sprintf("%d feedback trials (expected %d)", nrow(fb), 2 * block_size))
  if (any(ev$trial_type == "feedback_unknown"))
    problems <- c(problems, sprintf("%d feedback_unknown trial(s) not counted", sum(ev$trial_type == "feedback_unknown")))
  if (is.na(first) || is.na(second) || !setequal(c(first, second), expected))
    problems <- c(problems, "blocks are not one 10/5 and one 5/10")
  if (length(problems))
    message(sprintf("  WARNING sub-%s ses-%s: %s", subid, sesid, paste(problems, collapse = "; ")))

  rows[[length(rows) + 1]] <- data.frame(subid = subid, sesid = sesid,
                                         first_block = first, second_block = second,
                                         stringsAsFactors = FALSE)
}

out <- do.call(rbind, rows)
out <- out[order(out$subid, out$sesid), ]

dir.create(dirname(out_file), recursive = TRUE, showWarnings = FALSE)
write.csv(out, out_file, row.names = FALSE, na = "", quote = FALSE)

cat(sprintf("\nWrote %s (%d rows)\n\n", out_file, nrow(out)))
print(table(paste(out$first_block, "->", out$second_block), useNA = "ifany"))
