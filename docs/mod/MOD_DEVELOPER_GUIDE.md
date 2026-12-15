# PlanBlindBox MOD Developer Guide

> 面向宿主开发者、Profile 维护者和未来第三方 MOD 开发者。本文描述当前 V1 Declarative Package 的真实扩展边界，不承诺尚未实现的动态代码插件能力。

## 1. 先区分三层概念

| 名称 | 职责 | 例子 |
|---|---|---|
| Manifest V1 | 描述 MOD 身份、类型、Runtime、兼容性、权限和资源入口 | `id`、`version`、`contentKind`、`permissions` |
| Package Profile | 定义一种 MOD 的文件布局、数据 Schema、字段范围和安全约束 | Task Template、Theme、Reward Rules Profile |
| Handler | 在通用 ZIP / Manifest / Integrity 校验之后，验证 Profile 内容并产生类型化 Payload | `TaskTemplatePackageHandler` |
| Consumer | 将已验证的 Payload 接入宿主业务状态，并负责启停和清理 | `ThemeConsumer`、`RewardRulesConsumer` |

Manifest 合法不代表 Profile 已受支持；Profile 被 Manifest 校验器允许，也不代表有 Handler 注册。

## 2. 当前支持状态

### 2.1 已注册的 Package Handler

宿主组合层 `ModPlatformServices.standard()` 当前注册：

- `content:task_template`
- `content:theme`
- `content:reward_rules`

### 2.2 Consumer

- `TaskTemplateConsumer` 默认注册（可通过 `registerTaskTemplateConsumer` 关闭）。
- `ThemeConsumer` 在宿主提供 `ThemeController` 时注册。
- `RewardRulesConsumer` 在宿主提供 `RewardRulesController` 时注册。
- 当前 `main.dart` 为 Theme 和 Reward Rules 提供了 Controller，因此应用组合层会注册三种内置 Consumer。

`ModContentManager.activateInstallation()` 在没有匹配 Consumer 时返回 `false`；这表示该包可能仍在安装目录/目录记录中，但没有对应宿主业务贡献。要实现实际业务效果，必须注册匹配 Consumer。

### 2.3 尚未可安装的类型

Manifest 校验器的 `contentKind` 白名单还包含 `shop_resource_pack` 和 `link_hub`，但当前源码快照没有对应的 Package Handler 注册。`app:web`、`app:wasm` 也没有当前可用的 Package Handler / 执行 Runtime。因此这些名称不能被描述为当前已支持的 MOD 类型。

## 3. V1 Declarative ZIP 的通用结构

ZIP 根目录必须直接包含文件，不要再包一层项目目录：

```text
example.mod.zip
├── manifest.json
├── integrity.json
├── content/
│   └── <profile-entrypoint>
└── assets/                 # 可选；当前通用上下文只允许 Manifest 声明的 assets.icon
    └── icon.png
```

`integrity.json` 示例：

```json
{
  "algorithm": "SHA-256",
  "files": {
    "manifest.json": "<64 位小写十六进制 SHA-256>",
    "content/example.json": "<64 位小写十六进制 SHA-256>"
  }
}
```

`files` 必须精确覆盖 ZIP 中除 `integrity.json` 自身以外的所有文件；不能缺项，也不能多项。摘要针对文件原始字节计算。

**安全限制：SHA-256 inventory 只能检查包内文件与清单的一致性，不能证明 Publisher 身份。** 当前 ZIP Profile 流程不能被描述为已经完成 Publisher 签名认证。

## 4. Manifest V1 要点

当前 `ModManifestV1Validator` 对 Manifest 执行严格 JSON 解析和语义校验。常用必需字段包括：

- `manifestVersion`: 整数 `1`。
- `id`: 小写反向域名格式，例如 `com.example.reading`。
- `version`: SemVer。
- `name`: 本地化名称对象，例如 `{ "zh-CN": "阅读模板" }`。
- `publisher.id`: 小写反向域名格式。
- `type`: Declarative 内容包使用 `content`。
- `contentKind`: 当前白名单中的一种类型。
- `runtime`: `type`、字符串 `apiVersion`、相对 `entrypoint`。
- `compatibility`: `hostApi` SemVer 范围和 `platforms`。
- `ui`: `allowedModes` 与其中一个 `defaultMode`。
- `storage.local`: `enabled`、`quotaMiB`、`persistent`。
- `permissions`: 数组，最多 30 项。
- `dependencies`: 可选，最多 50 项。
- `assets.icon`: 可选，必须位于 `assets/`。

