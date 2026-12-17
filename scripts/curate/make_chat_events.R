#!/usr/bin/env Rscript
# =============================================================================
# make_chat_events.R
#
# Builds BIDS events.tsv files for the Chatroom Interact task from E-Prime
# text logs, for each session (T1 -> ses-1, T2 -> ses-2).
#
#   input : the largest T1 (or T2) chatroom log anywhere under behavior/{subject}/
#           (chzc_pit-fMRI-*.txt, or e.g. "1 CHAT_T2-22016-26.txt")
#   output: /ix/cladouceur/studies/girls_brain/data/raw/neuroimaging/bids/sub-{subject}/ses-N/func/sub-{subject}_ses-N_task-chat_events.tsv
#
# Columns: onset (s), duration (s), trial_type
#
# Mapping from E-Prime LogFrames to trial_type (inferred from the log structure):
#
#   Procedure  Object         trial_type
#   ---------  -------------  -----------------------------------------------
#   TopicsP    ChzT1          participant_choice   (has RT/RESP: subject picks)
#   TopicsP    ShwT           choice_feedback
#   Topics2    ChzT           confederate_choice   (peer picks between subject
#                                                   and another peer; no RT)
#   Topics2    Shw2           feedback_acceptance  if SelSubj > 0 (subject picked)
#                             feedback_rejection   if SelOth  > 0 (other picked)
#   Topics6    ChzT6          control_choice       (topics "Thanks"/"Please wait")
#   Topics6    Shw6           control_feedback
#   showword   WordDisplay    rating_<word>        (post-task mood ratings:
#                                                   HAPPY, SAD, INCLUDED, ...)
#
# Timing: onset 0 = WaitRF.RTTime (scanner trigger). The scan ends at
# volumes x TR (from the BOLD file); anything starting after that is dropped.
#
# Uses base R only, so it runs on the cluster without installing packages.
# =============================================================================

# ---- Settings ---------------------------------------------------------------
behav_root <- "/ix/cladouceur/studies/girls_brain/data/raw/neuroimaging/behavior"
bids_root  <- "/ix/cladouceur/studies/girls_brain/data/raw/neuroimaging/bids"
# Behavioral session label (folder name or part of the log file name) ->
# BIDS session folder the events file is written to.
sessions   <- c(T1 = "ses-1", T2 = "ses-2")
session    <- "T1"        # current session; set by the main loop
bids_ses   <- "ses-1"     #   (these two are only defaults for testing)
# Chatroom log file names (case ignored). Two naming schemes are in use:
#   chzc_pit-fMRI-T1-040616-22004-1.txt
#   1 CHAT_T2-22016-26.txt        ("CHAT" as a separate word in the name)
file_pattern <- "^(chzc_pit-fMRI-.*|(.*[ _-])?chat[ _-].*)\\.txt$"

# Finding a subject's log: every chatroom log anywhere under behavior/{subject}/
# is considered (e.g. T1/, Chat/, ...). A log belongs to session T1 (or T2) if
# "T1" ("T2") is a folder name in its path or a dash/underscore-separated part
# of its file name (e.g. chzc_pit-fMRI-T1-040616-22004-1.txt, 1 CHAT_T2-22016-26.txt).
# Logs marked with
# another session or with no session at all are ignored, so a subject with no
# log marked T2 gets no ses-2 events file. When there are several logs for a
# session (restarted runs), the LARGEST file is used, since it ran the longest.

# Keep the post-task word ratings (WordDisplay) as rating_<word> events?
include_ratings <- TRUE

# Scan START (time zero). BIDS onsets are relative to the first scanner volume.
# WaitRF is the "waiting for scanner" screen; it ends when the scanner sends
# its trigger (WaitRF.RESP: {^}), so WaitRF.RTTime = first volume.
# A subject whose log has no WaitRF frame (or no WaitRF.RTTime) is SKIPPED
# with an error -- no file is written for them.
trigger_pattern  <- "^WaitRF$"
trigger_use_rt   <- TRUE   # use RTTime (trigger arrival), not OnsetTime

# Scan END. The log does not record when the scanner stopped, so scan length
# = number of volumes x TR, read from the subject's BOLD NIfTI header and
# JSON sidecar (bids/sub-X/func/sub-X*_task-chat*_bold.nii.gz / .json).
# If those are missing, default_scan_length_s is used (606 vols x 1.5 s).
# Events that START after the scan ended are dropped (e.g. the post-task
# ratings), and durations are cut off at the end of the scan.
default_scan_length_s <- 606 * 1.5

