# Agent Activity

<kbd>v0.6.0</kbd> · [Changelog](CHANGELOG.md)

[简体中文](README.zh-CN.md) · [Event protocol](PROTOCOL.md) · [MIT license](LICENSE)

A macOS menu bar app that brings active Codex, Claude Code and Gemini sessions into one floating glass panel. Start your CLI as usual. When it writes a new session, the panel opens without moving keyboard focus.

![Two active sessions with action histories and token counters](docs/images/running.png)

## Read the panel

Each card shows the model, elapsed time, recent actions and reported token usage. Child agents sit inside their parent’s card. Hover the token count for a breakdown. A high reasoning setting animates a particle wave. Local screenshot artifacts appear as thumbnails. Scroll the actions independently, drag the header to move the panel and resize from the lower right. Arrows page through jobs when they exceed the available width.

| Child agents | Three minutes idle | Eight minutes idle |
|---|---|---|
| ![A child agent inside a card](docs/images/children.png) | ![Amber idle warning](docs/images/warning.png) | ![Red idle warning](docs/images/critical.png) |

| Failed job | End of batch |
|---|---|
| ![Failure detail on the card](docs/images/failure.png) | ![Two completed sessions with a countdown](docs/images/summary.png) |

All gallery images come from the handwritten demonstration feed. The app follows the system language in English, Simplified Chinese and Traditional Chinese. Reduce Motion, Reduce Transparency and increased contrast are supported.

## Build and install

Requires **macOS 26 or later** for AppKit’s native glass, and Xcode or Command Line Tools with the macOS 26 SDK or newer. Build for the current Mac from the repository root:

```sh
./build.sh
./test.sh
mkdir -p "$HOME/Applications"
ditto --norsrc --noextattr "build/Agent Activity.app" "$HOME/Applications/Agent Activity.app"
open -g "$HOME/Applications/Agent Activity.app"
```

The script produces an ad-hoc signed app. This source distribution has no notarized binary. If Gatekeeper blocks the first attempt, verify the source and build. For a build you trust, open **System Settings → Privacy & Security → Open Anyway**, then confirm **Open**. [Apple’s Gatekeeper instructions](https://support.apple.com/en-us/102445)

## Use the menu bar

Click the waveform icon to show or hide the panel, pause automatic opening, choose sources, include ordinary Claude chats, or turn on **Open at Login**. All four sources start enabled. Login is opt-in. Closing the panel hides it for the current activity. A new turn can open it again. Choose **Quit** to stop monitoring.

A session with no new event for three minutes gets an amber warning, and at eight minutes the warning turns red. After fifteen minutes of silence it is marked quiet. Once the last active session finishes or goes quiet, a five-second summary appears and the panel closes. The menu icon stays available.

## Locking and window level

Hover over the upper-right lock and click it to let clicks, scrolling and drags go through the panel. To unlock, hover over the panel for about half a second and click the small lock badge, press **Control–Option–J (⌃⌥J)** in any app, or choose **Unlock panel** in the menu bar. The unlocked panel also offers the same menu on right-click.

**Keep on top** is enabled initially. Turn it off to let ordinary windows cover the panel. Automatic opening keeps keyboard focus in your current app. Locking and window level are remembered independently.

## Local sources

| Source | Files watched | What counts as activity |
|---|---|---|
| Codex CLI | `~/.codex/sessions/<year>/<month>/<day>/rollout-*.jsonl` | Turns, tool calls, results and reported cumulative usage. Spawn metadata links children. |
| Claude Code | `~/.claude/projects/<project>/<session>.jsonl` and `<session>/subagents/` under the same project | Tool use, results, assistant replies and usage by message ID. Ordinary chats stay quiet until a tool call or child appears. |
| Gemini CLI | `~/.gemini/tmp/<project>/chats/session-*.jsonl` or `.json`; child transcripts inside a session directory | Read recorder messages, tool calls, patches, rewinds and per-message totals. A text reply without tool calls is treated as a finished turn. |
| Antigravity | `~/.gemini/{antigravity-cli,antigravity}/brain/<id>/.system_generated/logs/transcript.jsonl` | Under the Gemini switch. Reads planner steps, explicit child announcements and token counts. |
| Custom tools | `~/.agent-activity/live/index.json` and one event stream per job | Publish a versioned index and newline-delimited events. [Writer guide](PROTOCOL.md) |

For a custom location, set `CODEX_HOME`, `CLAUDE_CONFIG_DIR`, `ACTIVITY_GEMINI_HOME` or `AGENT_ACTIVITY_LIVE_DIR` in the **app process environment**. Finder and login launches use the default paths unless that environment is configured. To test one feed without changing any default, quit the running instance and launch the executable directly:

```sh
AGENT_ACTIVITY_LIVE_DIR="$PWD/sample-feed" \
  "$HOME/Applications/Agent Activity.app/Contents/MacOS/AgentActivity"
```

## Privacy

The app has **no network access** in its implementation. It reads local transcripts and image artifacts. It saves menu preferences and panel geometry in macOS preferences. It requires no API keys, account sign-in or screen recording. Session titles, tool arguments and local images can contain private material and may be visible during screen sharing. Hide the panel or disable sources as needed.

The default thumbnail scope is the source and temporary directories. To display screenshots elsewhere, enable **Load thumbnails from project folders**. macOS can then request access to the referenced folder.

## FAQ

**How do I recover a locked or covered panel?** Open the waveform menu, choose **Unlock panel**, and use **Show activity** if needed. If another app has registered ⌃⌥J, the menu and the hover badge still work. For the release and build number, choose **About Agent Activity**.

**Why is the menu visible but the panel empty?** Start a new session in an enabled source. The reader discovers newly written files within a few seconds. For a text-only Claude session, disable the tools-only filter. Tools that do not write supported transcripts can use the event protocol.

**What does a dash in the token counter mean?** The producer has not reported a total. The breakdown indicates partial coverage when a child lacks usage or only part of a large transcript was parsed. Counts follow each provider’s reporting and are unsuitable as an invoice.

**Can I try it without spending tokens?** With the executable pointed at `sample-feed` as above, run `python3 Tests/demo.py sample-feed running` in a second terminal. Try `children`, `warning`, `critical`, `failure` or `summary` to see the other states. Use a dedicated demo directory.

**How do I uninstall?** Switch off Open at Login if enabled, choose Quit and move Agent Activity.app to the Trash. Your CLI transcripts stay with their original tools.

Builds use the bundle identifier `io.github.shakkspear.agent-activity`. If you ship a fork, set `ACTIVITY_BUNDLE_OWNER` to your own DNS-safe name when building.
