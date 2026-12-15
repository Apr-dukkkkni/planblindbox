# Theme Package Profile V1

Status: package validation, installation, host-side Theme Consumer, account-scoped ThemeController, Flutter ThemeExtension rendering, and end-to-end lifecycle tests are implemented. Project acceptance for P0-3A through P0-3D was reported complete.

## 1. Purpose and security boundary

A Theme package contributes a fixed set of declarative color tokens to the
host. It is data-only. A package MUST NOT contain or execute Dart code,
Flutter widgets, scripts, expressions, shaders, or arbitrary runtime modules.
The host remains responsible for converting validated tokens into its own
presentation primitives. PlanBlindBox maps the tokens into its Flutter
`AppThemeColors` ThemeExtension; package data never supplies widgets or code.

The Theme handler MUST NOT access host business data, modify application state,
write files, or grant capabilities. Theme packages do not require
`host.tasks.create` or any other host capability to be enabled.

## 2. Manifest requirements

A Theme package MUST use:

```json
{
  "type": "content",
  "contentKind": "theme",
  "runtime": {
    "type": "declarative",
    "apiVersion": "1",
    "entrypoint": "content/theme.json"
  }
}
```

The fields above are excerpts; the complete package MUST satisfy all generic
Manifest V1 requirements. `permissions` MUST be an empty array. A Theme package MUST NOT request any
host capability, including `host.tasks.create`, merely to install or enable
its theme. Its `storage.local` configuration MUST remain disabled.

## 3. ZIP layout

Required files:

```text
manifest.json
integrity.json
content/theme.json
```

The generic Manifest V1 `assets.icon` declaration MAY be used. If declared,
the referenced icon file MUST be present under `assets/` and is the only shared
optional asset path accepted by the common Package Handler context. No other
undeclared files are permitted.

`integrity.json` MUST cover every file except itself, including the manifest,
theme document, and an optional declared icon, using the common SHA-256
inventory rules.

## 4. Theme document schema

The entrypoint `content/theme.json` MUST contain exactly the following two
top-level fields:

- `schemaVersion`: integer `1`;
- `tokens`: object containing exactly the 14 required tokens below.

Example:

```json
{
  "schemaVersion": 1,
  "tokens": {
    "canvas": "#F7F8F3",
    "surface": "#FFFFFF",
    "inputSurface": "#F7F8F5",
    "forest": "#25493E",
    "deepForest": "#193B32",
    "leaf": "#6B9A79",
    "paleGreen": "#E5F0E5",
    "ink": "#23392E",
    "muted": "#78877B",
    "amber": "#EFAE5F",
    "paleAmber": "#FFF2DB",
    "rose": "#C6514A",
    "paleRose": "#FFECE9",
    "border": "#EBEEE6"
  }
}
```

| Token | Meaning |
|---|---|
| `canvas` | Main application canvas/background |
| `surface` | General card and surface color |
| `inputSurface` | Input and form-field background |
| `forest` | Primary brand color |
| `deepForest` | Dark primary brand color |
| `leaf` | Secondary green/accent color |
| `paleGreen` | Soft green background |
| `ink` | Primary text color |
| `muted` | Secondary text color |
| `amber` | Warm accent color |
| `paleAmber` | Soft amber background |
| `rose` | Error/destructive accent color |
| `paleRose` | Soft error background |
| `border` | Standard border/divider color |

Every token MUST be a string matching `^#[0-9A-Fa-f]{6}$`. Alpha channels,
short hexadecimal colors, named colors, CSS expressions, and non-string values
are forbidden. The host canonicalizes accepted hexadecimal values to uppercase
when creating the typed payload.

Unknown or missing top-level fields and tokens MUST be rejected. Duplicate
JSON object keys MUST be rejected by the shared strict JSON parser. The schema
version MUST be an integer, not a floating-point or string representation.

## 5. Typed payload

The host handler produces an immutable `ThemePackagePayload` containing:

- `schemaVersion: 1`;
- an immutable `Map<String, String>` with exactly the 14 validated tokens;
- an empty `requiredCapabilitiesToEnable` set.

The payload serialization MUST preserve the schema version and all tokens.

## 6. Validation and installation behavior

The built-in handler key is `content:theme`. The handler MUST:

1. require Manifest type `content` and `contentKind` `theme`;
2. require Runtime `declarative`, API version `1`, and entrypoint
   `content/theme.json`;
3. require the exact profile file inventory, subject only to the generic
   declared `assets.icon` allowance;
4. parse the entrypoint using the shared strict JSON parser;
5. validate the exact schema and every color token;
6. return a typed immutable payload without executing package content.

ZIP decoding, path safety, SHA-256 verification, staging, installation,
rollback, and installed-directory reload remain responsibilities of the
common Package Core. The Theme handler MUST NOT duplicate or bypass them.

Successful package validation means the package can be installed and
revalidated. It does NOT by itself mean that the theme is active. Activation is
performed by the host-side `ThemeConsumer` and account-scoped `ThemeController`.
The consumer participates in the exclusive group `appearance.theme`, so one
Theme MOD can be active per local owner. Deactivation removes only the
projection belonging to that installation; the host then falls back to its
built-in palette when no theme remains active.

## 7. Host rendering contract

The host maps the 14 tokens to the matching fields of its Flutter
`AppThemeColors` ThemeExtension:

- `canvas`, `surface`, and `inputSurface` control the app canvas, common card
  surfaces, and form/input surfaces;
- `forest`, `deepForest`, and `leaf` control primary and secondary brand roles;
- `paleGreen`, `paleAmber`, and `paleRose` control soft semantic backgrounds;
- `ink` and `muted` control primary and secondary text;
- `amber` and `rose` control warm and error/destructive accents;
- `border` controls standard borders and dividers.

The active account's ThemeController profile is passed to the host's
`buildTheme` function. The application listens to ThemeController changes and
rebuilds `MaterialApp` with the corresponding ThemeData. Switching the active
local owner changes the selected profile without exposing another owner's
profile. With no active Theme MOD, the built-in palette and built-in Material
color scheme remain in effect.

Feature-specific categorical colors (for example, collectible rarity or
separate chart series) may remain host-owned when they encode meaning rather
than shared application chrome. They must not be interpreted as package code
or arbitrary package-provided styles.

## 8. End-to-end lifecycle requirements

A conforming host implementation MUST preserve the following lifecycle:

1. Import a real Theme Profile ZIP through the common V1 package importer and
   validate it with the production default Handler Registry.
2. Persist the package as installed but disabled. Installation MUST NOT
   activate the Theme Consumer or grant any host capability.
3. On explicit user enable, reload the installed directory, revalidate the
   Manifest, integrity inventory, file digests, and Theme Profile, then activate
   the account-scoped Theme Consumer.
4. Apply the active account's 14 tokens through the host ThemeExtension and
   rebuild the application theme. Theme data MUST remain data-only.
5. On disable or uninstall, remove only the matching installation's theme
   projection and return to the built-in palette when no other theme is active.
6. On application restart or account activation, restore enabled themes from
   installed package files. Database-cached payload values MUST NOT be treated
   as the authoritative source.
7. A package whose installed bytes no longer match its integrity or registry
   projection MUST fail closed and MUST NOT become active.
8. Theme profiles MUST remain isolated by local owner. Removing one owner's
   installation MUST NOT remove another owner's active profile.
9. Disabling the global MOD platform MUST clear in-memory theme contributions
   without silently uninstalling packages or changing their user enabled state.

The management UI MUST NOT request or imply `host.tasks.create` authorization
for a Theme Profile. Since the Theme Profile V1 handler rejects all declared
permissions and its payload has no required capabilities, it can be enabled
without task-creation grants or Host API approval.
