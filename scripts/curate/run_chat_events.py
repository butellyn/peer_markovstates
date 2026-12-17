#!/usr/bin/env python3
"""
Loop over every subject in the behavior directory that has a chatroom log
(in T1/, Chat/ or any other subfolder), and call make_chat_events.R for each
one to write
bids/sub-{subject}/ses-N/func/sub-{subject}_ses-N_task-chat_events.tsv
for every session that has a log (T1 -> ses-1, T2 -> ses-2).

Usage:
    python run_chat_events.py                  # all subjects
    python run_chat_events.py 1001 1002        # only these subjects
    python run_chat_events.py --dry-run        # list what would run

Requires Rscript on the PATH (e.g. `module load gcc r` on the cluster first).
"""
import argparse
import csv
import re
import shutil
import subprocess
import sys
from pathlib import Path

BEHAV_ROOT = Path("/ix/cladouceur/studies/girls_brain/data/raw/neuroimaging/behavior")
BIDS_ROOT = Path("/ix/cladouceur/studies/girls_brain/data/raw/neuroimaging/bids")
R_SCRIPT = Path(__file__).resolve().parent / "make_chat_events.R"
SESSION = "T1"
# Chatroom log names (case ignored): chzc_pit-fMRI-*.txt or "1 CHAT_T2-22016-26.txt".
# Must match file_pattern in make_chat_events.R.
LOG_RE = re.compile(r"^(chzc_pit-fMRI-.*|(.*[ _-])?chat[ _-].*)\.txt$", re.IGNORECASE)


def find_subjects(behav_root, only=None):
    """Subjects with at least one chatroom log anywhere in their folder.
    make_chat_events.R decides which log is T1 and picks the largest."""
    subjects = []
    for d in sorted(p for p in behav_root.iterdir() if p.is_dir()):
        if only and d.name not in only:
            continue
        if not any(LOG_RE.match(p.name) for p in d.rglob("*.txt")):
            print(f"  skip {d.name}: no chatroom log anywhere in its folder")
            continue
        subjects.append(d.name)
    return subjects


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("subjects", nargs="*", help="subject IDs (default: all)")
    ap.add_argument("--behav-root", type=Path, default=BEHAV_ROOT)
    ap.add_argument("--bids-root", type=Path, default=BIDS_ROOT)
    ap.add_argument("--r-script", type=Path, default=R_SCRIPT)
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()

    rscript = shutil.which("Rscript")
    if rscript is None and not args.dry_run:
        sys.exit("Rscript not found on PATH (try `module load gcc r`).")
    if not args.r_script.exists():
        sys.exit(f"R script not found: {args.r_script}")

    subjects = find_subjects(args.behav_root, set(args.subjects) or None)
    print(f"Found {len(subjects)} subject(s) with chatroom logs.\n")

    results = []
    for subj in subjects:
        cmd = [rscript or "Rscript", str(args.r_script),
               "--behav-root", str(args.behav_root),
               "--bids-root", str(args.bids_root), subj]
        if args.dry_run:
            print(" ".join(cmd))
            continue
        print(f"=== {subj} ===")
        proc = subprocess.run(cmd, capture_output=True, text=True)
        output = (proc.stdout + proc.stderr).strip()
        if output:
            print(output)
        status = "ok" if proc.returncode == 0 else "FAILED"
        warned = "WARNING" in output or "NOTE" in output
        written = sorted({ses for ses in ("ses-1", "ses-2")
                          if any(l.strip().startswith("wrote") and f"/{ses}/" in l
                                 for l in output.splitlines())})
        results.append((subj, status, ";".join(written), "yes" if warned else ""))
        print()

    if args.dry_run or not results:
        return

    # Summary log next to the BIDS folder
    log_path = args.bids_root / "code" / "chat_events_log.tsv"
    log_path.parent.mkdir(parents=True, exist_ok=True)
    with open(log_path, "w", newline="") as f:
        w = csv.writer(f, delimiter="\t")
        w.writerow(["subject", "status", "sessions_written", "warnings"])
        w.writerows(results)

    n_ok = sum(r[1] == "ok" for r in results)
    failed = [r[0] for r in results if r[1] != "ok"]
    print(f"Done: {n_ok}/{len(results)} subjects written. Log: {log_path}")
    if failed:
        print("Failed:", ", ".join(failed))
        sys.exit(1)


if __name__ == "__main__":
    main()
