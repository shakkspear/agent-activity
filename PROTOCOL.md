# Agent Activity local event protocol · v1

A producer publishes one UTF-8 JSON index and one optional newline-delimited JSON stream per job. The reader polls the directory locally. The default is `~/.agent-activity/live/`. To use another directory, pass `AGENT_ACTIVITY_LIVE_DIR` to the app process. Use a private directory under your own user account.

## Smallest working example

In a dedicated directory, run the following Python 3 script. Point the app at that directory, or run it under the default live directory. It publishes one job with a two-second action, then marks it complete.

```python
import json
import time
from pathlib import Path

root = Path.cwd()
start = time.time()
job = {"status": "running", "started_at": start, "last_event_at": start,
       "source": "Example", "model": "Atlas", "title": "Check the chart"}

def publish():
    scratch = root / "index.new"
    scratch.write_text(json.dumps({"version": 1, "jobs": {"chart": job}}))
    scratch.replace(root / "index.json")

with (root / "chart.ndjson").open("w") as stream:
    stream.write(json.dumps({"id": "read", "at": start, "action": "Read",
                             "object": "chart.csv"}) + "\n")
publish()
time.sleep(2)
end = time.time()
with (root / "chart.ndjson").open("a") as stream:
    stream.write(json.dumps({"id": "read", "at": end, "action": "Read",
                             "object": "chart.csv", "done": True}) + "\n")
job.update(status="done", ended_at=end, last_event_at=end, tokens=38)
publish()
```

## Index contract

The root object requires integer `version: 1` and a `jobs` object keyed by stable job IDs. Use 1–128 ASCII letters, digits, underscores or hyphens. Pick a new ID for each independent job. Unknown fields are ignored. Readers skip unsupported versions.

| Job field | Type | Meaning |
|---|---|---|
| `status` | required string | `running`, `done`, `failed` or `quiet`. |
| `started_at` | required number | Positive Unix epoch seconds, including fractional seconds if available. |
| `last_event_at` | epoch seconds or ISO 8601 | Update on each genuine activity event. Defaults to start time. Drives stall detection. |
| `ended_at` | epoch seconds | Set on terminal states. Defaults to the last event time. |
| `title`, `source`, `model`, `tier`, `account` | optional strings | Display labels. Omit unknown values. Use a short public alias if sharing an account label. |
| `effort` | optional string | Reasoning level, shown on the card: low, medium, high, xhigh, max or ultra (case insensitive). Other values appear as written. Xhigh, max and ultra turn on the particle wave. |
| `tokens` | optional nonnegative integer | Cumulative usage for this job **excluding** children. Omit if unknown; zero is a known value. |
| `parent_id` | optional string | Another job ID in the same index. Keep the tree acyclic and parent entries available while children run. |
| `thumbnail` | optional relative path | Local PNG, JPEG or WebP under the live directory, smaller than 40 MB. External targets and escaping symlinks are rejected. |
| `error` | optional string | Short reason for a failed job. |

## Action stream

Write `<id>.ndjson`. Each line contains a complete object followed by a newline. Append a line with a stable event `id` to update an existing action. Omit the ID for independent actions. The reader displays recent actions from the tail of the stream.

| Event field | Meaning |
|---|---|
| `action` | Human-readable verb; required for a displayed action. |
| `object` | Optional short filename, command or task description. |
| `at` | Epoch seconds or ISO 8601 timestamp, falling back to the job’s last event. |
| `done`, `failed` | Optional booleans controlling the action’s completion or failure styling. The job’s status is set separately in the index. |

Append and flush the event before publishing the index. Write the complete new index to a sibling file and atomically rename it into place. Keep completed entries for at least six seconds so a reader can show the summary. Multiple producers sharing a directory must coordinate the entire read–modify–replace transaction (for example with a common lock or a single writer), preserving other jobs. Do not put credentials, full tool output or secrets in display fields. The reader never acknowledges events or writes to the producer’s directory.
