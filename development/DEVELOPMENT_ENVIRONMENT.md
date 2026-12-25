# 开发环境、工具链与依赖安装规范（V1.0）

> 依据：[下载环境约束.md](../下载环境约束.md)、[init_project_doc.md](../init_project_doc.md)、[PROJECT_AUDIT.md](../PROJECT_AUDIT.md) 第 8 节。
> **Phase 1 只做基线文档，没有安装、升级、移动任何开发工具或服务。** 本文中的 Compose 文件、端口、镜像标签都是 Phase 2 的实施计划，不代表已创建或已验证。
>
> **Phase 3 启动前变更（2026-12-22）**：本地共享基础设施已统一迁到 `E:\DevTools\Docker\postgresql` 与 `...\emqx`（各自独立 Compose，容器名 `postgresql`/`emqx`）；仓库根 `docker-compose.yml` 仅用于部署，不是本地开发入口。后端默认 `local` profile、端口 8080，部署用 `prod` profile；详细现状与验证以 [PHASE3_PREPARATION.md](PHASE3_PREPARATION.md) 为准。下文“项目根 Compose 必须用于本地”等描述是 Phase 1/2 的历史计划，已被本段取代。

## 1. 执行原则（硬约束）

1. **Docker 优先、Docker Compose 统一编排**：数据库、MQTT Broker 等基础设施必须先判断能否容器化；适合的必须用项目根目录 `docker-compose.yml` 管理，不能用零散 `docker run` 长期代替项目编排。
2. **本地安装只作兜底，统一放 `E:\DevTools\${环境名称}`**：仅限 Docker 不合适/不可用、需要 USB/串口/JTAG、桌面 GUI 工具链等场景。不得擅自装到 `C:\Program Files`/系统目录/用户目录或改系统级 PATH。
3. **先检查、先复用**：安装前检查现有工具、版本、路径、Docker 状态、端口/版本冲突；已有且满足要求不重复安装。不得覆盖、卸载已有环境。
4. **可复现、写版本**：Compose 镜像用明确标签，依赖用锁文件/精确版本；禁止无理由 `latest`；环境信息、启动/停止命令、端口变量和验证结果要记录。
5. **保护数据与凭据**：敏感信息只经 `.env` 等本地未跟踪配置注入，不进 Git。`docker compose down -v`、删除卷/镜像/数据等破坏性操作必须经用户明确授权。
6. **不盲目重试**：安装/启动失败先查明原因；Docker 与本地均不可行时，说明阻塞并等决策。
7. **验证后才算完成**：Docker 至少验证容器运行、健康状态、端口、服务通信、持久化；本地至少验证目录、版本、命令、项目调用。
8. **不得替换技术栈**：后端 Java 17 + Spring Boot 3 + Spring Security + MyBatis-Plus + PostgreSQL + TimescaleDB + MQTT + Spring WebSocket；移动端 Flutter + Riverpod + Material 3；桌面端 Tauri + Rust + Vue 3 + TypeScript + Pinia + Naive UI + ECharts；硬件 ESP32 Arduino + PlatformIO + C++17 + MQTT 5.0。

## 2. 本机工具链实查基线（2026-12-21，仅检查）

