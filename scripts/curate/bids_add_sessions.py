#!/usr/bin/env python3
"""
Restructure the BIDS folder so second sessions live under the subject instead
of in a separate "sub-2XXXXX" folder.

    sub-22004/anat/sub-22004_T1w.nii.gz
        -> sub-22004/ses-1/anat/sub-22004_ses-1_T1w.nii.gz
    sub-222004/func/sub-222004_task-chat_bold.nii.gz
        -> sub-22004/ses-2/func/sub-22004_ses-2_task-chat_bold.nii.gz

Rules
  * sub-<5 digits>          -> sub-<5 digits>/ses-1/
  * sub-2<5 digits>         -> sub-<5 digits>/ses-2/   (leading "2" removed)
  * Every file is renamed so "sub-<id>_" becomes "sub-<new id>_ses-<n>_",
    as BIDS requires once there are session folders.
  * "IntendedFor" in fieldmap JSONs and the "filename" column of *_scans.tsv
    are updated to the new paths.
  * sub-<id>_sessions.tsv is written for each subject (ses-1 / ses-2).
  * Subjects that already have ses-* folders are left alone, so it is safe to
    run again.
  * Nothing outside sub-* folders is touched (derivatives/, sourcedata/,
    participants.tsv, ...). See the summary at the end.

By default this is a DRY RUN: it only prints and saves the plan.
Add --apply to actually move files. Every move is logged to
code/bids_add_sessions_log_<date-time>.tsv (old_path, new_path) so it can be undone.

Usage:
    python3 bids_add_sessions.py                    # dry run, all subjects
    python3 bids_add_sessions.py 22004 22010        # dry run, these subjects
    python3 bids_add_sessions.py --apply            # do it
"""
import argparse
import csv
import json
import os
import re
import sys
from datetime import datetime
from pathlib import Path

BIDS_ROOT = Path("/ix/cladouceur/studies/girls_brain/data/raw/neuroimaging/bids")

SES1 = re.compile(r"^sub-(\d{5})$")
SES2 = re.compile(r"^sub-2(\d{5})$")


def new_name(fname, old_id, new_id, ses):
    """sub-<old>_rest -> sub-<new>_ses-<n>_rest. Returns None if not BIDS-named."""
    prefix = f"sub-{old_id}_"
    if not fname.startswith(prefix):
        return None
    rest = fname[len(prefix):]
    if rest.startswith("ses-"):          # already has a session label
        return None
    return f"sub-{new_id}_ses-{ses}_{rest}"


def plan_subject(bids, src_dir, old_id, new_id, ses):
    """List (old_path, new_path) for every file in src_dir."""
    dst_root = bids / f"sub-{new_id}" / f"ses-{ses}"
    moves, problems = [], []
    for dirpath, dirnames, filenames in os.walk(src_dir):
        dirpath = Path(dirpath)
        rel_dir = dirpath.relative_to(src_dir)
        # don't descend into ses-* folders that already exist in a ses-1 source
        if rel_dir == Path("."):
            dirnames[:] = [d for d in dirnames if not d.startswith("ses-")]
        for f in filenames:
            nn = new_name(f, old_id, new_id, ses)
            if nn is None:
                nn = f
                problems.append(f"name not changed (does not start with sub-{old_id}_): {dirpath / f}")
            moves.append((dirpath / f, dst_root / rel_dir / nn))
    return moves, problems


def fix_path(p, old_id, new_id, ses):
    """Rewrite one IntendedFor / scans.tsv path to the new layout."""
    bids_uri = p.startswith("bids::")
    path = p[len("bids::"):] if bids_uri else p
    parts = path.split("/")
    if parts and parts[0] == f"sub-{old_id}":         # bids::sub-<old>/func/... form
        parts = [f"sub-{new_id}", f"ses-{ses}"] + parts[1:]
        lead = True
    else:
        lead = False
    nn = new_name(parts[-1], old_id, new_id, ses)
    if nn:
        parts[-1] = nn
    out = "/".join(parts)
    return ("bids::" if bids_uri else "") + out, lead