# Duration = time to the next onset. "any" uses the next OnsetTime of ANY
# object in the log (so fixations/other screens in between end the event);
# "events" uses only the next event written to events.tsv.
duration_source <- "any"

# Peer "connecting" screens at the start of the task (Procedure: CProc).
# These frames have no OnsetTime, only a programmed "duration:" in ms, so
# their onsets are rebuilt by adding up the durations in order.
# Peers are numbered by the order they connect (peer1, peer2, ...), because
# the names (Pic:) change across subjects. Each peer gets two rows:
#   peerN_connecting  (all the "... is connecting..." screens)
#   peerN_connected   (the final "... is connected!" screen)
# OFF: in this task the connecting screens come BEFORE the WaitRF trigger,
# so they are not in the scan.
include_connecting <- FALSE
# Where the first connecting screen starts:
#   "t0"           -> at time zero (+ connect_offset_ms), i.e. the sequence
#                     begins right at the first scanner volume
#   "before_first" -> ends exactly when the first timed event (OnsetTime) starts
connect_anchor    <- "t0"
connect_offset_ms <- 0

overwrite <- TRUE

# ---- Helpers ----------------------------------------------------------------

# E-Prime .txt logs are usually UTF-16LE with a BOM; handle that and UTF-8.
read_eprime_lines <- function(path) {
  raw <- readBin(path, "raw", file.info(path)$size)
  if (length(raw) >= 2 && raw[1] == as.raw(0xFF) && raw[2] == as.raw(0xFE)) {
    txt <- iconv(list(raw[-(1:2)]), from = "UTF-16LE", to = "UTF-8")
  } else if (length(raw) >= 2 && raw[1] == as.raw(0xFE) && raw[2] == as.raw(0xFF)) {
    txt <- iconv(list(raw[-(1:2)]), from = "UTF-16BE", to = "UTF-8")
  } else if (length(raw) >= 2 && raw[2] == as.raw(0x00)) {
    txt <- iconv(list(raw), from = "UTF-16LE", to = "UTF-8")   # no BOM
  } else {
    if (length(raw) >= 3 && all(raw[1:3] == as.raw(c(0xEF, 0xBB, 0xBF)))) raw <- raw[-(1:3)]
    txt <- rawToChar(raw)
  }
  lines <- strsplit(txt, "\r\n|\n|\r")[[1]]
  trimws(lines)
}

# Find the chatroom log to use for one subject (see "Finding a subject's log"
# in Settings). Returns the chosen path, or NULL with a message.
find_chat_log <- function(subject) {
  subj_dir <- file.path(behav_root, subject)
  rel <- list.files(subj_dir, pattern = file_pattern, recursive = TRUE, ignore.case = TRUE)
  if (length(rel) == 0) {
    message(sprintf("  NOTE sub-%s: no chatroom log found under %s", subject, subj_dir))
    return(NULL)
  }
  sep    <- "(^|[/_-])"
  end    <- "([/_.-]|$)"
  is_ses <- grepl(paste0(sep, session, end), rel, ignore.case = TRUE)
  if (!any(is_ses)) {
    message(sprintf("  NOTE sub-%s: no log marked %s -- skipped. Logs found: %s",
                    subject, session, paste(rel, collapse = ", ")))
    return(NULL)
  }
  cand <- rel[is_ses]

  size <- file.info(file.path(subj_dir, cand))$size
  cand <- cand[order(-size)]; size <- sort(size, decreasing = TRUE)
  if (length(cand) > 1)
    message(sprintf("  NOTE sub-%s: %d %s logs, using the largest:\n%s", subject, length(cand), session,
                    paste(sprintf("      %s %s (%s KB)", ifelse(seq_along(cand) == 1, "*", " "),
                                  cand, round(size / 1024)), collapse = "\n")))
  file.path(subj_dir, cand[1])
}

# Split the log into LogFrames; each becomes a named character vector.
parse_logframes <- function(lines) {
  starts <- which(lines == "*** LogFrame Start ***")
  ends   <- which(lines == "*** LogFrame End ***")
  frames <- vector("list", length(starts))
  for (i in seq_along(starts)) {
    e <- ends[ends > starts[i]][1]
    if (is.na(e)) next
    body <- lines[(starts[i] + 1):(e - 1)]
    body <- body[grepl(":", body, fixed = TRUE)]
    keys <- trimws(sub(":.*$", "", body))
    vals <- trimws(sub("^[^:]*:", "", body))
    frames[[i]] <- setNames(vals, keys)
  }
  Filter(Negate(is.null), frames)
}

