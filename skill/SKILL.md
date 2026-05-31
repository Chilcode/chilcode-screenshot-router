---
name: screenshot-context-router
description: Use routed screenshots and sidecar routing metadata for UI/debug context.
---
# Screenshot Context Router Skill
Use this skill when the user references screenshots, UI bugs, layout issues, visual diffs, or says "latest screenshot".

## Inputs this skill expects
- Routed screenshots under `.claude/context/screenshots/active` and `.claude/context/screenshots/inbox`
- Metadata sidecar files next to screenshots (`<image>.route.json`)

## Behavior
1. Prefer the newest file in `.claude/context/screenshots/active`.
2. If no active file exists, use the newest file in `.claude/context/screenshots/inbox`.
3. Read and include route metadata from the `.route.json` sidecar when available.
4. In responses, name the exact screenshot file(s) used.
5. If multiple screenshots are candidates, ask which one should be prioritized before making irreversible recommendations.

## Notes
- Active folder is for route matches (window/process rule hit).
- Inbox folder is fallback for unmatched captures.