def fix_intendedfor(json_path, old_id, new_id, ses, apply):
    try:
        data = json.loads(json_path.read_text())
    except Exception:
        return False
    if "IntendedFor" not in data:
        return False
    val = data["IntendedFor"]
    items = val if isinstance(val, list) else [val]
    new_items = []
    for p in items:
        fixed, had_sub = fix_path(p, old_id, new_id, ses)
        # relative paths ("func/...") are relative to the subject folder,
        # so they now need the session folder in front
        if not had_sub and not p.startswith("bids::"):
            fixed = f"ses-{ses}/{fixed}"
        new_items.append(fixed)
    new_val = new_items if isinstance(val, list) else new_items[0]
    if new_val == val:
        return False
    if apply:
        data["IntendedFor"] = new_val
        json_path.write_text(json.dumps(data, indent=2) + "\n")
    return True


def fix_scans_tsv(tsv_path, old_id, new_id, ses, apply):
    # filename paths in scans.tsv are relative to the folder the file is in,
    # which is now the session folder, so only the file names change
    with open(tsv_path, newline="") as f:
        rows = list(csv.reader(f, delimiter="\t"))
    if not rows or "filename" not in rows[0]:
        return False
    col = rows[0].index("filename")
    changed = False
    for r in rows[1:]:
        if len(r) > col:
            fixed, _ = fix_path(r[col], old_id, new_id, ses)
            if fixed != r[col]:
                r[col] = fixed
                changed = True
    if changed and apply:
        with open(tsv_path, "w", newline="") as f:
            csv.writer(f, delimiter="\t", lineterminator="\n").writerows(rows)
    return changed