num <- function(x) suppressWarnings(as.numeric(x))
get <- function(fr, key) if (key %in% names(fr)) fr[[key]] else NA_character_

# Turn the frames into a data.frame of events (times in ms).
frames_to_events <- function(frames) {
  ev <- list()
  add <- function(onset, type, rt_end = NA_real_) {
    if (!is.na(onset)) ev[[length(ev) + 1]] <<- data.frame(
      onset_ms = onset, trial_type = type, rt_end_ms = rt_end,
      stringsAsFactors = FALSE)
  }
  for (fr in frames) {
    proc <- get(fr, "Procedure")
    if (is.na(proc)) next
    if (proc == "TopicsP") {
      add(num(get(fr, "ChzT1.OnsetTime")), "participant_choice")
      add(num(get(fr, "ShwT.OnsetTime")),  "choice_feedback")
    } else if (proc == "Topics2") {
      add(num(get(fr, "ChzT.OnsetTime")), "confederate_choice")
      sel_subj <- num(get(fr, "SelSubj")); sel_oth <- num(get(fr, "SelOth"))
      fb <- if (!is.na(sel_subj) && sel_subj > 0) "feedback_acceptance"
            else if (!is.na(sel_oth) && sel_oth > 0) "feedback_rejection"
            else "feedback_unknown"
      add(num(get(fr, "Shw2.OnsetTime")), fb)
    } else if (proc == "Topics6") {
      add(num(get(fr, "ChzT6.OnsetTime")), "control_choice")
      add(num(get(fr, "Shw6.OnsetTime")),  "control_feedback")
    } else if (proc == "showword" && include_ratings) {
      word <- tolower(gsub("[^A-Za-z0-9]", "", get(fr, "Word")))
      add(num(get(fr, "WordDisplay.OnsetTime")), paste0("rating_", word),
          num(get(fr, "WordDisplay.RTTime")))
    }
  }
  if (length(ev) == 0) return(NULL)
  out <- do.call(rbind, ev)
  out[order(out$onset_ms), , drop = FALSE]
}

# Peer-connection screens (CProc). Returns onsets relative to the start of the
# sequence (ms) and durations from the "duration:" field.
connection_events <- function(frames) {
  cp <- Filter(function(fr) identical(get(fr, "Procedure"), "CProc"), frames)
  if (length(cp) == 0) return(NULL)
  pic  <- vapply(cp, get, "", key = "Pic")
  dur  <- num(vapply(cp, get, "", key = "duration"))
  site <- vapply(cp, get, "", key = "site")
  if (any(is.na(dur))) stop("CProc frame without a numeric 'duration:' field")
  start <- c(0, cumsum(dur))[seq_along(dur)]
  peer  <- match(pic, unique(pic))                       # 1, 2, 3 in order seen
  phase <- ifelse(grepl("connected", site, ignore.case = TRUE), "connected", "connecting")
  # Collapse consecutive screens of the same peer + phase into one row
  grp <- cumsum(c(TRUE, diff(peer) != 0 | phase[-1] != phase[-length(phase)]))
  do.call(rbind, lapply(split(seq_along(grp), grp), function(i) data.frame(
    rel_onset_ms = start[i[1]],
    duration_ms  = sum(dur[i]),
    trial_type   = sprintf("peer%d_%s", peer[i[1]], phase[i[1]]),
    stringsAsFactors = FALSE)))
}

# All OnsetTime values in the log (any object), for durations and time zero.
all_onsets <- function(frames) {
  v <- unlist(lapply(frames, function(fr) num(fr[grepl("\\.OnsetTime$", names(fr))])))
  sort(unique(v[!is.na(v) & v > 0]))
}

find_t0 <- function(frames) {
  for (fr in frames) {
    keys <- names(fr)[grepl("\\.OnsetTime$", names(fr))]
    objs <- sub("\\.OnsetTime$", "", keys)
    hit  <- objs[grepl(trigger_pattern, objs, perl = TRUE)]
    if (length(hit)) {
      field <- if (trigger_use_rt) ".RTTime" else ".OnsetTime"
      t <- num(get(fr, paste0(hit[1], field)))
      if (!is.na(t) && t > 0) return(list(t0 = t, source = paste0(hit[1], field)))
    }
  }
  NULL
}

