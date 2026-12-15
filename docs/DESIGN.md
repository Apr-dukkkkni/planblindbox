# 系统与后端设计

## 系统架构

本文基于 V18 服务端与 SQLite V10 客户端源码，替代历史架构说明作为当前版本导览。两套数据库版本号独立。

### 1. 部署及模块边界

```mermaid
flowchart TB
    subgraph Client[Flutter 客户端]
      UI[页面与交互] --> Repo[业务 API / LocalPlanRepository]
      Repo --> DB[(SQLite)]
      UI --> MP[MOD 平台]
      MP --> DB
      Repo --> Sync[同步及备份服务]
      UI --> Auth[OPAQUE 客户端 / AuthSession]
    end
    subgraph Backend[Java 服务 8091]
      API[Controller / Spring Security] --> Service[业务服务]
      Service --> JDBC[JdbcTemplate / TransactionTemplate]
      JDBC --> SQL[(MySQL)]
      Service --> Helper[OPAQUE 协议客户端]
      SQL --> Outbox[定时 Outbox]
      Outbox --> MQ[RabbitMQ]
      MQ --> Consumer[排行消费者]
      Consumer --> SQL
      Consumer --> Cache[(Redis)]
      Service --> Cache
    end
    Auth --> API
    Sync --> API
    MP --> API
    Helper --> Node[Node.js OPAQUE 8092 loopback]
```

这不是由多个独立业务微服务构成的系统：Java 是主要业务服务，Node.js 是专用认证辅助进程；数据库、消息队列、缓存是基础设施。Flutter Web 使用同一 Java API，Android 联调使用电脑局域网地址。

| 模块 | 路径 | 职责 |
| --- | --- | --- |
| 客户端 UI | `frontend/lib/screens`、`widgets` | 任务、习惯、统计、商店、收藏与市场 |
| 本地数据 | `frontend/lib/data/local` | SQLite schema、账号分区、业务写入及恢复 |
| 认证 | `frontend/lib/auth`、`services/opaque_client` | 登录流程、会话及协议客户端 |
| 同步 | `frontend/lib/services/core_sync_*`、`private_*` | 本地变更、游标、冲突与私密载荷 |
| MOD 平台 | `frontend/lib/mod_platform`、`services/mod_registry.dart` | 包解析、校验、安装、运行及能力控制 |
| Java API | `mod-server/src/main/java/com/planblindbox/mod` | auth、api、service、sync、water、profile、proof 等领域 |
| 认证辅助 | `opaque-service/server.js` | OPAQUE 注册/登录协议计算，内部密钥保护 |

### 2. 数据流

#### 日常任务与备份

本地操作由客户端业务层写 SQLite。关闭网络后本地任务仍可使用；登录、联网市场及服务器账本不能视为离线可用。备份恢复通过本地数据层重建目标设备主键关系，保留同步 UUID；异常时回滚。历史任务目标快照由 SQLite V10 支持，旧版本缺少的历史值只能根据可得数据回填。

#### 登录与同步

```mermaid
sequenceDiagram
    participant F as Flutter
    participant J as Java API
    participant O as OPAQUE 辅助服务
    participant M as MySQL
    F->>J: OPAQUE start
    J->>M: 限流 / challenge 与凭据查询
    J->>O: 内部协议计算
    O-->>J: 协议响应
    J-->>F: challenge 与协议消息
    F->>J: finish
    J->>O: 验证协议消息
    J->>M: 校验并消费 challenge
    J-->>F: accessToken（成功时）
    F->>J: Bearer JWT + 同步请求
    J->>M: 按账号检查版本、权限及事务写入
```

图为抽象流程，不代替具体注册/登录/改密的请求字段。OPAQUE 辅助进程默认仅本机监听；JWT 签发、用户状态、凭证与业务权限属于 Java。当前同步使用 V2 端点；旧 V1 认证、邮件重置和同步加密配置不再提供旧行为。

#### MOD 生命周期

```mermaid
flowchart LR
    A[创作者注册 Publisher] --> B[本地生成密钥]
    B --> C[登记公钥]
    C --> D[签署 Manifest 原文]
    D --> E[提交私有草稿]
    E --> F[管理员发布]
    F --> G[公开 Manifest / 下载计数]
    H[完整本地 ZIP] --> I[预检 / 安装 / 内容消费者]
```

市场返回的是清单与签名等元数据；V1 完整 ZIP 本地导入是独立链路。客户端通过 handler registry 区分任务模板、主题、奖励规则等内容；运行层和权限 broker 限制能力调用。Publisher 签名证明清单来源，平台授权证明与用户授权用于能力检查，不能互相替代。

### 3. 可靠性与边界

MySQL 是下载事件事实来源。Outbox 将消息投递从请求事务中拆出，消费者使用数据库计数刷新 Redis；默认不开启异步排行。后端实现详见下文。

