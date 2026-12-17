#!/usr/bin/env python3
"""
For every subject and session in the BIDS folder, record whether there is a
chat events.tsv and a chat BOLD NIfTI, and write a CSV with columns:
subid, sesid, has_chat_tsv, has_chat_nii (1 = present, 0 = missing).

Checks ses-1 and ses-2 by default.

Usage:
    python3 check_chat_events_bold.py                  # every subject x session
    python3 check_chat_events_bold.py --mismatches     # only rows with one file but not the other
    python3 check_chat_events_bold.py --session ses-2  # only the second session
    python3 check_chat_events_bold.py -o my_list.csv   # choose the output file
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
    ap.add_argument("--session", action="append",
                    help="BIDS session folder to check; repeat for several (default: ses-1 and ses-2)")
    ap.add_argument("--mismatches", action="store_true",
                    help="only list pairs with an events.tsv but no NIfTI, or the reverse")
    args = ap.parse_args()

    sessions = args.session or ["ses-1", "ses-2"]
    out = args.output or args.bids_root / "code" / "chat_events_bold_check.csv"

    rows = []
    for sub_dir in sorted(args.bids_root.glob("sub-*")):
        if not sub_dir.is_dir():
            continue
        for ses in sessions:
            func = sub_dir / ses / "func"
            # Also matches names with run-/acq- labels in them
            pre = f"{sub_dir.name}_{ses}"
            events = sorted(func.glob(f"{pre}*_task-chat*_events.tsv"))
            bold = sorted(func.glob(f"{pre}*_task-chat*_bold.nii*"))
            if not args.mismatches or bool(events) != bool(bold):
                rows.append({
                    "subid": sub_dir.name.replace("sub-", "", 1),
                    "sesid": ses.replace("ses-", "", 1),
                    "has_chat_tsv": int(bool(events)),
                    "has_chat_nii": int(bool(bold)),
                })

    out.parent.mkdir(parents=True, exist_ok=True)
    with open(out, "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=["subid", "sesid", "has_chat_tsv", "has_chat_nii"])
        w.writeheader()
        w.writerows(rows)

    for ses in sessions:
        sid = ses.replace("ses-", "", 1)
        r = [x for x in rows if x["sesid"] == sid]
        n_ev = sum(x["has_chat_tsv"] and not x["has_chat_nii"] for x in r)
        n_nii = sum(x["has_chat_nii"] and not x["has_chat_tsv"] for x in r)
        print(f"{ses}: events.tsv but no NIfTI: {n_ev}   NIfTI but no events.tsv: {n_nii}")
    print(f"Wrote {out}")


if __name__ == "__main__":
    main()
