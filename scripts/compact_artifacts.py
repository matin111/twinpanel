import json, os, urllib.request, urllib.error
from pathlib import Path

plan=json.loads(Path("scripts/artifact_compact_plan.json").read_text())
repo=plan["repository"]
assert repo==os.environ["GITHUB_REPOSITORY"]
assert repo in ("matin111/twinpanel","matin111/kasbyar")
token=os.environ["GH_TOKEN"]
base="https://api.github.com/repos/"+repo
def req(path,method="GET"):
    request=urllib.request.Request(base+path,method=method,headers={"Authorization":"Bearer "+token,"Accept":"application/vnd.github+json","X-GitHub-Api-Version":"2022-11-28","User-Agent":"artifact-compaction"})
    with urllib.request.urlopen(request,timeout=45) as response:
        return json.load(response) if method=="GET" else response.status

# Validate retained artifacts before any deletion; explicit snapshot only.
keep={x["id"] for x in plan["keep"]}
assert keep and not keep.intersection(x["id"] for x in plan["remove"])
for x in plan["keep"]:
    actual=req("/actions/artifacts/"+str(x["id"]))
    assert actual["name"]==x["name"] and not actual["expired"]
deleted=total=0
for x in plan["remove"]:
    try:
        actual=req("/actions/artifacts/"+str(x["id"]))
    except urllib.error.HTTPError as e:
        if e.code==404: continue
        raise
    assert actual["name"]==x["name"] and actual["id"] not in keep
    if req("/actions/runs/"+str(x["run"]))["status"]!="completed": continue
    if req("/actions/artifacts/"+str(x["id"]),"DELETE")==204:
        deleted+=1;total+=x["size"]
        print("Deleted",x["name"],x["id"],flush=True)
print(f"Deleted {deleted} outputs, {total} bytes",flush=True)
