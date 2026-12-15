# 部署与运行

任务、习惯、日历、收藏和商店数据保存在客户端 SQLite。登录、云同步、服务端水滴账本及 MOD 市场由 `mod-server` 提供，注册、登录和改密还需要 `opaque-service`。

本版适合在新的开发库上启动。服务端 Flyway 迁移到 **V18**，客户端 SQLite 自动升级到 **V10**。二者是不同的版本号。

## 首次启动（新开发环境）

准备 JDK 21、Maven 3.9、Node.js 22 或 24、MySQL 8.4 和 Flutter 3.47.7。下列命令从项目根目录执行，适用于本机 Windows 开发环境。

### 1. 为本版创建空库

本次修正了 V12、V13 和 V16 的建表与回填 SQL。已经执行过旧脚本的库可能出现 Flyway 校验和不匹配，旧版曾在 V12 失败的库也可能只执行了部分 DDL。**请使用空库，保留旧库即可**。不要把旧库的 `flyway_schema_history` 复制到新库或直接改写校验和。

在项目根目录打开 MySQL 管理员客户端。

```powershell
mysql -u root -p
```

确认本机尚未使用 `plan_mod_market_v18` 和 `pbb_local_v18@localhost`，在 MySQL 提示符中执行以下命令一次。若名称已占用，可以为开发库和账号换名，同时调整 SQL 的授权语句和下一节的环境变量。

```sql
SOURCE scripts/create-dev-db.sql
```

记录 MySQL 返回的一次性显示的随机密码，随后退出 MySQL。脚本只创建空库和本地账号并授予该库的权限。表由后端启动时的 Flyway 创建。已有合适的空库和账号时，可以直接使用它们。

新库中的账号编号可能与旧测试账号重复。联调时请使用独立的浏览器配置文件或新的本地测试环境，避免读到原来的账号分区。已有本地记录需要保留时，请先导出备份。

### 2. 安装依赖并初始化登录服务

在 PowerShell 中运行以下命令。初始化脚本会复用有效的 OPAQUE 配置，缺少时生成并写入当前进程和 Windows 用户环境变量。

```powershell
Push-Location .\opaque-service
npm.cmd ci
npm.cmd run smoke
.\initialize_opaque_env_windows_v3.ps1
Pop-Location
Push-Location .\frontend
flutter pub get
Pop-Location
```

妥善保存 `OPAQUE_SERVER_SETUP`。已注册账号依赖原来的设置。Java 和 Node.js 必须共用同一个 `OPAQUE_INTERNAL_SECRET`。Node.js 进程直接读取环境变量，单独复制 `.env.example` 不会使配置生效。

### 3. 配置开发库并启动

在同一个 PowerShell 窗口中执行。提示输入密码时粘贴第 1 步生成的开发账号密码。若使用自有数据库，请调整 URL、账号和密码。没有设置 `MOD_DB_URL` 时，后端仍会连接原来的默认库 `plan_mod_market`。

```powershell
$env:MOD_DB_URL = 'jdbc:mysql://127.0.0.1:3306/plan_mod_market_v18?useUnicode=true&characterEncoding=utf8&serverTimezone=Asia/Shanghai'
$env:MOD_DB_USER = 'pbb_local_v18'
$env:MOD_DB_PASSWORD = [System.Net.NetworkCredential]::new('', (Read-Host 'MySQL password' -AsSecureString)).Password
$env:MOD_SERVER_PORT = '8091'
if (-not $env:APP_JWT_SECRET_BASE64) {
  $env:APP_JWT_SECRET_BASE64 = node -p "require('node:crypto').randomBytes(32).toString('base64')"
}
.\start_planblindbox.bat edge
```

也可把最后的 `edge` 改为 `chrome`。启动脚本会打开三个终端。第 3 步的环境变量只在本窗口及其子进程中生效。打开新窗口时应重新配置，JWT 密钥变化会使原登录令牌失效。密钥与密码请保存在本机，不要放进仓库。