完整字段范围以 `frontend/lib/mod_platform/manifest/mod_manifest_v1_validator.dart`、服务端 Manifest 校验器和 [Manifest JSON Schema](schemas/manifest-v1.schema.json)（Schema 是结构参考，运行时语义以校验器为准） 为准。未知字段会被拒绝。严格 JSON 解析器会拒绝重复对象键。

### 4.1 当前 Declarative Manifest 示例（Task Template）

```json
{
  "manifestVersion": 1,
  "id": "com.example.reading",
  "version": "1.0.0",
  "name": { "zh-CN": "阅读任务模板" },
  "description": "提供可由用户选择并创建的阅读任务模板。",
  "publisher": { "id": "com.example.publisher" },
  "type": "content",
  "contentKind": "task_template",
  "runtime": {
    "type": "declarative",
    "apiVersion": "1",
    "entrypoint": "content/task-templates.json"
  },
  "compatibility": {
    "hostApi": "^1.0.0",
    "platforms": ["android"]
  },
  "ui": {
    "allowedModes": ["modal"],
    "defaultMode": "modal"
  },
  "storage": {
    "local": { "enabled": false, "quotaMiB": 0, "persistent": false }
  },
  "permissions": [
    {
      "capability": "host.tasks.create",
      "required": false,
      "reason": "用户选择模板后请求宿主创建任务。"
    }
  ],
  "dependencies": []
}
```

Task Template 的 Payload 额外要求 `host.tasks.create` 授权才能启用/使用。Manifest 中 `required: false` 不会取消 Payload 的 `requiredCapabilitiesToEnable` 要求。用户授权、平台管理员审批和用户对具体任务的确认是不同关卡，不得混为一谈。

Theme 和 Reward Rules Profile 的 `permissions` 必须为空数组。

## 5. 通用 Package Core 的限制

当前源码定义的限制：

| 项目 | 限制 |
|---|---:|
| ZIP 压缩包 | 50 MiB |
| ZIP 条目数（含目录条目） | 256 |
| 单文件解压后 | 20 MiB |
| 解压后总大小 | 100 MiB |
| Manifest | 64 KiB |
| Integrity | 64 KiB |
| Reward Rules 文档 | 16 KiB |
| Task Template 数量 | 20（当前常量仍放在通用 `ModPackageLimits`，属于待清理耦合） |

ZIP 预检拒绝 ZIP64、分卷/多磁盘、加密条目、不支持的压缩方法、符号链接和特殊文件；路径必须是安全相对 POSIX 路径，拒绝绝对路径、反斜杠、盘符、`.` / `..`、Windows 保留名称和大小写折叠重复路径。当前压缩方法支持 Store（0）和 Deflate（8）。

## 6. 新增一个宿主内置 Declarative Profile 的流程

以下流程适用于需要由 PlanBlindBox 宿主识别并接入业务的新类型。它不是第三方 ZIP 动态加载流程。

### Step 1：定义类型和安全边界

先确定：

- `contentKind` 和 Handler Key，例如 `pet` / `content:pet`。
- 该 MOD 是纯数据包还是需要宿主业务适配。
- 是否需要权限；如果需要，使用平台已有 Capability，或先完成 Capability 设计与安全评审，不要自行编造权限名。
- 是否允许本地存储、网络、宿主数据读取或外发。遵守现有 Manifest 组合约束。

### Step 2：编写 Package Profile

必须定义：

- Runtime 类型、API 版本和 entrypoint。
- ZIP 必需文件、可选文件和禁止文件。
- JSON Schema 的精确字段集合。
- 类型、长度、数值范围、默认值和最大文档大小。
- 重复键、未知字段、缺失字段处理。
- Payload 不变量和 `requiredCapabilitiesToEnable`。
- 安装、启用、停用、升级、卸载、重启恢复和账号隔离行为。

