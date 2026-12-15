# PlanBlindBox Package V1 — ZIP Installer and Recovery Contract

## 1. Scope

The V1 installer validates and installs declarative ZIP packages. It does not execute package code and does not grant permissions. A successful install is recorded disabled; user authorization and activation are separate operations.

## 2. ZIP constraints implemented by the current source

- Maximum compressed archive: 50 MiB.
- Maximum ZIP entries: 256 (the preflight count includes explicit directory entries).
- Maximum uncompressed individual file: 20 MiB.
- Maximum total uncompressed file bytes: 100 MiB.
- Manifest and Integrity documents: 64 KiB each.
- ZIP64, split / multi-disk archives and encrypted entries are rejected.
- Compression methods supported: Store (0) and Deflate (8).
- Symbolic links and special file types are rejected.
- Names must be UTF-8 (or ASCII when UTF-8 flag is absent), use `/`, and each path segment must match `[A-Za-z0-9._-]+` with additional rejection of `.` / `..`, trailing dot and Windows reserved names.
- Absolute paths, backslashes, drive-colon paths, NUL, duplicate names under case-insensitive comparison, file/directory collisions and overlapping local-entry data ranges are rejected.
- ZIP CRC and central-directory/local-header consistency are checked.

## 3. Common package validation

After ZIP preflight and decode, the Package Validator:

1. checks decoded file count and expanded/file sizes;
2. requires `manifest.json` and `integrity.json`;
3. verifies `integrity.json` uses SHA-256 and exactly covers every package file except itself;
4. strictly parses and validates Manifest V1;
5. resolves a registered Handler Key;
6. delegates Profile-specific validation to that Handler;
7. returns a `ModValidatedPackage` containing Manifest, Handler Key, typed Payload and verified file digests.

The installed-directory loader repeats file and Profile validation before Consumer activation. Database-cached Payload is not the authoritative package source.

## 4. Durable file transaction journal

Production V1 install / upgrade / uninstall flows use the owner-scoped SQLite table `mod_package_fs_transactions`. A journal row records transaction ID, Owner ID, MOD ID, operation, state, target path, optional staging path, backup path, whether a previous target existed, and timestamps.

States:

- `prepared`: durable intent written before public package paths are renamed.
- `files_committed`: filesystem replacement / quarantine is complete; installation-row transaction has not yet committed.
- `database_committed`: installation record change and journal state were committed in the same SQLite transaction.

### Install / upgrade flow

1. Preflight and validate the complete ZIP in memory.
2. Write and re-read a unique staging directory; validate staged files again.
3. Persist a `prepared` SQLite journal row.
4. Move the old target to backup if present; move staging to the target.
5. Mark the journal `files_committed`.
6. In one SQLite transaction, write / update the installation row and mark the journal `database_committed`.
7. Delete backup / staging and remove the journal. If post-commit cleanup fails, keep the journal for startup recovery.

### Uninstall flow

1. Persist a `prepared` journal row.
2. Move the target installation directory to backup/quarantine.
3. Mark the journal `files_committed`.
4. In one SQLite transaction, remove the installation record (and apply the selected data-retention policy) and mark the journal `database_committed`.
5. Delete backup and remove the journal. If cleanup fails after DB commit, leave the journal for startup recovery.

## 5. Recovery behavior

Before enabled content is restored or a new V1 operation starts, the host processes pending journal rows for the current Owner.

- For `prepared` or `files_committed`, recovery follows the recorded operation and filesystem layout to roll back to the pre-transaction state. For an interrupted first install, the uncommitted new target is removed. For an interrupted upgrade, the previous backup is restored. For an interrupted uninstall, the quarantined original directory is restored.
- For `database_committed`, recovery preserves the committed DB/filesystem state and removes leftover backup/staging directories.
- Recovery validates Owner ID, MOD ID, operation, state and exact canonical paths under the account installation root. Invalid paths or unexpected filesystem object types fail closed; the journal is retained rather than deleting arbitrary paths.

This is a durable recoverable protocol across SQLite and filesystem operations; it is not a single ACID transaction spanning both storage systems.

## 6. Deliberate V1 limitations

- SHA-256 inventory verifies consistency, not Publisher identity.
- ZIP64 and multi-volume ZIPs are not accepted.
- Package decode is bounded by current in-memory size limits; do not casually increase them without a streaming design.
- The Package Installer does not grant user permissions or platform approval.
- Only profiles with a registered Handler are installable.