# Scan length (s) = volumes x TR, from the BOLD NIfTI header + JSON sidecar.
# Base R only: reads dim[4] straight from the NIfTI-1 header.
scan_length_s <- function(sub_label) {
  func_dir <- file.path(bids_root, paste0("sub-", sub_label), bids_ses, "func")
  bold <- Sys.glob(file.path(func_dir, sprintf("sub-%s_%s*_task-chat*_bold.nii*", sub_label, bids_ses)))
  if (length(bold) == 0) return(list(len = default_scan_length_s, source = "default (no BOLD file found)"))
  bold <- bold[1]
  json <- sub("\\.nii(\\.gz)?$", ".json", bold)
  con  <- if (grepl("\\.gz$", bold)) gzfile(bold, "rb") else file(bold, "rb")
  hdr  <- readBin(con, "raw", 348); close(con)
  endian <- if (readBin(hdr[1:4], "integer", size = 4, endian = "little") == 348) "little" else "big"
  dims <- readBin(hdr[41:56], "integer", n = 8, size = 2, endian = endian)
  nvol <- if (dims[1] >= 4) dims[5] else 1
  tr <- NA
  if (file.exists(json)) {
    js <- paste(readLines(json, warn = FALSE), collapse = " ")
    m  <- regmatches(js, regexpr('"RepetitionTime"\\s*:\\s*[0-9.eE+-]+', js))
    if (length(m)) tr <- as.numeric(sub(".*:\\s*", "", m))
  }
  if (is.na(tr)) {   # fall back to pixdim[4] in the header
    tr <- readBin(hdr[93:96], "numeric", size = 4, endian = endian)
    if (tr > 100) tr <- tr / 1000   # header stored in ms
  }
  list(len = nvol * tr, source = sprintf("%s (%d vols x %.3g s)", basename(bold), nvol, tr))
}

process_file <- function(txt_file, subject) {
  frames <- parse_logframes(read_eprime_lines(txt_file))
  ev <- frames_to_events(frames)
  if (is.null(ev)) { warning(sprintf("sub-%s: no task events found in %s", subject, txt_file)); return(NULL) }

  # Durations: next onset minus this onset
  ref <- if (duration_source == "any") all_onsets(frames) else ev$onset_ms
  ev$duration_ms <- vapply(seq_len(nrow(ev)), function(i) {
    nxt <- ref[ref > ev$onset_ms[i]]
    if (length(nxt)) nxt[1] - ev$onset_ms[i] else NA_real_
  }, numeric(1))
  # Last event (no following onset): use response time if it ended on a response
  last_na <- is.na(ev$duration_ms) & !is.na(ev$rt_end_ms) & ev$rt_end_ms > ev$onset_ms
  ev$duration_ms[last_na] <- ev$rt_end_ms[last_na] - ev$onset_ms[last_na]

  # Time zero = scanner trigger
  trig <- find_t0(frames)
  if (is.null(trig))
    stop(sprintf("no trigger frame matching '%s' with a usable %s -- skipping", trigger_pattern,
                 if (trigger_use_rt) "RTTime" else "OnsetTime"))
  t0 <- trig$t0
  message(sprintf("  sub-%s: scan start = %s (%d ms)", subject, trig$source, t0))

  ev <- ev[, c("onset_ms", "duration_ms", "trial_type")]

  # Peer-connection screens at the start of the task
  if (include_connecting) {
    conn <- connection_events(frames)
    if (is.null(conn)) {
      message(sprintf("  NOTE sub-%s: no CProc (connecting) frames found", subject))
    } else {
      start_ms <- if (connect_anchor == "before_first") {
        min(all_onsets(frames)) - sum(conn$duration_ms)
      } else {
        t0 + connect_offset_ms
      }
      conn$onset_ms <- start_ms + conn$rel_onset_ms
      ev <- rbind(conn[, c("onset_ms", "duration_ms", "trial_type")], ev)
      ev <- ev[order(ev$onset_ms), ]
      overlap <- ev$onset_ms[-1] < (ev$onset_ms + ev$duration_ms)[-nrow(ev)]
      if (any(overlap, na.rm = TRUE))
        message(sprintf("  WARNING sub-%s: connecting screens overlap other events -- check time zero / connect_anchor", subject))
    }
  }

  # Scan end: drop events that start after it, cut durations off at it
  scan <- scan_length_s(subject)
  end_ms <- t0 + scan$len * 1000
  message(sprintf("  sub-%s: scan end = %.1f s after start, from %s", subject, scan$len, scan$source))
  pre <- ev$onset_ms < t0
  if (any(pre)) message(sprintf("  WARNING sub-%s: %d event(s) before scan start dropped (%s)", subject,
                                sum(pre), paste(unique(ev$trial_type[pre]), collapse = ", ")))
  post <- ev$onset_ms >= end_ms
  if (any(post)) message(sprintf("  sub-%s: %d event(s) after scan end dropped (%s)", subject,
                                 sum(post), paste(unique(ev$trial_type[post]), collapse = ", ")))
  ev <- ev[!pre & !post, , drop = FALSE]
  over <- !is.na(ev$duration_ms) & ev$onset_ms + ev$duration_ms > end_ms
  if (any(over)) {
    message(sprintf("  sub-%s: %d duration(s) cut off at scan end (%s)", subject, sum(over),
                    paste(ev$trial_type[over], collapse = ", ")))
    ev$duration_ms[over] <- end_ms - ev$onset_ms[over]
  }
  if (nrow(ev) == 0) stop("no events inside the scan -- check WaitRF and scan length")

  data.frame(
    onset      = sprintf("%.3f", (ev$onset_ms - t0) / 1000),
    duration   = ifelse(is.na(ev$duration_ms), "n/a", sprintf("%.3f", ev$duration_ms / 1000)),
    trial_type = ev$trial_type,
    stringsAsFactors = FALSE
  )
}

