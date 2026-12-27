# Vision `__VERSION__` for macOS

Vision is a self-hosted personal finance app. It keeps its database and attachments on your Mac.
You need no Homebrew, database server or browser to install or use it.

> **Coming from Vision 2.1 or older?** This release is a new app, "Vision Native". It replaces the
> earlier Electron app, "Vision", which gets no more updates. It installs beside the old app, uses
> its own data folder and starts empty. See
> [Move your data from the old app](#move-your-data-from-the-old-app).

## What's in this release

| File                                    | Purpose                                           |
| --------------------------------------- | ------------------------------------------------- |
| `Vision-Native-__VERSION__-arm64.dmg`   | Application installer for Apple silicon           |
| `Vision-Native-__VERSION__-arm64.zip`   | Same application as a ZIP; alternative to the DMG |
| `README.md`                             | This file                                         |
| `*.sha256`                              | SHA-256 checksums for each release artifact       |

## Requirements

- macOS 26 Tahoe or newer
- Apple silicon
- Free disk space for the app, the database, attachments, and backups
- An internet connection only to download Vision, for live prices, and for research

## Install

### 1. Verify the download

```sh
shasum -a 256 -c Vision-Native-__VERSION__-arm64.dmg.sha256
```

The line must end with `OK`. With the GitHub CLI you can also check that Vision's release workflow
built the file:

```sh
gh attestation verify Vision-Native-__VERSION__-arm64.dmg --repo EraPartner/Vision
```

### 2. Install the app

1. Open `Vision-Native-__VERSION__-arm64.dmg`.
2. Drag `Vision Native.app` to `/Applications`.
3. Eject the disk image.

Releases use an ad-hoc signature instead of an Apple Developer ID, so macOS blocks the first
launch. Allow it once:

1. Double-click `/Applications/Vision Native.app`. macOS reports that it could not verify the app.
   Click **Done**.
2. Open **System Settings → Privacy & Security** and scroll to **Security**.
3. Next to the message that Vision Native was blocked, click **Open Anyway** and confirm with your
   password or Touch ID.
4. Click **Open Anyway** in the dialog that follows.

The signature changes with every release, so macOS may ask for Keychain access again after an
update.

### 3. First launch

Vision verifies its packaged files, creates the SQLite database and opens the window when the
database is ready.

## Move your data from the old app

1. In the old app, open **Settings → Backup** and create a backup (a `.visionbak` file).
2. In Vision Native, open **Settings → Backup** and restore that file.
3. Check your accounts and balances, then keep the backup. The old app and its data stay as they
   are; remove them only when you no longer need them.

The backup holds your accounts, transactions, attachments and settings, and the provider keys you
saved in the app. Set these again in Vision Native: the backup folder and schedule, a saved backup
passphrase, and keys you wrote into `runtime.env` by hand. Restore the `.visionbak` file, not the old
app's `vision.sqlite3`: that file has no attachments.

Vision 2.0 kept its data in PostgreSQL, and its backups are refused. Convert one first with
`bun run transition:v2 -- <backup file> --to-backup <new file>` from a checkout of commit
`dd4cc71` (https://github.com/EraPartner/Vision/tree/dd4cc71).

## Updating

**Settings → About** tells you when a newer version exists. **Install update** makes a backup and
opens the release page. Download the new version and replace `Vision Native.app`; your data folder
stays in place.

Before an update changes a database that already holds data, Vision writes a copy of it to
`database/pre-migration-backups/` and keeps the newest three. If that copy cannot be written,
Vision does not start and changes nothing.

## Where data lives

Everything is below `~/Library/Application Support/Vision Native/`:

| Location                              | Contents                                   |
| ------------------------------------- | ------------------------------------------ |
| `database/vision.sqlite3`             | The SQLite database                        |
| `database/pre-migration-backups/`     | Copies written before migrations           |
| `native/vision_native/attachments/`   | Transaction attachments                    |
| `native/vision_native/runtime.env`    | Provider keys and settings, mode `0600`    |
| `logs/`, `native/vision_native/logs/` | Logs                                       |

## Backup and restore

**Settings → Backup** creates `.visionbak` files, which hold the database, the attachments and
your interface settings, with optional AES-256-GCM encryption. A restore is checked before it
replaces anything, and a failed one leaves your data as it was. Keep at least one backup outside
the data folder.

## Troubleshooting

| Symptom                                                    | Action                                                                                               |
| ---------------------------------------------------------- | ---------------------------------------------------------------------------------------------------- |
| **macOS could not verify the app**                         | Allow the first launch once, as described in [Install the app](#2-install-the-app).                  |
| **Vision reports a corrupt or wrong-version runtime**      | Reinstall the same release.                                                                          |
| **Vision could not back up the database before migrating** | Fix the reason the message names (often a full disk), then open Vision again. Nothing was changed.   |
| **Vision does not start**                                  | Choose **Open logs** in the window that reports the error.                                           |

## Uninstall

Quit the app and move `/Applications/Vision Native.app` to the Trash. Your data stays in the folder
above. Deleting that folder permanently deletes the database, attachments and logs; do that only
after you have checked a backup.

## Source code and issues

https://github.com/EraPartner/Vision