### Step 3：实现不可变 Payload

新增 Profile 专属 Payload，继承 `ModPackagePayload`：

- 只保留已验证的数据。
- 构造后不可被外部修改。
- `toJson()` 能无损序列化。
- 不包含 Dart 回调、Widget、SQL、脚本或可执行对象。

### Step 4：实现 Package Handler

新增 `XxxPackageHandler implements ModPackageHandler`：

- `key` 返回稳定 Handler Key。
- 检查 `type` / `contentKind`。
- 检查 Runtime 类型、API 版本和 entrypoint。
- 调用 `requireExactFiles()`。
- 使用 `context.decodeJson()` 读取严格 JSON。
- 完成 Profile 专属字段和数值校验。
- 返回 Profile 专属 Payload。

Handler 只能验证数据；不得写安装目录、改 Registry、授予权限、访问宿主数据库或执行 MOD 代码。

**注意：** 当前 TaskTemplate Handler 对 `apiVersion` 的检查与 Theme / Reward Rules 不一致：TaskTemplate Handler 检查 Runtime 类型和 entrypoint，但 `DeclarativeModDefinition.fromValidatedV1Package()` 后续要求 `apiVersion == "1"`。新 Profile 应在 Handler 阶段就严格检查版本；TaskTemplate 这一处属于已记录的实现对齐缺口。

### Step 5：决定是否需要 Consumer

如果 Profile 只需要被验证、安装和保存，不一定需要 Consumer。

如果它要改变宿主业务状态，则实现 `XxxConsumer implements ModContentConsumer`：

- `handlerKey` 必须与 Handler Key 一致。
- `activate()` 检查 `context.handlerKey` 和 Payload 具体类型。
- 只把验证后的数据交给宿主 Controller / Store。
- `deactivate()` 只清除当前 `ownerId + installationId` 的贡献。
- 重复激活和重复停用必须幂等。

如果 Consumer 保存账号级聚合状态，应额外实现 `ModContentOwnerScopedConsumer.deactivateOwner(ownerId)`，并确保不影响其他账号。

如果同一 Owner 只允许一个该类型 Profile 生效，可实现 `ModContentExclusiveConsumer` 并提供稳定 `exclusivityGroup`。

Consumer 的 Activation Context 只暴露 allowlist 安装字段、Manifest、Handler Key 和 data-only Payload；不暴露 ZIP 字节、安装路径、文件摘要、数据库句柄或授权 API。

### Step 6：实现宿主业务 Controller（如需要）

Controller 必须按 Owner 隔离。对奖励、余额、账本等敏感操作，最终写入仍必须由宿主 Repository 在原有 SQLite 事务中完成。Consumer 只发布配置，不直接改余额或账本。

### Step 7：在宿主组合层注册

当前通用 Registry 没有业务默认项。宿主在 `ModPlatformServices` 组合层注册 Handler 和 Consumer。可使用 `additionalHandlers` / `additionalConsumers` 扩展参数；实际生产组合若要内置该类型，应将其加入宿主组合配置。

`ModPackageServices` 会检查每个已注册 Consumer 都有对应 Handler。Handler 没有 Consumer 时可以验证/安装，但不会产生宿主业务效果。

### Step 8：更新 Manifest 校验器

当前 `ModManifestV1Validator` 仍使用硬编码 `_contentKinds` 白名单，并对 `task_template` / `link_hub` 有类型专属权限语义检查。因此新增 `contentKind` 目前还需要更新 Manifest 校验器和对应测试。这是现阶段没有完全插件化的扩展边界，不能声称“只增加 Handler / Consumer 即可让任意新类型被接受”。

### Step 9：完成测试矩阵

执行 Profile、Handler、Consumer、安装/恢复、权限、端到端业务和全量回归测试。具体测试门槛见下文。

## 7. 当前第三方开发者能做什么

当前可对外开放的实际能力是：第三方按照宿主已经实现并注册的 Profile 制作数据包，例如 Task Template、Theme、Reward Rules。

第三方不能仅通过 ZIP：

