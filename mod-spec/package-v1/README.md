# PlanBlindBox Declarative Package V1

This directory documents the current V1 declarative package format and host extension contracts.

## Current built-in profiles

| Profile | Handler Key | Consumer | Current state |
|---|---|---|---|
| [Task Template](TASK-TEMPLATE-PROFILE.md) | `content:task_template` | `TaskTemplateConsumer` | Implemented; dedicated full ZIP-to-task-creation E2E is a recommended test improvement |
| [Theme](THEME-PROFILE.md) | `content:theme` | `ThemeConsumer` | Implemented and project-accepted |
| [Reward Rules](REWARD-RULES-PROFILE.md) | `content:reward_rules` | `RewardRulesConsumer` | Implemented and project-accepted |

The generic Manifest validator currently allows additional names such as `shop_resource_pack` and `link_hub`, but the current source snapshot does not register their Package Handlers. They are therefore not currently installable V1 profiles.

## Core contracts

- [Handler / Consumer Registry Contract](HANDLER-REGISTRY.md)
- [ZIP Installer and Recovery Contract](INSTALLER-V1.md)
- [MOD Developer Guide](../../docs/mod/MOD_DEVELOPER_GUIDE.md)
- [Testing and compatibility notes](../../docs/mod/MOD_DEVELOPER_GUIDE.md)

## Package ZIP root layout

```text
package.zip
├── manifest.json
├── integrity.json
├── content/
│   └── <profile entrypoint>
└── assets/                 # optional; declared assets.icon only
    └── icon.png
```

The ZIP root is the package root. Do not wrap the package files in an extra directory.

`integrity.json` uses `algorithm: "SHA-256"` and a `files` object that maps every archive file except `integrity.json` to its digest. This is an integrity inventory, not a Publisher signature.

## Extension boundary

The Handler Registry and Consumer Registry are generic dispatch tables. The host composition root registers concrete business handlers and consumers. A new host-supported Profile still requires a Profile document, Payload, Handler, host registration, Manifest validator allowlist / semantic policy updates where applicable, and tests.

Third parties can create packages for profiles already supported by the host. They cannot dynamically inject Dart Handler / Consumer code by uploading a ZIP.
