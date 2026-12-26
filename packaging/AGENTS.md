# Vision packaging rules

- `install-native.sh` is the only build of the app outside Xcode: it stages the payload, builds,
  signs ad-hoc and installs, or with `--package <dir>` writes the release DMG and ZIP. It uses
  Xcode, XcodeGen and shell tools only (ADR-280).
- The payload ships `db/` and `vision-apple-ai` only: no database server, no second runtime and no
  frontend build (ADR-272). `RuntimePayload.swift` verifies it against `manifest.json`; change both
  together.
- The version is `MARKETING_VERSION` in `apps/native/project.yml`, and nowhere else.
- Release assets are named `Vision-Native-<version>-arm64.dmg` and `.zip`. The updater of the
  archived Electron app installs an asset named `Vision-*-arm64-mac.zip` over itself, so never
  publish one (ADR-287).
- Keep database and attachment paths inside the application data directory.
- Treat the SQLite file format and minimum version (3.39.0, ADR-263), the storage types and
  canonical value forms in `docs/reference/sqlite-sql-dialect.md`, the migration ledger, the
  `.visionbak` format and the database directory layout as persistence contracts. Require a
  verified backup and explicit migration plan before changing them.
- `packaging/release/README.md` ships with every release; keep it true for the build it ships with.
- Use the `release` skill for release builds and version changes. Run its checks before claiming
  that an artifact is ready.
