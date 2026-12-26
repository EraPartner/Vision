---
name: release
description: Vision release and packaging — building the app and its .dmg, version bumps, publishing the GitHub release. Invoke directly when cutting a release, building a dist, or bumping a version. The packaging rules in packaging/AGENTS.md load in every session through .claude/rules/packaging.md, so this skill is only needed for the release workflow itself.
disable-model-invocation: true
---

# Vision release workflow

The portable workflow in `.agents/skills/release/SKILL.md` is canonical. Read it in full, then
follow it using Claude Code's available tools. Do not maintain a second copy of the release
procedure here.