# ---- Main loop --------------------------------------------------------------
# Usage:
#   Rscript make_chat_events.R                 -> all subjects in behav_root
#   Rscript make_chat_events.R 1001 1002 ...   -> only the subjects named
#   Rscript make_chat_events.R --session T2 1001   -> only one session
#   Rscript make_chat_events.R --behav-root DIR --bids-root DIR 1001
args <- commandArgs(trailingOnly = TRUE)
for (opt in c("--behav-root", "--bids-root", "--session")) {
  i <- which(args == opt)
  if (length(i)) {
    val <- args[i + 1]
    if (opt == "--behav-root") behav_root <- val
    if (opt == "--bids-root")  bids_root  <- val
    if (opt == "--session") {
      if (!val %in% names(sessions)) stop("--session must be one of: ", paste(names(sessions), collapse = ", "))
      sessions <- sessions[val]
    }
    args <- args[-c(i, i + 1)]
  }
}
subjects <- if (length(args)) args else list.dirs(behav_root, full.names = FALSE, recursive = FALSE)
n_written <- 0
summary_rows <- list()

for (subject in subjects) for (session in names(sessions)) {
  bids_ses <- sessions[[session]]   # functions below read session / bids_ses
  message(sprintf("--- sub-%s %s (%s)", subject, session, bids_ses))
  txt_file <- find_chat_log(subject)
  if (is.null(txt_file)) next
  message(sprintf("  sub-%s: using %s", subject, txt_file))

  sub_label <- gsub("[^A-Za-z0-9]", "", sub("^sub-", "", subject))  # BIDS-safe label
  out_dir   <- file.path(bids_root, paste0("sub-", sub_label), bids_ses, "func")
  out_file  <- file.path(out_dir, sprintf("sub-%s_%s_task-chat_events.tsv", sub_label, bids_ses))

  if (file.exists(out_file) && !overwrite) { message("  skip (exists): ", out_file); next }

  res <- tryCatch(process_file(txt_file, sub_label),
                  error = function(e) { message(sprintf("  ERROR sub-%s: %s", sub_label, conditionMessage(e))); NULL })
  if (is.null(res)) next

  if (!dir.exists(out_dir)) {
    message(sprintf("  NOTE sub-%s: %s did not exist, creating it", sub_label, out_dir))
    dir.create(out_dir, recursive = TRUE)
  }
  write.table(res, out_file, sep = "\t", quote = FALSE, row.names = FALSE, na = "n/a")
  message("  wrote ", out_file)
  n_written <- n_written + 1

  counts <- table(factor(res$trial_type))
  summary_rows[[paste(sub_label, bids_ses)]] <- data.frame(subject = sub_label, session = bids_ses,
                                                           t(as.matrix(counts)), check.names = FALSE)
}

# Per-subject count of each trial_type, for a quick sanity check
if (length(summary_rows)) {
  all_cols <- unique(unlist(lapply(summary_rows, names)))
  summ <- do.call(rbind, lapply(summary_rows, function(d) { d[setdiff(all_cols, names(d))] <- 0; d[all_cols] }))
  cat("\nTrial counts per subject and session:\n"); print(summ, row.names = FALSE)
}

# Non-zero exit if nothing was written, so a calling script can detect failure
if (n_written == 0) quit(status = 1)