当前没有经验证的高可用多实例部署、全量远程 ZIP 分发或公网生产安全基线。系统图描述代码实现的组件关系，不表示每个组件在默认配置下都必须运行。

---

## 数据库设计

服务端 MySQL 由 Flyway 管理（V18）；客户端 SQLite 由 `local_database.dart` 管理（V10）。Redis 是衍生排行榜缓存，不是业务数据权威来源。

### 1. 核心关系图

```mermaid
erDiagram
    community_user ||--o| user_opaque_credential : credential
    community_user o|--o| mod_publishers : owns
    mod_publishers o|--o{ mod_packages : owns
    mod_publishers ||--o{ mod_publisher_signing_key : keys
    mod_packages ||--o{ mod_versions : published
    mod_packages ||--o| mod_drafts : pending
    mod_versions ||--o{ mod_download_events : downloads
    mod_download_events ||--o| mod_download_outbox : outbox
    community_user ||--o{ user_sync_record : records
    community_user ||--o{ user_sync_change : changes
    community_user ||--o{ user_sync_operation : operations
    community_user ||--o| user_water_wallet : wallet
    community_user ||--o{ user_water_checkin : checkins
    community_user ||--o{ user_water_ledger : ledger
```

图为选取的核心关系，并非全量 DDL。历史 Publisher 可无所有者，历史无签名 MOD 可没有 Publisher。签名审计保留操作历史，不表示审计表具备密码学防篡改能力。

### 2. 核心表及约束

| 表 | 职责与关键约束 |
| --- | --- |
| `community_user` | 用户身份、状态；V18 删除 `password_hash` |
| `user_opaque_credential` | 每用户一份 OPAQUE 凭据，含凭证版本和稳定标识 |
| `opaque_registration_challenge` / `opaque_login_challenge` | 短期协议 challenge |
| `opaque_credential_change_ticket` / `opaque_credential_change_challenge` | 改密流程 |
| `opaque_auth_rate_limit` | 数据库固定窗口限流 |
| `mod_publishers` | `publisher_id` 主键，`owner_user_id` 唯一且可空 |
| `mod_publisher_signing_key` | `key_id` 主键，所属 Publisher、X.509 公钥、状态 |
| `mod_publisher_signing_key_audit` | 登记、吊销等操作审计 |
| `mod_packages` | MOD 元信息、归属、最新版本、可见性 |
| `mod_versions` | 公开版本清单及签名；唯一 `(mod_id, version)` |
| `mod_drafts` | 每 MOD 一条待审核清单；`mod_id` 主键，不混入公开版本表 |
| `mod_download_events` | 下载事件，`request_id` 全局唯一，引用公开版本 |
| `mod_download_outbox` | 待发消息；`download_event_id` 唯一，状态及投递时间 |
| `mod_capability_approval` / `user_mod_capability_grant` | 平台审批与用户授予，含授权修订号及各自审计表 |
| `user_sync_clock` / `user_sync_entitlement` | 每用户同步游标及资格 |
| `user_sync_record` | `(user_id, record_type, record_id)` 主键，版本及删除标记 |
| `user_sync_change` | `(user_id, sync_cursor)` 主键，增量变更 |
| `user_sync_operation` | `(user_id, operation_id)` 主键，幂等及请求摘要 |
| `user_water_wallet` / `user_water_checkin` / `user_water_ledger` | 钱包、按日签到、流水；签到日及流水来源有唯一约束 |

部分实际索引：`idx_mod_enabled_name`（可见性、名称）、`idx_download_mod_time`（MOD、事件时间）、`idx_mod_outbox_status`（状态、ID）、`idx_mod_packages_publisher`（Publisher、更新时间）、`idx_mod_versions_publisher`（Publisher、MOD）。索引设计意图不等同于已经证明所有查询均使用索引；需要结合实际 EXPLAIN 和数据规模判断。

### 3. Flyway 演进

| 版本 | 主题 |
| --- | --- |
| V1–V2 | 市场、下载事件、Outbox |
| V3–V5 | 用户、旧进度、水滴账本 |
| V6–V7 | 增量同步、旧加密配置 |
| V8–V11 | OPAQUE、稳定标识、移除旧快照（V10 Java）、凭证变更 |
| V12–V14 | 能力授权、签名密钥、授权修订 |
| V15–V16 | 认证限流、Publisher 所有权 |
| V17–V18 | 私有草稿、清理停用的旧认证/同步表及密码列 |

V12、V13、V16 历史 SQL 在本次封板前调整了字符串外键排序规则等细节。**V18 首次部署必须使用新空库**；旧库保留但不直接用于本版，不复制历史表、不用 Repair 掩盖结构差异。V18 删除四张旧邮件重置表及 `user_sync_crypto_config`，不代表删除当前 OPAQUE 或同步记录。