服务就绪后访问 [市场接口](http://127.0.0.1:8091/api/v1/mods)，空库应返回 `[]`。可在新库中核对迁移结果。

```sql
SELECT version, description, success
FROM plan_mod_market_v18.flyway_schema_history
ORDER BY installed_rank;
```

正常情况下 V1 到 V18 均为成功。V10 是 Java 迁移，其余为 SQL 迁移。

## 按模块运行

下列命令在各自目录、已配置好环境变量的终端中执行。

| 目录 | 命令 | 用途 |
| --- | --- | --- |
| `opaque-service` | `npm start` | 本机认证辅助服务，默认 8092 |
| `mod-server` | `mvn spring-boot:run` | Java API，默认 8091 |
| `frontend` | `flutter run -d chrome --web-port=3000 --dart-define=MOD_MARKET_URL=http://127.0.0.1:8091` | Flutter Web，登录和市场共用服务地址 |

其他平台可在安装 Node 依赖后，用以下命令分别生成服务器设置和两个独立的密钥，再使用各平台的环境变量机制保存。只在初次配置且对应值为空时生成。

```bash
cd opaque-service
npm ci
node --input-type=module -e "import * as o from '@serenity-kit/opaque'; await o.ready; console.log(o.server.createSetup())"
node -p "require('node:crypto').randomBytes(32).toString('base64')"
node -p "require('node:crypto').randomBytes(32).toString('base64')"
```

三条输出依次用于 `OPAQUE_SERVER_SETUP`、`OPAQUE_INTERNAL_SECRET`、`APP_JWT_SECRET_BASE64`。使用真机时，设备上的 `127.0.0.1` 指向设备自身，需按实际网络设置可访问的 API 地址。

## 可选功能

- 默认排行榜直接查 MySQL。需要异步刷新时先准备 RabbitMQ 和 Redis，再设置 `MOD_RANKING_ENABLED=true`。非默认地址可用 `SPRING_RABBITMQ_HOST` 和 `SPRING_DATA_REDIS_HOST` 等 Spring 配置。切换到新测试库时请使用独立的缓存和消息队列环境，避免沿用旧榜单。
- 管理员发布需要 `MOD_ADMIN_TOKEN`。平台授权证明另需独立的签名密钥，配置项见 `mod-server/src/main/resources/application.yml`。示例包和签名工具见 `be3e2-test-mod/README.md`。
- 普通发布者提交的签名清单会保存为私有草稿。管理员发布同一版本时需使用相同的清单原文和有效签名。旧版任务模板仍可从市场安装。Manifest V1 需要完整 ZIP，在支持的平台通过 MOD 管理器本地导入。Web 端仅显示说明。

## 测试

- 在根目录运行 `mvn clean verify`，聚合构建会执行 `mod-server` 测试。默认使用内存数据库。请在未设置 `SPRING_DATASOURCE_*` 覆盖值的环境中运行单元测试。
- 在 `frontend` 中依次执行 `flutter pub get`、`flutter analyze --no-pub`、`flutter test` 和 `flutter build web --release`。
- 在 `opaque-service` 中执行 `npm ci` 和 `npm run smoke`。
- `.github/workflows/ci.yml` 另设 MySQL 8.4 空库任务，校验迁移结果、旧表清理、并发下载、排行榜和发布者权限。

本次修复的验证结果与兼容范围见 [修复与验证](修复与验证.md)。根目录中 2026 年 11 月的架构说明和 `perf/results` 属于历史资料。

## 发布与安全边界

- 本仓库为开发及技术展示用途，尚未配置公网生产部署。当前 Java 配置监听 `0.0.0.0`，仅应在可信开发网络使用；不需要真机联调时可在启动参数中显式指定 `--server.address=127.0.0.1`。
- Android 当前 Release 构建使用 debug 签名并允许明文 HTTP，仅用于本地联调，不应直接作为公网生产 APK 发布。
- `.env.example` 是环境变量清单，不会自动加载。实际密码、JWT 密钥、OPAQUE setup 和内部密钥必须在本地配置。
- `perf/results` 是历史压测记录，不代表 V18 最新实测；压测种子可由 `perf/generate_perf_seed.py` 生成，仅在独立压测库使用。

## 已有本地 V18 开发环境

若已有通过 V18 初始化的数据库与开发账号，可沿用该环境；不要再执行建库脚本。示例：Windows 本地开发库 `plan_mod_market_v2` 与既有 `mod_app` 账号。此名称是本地示例，不是必须的仓库配置。通过环境变量配置，保留旧数据库。每个新终端都需要继承或重新配置相同的凭据，避免连接默认旧库。

```powershell
$env:MOD_DB_URL = 'jdbc:mysql://localhost:3306/plan_mod_market_v2?useUnicode=true&characterEncoding=utf8&serverTimezone=Asia/Shanghai'
$env:MOD_DB_USER = 'mod_app'
$env:MOD_DB_PASSWORD = [System.Net.NetworkCredential]::new('', (Read-Host 'MySQL password' -AsSecureString)).Password
```

JWT、OPAQUE 环境变量同前文；不要重生成已使用的 OPAQUE setup。启动后核对 Flyway 日志中的实际数据库名称。

## Android 局域网联调

电脑和设备连接可信局域网，Java/OPAQUE 保持运行。先用手机浏览器访问 `http://电脑局域网IPv4:8091/api/v1/mods`，确认 HTTP 200。Windows 使用 `ipconfig` 查看 WLAN 地址，不选择 WSL 或代理虚拟网卡。必要时仅在可信网络放行开发端口 8091，不向手机暴露 8092。

在 `frontend` 下执行（把示例地址替换为实际地址）：

```powershell
flutter build apk --release --dart-define=MOD_MARKET_URL=http://192.168.1.100:8091
```

APK 位于 `build/app/outputs/flutter-apk/app-release.apk`。这是本地联调产物，不是对公众分发的正式安装包。安装前备份本地数据。切换新数据库时，旧账号不会自动迁移；应使用独立测试分区，重新注册测试账号。

## 常见错误

| 现象 | 排查方式 |
| --- | --- |
| MySQL ERROR 1044 | 使用管理员对实际开发库授权，不要授予全局权限。确认 Java 使用的账号和 Host。 |
| Flyway checksum mismatch | 确认是否误连旧库；V18 基线要求空库，不使用 Repair 掩盖差异。 |
| Spring Boot 进程 exit code 1 | 查前面的根本异常，不能仅凭 Maven 最后一行定位。 |
| curl connection refused | 保持后端终端运行；`netstat -ano` 检查 8091。 |
| HTTP 401 | 首先检查 JWT 是否过期、用户凭证版本及 Authorization；签名接口也可能返回业务 401，需查看响应体。 |
| PowerShell 中文乱码 | 使用 curl 保存原始响应并按 UTF-8 解码，区分显示问题与服务端数据问题。 |
| 空市场 `[]` | 新库没有公开发布记录时属于正常结果。 |
| OPAQUE 登录失败 | 检查 Node 服务与 Java 的内部密钥是否一致，以及原 setup 是否保留。 |
| 云同步或能力证明不可用 | 检查同步资格、平台签名配置、用户授予与服务端审批，不绕过权限。 |

生产环境还需 HTTPS、正式签名、密钥管理、网络访问限制、监控和备份策略；本文不是生产部署指南。
