## Screenshot context rules
When the task depends on UI or visual context:
1. Use the screenshot-context-router skill.
2. Check `.claude/context/screenshots/active` first, then `.claude/context/screenshots/inbox`.
3. Read the matching `<image>.route.json` sidecar when present.
4. Reference the exact screenshot filename used in your analysis.
