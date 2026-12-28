"""Prune explicitly approved, old TwinConnect build artifacts only."""
import json
import os
import urllib.request
import urllib.error
import time
from collections import defaultdict
from datetime import datetime, timezone, timedelta

REPO = "matin111/twinpanel"
NAMES = {
    "twinconnect-android-wireguard-debug",
    "twinconnect-android-native-multiprotocol-release-apks",
    "twinconnect-mieru-android-core-binaries",
    "twinconnect-amneziawg-native-aar",
    "TwinConnect-macOS-Reserved-Renewal-Preview",
    "twinconnect-android-clean-v20-apks",
    "twinconnect-android-optimized-apks",
}
KEEP = 5
def planned_deletions(items, active, cutoff):
    groups = defaultdict(list)
    seen = set()
    for a in items:
        run = a.get("workflow_run") or {}
        if (a.get("name") not in NAMES or a.get("expired")
            or not isinstance(a.get("id"), int) or a["id"] in seen
            or not isinstance(run.get("id"), int)
            or not run.get("head_branch")):
            continue
        seen.add(a["id"])
        groups[a["name"]].append(a)
    result = []
    for group in groups.values():
        group.sort(key=lambda a: (a["created_at"], a["id"]), reverse=True)
        keep = {a["id"] for a in group[:KEEP]}
        branches = set()
        for a in group:
            branch = a["workflow_run"]["head_branch"]
            if branch not in branches:
                keep.add(a["id"])
                branches.add(branch)
        for a in group:
            if (a["id"] not in keep and a["workflow_run"]["id"] not in active
                and datetime.fromisoformat(a["created_at"].replace("Z", "+00:00")) < cutoff):
                result.append(a)
    return result

def main():
    if os.environ.get("GITHUB_REPOSITORY") != REPO:
        raise SystemExit("Unexpected repository")
    token = os.environ["GH_TOKEN"]
    base = "https://api.github.com/repos/" + REPO
    def request(path, method="GET"):
        for attempt in range(6):
            req = urllib.request.Request(base+path, method=method, headers={
                "Authorization": "Bearer "+token,
                "Accept": "application/vnd.github+json",
                "X-GitHub-Api-Version": "2022-11-28",
                "User-Agent": "twinpanel-artifact-maintenance",
            })
            try:
                with urllib.request.urlopen(req, timeout=45) as response:
                    return json.load(response) if method == "GET" else response.status
            except urllib.error.HTTPError as e:
                if e.code == 404 and method == "DELETE":
                    return 404
                if e.code in (403,429) and attempt<5:
                    retry=e.headers.get("Retry-After")
                    remaining=e.headers.get("X-RateLimit-Remaining")
                    reset=e.headers.get("X-RateLimit-Reset")
                    if remaining=="0" and reset:
                        delay=max(1,int(reset)-int(time.time())+5)
                    elif retry and retry.isdigit():
                        delay=int(retry)+2
                    elif e.code==429:
                        delay=60*(attempt+1)
                    else:
                        raise
                    print(f"API rate limited; retry in {delay}s",flush=True)
                    time.sleep(delay)
                else:
                    raise
    def collect(path, key):
        rows = []
        for page in range(1,101):
            sep="&" if "?" in path else "?"
            batch=request(f"{path}{sep}per_page=100&page={page}")[key]
            rows.extend(batch)
            if len(batch)<100:
                return rows
        raise SystemExit("Incomplete listing; no deletion")
    items=collect("/actions/artifacts","artifacts")
    active=set()
    for status in ("queued","in_progress","waiting","requested","pending"):
        active.update(x["id"] for x in collect(f"/actions/runs?status={status}","workflow_runs"))
    cutoff=datetime.now(timezone.utc)-timedelta(days=7)
    planned=planned_deletions(items,active,cutoff)
    print(f"Planned {len(planned)} old build artifacts, {sum(x.get('size_in_bytes',0) for x in planned)} bytes.",flush=True)
    deleted=bytes_deleted=0
    for a in planned:
        # Recheck the exact run before deletion; never remove outputs of a running job.
        # Group status lookups by run, but a recent age guard is also enforced above.
        if request(f"/actions/runs/{a['workflow_run']['id']}")["status"]!="completed":
            continue
        if request(f"/actions/artifacts/{a['id']}","DELETE")==204:
            deleted+=1
            bytes_deleted+=a.get("size_in_bytes",0)
            print(f"Deleted {a['name']} #{a['id']}",flush=True)
    print(f"Deleted {deleted} outputs, {bytes_deleted} bytes.",flush=True)

if __name__=="__main__":
    main()