| 工具 | 实测版本 / 路径 | 状态与备注 |
| --- | --- | --- |
| Windows / Shell | Windows + PowerShell | 约束指定；路径使用本机原生形式 |
| JDK | 17.0.12，`E:\DevTools\JDK_Version\jdk-17.0.12` | `JAVA_HOME` 已设置，满足 Java 17 |
| Maven | 3.9.16，`E:\DevTools\Maven_Version\apache-maven-3.9.16` | 已有；`gradle` 不在 PATH，和本项目无关 |
| Node | v25.7.0，`D:\NodeJS\node.exe` | **不在建议的 `E:\DevTools` 下**（C-11）；不移动/不擅自降级，仅记录 |
| pnpm | `pnpm` 命令存在 | 版本待 Phase 2 用 `pnpm --version` 补充记录；前端的包管理器统一用 pnpm |
| Rust | rustc/cargo 1.99.1 | Tauri 还需要 WebView2 等，尚未验证，Phase 2 检查 |
| Flutter / Dart | 3.47.6 / 3.13.5 | 未运行 `flutter doctor`，Android SDK/模拟器/Windows 桌面支持 Phase 2 验证 |
| PlatformIO | Core 6.2.0，`E:\DevTools\platformIO\Home\penv\Scripts\pio.exe` | **不在 PATH**，须用绝对路径调用；ESP32 平台与库版本在 `platformio.ini` 固定 |
| Docker CLI / Compose | Docker 29.0.1 / Compose v2.40.3 | **daemon 未运行**，无法拉镜像/起容器（C-12/Q-07） |
| PostgreSQL client / 服务 | `psql` 不在 PATH；没有已运行实例 | Docker 可用后由 Compose 提供，禁止先装本地实例 |
| EMQX | 未配置 EMQX Cloud 端点/凭据；没有本地实例 | 优先询问用户是否已有 Cloud；无则 Compose 本地 EMQX，凭证由 `.env` 管理 |
| 其他 | 无实际用户数据库/种子账号 | `seed.sql` 不创建默认密码用户；首个管理员需在 Phase 2 用安全方式初始化 |

> 工具探测结论来自 [PROJECT_AUDIT.md](../PROJECT_AUDIT.md) §8。上述“未验证”项不能对外称“已就绪”；若 Phase 2 发现 Node 25 与 Tauri/Vite 不兼容，先报告并选受支持的 LTS 安装到 `E:\DevTools\NodeJS` 并固定项目版本（不能擅自覆盖 `D:\NodeJS`）。

## 3. 环境分层与归属

| 环境 | 负责形态 | 归属 / 备注 |
| --- | --- | --- |
| PostgreSQL 16 + TimescaleDB 2.x | Docker Compose 服务 `postgres` | 有状态，命名卷持久化；唯一数据库权威（命名见 DATABASE_DESIGN） |
| MQTT Broker（EMQX 5.x） | 优先用户已有 EMQX Cloud；否则 Compose 服务 `emqx` | MQTT 3.1.1/5.0 均能接线；本项目设备协议固定 MQTT 5.0、QoS1 |
| 后端 Spring Boot | 本地 `mvn spring-boot:run` 或容器（Phase 2 定） | Java 17；对外 REST/WebSocket 默认 8080（可配置） |
| 后端管理 Web / 桌面 | 本地 Node/pnpm + Vite；Tauri 本地工具链 | 前端产物可容器化；仅为可选 Nginx 静态层，不是 v1.0 必需 |
| Flutter 移动端 | 本地 Flutter | 依赖 Android SDK/模拟器或 Windows 桌面；不放进容器 |
| ESP32 硬件固件 | 本地 PlatformIO（优先）+ USB/串口 | 需要直接串口/JTAG；不得尝试在 Docker 内烧录 USB 设备 |
| 可选 Nginx | Compose 可选服务（生产/同源反代） | 只有部署方案需要时才加入；开发期 Vite/后端直连即可，不凭空增加必需组件 |

## 4. Phase 2 拟建 Compose 方案（**尚未创建，待实施时验证**）

### 4.1 文件与目录

计划在**项目根目录**（`graduation_thesis`，非本 `docs` 仓库内）增加：`docker-compose.yml`、`.env.example`、`.gitignore`；必要时 `docker/postgres/initdb/`、`docker/emqx/`、`docker/nginx/` 放初始化脚本/配置。当前代码目录是空仓库，Phase 2 新建前需先与用户确认其归属/初始化方式；Phase 1 不创建这些代码文件。

### 4.2 服务、镜像、端口、卷（规划值）