- 向宿主注入新的 Dart Handler / Consumer；
- 注册新的 `contentKind`；
- 增加新的 Host API 或 Capability；
- 获得宿主数据库、余额或账本的直接访问权；
- 运行任意 Dart、Flutter Widget、SQL 或脚本。

要支持第三方新业务类型，必须由宿主先实现 Profile / Handler / Consumer / Host API，并发布支持该类型的宿主版本。独立 Web / WASM Runtime 当前也不能被视为已上线能力。

## 8. 发布前安全检查

- Profile 文档和实现字段完全一致。
- Manifest / JSON 使用严格解析；拒绝重复键、未知键和非法类型。
- Handler 不执行包内代码。
- ZIP 文件清单精确匹配 Profile。
- Integrity 覆盖除自身外的所有包文件。
- 安装默认禁用，不自动授予权限。
- 启用前从安装目录重新加载并重新验证。
- Consumer 只接收 data-only Payload。
- 账号隔离、幂等、停用、卸载和重启恢复测试通过。
- 不把 SHA-256 描述为 Publisher 身份认证。


## 9. 架构、安全边界与兼容性

- Manifest、ZIP 预检、Integrity 校验、Handler、Consumer 及 Capability Broker 是不同层次；宿主组合层负责注册，包不能自行注册代码。
- 本地安装记录、包目录与 Consumer 贡献按 Owner 隔离；游客 MOD Owner ID 为 -1，登录 Owner 映射为 `-1000000 - accountId`，与同步所用的本地数据分区 ID 不混用。
- 安装、升级、卸载使用 SQLite `mod_package_fs_transactions` 日志协调文件系统操作。`prepared` / `files_committed` 未提交数据库时回滚文件操作，`database_committed` 保留已提交状态并清理暂存；异常路径保留日志并拒绝不安全操作。它不是跨文件系统和数据库的单一 ACID 事务。细节见 [安装与恢复协议](../../mod-spec/package-v1/INSTALLER-V1.md)。
- MOD 宿主数据访问与外部网络/外发能力互斥是 V1 的安全设计约束；只读也不例外。宿主业务 API 返回值及其衍生数据不得经 MOD 外发。`standalone_networked`、`standalone_offline`、`host_integrated_offline` 是设计上的隔离方向；不能据此宣称通用 Web/WASM 沙箱、Network Gateway 或信息流控制已实现。
- 用户授权、管理员审批及平台签名证明、Session 校验是不同关卡；撤权后应停止相关权限操作。Publisher Ed25519 签名用于市场 Manifest 来源验证；不等同于本地 ZIP 的完整签名信任链。私密仓库明文、AMK 与宿主数据库不得直接暴露给 MOD。
- TaskTemplate 在通用 Package 模型仍有历史耦合，旧 JSON 安装与任务模板 Runtime 是独立兼容路径。不能直接删掉相关业务代码或旧数据适配；详见 [Task Template Profile](../../mod-spec/package-v1/TASK-TEMPLATE-PROFILE.md)。
- [Manifest 示例](examples/) 包含早期结构示例，不表示对应 Runtime 已可执行。实际可安装类型以本指南第 2 节及 [包格式规范](../../mod-spec/package-v1/README.md) 为准。

## 10. 测试门槛与已知限制

- 通用测试覆盖 Manifest 严格解析、Handler 分发、ZIP 路径和大小、摘要、安装记录、Owner 隔离、文件事务恢复、Consumer 生命周期、Capability Broker 与平台证明。源码见 `frontend/test/mod_platform/`。
- Theme 与 Reward Rules 有独立端到端用例；Task Template 的安装、授权、运行和任务创建有分层覆盖，尚建议补独立真实 ZIP 全链路、多账号端到端和 Handler API 版本一致性测试。
- 新 Profile 应覆盖未知字段、重复 JSON 键、类型/范围、未声明文件、非法路径、篡改、默认禁用、授权、启停幂等、升级/卸载/重启恢复、账号隔离和真实业务写入。宿主业务写入由宿主事务负责。
- 回归命令：在 `frontend/` 执行 `flutter analyze` 与 `flutter test`。本地最终验收结果见 [运行与测试](../DEPLOYMENT.md)。
