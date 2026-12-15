# Task Template Package Profile V1

Status: the V1 Handler, typed Payload, Consumer contribution projection, and task-template Declarative Runtime are implemented. The current test coverage is split across package validation, installer, Consumer lifecycle, Runtime, permission and registry tests; a single dedicated real-ZIP-to-task-creation end-to-end test is recommended as a coverage improvement.

## 1. Purpose and security boundary

A Task Template package contributes user-selectable task definitions. It does not create tasks merely by being installed or enabled. The user selects a template and the host performs the create-task operation through the host permission / approval / confirmation flow.

The package is data-only. It does not contain executable Dart, Flutter widgets, SQL, scripts, formulas or callbacks. The host owns task creation, database writes, validation, authorization and audit.

## 2. Manifest requirements

A package MUST declare:

```json
{
  "type": "content",
  "contentKind": "task_template",
  "runtime": {
    "type": "declarative",
    "apiVersion": "1",
    "entrypoint": "content/task-templates.json"
  }
}
```

The complete Manifest MUST satisfy Manifest V1. `permissions` MUST declare `host.tasks.create`; the current Payload also lists `host.tasks.create` in `requiredCapabilitiesToEnable`, so the user grant is required before the content can be activated/used. `required: false` on the Manifest permission does not remove the Payload-level activation requirement.

Platform administrator approval and per-operation user confirmation remain separate from the installation permission grant.

## 3. ZIP layout

Required files:

```text
manifest.json
integrity.json
content/task-templates.json
```

The generic Manifest `assets.icon` MAY be used. If declared, its file must be present and is the only common optional asset path accepted by the current Handler context. No other undeclared files are permitted.

`integrity.json` MUST use `algorithm: "SHA-256"` and a `files` object mapping every archive file except `integrity.json` to its lowercase 64-character SHA-256 digest.

## 4. Task Template document

Entrypoint: `content/task-templates.json`.

```json
{
  "schemaVersion": 1,
  "templates": [
    {
      "title": "每天阅读",
      "note": "阅读一本书",
      "targetCount": 30,
      "importance": 4,
      "difficulty": 3
    }
  ]
}
```

Rules enforced by the current `TaskTemplatePackageHandler`:

- Root MUST be an object.
- `schemaVersion` MUST equal integer `1`.
- Only `schemaVersion` and `templates` are accepted at the top level.
- `templates` MUST be an array with at most 20 entries; an empty array is accepted.
- Each template MUST be an object. Only `title`, `note`, `targetCount`, `importance`, and `difficulty` are accepted.
- `title` is required, non-empty after trimming, maximum 100 characters.
- `note` defaults to `""`, maximum 500 characters.
- `targetCount` defaults to `1`, integer range 1–999.
- `importance` defaults to `3`, integer range 1–5.
- `difficulty` defaults to `3`, integer range 1–5.
- Unknown fields are rejected. The shared strict JSON parser rejects duplicate keys.

## 5. Payload and activation

The Handler returns `ModTaskTemplateDocument`, a data-only `ModPackagePayload`. Its `requiredCapabilitiesToEnable` contains `host.tasks.create`.

`TaskTemplateConsumer` publishes verified templates to the host-owned `TaskTemplateContributionStore`, scoped by Owner and installation. It does not create tasks. The task-template Runtime obtains templates from the verified contribution projection and legacy adapter as applicable. Actual task creation remains subject to Host API authorization, platform approval and user confirmation.

## 6. Compatibility notes and current implementation gap

- The profile contract and Runtime expect `runtime.apiVersion == "1"`.
- Current `TaskTemplatePackageHandler.validate()` checks Runtime type and entrypoint but does not explicitly check `apiVersion`; later `DeclarativeModDefinition.fromValidatedV1Package()` does check it. The Handler should be aligned with the later check and a rejection test should be added before treating this Profile as fully frozen.
- `maxTaskTemplates` and `ModTaskTemplateDocument` currently live in the generic `mod_package_models.dart`. This is historical coupling; it does not change the external Profile format. See the [MOD Developer Guide](../../docs/mod/MOD_DEVELOPER_GUIDE.md) for compatibility and test boundaries.
- Legacy JSON TaskTemplate manifests are a separate compatibility path and are not this V1 ZIP format.

## 7. Lifecycle requirements

- Installation MUST be disabled by default and MUST NOT automatically grant permissions.
- Activation requires the required `host.tasks.create` grant.
- Repeated activation / deactivation MUST be idempotent.
- Owner cleanup MUST NOT affect other owners.
- Installed V1 package content MUST be reloaded and revalidated from the package directory before use.
- A changed package file or mismatched installation identity MUST fail closed.
- Task creation MUST remain a host-owned operation.