| 服务 | 建议镜像标签（写死，非 latest） | 作用 | 宿主端口（默认只绑 127.0.0.1） | 持久化卷 / 健康检查 |
| --- | --- | --- | --- | --- |
| `postgres` | `timescale/timescaledb:2.17.2-pg16`（首次实现前确认可用，再固定该标签） | PostgreSQL 16 + TimescaleDB | `5432:5432` 仅本机 | 命名卷 `postgres_data` 挂 `/var/lib/postgresql/data`；`pg_isready`；`POSTGRES_DB/USER/PASSWORD` 来自 `.env` |
| `emqx` | `emqx/emqx:5.8.6`（确认后固定） | 本地 MQTT 5.0 Broker | `1883`（MQTT TCP）；`18083` Dashboard；如需 MQTT over WebSocket 再加 `8083`；全部仅本机 | 命名卷 `emqx_data` 挂 `/opt/emqx/data` 等必要路径；`emqx ctl status`/HTTP 健康端点 |
| Nginx（可选） | `nginx:1.27.x` 固定完整标签 | 生产同源/静态托管 | 生产 80/443；开发期不需要 | 无状态；配置只读挂载 |
| 后端/前端 | 本地进程开发优先 | 便于热更新与调试 | 8080（REST/WS）；Vite 5173（仅开发） | 不强制容器化；若容器化则固定 JDK/Node 基础镜像 |

- **以上标签是待验证的候选版本**，不是“当前已安装”。Phase 2 若 Docker Hub 无此 tag，选择同一大版本的最新明确 patch tag 并记录理由；禁止自动改成 `latest`。
- 端口冲突先 `Get-NetTCPConnection -LocalPort 5432,1883,18083,8080` 检查；如冲突通过 `.env` 变量改宿主端口，不擅杀其他进程。
- 本机单机开发可用无 TLS 的 `127.0.0.1` 端口；真机/跨机部署必须走 TLS、认证与防火墙，默认不暴露 `5432/1883/18083` 到公网。设备端固件具体用 MQTT 5.0（ESP32 MQTT 客户端实现待 Phase 2 验证，不假设某库本身支持协议版本）。
- Compose 健康检查通过后再启动后端；持久化用 named volume，禁止在无授权时 `down -v`。

### 4.3 配置样例（只给占位符，不含真实凭据）

Phase 2 新建 `.env.example`，变量名建议如下（实际值只写本地 `.env`，`.env` 进 `.gitignore`）：

```dotenv
# 仅示例占位值，复制为 .env 后由本机重新生成强随机值
POSTGRES_DB=graduation_thesis
POSTGRES_USER=thesis_app
POSTGRES_PASSWORD=CHANGE_ME_LOCAL_DB_PASSWORD
POSTGRES_PORT=5432
MQTT_PORT=1883
MQTT_WS_PORT=8083
EMQX_DASHBOARD_PORT=18083
EMQX_DASHBOARD_PASSWORD=CHANGE_ME_DASHBOARD_PASSWORD
MQTT_USERNAME=thesis_backend
MQTT_PASSWORD=CHANGE_ME_MQTT_PASSWORD
MQTT_HOST=127.0.0.1
MQTT_TOPIC_ROOT=smarthome/v1
BACKEND_PORT=8080
JWT_SECRET=CHANGE_ME_AT_LEAST_32_RANDOM_BYTES
JWT_ACCESS_TTL_MINUTES=120
TZ=Asia/Shanghai
```

- 登录/设备认证的详细安全约束见 [REST_API.md](../api/REST_API.md) 与 [MQTT_PROTOCOL.md](../protocol/MQTT_PROTOCOL.md)；v1.0 同意网络内明文 MQTT 仅用于本地开发，生产前要加 TLS/账号 ACL。
- `.env` 不提交；日志/报错中脱敏密码、token、JWT 密钥与设备凭据。示例密码必须替换。
- 所有示例 DB 端口/BCrypt/Token 等由 Phase 2 实现时实际生成并验证，Phase 1 不声称已配置。

## 5. 版本固定与依赖策略

