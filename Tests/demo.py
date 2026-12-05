"""Write a self-contained, fictitious protocol feed for the screenshot gallery."""
import argparse
import json
import time
from shutil import copyfile
from pathlib import Path


def write_feed(folder, scene):
    folder.mkdir(parents=True, exist_ok=True)
    copyfile(Path(__file__).parent / "Fixtures" / "tide-chart.png", folder / "chart.png")
    now = time.time()
    charts = [
        ("layout", "Codex", "Atlas Coder", "Build the tide chart", 18640,
         [("Read", "tides.csv"), ("Edit", "ChartView.swift"), ("Run", "swift test")]),
        ("notes", "Gemini", "Coast Flash", "Review the field notes", 9200,
         [("Read", "field-notes.md"), ("Search", "tidal range"), ("Write", "summary.md")]),
    ]
    if scene == "children":
        charts.append(("units", "Codex", "Atlas Mini", "Check chart units", 850,
                       [("Read", "units.json"), ("Check", "metric scale")]))
    jobs = {}
    for seq, (key, source, model, title, tokens, rows) in enumerate(charts):
        idle = (193 if scene == "warning" else 507 if scene == "critical" else 0) if seq == 0 else 0
        job = dict(source=source, model=model, title=title, tokens=tokens, status="running",
                   started_at=now-550+seq*8, last_event_at=now-idle)
        if seq == 0:
            job["effort"] = "high"
            job["thumbnail"] = "chart.png"
        if key == "units":
            job["parent_id"] = "layout"
        if scene in ("failure", "summary"):
            job.update(status="failed" if seq == 0 and scene == "failure" else "done", ended_at=now)
            if job["status"] == "failed":
                job["error"] = "Chart validation failed"
        jobs[key] = job
        events = [dict(id=str(i), action=a, object=obj, at=now-idle-13+6*i,
                       done=i<len(rows)-1 or job["status"]!="running",
                       failed=job["status"]=="failed" and i==len(rows)-1)
                  for i, (a, obj) in enumerate(rows)]
        (folder / (key+".ndjson")).write_text("".join(json.dumps(e)+"\n" for e in events))
    scratch = folder / "index.new"
    scratch.write_text(json.dumps(dict(version=1, jobs=jobs)))
    scratch.replace(folder / "index.json")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("folder", type=Path)
    cli.add_argument("scene", choices=["running", "children", "warning", "critical", "failure", "summary"])
    args = cli.parse_args()
    write_feed(args.folder, args.scene)
