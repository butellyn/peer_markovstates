#!/usr/bin/env python3
"""
Rebuild participants.tsv (and participants.json) from the sub-* folders in the
BIDS directory.

The current participants.tsv is a leftover template (one row, "sub-01", with
empty education/bmi columns). This replaces it with one row per subject folder.
Any columns in the old file that have at least one real value are kept for the
subjects that were listed; columns that are empty for everyone (like the
template's education and bmi) are dropped, and their entries are removed from
participants.json.

Run it AFTER bids_add_sessions.py, so second sessions (sub-2#####) are no
longer separate subject folders. It stops if it finds sub-2##### folders.

The old files are kept in code/ as participants.tsv.bak-<date-time> and
participants.json.bak-<date-time>.

Usage:
    python3 make_participants_tsv.py            # show what would be written
    python3 make_participants_tsv.py --apply    # write it
"""
import argparse
import csv
import json
import re
import shutil
import sys
from datetime import datetime
from pathlib import Path

BIDS_ROOT = Path("/ix/cladouceur/studies/girls_brain/data/raw/neuroimaging/bids")
EMPTY = {"", "n/a", "na", "nan"}


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--bids-root", type=Path, default=BIDS_ROOT)
    ap.add_argument("--apply", action="store_true", help="write the files (default: preview)")
    args = ap.parse_args()
    bids = args.bids_root

    subs = sorted(d.name for d in bids.glob("sub-*") if d.is_dir())
    leftover = [s for s in subs if re.fullmatch(r"sub-2\d{5}", s)]
    if leftover:
        sys.exit(f"Found {len(leftover)} sub-2##### folder(s) (e.g. {leftover[0]}). "
                 "Run bids_add_sessions.py --apply first.")
    if not subs:
        sys.exit(f"No sub-* folders in {bids}")

    # Old file: keep columns that have any real value
    tsv = bids / "participants.tsv"
    old_rows, old_cols = {}, []
    if tsv.exists():
        with open(tsv, newline="") as f:
            r = csv.DictReader(f, delimiter="\t")
            old_cols = [c for c in (r.fieldnames or []) if c != "participant_id"]
            for row in r:
                old_rows[row.get("participant_id", "")] = row
    keep = [c for c in old_cols
            if any(str(row.get(c, "")).strip().lower() not in EMPTY for row in old_rows.values())]
    dropped = [c for c in old_cols if c not in keep]
    not_on_disk = sorted(set(old_rows) - set(subs))

    cols = ["participant_id"] + keep
    rows = [[s] + [old_rows.get(s, {}).get(c, "n/a") or "n/a" for c in keep] for s in subs]

    print(f"{len(subs)} subjects: {subs[0]} ... {subs[-1]}")
    print(f"Columns: {', '.join(cols)}")
    if dropped:
        print(f"Dropped (empty for everyone): {', '.join(dropped)}")
    if not_on_disk:
        print(f"Removed rows with no subject folder: {', '.join(not_on_disk)}")
    print("\nFirst rows:")
    print("\t".join(cols))
    for row in rows[:5]:
        print("\t".join(row))

    if not args.apply:
        print("\nPreview only -- add --apply to write participants.tsv.")
        return

    stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
    bak_dir = bids / "code"          # keep backups out of the BIDS root
    bak_dir.mkdir(exist_ok=True)
    if tsv.exists():
        shutil.copy2(tsv, bak_dir / f"participants.tsv.bak-{stamp}")
    with open(tsv, "w", newline="") as f:
        w = csv.writer(f, delimiter="\t", lineterminator="\n")
        w.writerow(cols)
        w.writerows(rows)

    js = bids / "participants.json"
    meta = {}
    if js.exists():
        shutil.copy2(js, bak_dir / f"participants.json.bak-{stamp}")
        try:
            meta = json.loads(js.read_text())
        except json.JSONDecodeError:
            meta = {}
    meta = {k: v for k, v in meta.items() if k in cols}
    meta.setdefault("participant_id", {"Description": "Unique participant identifier"})
    js.write_text(json.dumps(meta, indent=2) + "\n")

    print(f"\nWrote {tsv} and {js} (old versions saved in {bak_dir} with .bak-{stamp})")


if __name__ == "__main__":
    main()
