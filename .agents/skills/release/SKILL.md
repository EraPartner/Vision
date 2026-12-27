---
name: release
description: Prepare, build, or verify Vision releases and version changes. Use for release cutting, distribution builds, .dmg creation, packaging changes, GitHub release publication, or version bumps.
---

# Vision release workflow

Vision ships the Swift app for Apple silicon as a DMG and a ZIP.

```bash
VISION_NATIVE_VARIANT=standard ./install-native.sh --package dist/release   # the build the release job runs
VISION_NATIVE_VARIANT=standard ./install-native.sh                          # build and install it here
```

- The version is `MARKETING_VERSION` in `apps/native/project.yml`. The release tag must be `v`
  followed by that version; the release workflow refuses any other.
- Keep the asset names `Vision-Native-<version>-arm64.dmg` and `.zip`. The updater of the archived
  Electron app installs a ZIP named `Vision-*-arm64-mac.zip` over itself (ADR-287).
- Check the backup, restore and migration behaviour of any change to persistence. The database and
  attachment paths stay inside the application data directory.
- Update `packaging/release/README.md` when installing or updating changes; it ships with the
  release.
- The tag is created, signed and pushed by the maintainer. The `release` job then waits for their
  approval on GitHub.
- Run the full build before claiming the artifact works. If signing, publication or platform
  checks are unavailable, state that clearly.
