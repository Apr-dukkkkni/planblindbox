# Reward Rules Package Profile V1

Status: the V1 Handler, typed Payload, RewardRulesConsumer, account-scoped RewardRulesController, host reward calculation policy, SQLite repository integration, and end-to-end lifecycle tests are implemented. Project acceptance for P0-4B-1 through P0-4B-4 was reported complete.

## 1. Purpose and security boundary

A Reward Rules package contributes bounded, declarative lookup tables for the
host's existing reward events:

- task completion;
- habit check-in.

The package is data-only. It MUST NOT contain formulas, expressions, scripts,
Dart code, SQL, callbacks, conditional programs, or executable code. It MUST
NOT read or write host data, modify asset balances, or append ledger records.
The host remains the sole owner of reward calculation, validation, SQLite
transactions, asset balances, and the asset ledger.

The first profile version changes only the numeric values used by the two
existing reward paths. It does not introduce new reward event types, streak
multipliers, random rewards, water rewards, shop rewards, or retroactive ledger
changes.

## 2. Manifest requirements

A Reward Rules package MUST declare:

```json
{
  "type": "content",
  "contentKind": "reward_rules",
  "runtime": {
    "type": "declarative",
    "apiVersion": "1",
    "entrypoint": "content/reward-rules.json"
  }
}
```

The complete package MUST satisfy all generic Manifest V1 requirements.
`permissions` MUST be an empty array. `storage.local` MUST remain disabled.
Reward Rules packages do not receive host database, asset, task, habit, network,
or external-link capabilities.

## 3. ZIP layout

Required files:

```text
manifest.json
integrity.json
content/reward-rules.json
```

The generic Manifest V1 `assets.icon` declaration MAY be used. If declared,
the referenced icon file MUST be present under `assets/`. No other undeclared
files are permitted.

`integrity.json` MUST cover every archive file except itself, using the common
SHA-256 inventory rules.

## 4. Reward Rules document schema

The entrypoint `content/reward-rules.json` MUST contain exactly these fields:

```json
{
  "schemaVersion": 1,
  "taskCompletion": {
    "coinByLevel": [0, 1, 2, 4, 8, 16],
    "expByLevel": [0, 10, 20, 40, 80, 160]
  },
  "habitCheckIn": {
    "coin": 2,
    "exp": 5
  }
}
```

### 4.1 Task completion

`coinByLevel` and `expByLevel` MUST each be an array of exactly six integers.
Index `0` is reserved and MUST equal `0`; business levels are `1` through `5`.
All entries MUST be non-negative integers. Each coin table entry is capped at
`250`; each EXP table entry is capped at `2,500`.

The host's current task-completion formula is preserved:

```text
coin = coinByLevel[importance] + coinByLevel[difficulty]
exp  = expByLevel[importance]  + expByLevel[difficulty]
```

Since each task event combines two dimensions, the maximum reward from this
profile is `500` coins and `5,000` EXP per task completion.

### 4.2 Habit check-in

`habitCheckIn.coin` MUST be an integer from `0` through `500`.
`habitCheckIn.exp` MUST be an integer from `0` through `5,000`.

These values replace the current host defaults of `2` coins and `5` EXP for a
successful habit check-in. The existing once-per-business-day check-in rule
remains host-owned and MUST NOT be weakened by a package.

### 4.3 Strict parsing

- `schemaVersion` MUST be integer `1`, not a floating-point or string value.
- Every object MUST contain exactly its specified keys.
- Unknown or missing fields MUST be rejected.
- Numeric values MUST be integers; booleans, strings, and floating-point
  values MUST be rejected.
- Negative values and values above the hard limits MUST be rejected.
- Duplicate JSON object keys MUST be rejected by the shared strict JSON parser.
- The document MUST NOT exceed 16 KiB.
- No package-supplied maximum, multiplier, formula, or expression is accepted.

## 5. Typed payload

The host Handler produces an immutable `RewardRulesPackagePayload` containing:

- schema version `1`;
- task-completion coin and EXP level tables;
- habit check-in coin and EXP values;
- an empty `requiredCapabilitiesToEnable` set.

Serialization MUST preserve all validated values. The host MUST treat package
files as the authoritative source when reloading an installation and MUST
revalidate the profile before activation.

## 6. Handler behavior

The built-in Handler key is `content:reward_rules`. The Handler MUST:

1. require Manifest type `content` and `contentKind` `reward_rules`;
2. require Runtime `declarative`, API version `1`, and entrypoint
   `content/reward-rules.json`;
3. reject every declared host permission;
4. require the exact profile file inventory, subject only to the generic
   declared `assets.icon` allowance;
5. parse the entrypoint using the shared strict JSON parser;
6. validate the exact schema and hard numeric limits;
7. return an immutable typed Payload without executing package content.

ZIP decoding, path safety, SHA-256 verification, staging, installation,
rollback, and installed-directory reload remain responsibilities of the common
Package Core. The Reward Rules Handler MUST NOT duplicate or bypass them.

## 7. Host Consumer and reward transaction contract (implemented)

The host-owned `RewardRulesConsumer` MUST:

- activate only a freshly revalidated `RewardRulesPackagePayload`;
- publish the rules to an account-scoped host controller;
- support one active Reward Rules profile per owner;
- clear only the matching owner's projection on disable, uninstall, or account
  cleanup;
- restore enabled rules from installed package files after restart;
- never expose a database handle or ledger mutation API to package content.

The host reward transaction path reads the effective rules for the task or habit owner (not merely the currently selected UI owner), validates values against host limits, and performs task/habit progress updates, asset updates and ledger insertion inside the existing SQLite transaction. The Consumer MUST NOT write reward balances or ledger rows. Integration tests cover owner-scoped lookup and rollback when policy evaluation fails.

## 8. Compatibility and rollout

When no Reward Rules MOD is active, the host MUST preserve the current defaults:

- task coin table: `[0, 1, 2, 4, 8, 16]`;
- task EXP table: `[0, 10, 20, 40, 80, 160]`;
- habit check-in: `2` coins and `5` EXP.

Installing a package MUST NOT change rewards. Only explicit user activation in
a later phase may change future reward calculations. Existing asset balances
and historical ledger records MUST NOT be rewritten when a profile is enabled,
disabled, upgraded, or removed.