迁移位置：`mod-server/src/main/resources/db/migration/`；V10 位于 `mod-server/src/main/java/db/migration/`。以后已发布版本的迁移应保持不可变，通过新增迁移升级。

```sql
SELECT version, description, success
FROM flyway_schema_history ORDER BY installed_rank;
```

### 4. SQLite 数据

`frontend/lib/data/local/local_database.dart` 为实际 schema 来源。主要业务表包括 `tasks`、`task_records`、`task_cycle_records`、`habits`、`habit_records`、`time_records`、`task_categories`、`user_assets`、收藏与商店相关表；MOD 安装、权限、存储和文件事务有独立表；同步包括本地 outbox、cursor、conflict、deferred 等状态表。V10 增加历史任务目标快照。

备份恢复时应以目标设备主键重建关联，保留稳定同步标识；不要把原设备的整数主键直接当成目标设备的全局标识。新 MySQL 库中的账号编号可能与旧库重复，因此跨环境测试应使用独立客户端数据分区或先备份。

---

## 核心后端设计

源码入口：`mod-server/src/main/java/com/planblindbox/mod/`。本文说明当前实现、取舍与限制，不将未来优化当作已实现能力。

### 1. 下载事件：并发与幂等

`api/ModCatalogController.java` 的 `POST /api/v1/mods/{id}/versions/{version}/download` 接收 UUID `requestId`。`service/ModCatalogService.java` 使用 `TransactionTemplate` 写入下载事件和 Outbox。MySQL 的 `uk_download_request` 保证同一请求编号仅有一个事件。

```mermaid
sequenceDiagram
    participant C as Client
    participant S as ModCatalogService
    participant D as MySQL
    C->>S: download(requestId, modId, version)
    S->>D: 事务：INSERT event + INSERT outbox
    alt 首次成功
        D-->>S: commit
        S-->>C: counted=true
    else 唯一键冲突
        D-->>S: rollback
        S->>D: 新事务查询已有 requestId
        alt 相同 MOD 和版本
            S-->>C: counted=false
        else 不同 MOD 或版本
            S-->>C: HTTP 409
        end
    end
```

失败的 INSERT 先回滚，再在新事务读取获胜者，避免 MySQL REPEATABLE READ 快照与唯一键锁冲突。锁竞争采用有限次数重试，耗尽返回 503，客户端应使用原 requestId 重试。Outbox 写入失败时下载事件一并回滚。

这保证的是同一请求编号的幂等，不是按用户识别所有重复下载。接口返回 Manifest 与 SHA-256 摘要，签名存在时同时返回 Key ID 与签名；不是完整 ZIP 文件传输。

### 2. Transactional Outbox 与排行榜

| 环节 | 实现 |
| --- | --- |
| 事务 | 事件与待投递记录同库原子提交 |
| 投递 | `DownloadOutboxPublisher` 定时取最多 50 条 PENDING，发送持久消息 |
| 确认 | 等待 correlated publisher confirm，同时检查 mandatory returned message |
| 失败 | NACK、无法路由、超时、连接异常保留待发状态 |
| 成功 | 更新为 PUBLISHED，保存时间 |
| 消费 | `DownloadRankingConsumer` 调用 `RankingService.refreshOne`，查 MySQL 绝对计数 |
| 缓存 | Redis ZSET `plan:mod:downloads:all`，Lua 只在新分数更大时更新 |
| 对账 | 定时从 MySQL 刷新计数；缓存异常/不可用时回退 MySQL 查询 |

RabbitMQ exchange `plan.mod.events`，queue `plan.mod.download.ranking`，routing key `download.count`。`RankingInfrastructure` 在 `mod.ranking.enabled=true` 时启用。发送成功与更新数据库之间仍可能崩溃，因此这是**至少一次投递设计**，不是 exactly-once。消费者以绝对计数而非 `ZINCRBY` 增量累计，重复或乱序消息不会使计数重复增加或倒退。

取舍：Redis SET_MAX 适用于计数单调增加；重置数据、切库或删除历史事件后需要隔离或重建缓存，不能用旧缓存继续验证。缓存榜单可能暂时滞后；当前未实现经验证的多实例投递协调、完整死信运维和生产容量保障。

### 3. Redis 限流与数据库认证限流

- `DownloadRateLimiter`：独立开关 `mod.download-rate-limit.enabled`（默认 false），以 Redis Lua 原子 INCR/EXPIRE 计数，默认每分钟 120；Redis 故障时放行并记录警告。它是可用性优先的开发策略，不代表严格防刷。
- `OpaqueAuthRateLimiter`：基于 MySQL 的固定窗口，对注册/登录 start 按 IP 和邮箱限制。默认登录 IP 30/分钟、邮箱 10/10 分钟；注册 IP 30/小时、邮箱 5/小时。与下载限流不是同一种实现。
- `JsonRequestBodyLimitFilter`：对相关 JSON 请求限制体积，避免无界请求体进入业务层。

