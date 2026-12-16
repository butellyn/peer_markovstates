#!/usr/bin/env python3
"""
List subjects in the BIDS folder that have a chat events.tsv but no chat BOLD
NIfTI, or a chat BOLD NIfTI but no events.tsv, and write them to a CSV.

Usage:
    python3 check_chat_events_bold.py                 # mismatches only
    python3 check_chat_events_bold.py --all           # every subject, with status
    python3 check_chat_events_bold.py -o my_list.csv  # choose the output file
"""
import argparse
import csv
from pathlib import Path

BIDS_ROOT = Path("/ix/cladouceur/studies/girls_brain/data/raw/neuroimaging/bids")


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--bids-root", type=Path, default=BIDS_ROOT)
    ap.add_argument("-o", "--output", type=Path,
                    help="output CSV (default: <bids-root>/code/chat_events_bold_check.csv)")
    ap.add_argument("--all", action="store_true",
                    help="include subjects that have both files (or neither)")
    args = ap.parse_args()

    out = args.output or args.bids_root / "code" / "chat_events_bold_check.csv"

    rows = []
    for sub_dir in sorted(args.bids_root.glob("sub-*")):
        if not sub_dir.is_dir():
            continue
        func = sub_dir / "func"
        # Also matches names with ses-/run-/acq- labels in them
        events = sorted(func.glob(f"{sub_dir.name}*_task-chat*_events.tsv"))
        bold = sorted(func.glob(f"{sub_dir.name}*_task-chat*_bold.nii*"))

        if events and not bold:
            status = "events_no_nifti"
        elif bold and not events:
            status = "nifti_no_events"
        elif events and bold:
            status = "both"
        else:
            status = "neither"

        if args.all or status in ("events_no_nifti", "nifti_no_events"):
            rows.append({
                "subid": sub_dir.name.replace("sub-", "", 1),
                "has_chat_tsv": int(bool(events)),
                "has_chat_nii": int(bool(bold)),
            })

    out.parent.mkdir(parents=True, exist_ok=True)
    with open(out, "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=["subid", "has_chat_tsv", "has_chat_nii"])
        w.writeheader()
        w.writerows(rows)

    n_ev = sum(r["has_chat_tsv"] and not r["has_chat_nii"] for r in rows)
    n_nii = sum(r["has_chat_nii"] and not r["has_chat_tsv"] for r in rows)
    print(f"events.tsv but no NIfTI: {n_ev}")
    print(f"NIfTI but no events.tsv: {n_nii}")
    print(f"Wrote {out}")


if __name__ == "__main__":
    main()
