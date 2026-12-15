"""Save GitHub traffic and release download counts to CSV files.

GitHub keeps clone and view traffic for 14 days only, so this runs daily
from .github/workflows/repo-stats.yml and merges each run into the files
in the output directory (the `stats` branch).

Files:
  clones.csv     date,count,uniques               one row per day
  views.csv      date,count,uniques               one row per day
  referrers.csv  snapshot,referrer,count,uniques  top referrers, last 14 days, per run
  downloads.csv  snapshot,tag,asset,count         cumulative downloads per asset, per run

Usage: python repo_stats.py OWNER/REPO OUTDIR   (token in STATS_TOKEN)
"""
import csv
import datetime
import json
import os
import sys
import urllib.request

API = "https://api.github.com"


def get(path, token):
    req = urllib.request.Request(
        API + path,
        headers={
            "Authorization": f"Bearer {token}",
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
            "User-Agent": "repo-stats",
        },
    )
    with urllib.request.urlopen(req) as r:
        return json.load(r)


def read_rows(path):
    if not os.path.exists(path):
        return []
    with open(path, newline="", encoding="utf-8") as f:
        return list(csv.DictReader(f))


def write_rows(path, fields, rows):
    with open(path, "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fields)
        w.writeheader()
        w.writerows(rows)


def merge_daily(path, items):
    """Per-day traffic: newer data for a date replaces older (the last day is partial)."""
    by_date = {r["date"]: r for r in read_rows(path)}
    for it in items:
        d = it["timestamp"][:10]
        by_date[d] = {"date": d, "count": it["count"], "uniques": it["uniques"]}
    write_rows(path, ["date", "count", "uniques"], [by_date[d] for d in sorted(by_date)])


def merge_snapshot(path, fields, today, new_rows):
    """Snapshot tables: replace today's rows, keep earlier snapshots."""
    rows = [r for r in read_rows(path) if r["snapshot"] != today]
    rows += [{"snapshot": today, **r} for r in new_rows]
    write_rows(path, fields, rows)


def main():
    repo, out = sys.argv[1], sys.argv[2]
    token = os.environ["STATS_TOKEN"]
    today = datetime.datetime.now(datetime.timezone.utc).date().isoformat()
    os.makedirs(out, exist_ok=True)

    merge_daily(os.path.join(out, "clones.csv"), get(f"/repos/{repo}/traffic/clones", token)["clones"])
    merge_daily(os.path.join(out, "views.csv"), get(f"/repos/{repo}/traffic/views", token)["views"])

    refs = get(f"/repos/{repo}/traffic/popular/referrers", token)
    merge_snapshot(
        os.path.join(out, "referrers.csv"),
        ["snapshot", "referrer", "count", "uniques"],
        today,
        [{"referrer": r["referrer"], "count": r["count"], "uniques": r["uniques"]} for r in refs],
    )

    downloads, page = [], 1
    while True:
        releases = get(f"/repos/{repo}/releases?per_page=100&page={page}", token)
        if not releases:
            break
        for rel in releases:
            for a in rel["assets"]:
                downloads.append({"tag": rel["tag_name"], "asset": a["name"], "count": a["download_count"]})
        page += 1
    merge_snapshot(os.path.join(out, "downloads.csv"), ["snapshot", "tag", "asset", "count"], today, downloads)

    print(f"saved stats for {today}: {len(downloads)} release assets, {len(refs)} referrers")


if __name__ == "__main__":
    main()