| 域 | 初始基线 | 固定方式（Phase 2 创建） | 禁止/注意 |
| --- | --- | --- | --- |
| Java / Spring | JDK 17；Spring Boot 3.x | 根 `pom.xml` 的 parent 精确版本 + Maven Wrapper/已有多版本管理；MyBatis-Plus Spring Boot 3 相容 starter 精确版本 | 不用 Boot 2/JDK 8；不用 `LATEST`；每个新依赖写用途与版本 |
| DB | PostgreSQL 16 + TimescaleDB 2.x | Compose 镜像 digest/tag + `schema.sql` + `seed.sql` | 真实 DB 不可用时不降级成 SQLite 冒充；PGlite 仅文档验证 |
| MQTT | EMQX 5.x（Cloud 优先） | Cloud 端点/凭据由用户给；本地则 Compose 固定 tag | 客户端库验证 MQTT 5.0 + QoS1；不假定 Spring 接入库支持 5.0 而未测试 |
| 后端构建 | Maven 3.9.16 | 在 `pom.xml` 精确依赖；使用现有 Maven | 不安装 Gradle；Spring Boot 自带 Jackson 版本要对齐 |
| 前端 | Node v25.7.0 现有 + pnpm | 项目 `package.json` 的 `packageManager`/`engines` + `pnpm-lock.yaml` 锁定；Vue/Naive UI/ECharts 精确 `^x.y.z` 或锁定 | Node 不在 `E:\DevTools`（既有，不移动）；若实际不兼容再按约束处理；不得 `npm install -g` 全局 |
| 桌面 | Rust 1.99.1 + Tauri CLI 版本 | `Cargo.lock` + `package.json`/Tauri 配置锁定；WebView2 先 `tauri info` 验证 | Rust 版本新、Tauri 稳定版兼容性待实测；不自动升级 Rust |
| 移动 | Flutter 3.47.6 / Dart 3.13.5 + Riverpod/Material 3 | `pubspec.yaml` 精确版本 + `pubspec.lock` | 先 `flutter doctor`；不用 Material 2；不全局装包 |
| ESP32 | PlatformIO Core 6.2.0；`esp32` 框架 | `platformio.ini` 固定 `platform = espressif32@<verified>`、`framework=arduino`、`board=<confirmed>`、库版本/来源；`platformio.lock`/`.pio` 不入库 | 使用绝对路径 `pio.exe`；库/板子支持待 Phase 2 验证；C++17 固定 |

- 项目代码/锁文件不存在于 Phase 1；上述是版本固定策略，不预写依赖表现，以避免假装已可构建。
- **环境验证依赖不是项目依赖**：Phase 1 的 `sqlglot`/`@electric-sql/pglite` 仅用于 DDL 检查，装在临时目录、未在 `package.json`/`pom.xml`/`platformio.ini` 中声明，不纳入项目运行环境。

## 6. Phase 2 启动/验证顺序（Docker 可用后）

1. `docker info`（当前预期：daemon 未运行）。不可用则记录阻塞并请用户启动 Docker Desktop/提供可用 Docker；不要擅自安装 Docker Desktop 或改用本地 PostgreSQL。
2. 检查端口和已有 Compose；准备 `.env`（从 `.env.example` 复制并替换所有 `CHANGE_ME_*`）。先 `docker compose config` 校验，不打印真实密钥。
3. `docker compose up -d` → `docker compose ps`（健康）→ `docker compose logs --tail=100 postgres emqx`。
4. 进入数据库服务执行 `schema.sql`（新库、空库）→ `seed.sql`；验证表和版本。schema 使用 `CREATE EXTENSION IF NOT EXISTS timescaledb`，须对准真正 TimescaleDB 容器执行，不是 PGlite。
5. 验证 MQTT 账号/ACL/保活；配置后端数据源和 MQTT 环境变量后启动后端，检查 `8080` 健康接口（Phase 2 实现）。
6. 常用运维：`docker compose stop`、`docker compose restart <svc>`、`docker compose logs -f`；`docker compose down` 前确认不删除持久卷；**禁止** `down -v` 除非明确用户授权并已备份。
7. 最终记录：镜像 digest/tag、JDK/Node/pnpm/PlatformIO/Flutter 实际版本与路径、环境变量名（值打码）、端口、健康状态与日期；安装新环境才按《下载环境约束》§8 追加记录。

