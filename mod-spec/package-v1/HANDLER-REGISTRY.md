# Package Handler / Content Consumer Registry Contract (V1)

## 1. Purpose

This document defines how the PlanBlindBox host validates a V1 package Profile and, when applicable, connects its validated data to a host-owned feature.

It does not claim that every Manifest V1 `contentKind` or Runtime is currently installable. A profile is installable only when its Handler Key is registered by the host.

## 2. Current built-in registrations

The current `ModPlatformServices.standard()` host composition registers these Package Handlers:

- `content:task_template`
- `content:theme`
- `content:reward_rules`

Consumers:

- `content:task_template` → `TaskTemplateConsumer` (registered by default unless explicitly disabled).
- `content:theme` → `ThemeConsumer` when a `ThemeController` is supplied.
- `content:reward_rules` → `RewardRulesConsumer` when a `RewardRulesController` is supplied.

The production `main.dart` supplies both Theme and Reward Rules controllers.

The Manifest validator also lists `shop_resource_pack` and `link_hub` as known `contentKind` values, but no matching Handler is registered in this source snapshot. They are not currently installable through the V1 Package pipeline. No `app:web` or `app:wasm` Handler is registered either.

## 3. Responsibilities

### Common Package Core

The common Package pipeline owns:

- ZIP central-directory preflight and decompression bounds;
- archive entry/path/type validation, duplicate detection and CRC checks;
- strict Manifest V1 parsing and semantic validation;
- `integrity.json` SHA-256 verification;
- Handler Key resolution;
- staging, file replacement, rollback and durable filesystem transaction journal;
- installed-directory reload and full revalidation.

### Package Handler

A Handler owns only Profile-specific validation:

- stable Handler Key;
- expected Manifest type / `contentKind`;
- Runtime type, API version and entrypoint;
- exact required / optional file inventory;
- Profile document schema and value ranges;
- creation of an immutable, data-only `ModPackagePayload`.

A Handler MUST NOT write installation files, update the registry, grant permissions, access host databases, mutate host business state or execute third-party code.

### Content Consumer

A Consumer is a host-owned adapter. It receives a `ModContentActivationContext` containing Owner ID, an allowlisted installation projection, Manifest, Handler Key and typed Payload. It does not receive ZIP bytes, installation paths, file digests, database handles or permission-granting APIs.

A Consumer MUST:

- expose the same `handlerKey` as its matching Handler;
- validate the received Handler Key and Payload type;
- implement idempotent `activate()` and `deactivate()`;
- scope effects to `ownerId` and `installationId`;
- fail closed if the Payload does not match the expected type.

Optional interfaces:

- `ModContentOwnerScopedConsumer`: owner-wide cleanup, including orphaned projections without installation rows. It must be idempotent and must not affect other owners.
- `ModContentExclusiveConsumer`: provides an account-scoped exclusivity group, such as `appearance.theme` or `progression.reward_rules`.

## 4. Handler Keys and resolution

- Content package: `content:<contentKind>`.
- App package: `app:<runtime.type>`.

`ModPackageHandlerRegistry.keyForManifest()` derives the key and resolves only a registered Handler. A syntactically valid Manifest with an unregistered key is rejected.

The Handler Registry and Consumer Registry have no built-in business defaults. `ModPackageServices` composes the two registries and rejects a Consumer whose Handler Key has no registered Handler.

`ModContentManager.activateInstallation()` returns `false` if a matching Consumer is not registered. Such a package has no host-side business effect. Registering a Handler alone is not equivalent to implementing a feature.

## 5. Adding a new host-supported Profile

1. Define the Profile contract and security boundary.
2. Add a typed `ModPackagePayload` implementation.
3. Add a `ModPackageHandler` implementation and strict tests.
4. If the Profile affects host behavior, add a host Controller / Store and `ModContentConsumer`.
5. Implement owner-scoped cleanup and exclusivity interfaces when needed.
6. Register the Handler and Consumer in the host composition root (`ModPlatformServices`).
7. Update Manifest V1 `contentKind` allowlist and any Profile-specific semantic permission rules. This is currently required because the validator still has a hard-coded contentKind list and special cases for `task_template` / `link_hub`.
8. Add Profile, Handler, Consumer, lifecycle, restart, account-isolation and end-to-end tests.
9. Do not modify ZIP decoding, SHA-256 verification, file transaction, or generic Registry algorithms for a new Profile.

This is a host-development workflow. It does not mean third-party packages can dynamically load Dart Handler or Consumer classes.

## 6. Current Profile documents

- [Task Template Profile V1](TASK-TEMPLATE-PROFILE.md)
- [Theme Profile V1](THEME-PROFILE.md)
- [Reward Rules Profile V1](REWARD-RULES-PROFILE.md)

## 7. Integrity and trust boundary

The `integrity.json` SHA-256 inventory detects mismatched package files. It does not establish Publisher identity because an attacker able to replace the archive can replace both content and inventory. Publisher signature / trust-chain verification is a separate feature and MUST NOT be implied by this checksum.