### 4. OPAQUE V2 与 JWT

`auth/OpaqueAuthController` 负责注册、登录、改密流程；`OpaqueProtocolClient` 请求 Node.js 专用服务执行协议计算。用户密码不通过普通明文密码登录接口上传；旧 V1 注册登录及邮件重置行为已停用。协议 challenge、凭据和凭证版本由 Java/MySQL 管理。Node 使用持久化的 OPAQUE_SERVER_SETUP 和共享内部密钥，不应直接暴露公网。

`TokenService` 使用 HS256 签发 JWT，包含 `iss`、`aud`、`sub`（用户 ID）、`iat`、`exp`、`cv`（凭证版本）；默认 TTL 7200 秒。`JwtConfig` 验证签名、签发者、受众、时间、用户 ACTIVE 状态和当前凭证版本。凭证变更可令旧版本 JWT 失效。每次验证涉及用户状态查询，不能宣称完全无状态认证。管理员接口由独立安全链与管理员令牌保护，不等同于普通 Publisher 身份。

### 5. Publisher、Ed25519 与草稿隔离

`PublisherService` 负责创建服务端生成的 Publisher ID，一个账号至多一个 Publisher；历史 LEGACY Publisher 不自动绑定用户。`PublisherSigningKeyService` 登记 X.509 编码的 Ed25519 公钥，用其 SHA-256 生成 Key ID；私钥留在创作者本机。签名对象为 Manifest 原始 UTF-8 字节，不应先重新格式化 JSON 再验证。

`ModCatalogService.publishForOwner` 绑定当前用户的 Publisher 与清单内声明，校验密钥归属、ACTIVE 状态和签名。跨账号冒用返回 403；无法找到所属公钥的吊销操作返回 404；签名错误或密钥已吊销返回 401（当前业务约定）。登记、吊销及审计写入使用事务。

V17 将待审核内容独立存入 `mod_drafts`，公开读取只使用 `mod_versions`。首次草稿不可被直接上架；已有公开版本不被新草稿覆盖；管理员发布时同版本草稿须匹配原文，并维护原有下架语义。包级更新采用数据库行锁控制并发。完整 ZIP 上传、对象存储和自动审核未实现。

| 入口 | 方法及路径 |
| --- | --- |
| 公开目录 | GET `/api/v1/mods`、`/api/v1/mods/{id}` |
| 清单与计数 | GET `/{id}/versions/{version}/manifest`、POST `/{id}/versions/{version}/download`（均在 `/api/v1/mods` 下） |
| 排行 | GET `/api/v1/mods/ranking` |
| 创作者 | GET/POST `/api/v1/me/publisher` |
| 公钥管理 | GET/POST `/api/v1/me/publisher/keys`、DELETE `/api/v1/me/publisher/keys/{keyId}` |
| 草稿 | GET/POST `/api/v1/me/publisher/mods` |
| 管理员发布 | POST `/api/v1/admin/mods/publish` |

平台能力授权是另一层：管理员审批、用户授权及授权修订号进入能力证明校验；平台证明签名密钥应与 Publisher 密钥独立。未配置平台密钥时证明签发失败关闭。签名有效不代表所有能力都自动授权。

### 6. 同步与业务账本

`sync/CoreSyncController`：V2 同步按用户隔离，写入先校验同步资格，锁定用户游标，检查 operationId 与请求摘要、记录 revision；同步记录、变更日志、操作去重和游标统一维护。客户端依据 cursor 拉取变化，并维护本地待同步和冲突状态。私密类型使用规定的加密载荷字段，服务端进行结构校验；这不构成独立密码学安全审计。

`water/WaterService`：服务端水滴账本与客户端普通任务奖励不是同一数据源。数据库对用户签到日和流水来源设唯一约束，避免重复入账。

### 7. 面试时可复现的技术问题

- 为什么不直接在下载事务里发 RabbitMQ？数据库提交与消息发送不能天然原子完成，Outbox 持久化消息意图。
- 为什么消费者不直接累计？至少一次投递可能重复，重新读事实计数并单调更新更易幂等。
- 为什么唯一键冲突后开启新事务？先解除失败写入的锁和快照，再读取已提交记录。
- 为什么 JWT、Publisher 所有权和 Ed25519 都要校验？分别回答请求者身份、资源操作资格与清单来源/完整性。
- 为什么草稿独立存储？避免未经审核的内容影响已发布版本和权限检查。

测试依据和实际覆盖边界见 [运行与测试](DEPLOYMENT.md)。
