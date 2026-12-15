# PlanBlindBox

**本地优先的个人成长管理应用与可扩展 MOD 平台。**

PlanBlindBox 将任务、习惯、时间记录、盲盒奖励与收藏结合，日常数据优先保存在客户端。服务端提供账号认证、云同步、水滴账本和 MOD 市场。项目重点探索如何在个人应用中实现可验证的内容扩展、资源权限隔离和可靠的异步事件处理。

> 当前为个人开发及技术展示版本（服务端 0.2.0、客户端 0.1.0+1）。支持本地开发和局域网联调，尚未面向公众部署。MOD 市场不等同于完整的在线 ZIP 分发平台。

## 功能

| 模块 | 当前能力 |
| --- | --- |
| 个人管理 | 任务、习惯、日历、计时、历史统计、图鉴、商店与奖励 |
| 本地数据 | SQLite 持久化、账号分区、备份恢复、离线使用本地业务 |
| 账号 | OPAQUE V2 注册、登录、改密，JWT 访问控制 |
| 云端能力 | 按账号隔离的记录同步、版本冲突检查、私密记录加密载荷、水滴账本 |
| MOD 平台 | Manifest 校验、本地 ZIP 导入、任务模板/主题/奖励规则扩展、能力授权 |
| MOD 市场 | 清单查询、下载事件统计、排行、Publisher 归属、Ed25519 签名、私有草稿与管理员发布 |

## 架构

```mermaid
flowchart LR
    C[Flutter 客户端] <--> L[(本地 SQLite)]
    C <-->|REST / JWT| J[Spring Boot API]
    J <--> M[(MySQL)]
    J <-->|内部认证请求| O[Node.js OPAQUE]
    M --> P[Outbox 投递器]
    P --> Q[RabbitMQ]
    Q --> R[排行榜消费者]
    R --> M
    R --> Z[(Redis ZSET)]
    J --> Z
```

RabbitMQ 和 Redis 异步排行为可选链路，默认排行由 MySQL 提供。Redis 下载限流另有独立开关。

## 技术栈与实现重点

| 技术 | 在本项目中的用途 |
| --- | --- |
| Java 21 / Spring Boot 3.2.5 / Spring JDBC | REST API、事务、业务与数据访问 |
| Spring Security / JWT HS256 | 用户身份、凭证版本校验、管理员接口隔离 |
| MySQL / Flyway 11.20.3 | 数据约束、事务、18 个版本迁移 |
| Redis / Lua | 排行 ZSET、可选下载限流、原子分数更新 |
| RabbitMQ / Transactional Outbox | 下载事件可靠投递、失败重试、幂等刷新 |
| Node.js / Express / @serenity-kit/opaque | OPAQUE 协议计算辅助服务 |
| Ed25519 / SHA-256 | Publisher 签名、Manifest 摘要、独立平台能力证明 |
| Flutter / Dart / SQLite | 跨平台界面、本地优先数据与 MOD 运行层 |
| JUnit / MockMvc / H2 / Flutter Test | 单元及集成测试、迁移与业务回归 |

后端设计的重点不是微服务数量，而是以下可从源码追踪的业务约束：同一下载请求只计一次；数据库与待发消息一起提交；消息重复投递不会重复累计排行榜；普通创作者只能管理自己的资源；未审核草稿不覆盖公开版本；吊销的密钥不能继续提交签名清单。

## 快速启动（Windows）

准备 JDK 21、Maven 3.9、Node.js 22、MySQL 8.4、Flutter 3.47.7。Redis 与 RabbitMQ 仅在开启对应功能时需要。以下步骤在项目根目录执行。

1. 使用 MySQL 管理员执行 `scripts/create-dev-db.sql`，创建空库和独立开发账号，保存生成的密码。已有空库可复用，但不要连接旧迁移版本的数据库。
2. 安装 `opaque-service` 与 `frontend` 的依赖，初始化 OPAQUE 服务设置。
3. 配置数据库、JWT 和 OPAQUE 环境变量，再启动三个模块。

完整可复制命令、真机配置和常见错误见 **[部署与运行](docs/DEPLOYMENT.md)**。`.env.example` 仅为配置清单，不会自动加载。

服务启动后验证：

```powershell
curl.exe -i http://127.0.0.1:8091/api/v1/mods
```

空数据库返回 HTTP 200 和 `[]`。Flutter Web 默认联调端口为 3000。

## 测试与验收

在项目根目录：

```powershell
mvn clean verify
```

在 `frontend` 目录：

```powershell
flutter pub get
flutter analyze
flutter test
```

在 `opaque-service` 目录：

```powershell
npm ci
npm run smoke
```

2026-12-16 Windows 本地清理后回归记录：Java 88 项通过（0 失败、0 错误、0 跳过），Flutter 266 项通过，静态分析无问题；此前同一 V18 修复基线已通过 MySQL 9.6 空库迁移、后端启动及 Android 局域网真机验收（开发者报告）。远端 CI 尚待实际运行。详见 [测试与验收](docs/DEPLOYMENT.md)。

## 仓库结构

```text
frontend/        Flutter 客户端、SQLite、MOD 安装与运行
mod-server/      Spring Boot API、Flyway、后端测试
opaque-service/  OPAQUE 协议辅助服务
mod-spec/        MOD 规范、示例与一致性测试向量
be3e2-test-mod/  MOD 联调示例及说明
scripts/         开发数据库等辅助脚本
perf/            历史压测报告及数据生成脚本
docs/            系统设计、运行与测试说明
.github/         持续集成配置
```

## 技术文档

- [系统架构与技术设计](docs/DESIGN.md)
- [部署与运行](docs/DEPLOYMENT.md)
- [MOD 开发文档](docs/mod/README.md) · [MOD 包规范](mod-spec/package-v1/README.md)
- [V18 修复与验证原始记录](docs/修复与验证.md)

## 安全与发布边界

- 当前仅用于可信开发网络；Android Release 使用 debug 签名并允许 HTTP，不是公网生产安装包。
- 不提交实际数据库密码、JWT 密钥、OPAQUE setup、内部密钥或签名私钥。公开前须检查 Git 历史和素材授权。
- 尚未实现完整的用户 ZIP 上传、对象存储、在线 ZIP 分发或审核社区。V1 完整 ZIP 在支持平台本地导入。
- 历史压测报告只反映当时环境，不作为 V18 最新吞吐能力承诺。
- 开源许可证和第三方素材再分发许可尚待确认；源码可见不等于授权自由使用或再分发。
