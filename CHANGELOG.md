# Changelog

## Unreleased

- Start with only the menu bar icon. New jobs no longer open the panel unless **Open for new jobs** is on. It is off by default and replaces **Pause automatic pop-up**; the old setting is not carried over.
- Keep a panel you opened until you close it. A panel you closed stays closed for the rest of the current batch, including after waking, display changes and settings changes.
- Keep the panel, lock badge and settings window out of other apps' full-screen spaces, even with Keep on top enabled. In 0.6.0 an unpinned panel could still cover full-screen video.
- Show each job's actual reasoning level instead of labelling every level from high up as "High effort". Only xHigh, Max and Ultra get the particle wave.
- Start a new clock when a peer message or task notice wakes a finished Claude session. End interrupted Claude turns, and ignore Claude's compaction summaries.
- Report failed Codex turns as failed, keep Codex token totals after compaction, and fix titles and elapsed times for child agents and very large logs.
- Stay closed after quitting: opt out of macOS relaunching the app at login and of window restoration. Open at Login is unchanged.

## 0.6.0

First public source release for macOS 26 and later.

- Discover local Codex, Claude Code, Gemini CLI and Antigravity sessions, or display jobs from the versioned local event protocol.
- Follow tool activity, token usage, subagents, thumbnail previews and idle warnings in a native glass panel.
- Lock the panel to pass pointer input through. Unlock with the hover badge, Control–Option–J or the menu bar. Right-click the unlocked panel for the same menu.
- Switch Keep on top independently. Both preferences persist after quitting.
- Display dotted model versions, extract the Gemini request title, and align the current-action indicator to the first line of text.

- Adjust appearance, activity history, alert timing, sources and language in a live menu bar settings panel. Preview sample jobs locally and restore defaults.
- Refresh the bilingual gallery with Retina region captures on synthetic nautical charts.
- Hide thumbnails by default. While off, the app does not read image files.
- Keep the parent clock running until its last subagent finishes, then start the summary countdown.
- Stay out of other apps' full-screen spaces unless Keep on top is enabled.
- Fix Codex subagents replacing their parent card, the unlock badge not appearing after locking, and summaries closing early or reopening.