### 6.1 持久化与备份

- `postgres_data`、`emqx_data` 命名卷是本地开发数据；文档示例种子可重建，但用户真实数据不可删除。备份通过只读卷导出 `pg_dump`/卷快照，验证恢复后才算备份成功；Phase 1 不执行。
- EMQX Cloud 由用户控制，本地不保存 Cloud 密码；远程连接/TLS/端口在 Phase 2 记录。

## 7. 硬件工具链与真机

- PlatformIO 用 `E:\DevTools\platformIO\Home\penv\Scripts\pio.exe`（未在 PATH）；Phase 2 先 `pio --version`、`pio pkg show`、`pio device list`，记录 COM 端口、板型（DOIT ESP32 DEVKIT / ESP32-WROOM-32）、USB 桥驱动与波特率。板型/平台包版本确认后才写入 `platformio.ini`；固件目录在 `hardware_code/`（当前空仓库）。
- USB 串口/烧录/监视器只能本机执行；不得用 Docker 冒充解决串口权限。烧录前核对分区/端口，避免覆盖无关设备。
- 硬件 Phase 2 先做[GPIO_MAPPING.md](../hardware/GPIO_MAPPING.md) §6 的上电/实测检查，再启用外设；Q-01 的 GPIO12/B3 冲突未确认前不把 B3 编入固件。
- Flutter：`flutter doctor` 必须验证 Android/Windows 目标；若模拟器或 Android SDK 缺失为阻塞项，不写“已可运行”。`dart --version` 与 Flutter 配套。Tauri：`cargo --version`、`rustc --version`、WebView2 与 MSVC build tools 待实际验证（审计未做）。
- 移动端/桌面端对同一后端使用 HTTPS/WSS 规则由部署配置决定；开发期本机 HTTP 允许，不放入硬编码真实局域网 IP 凭据。

## 8. 环境信息记录模板（Phase 2 每次变更追加）

| 环境名称 | 使用方式 / 位置 | 版本 / 镜像 tag | 启动 / 停止 | 端口与环境变量 | 验证结果 / 日期 |
| --- | --- | --- | --- | --- | --- |
| 示例：`postgres` | Docker Compose 服务，`postgres_data` 卷 | `timescale/timescaledb:2.17.2-pg16`（待确认） | `docker compose up -d postgres` / `stop postgres` | 127.0.0.1:5432；`POSTGRES_*` | 待 Phase 2：`pg_isready` + schema + seed |
| 示例：JDK | 本地 `E:\DevTools\JDK_Version\jdk-17.0.12` | 17.0.12 | —（工具链） | `JAVA_HOME` | 已存在（审计时 `java -version`） |

**不记录**真实密码/Token；变更含安装、升级、端口、版本时在本表补行，并同步 [PROJECT_AUDIT.md](../PROJECT_AUDIT.md) 的已验事实边界。

## 9. Definition of Ready（Phase 2 开始前）

- [ ] 用户确认 [OPEN_QUESTIONS.md](OPEN_QUESTIONS.md) 的阻塞项（尤其 B3/Q-01、按钮/显示/蜂鸣器远程策略 Q-02/Q-05、认证 Q-06、Docker/EMQX Q-07）。
- [ ] Docker daemon 可用（或用户给出可复用环境）；`.env` 本地安全配置；无端口冲突。
- [ ] 真实 PostgreSQL+TimescaleDB 可执行 `schema.sql`、`seed.sql`，记录已验证结论代替“待验证”。
- [ ] 其余工具链版本/锁文件与硬件实测按阶段完成；不满足时列出阻塞，不虚构结果。

## 10. Phase 7 启动前工作实际环境记录（2026-12-23）

