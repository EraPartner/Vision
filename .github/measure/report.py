"""TEMPORARY: the page tours as one table, and the pages worth sampling."""
import json, pathlib, sys

out = pathlib.Path(sys.argv[1])
runs, rows = {}, {}
for file in sorted([*[f for f in out.glob("*-[12]/results.json") if not f.parent.name.startswith("sample")], *out.glob("row-*/results.json")]):
    name = file.parent.name
    result = json.loads(file.read_text())
    print(name, "error:", result.get("error"), "machine:", result.get("machine"))
    runs[name] = []
    seen = {}
    for item in result.get("tour") or []:
        key = (item["path"], item["pass"])
        seen[key] = seen.get(key, 0) + 1
        busy = item.get("busy") or {}
        rows.setdefault((item["path"], item["pass"], seen[key]), {})[name] = item
        runs[name].append({
            **{k: item[k] for k in ("path", "pass", "width", "height", "distancePx", "layers", "views", "settleMs", "timedOut")},
            "frames": item.get("frames"), "busy": busy,
            "stampsMs": [round(x - item["frameStampsMs"][0], 1) for x in item["frameStampsMs"]],
            "busyMs": [round(x, 1) for x in item["busyMs"]], "offsets": [round(x) for x in item["offsets"]]})
(out / "tour.json").write_text(json.dumps(runs, separators=(",", ":")))

names = [n for n in runs if not n.startswith(("row-", "all-"))]
print("main-thread ms per frame: median/p95/max, frames over 8.3 and 16.6 ms, hitches")
print(f"{'page':26}{'pass':7}" + "".join(f"{n:>34}" for n in names))
for (path, passed, index), found in rows.items():
    line = f"{path + ('#' + str(index) if index > 1 else ''):26}{passed:7}"
    for name in names:
        item = found.get(name)
        if not item: line += f"{'-':>34}"; continue
        b, f = item.get("busy") or {}, item.get("frames") or {}
        line += f"{b.get('medianMs', 0):7.1f}{b.get('p95Ms', 0):6.1f}{b.get('maxMs', 0):7.0f}{b.get('over8', 0):5}{b.get('over16', 0):5}{f.get('hitches', 0):4}"
    print(line)

score = {}
for name in names:
    if not name.startswith("new"): continue
    for item in runs[name]:
        if item["pass"] == "open": continue
        late = sum(max(0, x - 8.3) for x in item["busyMs"])
        score[item["path"]] = max(score.get(item["path"], 0), late)
worst = sorted(score, key=score.get, reverse=True)[:9]
if "/transactions" not in worst: worst.append("/transactions")
(out / "worst.txt").write_text("\n".join(worst) + "\n")
print("worst:", [(p, round(score.get(p, 0))) for p in worst])

print("the ledger with parts of a row switched off")
for name in runs:
    if not name.startswith("row-"): continue
    for item in runs[name]:
        b, f = item["busy"], item["frames"] or {}
        print(f"{name:22}{item['path']:14}{item['pass']:7}{item['height']:6.0f} total {b.get('totalMs', 0):7.0f} median {b.get('medianMs', 0):5.1f} p95 {b.get('p95Ms', 0):5.1f} max {b.get('maxMs', 0):5.0f} over8 {b.get('over8', 0):4} over16 {b.get('over16', 0):4} frames {f.get('frames', 0)}")