def remove_empty_dirs(top):
    for dirpath, _, _ in sorted(os.walk(top, topdown=False), key=lambda t: -len(t[0])):
        try:
            os.rmdir(dirpath)
        except OSError:
            pass


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("subjects", nargs="*", help="5-digit subject IDs (default: all)")
    ap.add_argument("--bids-root", type=Path, default=BIDS_ROOT)
    ap.add_argument("--apply", action="store_true", help="actually move files (default: dry run)")
    args = ap.parse_args()
    bids = args.bids_root

    # Group source folders by the 5-digit ID they belong to
    jobs = {}   # new_id -> list of (src_dir, old_id, ses)
    skipped = []
    for d in sorted(bids.glob("sub-*")):
        if not d.is_dir():
            continue
        m1, m2 = SES1.match(d.name), SES2.match(d.name)
        if m1:
            new_id, ses = m1.group(1), 1
        elif m2:
            new_id, ses = m2.group(1), 2
        else:
            skipped.append(d.name)
            continue
        if args.subjects and new_id not in args.subjects:
            continue
        jobs.setdefault(new_id, []).append((d, d.name[4:], ses))

    all_moves, problems, already = [], [], []
    per_subject = {}
    for new_id, srcs in sorted(jobs.items()):
        sub_dir = bids / f"sub-{new_id}"
        existing = [p.name for p in sub_dir.glob("ses-*")] if sub_dir.is_dir() else []
        planned = []
        for src, old_id, ses in srcs:
            if ses == 1 and existing:
                already.append(f"sub-{new_id} already has {', '.join(sorted(existing))} -- left alone")
                continue
            if ses == 2 and f"ses-2" in existing:
                problems.append(f"sub-{new_id}/ses-2 already exists; {src.name} NOT moved")
                continue
            moves, probs = plan_subject(bids, src, old_id, new_id, ses)
            planned.append((src, old_id, ses, moves))
            all_moves += moves
            problems += probs
        if planned:
            per_subject[new_id] = planned

    # Conflicts: two files to one place, or a target that already exists
    targets = {}
    for old, new in all_moves:
        if new in targets:
            problems.append(f"CONFLICT: {old} and {targets[new]} -> {new}")
        targets[new] = old
        if new.exists() and new != old:
            problems.append(f"CONFLICT: target already exists: {new}")
    conflicts = [p for p in problems if p.startswith("CONFLICT")]

    # ---- Report --------------------------------------------------------------
    mode = "APPLYING" if args.apply else "DRY RUN (nothing moved; add --apply to do it)"
    print(f"{mode}\nBIDS root: {bids}\n")
    n1 = sum(any(s == 1 for _, _, s, _ in v) for v in per_subject.values())
    n2 = sum(any(s == 2 for _, _, s, _ in v) for v in per_subject.values())
    only2 = [k for k, v in per_subject.items()
             if all(s == 2 for _, _, s, _ in v) and not (bids / f"sub-{k}").is_dir()]
    print(f"Subjects getting ses-1: {n1}")
    print(f"Subjects getting ses-2: {n2}")
    print(f"Files to move:          {len(all_moves)}")
    if only2:
        print(f"ses-2 only (no 5-digit folder yet, one will be created): {', '.join(only2)}")
    if skipped:
        print(f"Folders not matching sub-##### or sub-2##### (left alone): {', '.join(skipped)}")
    for a in already:
        print("  " + a)

    example = next(iter(per_subject.items()), None)
    if example:
        new_id, planned = example
        print(f"\nExample, sub-{new_id}:")
        for src, old_id, ses, moves in planned:
            for old, new in moves[:4]:
                print(f"  {old.relative_to(bids)}\n    -> {new.relative_to(bids)}")
            if len(moves) > 4:
                print(f"  ... and {len(moves) - 4} more from {src.name}")

    if problems:
        print(f"\n{len(problems)} problem(s):")
        for p in problems[:50]:
            print("  " + p)
        if len(problems) > 50:
            print(f"  ... {len(problems) - 50} more (see the log)")

    stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
    log = bids / "code" / (f"bids_add_sessions_log_{stamp}.tsv" if args.apply
                           else "bids_add_sessions_plan.tsv")
    log.parent.mkdir(parents=True, exist_ok=True)
    with open(log, "w", newline="") as f:
        w = csv.writer(f, delimiter="\t", lineterminator="\n")
        w.writerow(["old_path", "new_path"])
        w.writerows((str(o.relative_to(bids)), str(n.relative_to(bids))) for o, n in all_moves)
    print(f"\n{'Log' if args.apply else 'Full plan'}: {log}")

    if conflicts:
        sys.exit("\nStopped: fix the conflicts above first. Nothing was moved.")
    if not args.apply:
        return

    # ---- Do it -----------------------------------------------------------------
    n_json = n_scans = 0
    for new_id, planned in per_subject.items():
        for src, old_id, ses, moves in planned:
            for old, new in moves:
                new.parent.mkdir(parents=True, exist_ok=True)
                os.rename(old, new)
            ses_dir = bids / f"sub-{new_id}" / f"ses-{ses}"
            for j in ses_dir.rglob("*.json"):
                n_json += fix_intendedfor(j, old_id, new_id, ses, True)
            for t in ses_dir.glob("*_scans.tsv"):
                n_scans += fix_scans_tsv(t, old_id, new_id, ses, True)
            if src.name != f"sub-{new_id}":
                remove_empty_dirs(src)
            else:   # ses-1 source is the subject folder itself: clear old subfolders
                for child in src.iterdir():
                    if child.is_dir() and not child.name.startswith("ses-"):
                        remove_empty_dirs(child)
        sub_dir = bids / f"sub-{new_id}"
        sessions = sorted(p.name for p in sub_dir.glob("ses-*") if p.is_dir())
        st = sub_dir / f"sub-{new_id}_sessions.tsv"
        if not st.exists():
            st.write_text("session_id\n" + "".join(s + "\n" for s in sessions))

    leftovers = [d.name for d in bids.glob("sub-2?????") if d.is_dir() and SES2.match(d.name)
                 and (not args.subjects or d.name[5:] in args.subjects)]
    print(f"\nDone. IntendedFor updated in {n_json} JSON(s); {n_scans} scans.tsv updated.")
    if leftovers:
        print("Still present (not empty, check them):", ", ".join(leftovers))


if __name__ == "__main__":
    main()
