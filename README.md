# Chilcode Screenshot Router
Smart screenshot routing for Claude Code workflows on Windows.

## What this gives you
- Automatically moves new screenshots from `Pictures\Screenshots`.
- Routes to the right project context folder using active window + process rules.
- Writes sidecar metadata (`.route.json`) so Claude can explain which route matched.
- Copies the routed screenshot path to clipboard for fast prompt attachment.

## Architecture (script + Claude skill)
1. `scripts/Start-ScreenshotRouter.ps1` watches your screenshot source directory.
2. On each screenshot, it captures active window context (process/title).
3. It matches route rules from `config/routes.local.json`.
4. It moves the image to:
   - `.claude/context/screenshots/active` (matched route), or
   - `.claude/context/screenshots/inbox` (fallback)
5. It writes `<image>.route.json` metadata.
6. Claude skill (`skill/SKILL.md`) tells Claude Code to prioritize `active` then `inbox`.

## Quick start
From repo root:

```powershell
pwsh -NoProfile -File .\scripts\Start-ScreenshotRouter.ps1
```

## Routing configuration
Edit `config/routes.local.json`.

Each route can match:
- `processNameRegex` (e.g. `^Warp$`, `^(Code|Code - Insiders)$`)
- `windowTitleRegex` (e.g. `(?i)chilcode`)
- `priority` (higher wins)

If no route matches, `defaultTarget` is used.

## Claude Code integration
1. Merge `templates/settings.json` into your Claude settings.
2. Add the snippet from `templates/CLAUDE.md` into project `CLAUDE.md`.
3. Install/use the skill from `skill/SKILL.md` in your Claude workflow.

## Notes
- This setup moves files (does not duplicate).
- Routed screenshots are intentionally gitignored.