- **后端**：JDK 17 + Maven 3.9.16；持久层改 MyBatis-Plus **3.5.15** Spring Boot 3 starter，Mapper XML 在 `iot-app-*/src/main/resources/mapper/`，JSqlparser 与 Spring Boot 依赖由根 `pom.xml` 管理；`com.smartenvhub` 坐标/Boot 3.x 不变。新增本地迁移 [migrations/phase7_device_binding.sql](../database/migrations/phase7_device_binding.sql) 已应用于本地 `graduation_thesis`。后端测试 `mvn -q test` 26/26。
- **桌面**：Tauri 2 + Rust 1.99.1 GNU 工具链（`src-tauri/Cargo.lock` 存在）、Vue 3 + TypeScript；Node v25.7.0/pnpm 11.10.0 已用于 Phase 6/Tauri 构建，本轮沿用。桌面 `pnpm typecheck` 0、Vitest 50/50、Vite build、`pnpm exec tauri build --no-bundle` 成功（`app.exe` 21,865,429 B）；无需安装新工具链。标识符 `com.smarthomehub.desktop`，环境变量示例 `VITE_SMARTHOMEHUB_SERVER_URL`。
- **移动**：Flutter 3.47.6 / Dart 3.13.5（`E:\DevTools\Dart_JDK\flutter`）、Android SDK 36、JDK17；构建时设 `ANDROID_USER_HOME=mobile_code/.android-user-home`（该目录本地存在且不入库），`flutter analyze --no-pub` 0 issue、`flutter test --no-pub` 26/26、`flutter build apk --debug` 成功（APK 209,876,304 B）。Flutter 工程名/Android applicationId/namespace 改为 `com.smarthomehub.smart_home_hub_mobile`。
- **固件**：PlatformIO Core 6.2.0（`E:\DevTools\platformIO\Home\penv\Scripts\pio.exe`），host 66/66、esp32dev SUCCESS（RAM 15.9%、Flash 88.6%）、schema 26 payload 校验通过；新接口头文件与 ESP32 适配已加入，但**未烧录真机**。
- **GitHub**：`gh` 已登录账号 `yulutianchangjun`（scopes 含 `repo`）；四个公开仓库及 v1.0.0 release 的 URL 记录在 [PHASE7_VERIFICATION.md](PHASE7_VERIFICATION.md)。
- 真实凭据只保存在本地 `docs/LOCAL_ACCOUNTS.md`（gitignored），本文与仓库均不写入密码/Token/密钥。

## 11. Phase 8：EMQX 局域网端口与 deviceId（2026-12-26 追加）

- **Docker 端口映射**：ESP32 等局域网设备要连本机 EMQX 时，容器 1883 必须发布到宿主机所有接口：`-p 1883:1883`（compose：`ports: ["1883:1883"]`）。**不要**用 `127.0.0.1:1883:1883`，那只会监听宿主机回环，局域网设备无法连接；Windows 防火墙另需放行 TCP 1883 入站。用户本轮已自行把 Docker 改为 `1883:1883`。设备连 EMQX，不连 Spring Boot HTTP 8080。
- **deviceId 写法**：配网页 Device ID 必须是 `esp32-main`；固件会在 MQTT clientId 前统一加 `device-`，得到的才是 `device-esp32-main`。若把 Device ID 填成 `device-esp32-main`，clientId 会变成双前缀 `device-device-esp32-main`，并按它构造 `smarthome/v1/devices/device-esp32-main/...` 主题，EMQX 按 `esp32-main` 的 ACL 判定即 **SUBACK 135 无权限**（用户日志中 SUBSCRIBE rc=-19）。2026-12-26 用 Paho 复现：该 clientId 订阅规范主题 `smarthome/v1/devices/esp32-main/command` 得 SUBACK 1（QoS1 成功），订阅 device- 双前缀主题得 SUBACK 135。需修改配网 Device ID 或同步调整 EMQX 账号 ACL。
- **本地账号**：此机 EMQX/MQTT、Dashboard 与登录系统用的明文凭据仍只放 `docs/LOCAL_ACCOUNTS.md`（gitignored），不写入本文件或 Git。
