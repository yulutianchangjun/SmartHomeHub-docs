# Phase 2 验证记录 — 第一垂直切片 `fan.setPower`

> 记录：2026-12-22 01:32（Asia/Shanghai）。对应 [DEVELOPMENT_PLAN.md](DEVELOPMENT_PLAN.md) 的 Phase 2 与 [PHASE2_KICKOFF.md](PHASE2_KICKOFF.md) 的范围。
> **边界**：本页记录实际执行过的检查。无真板连接时，固件/硬件相关项只能记为“未验/阻塞”，编译成功或主机单测不等于真板通过。
> **时点说明（Phase 3 启动前准备，2026-12-22 12:28 起）**：§2 中的 `smart-home-hub-dev-*` 容器和 18080 端口是本页当时的运行态；现在已经迁移到 `E:\DevTools\Docker` 的共享 `postgresql`/`emqx` 与默认 8080，`local`/`prod` profile 亦已加入。最新状态见 [PHASE3_PREPARATION.md](PHASE3_PREPARATION.md)，本页保留为 Phase 2 实测历史。

## 1. 结论摘要

| 项 | 状态 | 实际证据 |
|---|---|---|
| 真实 Docker 基础设施（TimescaleDB / EMQX） | ✅ 通过 | 两个容器 healthy；真实实例导入 schema.sql/seed.sql，17 张表；EMQX 非匿名账号与逐主题 ACL 探针通过 |
| 后端编译 / 单元测试 | ✅ 通过 | `mvn -q test`：2 个 `SchemaValidationServiceTest` 测试通过；`mvn -q -DskipTests package` 成功 |
| 启动 / 健康检查 | ✅ 通过 | `/api/v1/health` 200，`database=UP`、`mqtt=CONNECTED`、`outboxPending=0` |
| JWT 登录与权限 | ✅ 通过 | 错密码 401、无 token 401、伪造 token 401、正确 token 访问受保护资源 200（见 negcheck） |
| MQTT 入站 / 去重 / 状态 / 可用性 / 遥测 | ✅ 通过（软件） | 23/23 negcheck；2 个 Schema 单测；状态 old timestamp 与无效 reading 有实际入库断言 |
| 命令状态机正常闭环 | ✅ 通过（模拟设备） | 实际 MQTT5 Paho 模拟设备：`CREATED→PUBLISHED→RECEIVED→EXECUTING→SUCCEEDED`，`state.fan.power=true` 来自后续 state 快照 |
| 命令异常/乱序/超时 分支 | ✅ 通过（模拟设备） | 27/27 cmdpaths（拒绝 ACK、失败 result、TIMEOUT、late、result 先于 ACK、乱序 ACK、重复 ACK、component 不符） |
| 设备离线 watchdog | ✅ 修复后通过 | 真实 90 s 阈值：命令 `PUBLISHED→FAILED / COMMAND_DEVICE_OFFLINE`；离线不把 `lastSeenAt` 伪造成离线时刻 |
| REST 读/错误/分页/遥测聚合 | ✅ 通过 | 43/43 restcheck（health、auth、devices、capabilities、config、latest/history、events、commands） |
| 配置版本 + outbox + `config_applied` | ✅ 主路径通过 | PUT 配置 v1→v2、MQTT config 收到、设备回 `config_applied` 后 `appliedVersion=2`；no-op 与 409 冲突已验证。重试/崩溃恢复未验 |
| WebSocket 推送 | ✅ 基本链路通过 | STOMP CONNECT 后订阅 `/topic/events` 收到 `device.availability`、`device.state`、`telemetry.reading`、`device.event`、`config.status`、`command.status`；事件序号连续。未做断开重连与跨多个连接的完整排列测试 |
| ESP32 固件主机协议测试 / 真实 PlatformIO 构建 | ✅ 通过（未烧录） | `pio run -e esp32dev` SUCCESS（RAM 18.3%、Flash 44.1%，RAM 59,892 B、Flash 578,266 B）；`pio test -e host` 15/15；16 个生成载荷通过 5 份协议 schema（详见 §6）；**没有真机验证** |
| 真板接线 / 风扇 / GPIO 启动瞬态 / 传感器 | ⛔ 未验（阻塞） | `pio device list` 无串口设备；Q-01 的 B3/GPIO12 未裁决，固件不会驱动它。T-HW-* 等保留为未验 |

**可以说**：`fan.setPower` 的第一条软件垂直切片已经在真实 PostgreSQL/TimescaleDB + 本地 EMQX 上用真实 MQTT 报文和 HTTP 请求走通，并以 93 个自动化断言（23 + 27 + 43）及状态机专项结果留下证据；ESP32 固件已完成真实 PlatformIO 交叉编译、15/15 主机协议测试和 16 个载荷的 schema 校验。
**不能说**：全部 Phase 2 硬件验收通过；ESP32 已连接云端并控制过真实风扇；全部 TEST_PLAN 用例通过；TLS/公网/Cloud/自动化/移动端/桌面端已完成。

## 2. 环境与运行方式

- OS：Windows；Docker Desktop Linux 引擎；Java 17.0.12；Maven 3.9.16。
- `docker compose`（项目根，Compose project `smart-home-hub-dev`）：
  - `smart-home-hub-dev-postgres-1` — `timescale/timescaledb:2.17.2-pg16`，healthy，仅本地 5432。
  - `smart-home-hub-dev-emqx-1` — `emqx/emqx:5.8.6`，healthy，仅本地 1883 与 Dashboard 18083。
  - 初次导入真实 `docs/database/schema.sql` 与 `seed.sql`（不是 PGlite 替代）；`iot_telemetry` 为 hypertable，7 天 retention job 已配置。`seed` 1 device / 7 capabilities。
  - **没有删除任何卷（未执行 `docker compose down -v`）**；测试数据留在开发库：验收结束时约 1 用户、1 设备、7 能力、10 命令、8 结果、43 条 MQTT 入站记录、2 设备事件、16 遥测、5 latest、5 状态历史、1 outbox（计数随实际检验略变，供现场对照）。
- 本地凭据只在本轮 PowerShell 进程环境变量里注入；仓库根只有占位 `.env.example`、`docker-compose.yml`、`.gitignore`，没有 `.env` 或真实密钥。后端需要的环境变量名：`DB_URL`、`DB_USERNAME`、`DB_PASSWORD`、`JWT_SECRET`、`JWT_ACCESS_TTL_MINUTES`、`ADMIN_USERNAME`、`ADMIN_PASSWORD`、`ADMIN_DISPLAY_NAME`、`MQTT_BROKER_URL`、`MQTT_CLIENT_ID`、`MQTT_USERNAME`、`MQTT_PASSWORD`。**不要把任何实际值写入文档或提交。**
- 后端启动（由仓库 `backend_code` 目录构建后）：`mvn -q -DskipTests package`，然后 `java -Dlogging.file.name=<本地日志> -jar iot-app-boot/target/iot-app-boot-0.1.0-SNAPSHOT.jar`；默认 `server.port=18080`，健康地址 `http://127.0.0.1:18080/api/v1/health`。
- MQTT：Paho MQTTv5 客户端使用 `thesis_backend` / `device-esp32-main` 两套本地 ACL 账号（凭据不入库）；设备端发布到 `smarthome/v1/devices/esp32-main/...`，后端订阅六类入站主题。MQTT 5.0，QoS 1。

## 3. 实现清单（后端）

`backend_code` Maven 多模块（Spring Boot 3.5.13，Java 17，group `com.smartenvhub`，父工程 `smart-home-hub-backend`）：

- `iot-app-common`：统一 `ApiResponse` / `ErrorCode` / `BusinessException`、分页信封、协议主题解析 `TopicCatalog`、入站/状态/离线/WS 事件和端口接口。
- `iot-app-framework`：JWT 签发/校验（`JwtService`，含 `expiresAt`）、Bearer Filter、`SecurityConfig`、统一异常处理与请求 ID、响应写出、payload 上限、`JacksonConfig`（ISO-8601 毫秒时间）。
- `iot-app-system`：关闭注册的 `/api/v1/auth/login`、`/api/v1/auth/me`、管理员引导 `AdminBootstrap`（BCrypt）、操作日志服务。
- `iot-app-mqtt`：`MqttGateway`（Paho MQTTv5，自动重连，CONNECT 后按 token 回调重新订阅）、`MqttInboundService`（6 个精确订阅主题、Schema 校验、`iot_mqtt_message` 去重事务、按消息类型分发）、`SchemaValidationService`（NetworkNT JSON Schema 2020-12）。
- `iot-app-device`：设备查询/事件、`DeviceActivityService`（`last_seen_at` 只由合法入站推进）、`DeviceConfigService`（行锁 + expectedVersion + outbox 同事务 + config_applied）、`OutboxDispatcher`（`@Scheduled` 每秒、PENDING→SENT / 失败退避）、`DeviceStateService`（只接受不早于当前 `reported_at` 的完整快照、变化才写历史）、`DeviceInboundHandlers`（state / event / availability）、`DeviceEventService`、`DeviceEventQueryService`、watchdog 5 秒扫描。
- `iot-app-telemetry`：`TelemetryService`（`:telemetry/environment` 信封校验后逐 metric：valid=true 的有效读数入 `iot_telemetry` + 仅较新才 upsert `latest_telemetry`；invalid reading 只保留原始信封审计，不写有效值）、`/telemetry/latest`、`/telemetry/history` 的 raw / `time_bucket` 1m/1h 窗口与 avg/min/max/count；`TelemetryController`。
- `iot-app-command`：`CommandController`（202 + Location、参数 Schema（`fan.setPower` 仅 `{value:boolean}`）、设备在线检查、审计、事务内创建+提交后发布）、`CommandService`（行锁/条件 UPDATE 状态机 + 终态保护 + `expiresAt` 超时调度 + ACK/result 入站 handler）、`CommandQueryService`、`CommandDtos`。
- `iot-app-websocket`：STOMP over WebSocket（native WS，endpoint `/ws/v1`）JWT CONNECT 拦截、SEND 禁止、`ContractStompErrorHandler`、`WsSessionRegistry` 单 broker 单向序列 `sequence`、`WsBroadcastService` 按提交后事件广播 `/topic/events`；9 类事件已有契约。
- `iot-app-boot`：`SmartEnvHubApplication`、`application.yml`、`JdbcConfig`、`HealthController`。
- 单元测试：`iot-app-mqtt/src/test/java/.../SchemaValidationServiceTest.java`（合法 command_result 通过；错误 component 被 NetworkNT 报告）。测试命令：`mvn -q test`（在 `backend_code`）。

### 3.1 本轮发现并修复的缺陷

1. **可用性 watchdog 污染 `lastSeenAt`（已修复）**：`DeviceActivityService.applyAvailability` 曾在 `offline` 扫描时把 `last_seen_at` 设为当前时间。这使离线后“最后在线时间”被伪造成检测时间并且重复处理时漂移。修复为 `SET availability=?, availability_changed_at=CASE WHEN ? THEN ? ELSE availability_changed_at END, updated_at=now()`，`last_seen_at`/`updated_at` 不再由 watchdog 写；重新打包并重启后，第二轮实测离线时 `lastSeenAtAt=17:08:37.507Z` 保持不变、`availabilityChangedAt=17:10:11.531Z`。参见 [`watchdog_result_fixed.json`](evidence/phase2/watchdog_result_fixed.json)。
2. **启动时 Jackson 序列化 `Instant` 失败（已修复）**：`JacksonConfig` 中自定义 serializer/deserializer 未覆盖 `handledType()`，启动曾报 `Unknown handled type ... Instant`；补 `handledType()` 后健康检查正常。
3. **自定义 `JdbcTemplate` 与 Spring Boot 自动配置冲突（已修复）**：引入 `JdbcConfig` 自定义 `JdbcTemplate` 后 Boot 自动配置退出，`AuthService` 不再有可用 bean；改为继承 `JdbcTemplate` 并补 `newArgPreparedStatementSetter` / `newArgTypePreparedStatementSetter` 对 `Instant`→`Timestamp` 适配（`JdbcConfig`），同时修 `SchemaValidationService` 资源定位（按 classpath `schemas/...` 读入 URI）。这些修复属于正常实现调试，不是放宽测试断言。
4. `DeviceConfigService` 的配置冲突等由真实 REST 调用确认返回 409 `CONFIG_VERSION_CONFLICT` 且不修改版本。

## 4. 实测证据（按测试编号）

以下所有 result JSON 是自动化脚本逐步断言时写出的**原始结果**，已复制到 [`evidence/phase2/`](evidence/phase2/)；脚本自身在临时目录，含本地凭据，未纳入仓库。测试时间 2026-12-22 01:13–01:16（Asia/Shanghai）前后。括号里是 JSON 中的 `pass` 布尔。

### 4.1 认证、负向校验与入站模型 — 23/23

档案：[`negcheck_result.json`](evidence/phase2/negcheck_result.json)

- T-REST-01/02：错密码 → HTTP 401 `AUTH_INVALID_CREDENTIALS`；正确登录 → `accessToken/tokenType/expiresAt/user`；无 token → 401 `AUTH_TOKEN_MISSING`；伪造 token → 401 `AUTH_TOKEN_INVALID`；带有效 token → 受保护接口 200。
- T-CMD-03/04：离线设备建命令 → HTTP 409 `DEVICE_OFFLINE` 且**不插命令行**；非法参数 → 422 `COMMAND_PARAMS_INVALID`；未知能力 → 404 `CAPABILITY_NOT_FOUND`；未知设备 → 404 `DEVICE_NOT_FOUND`；带 server-owned 额外字段 → 400 `VALIDATION_ERROR`（与 REST_API 的“未知字段 400”一致）；未知命令 → 404 `COMMAND_NOT_FOUND`。
- T-MQTT-05/07：错误 schema 被丢弃且不留 `iot_mqtt_message` 行；未知设备被丢弃且不留 ledger 行。`state` 信封错误也会被 Schema 拒绝（有单测/首轮探针日志）。
- T-STATE-04：合法完整 state 快照接收；更旧 `timestamp` 快照**不覆盖**当前投影、不新增 history，但合法入站仍在 ledger 留痕。
- T-TEL-02/03：有效遥测入 2 行（新 messageId）；重复 messageId 无额外副作用；含一个 `valid=false` 无效 reading 的遥测只存有效 metric（`temperature=23.3`），invalid 不写值、不写入 latest；遥测处理不修改 state 投影。

### 4.2 命令正常闭环 + 观察面 — 43/43 REST + WS 探针

档案：[`restcheck_result.json`](evidence/phase2/restcheck_result.json)

- T-MQTT-01 / 入站：真实 Paho 模拟设备以 `device-esp32-main` 发布 `availability`、`state`、`telemetry/environment`、`event` 后被接受；`iot_mqtt_message`、投影、遥测 latest 与原始表均更新。WS 收到 `telemetry.reading`（envelope 中带 `sequence`）。
- T-CMD-01 + T-MQTT-02：REST `POST /api/v1/devices/esp32-main/commands` 返回 202 + Location；模拟设备先在 `.../command/ack` 发 `accepted=true, stage=received`，再发 `stage=executing`，再发 `.../command/result` success=true；查询状态 `CREATED→PUBLISHED→RECEIVED→EXECUTING→SUCCEEDED`，`ackedAt`/`executingAt`/`finishedAt` 均存在。**`state.fan.power=true` 不是 result.state 写入的，而是随后设备发完整 `state` 快照后才为 true**。真实 MQTT 模拟器探针的 commandId 见 `restcheck_result.json`（仅审计，不是固定值）。
- T-CMD-13：result 自带 `reported_state` 只存 `iot_command_result`，不改 `iot_device_state`；随后 state 消息单独更新。
- T-STATE-03：state 投影只由 `:state` 消息修改；遥测不改 state。
- T-CONFIG-01：`PUT /api/v1/devices/esp32-main/config` 带 `expectedVersion:1` → configVersion=2；outbox 中 config 行进入 SENT；模拟设备收到 MQTT `config` 信封（messageId 与 outbox 一致）；设备发布 `config_applied`（correlationId=config messageId，version=2, success=true）后，`appliedVersion` 由 1 → 2；WS 收到 config.status。`expectedVersion` 缺失/未知字段/值越界 → 400；过期 version → 409 `CONFIG_VERSION_CONFLICT` 不涨版本；同值再次 PUT no-op 不涨版本。
- T-REST-04/05/06：清单、`/auth/me`（admin）、7 能力 seeded 且 fan.setPower 参数 schema 正确、config DTO 字段、遥测 latest 5 个 metric、history raw 返回 6 个按时间升序点、1m `avg/min/max/count`、1h 聚合、未知 metric/interval/窗口超限/from 解析错均 400、events 分页元数据 `{page,size,total,totalPages}` 与 `eventType`/`severity` 过滤、空页 totalPages=0、page=0/size=101 400、commands 时间倒序与 timeline 字段、`status=SUCCEEDED` 过滤。
- 健康检查 envelope 包含 `requestId`、`timestamp`；未知路由 404 `ENDPOINT_NOT_FOUND`；未知设备 404 `DEVICE_NOT_FOUND`。`/api/v1/health` 匿名可得。注意本次文档到实现采用 `accessToken` 字段名与 ISO UTC 毫秒时间。

### 4.3 命令异常、终态、乱序 — 27/27

档案：[`cmdpaths_result.json`](evidence/phase2/cmdpaths_result.json)

- T-CMD-05：ACK `accepted=false` → 状态 `FAILED`，error code 取 ACK 的 `COMMAND_EXECUTION_FAILED` / reason，无 result row，`ackedAt=finishedAt`；随后到达的迟到 success result 记 `late=true`，**不把终态 FAILED 改回**。
- T-CMD-06：`success=false` result → `FAILED`，`iot_command_result.success=false, late=false`，不改 state；终态后迟到 ACK 不变。
- T-CMD-07/08：timeoutMs=1000 的命令在无 ACK/result 时约到期点变为 `TIMEOUT / COMMAND_TIMEOUT`，`finishedAt` 有值；迟到 result `late=true` 且 state 不变。
- T-CMD-11：result 先于 ACK 到达 → 允许 `PUBLISHED→SUCCEEDED`，`ackedAt=null`（时间线如实）；之后迟到 ACK 不降级。
- T-CMD-12：ACK `stage=executing` → `EXECUTING`（ackedAt=executingAt），更旧的 `stage=received` ACK 不降级；随后 success result → `SUCCEEDED`。
- T-CMD-10：同 messageId 重复 ACK 只一处 ledger；组件不匹配的 result 被忽略（状态保持 RECEIVED），之后匹配的 result 推进成功。
- T-CMD-09：见 §4.4 watchdog 实测。

### 4.4 离线 watchdog（真实 90 s 阈值）— 修复后 PASS

档案：[`watchdog_result_fixed.json`](evidence/phase2/watchdog_result_fixed.json)

- 第一轮（修复前）到点后命令 `FAILED / COMMAND_DEVICE_OFFLINE`，但暴露 `lastSeenAt` 被写成离线时刻；已修复并重新打包重启（见 §3.1）。
- 第二轮（修复后，2026-12-22 01:08–01:10）：
  - 设备 `availability online` at 17:08:37.507Z（本地 01:08:37），`lastSeenAt=updatedAt=availabilityChangedAt=17:08:37.507Z`。
  - `POST commands`（fan.setPower value=true，timeoutMs=120000）→ `CREATED→PUBLISHED`；模拟设备之后不再发任何入站。
  - 到 90 s 阈值后（17:10:11.531Z）availability 变 `OFFLINE`，`availabilityChangedAt=17:10:11.531Z`，**`lastSeenAtAt=17:08:37.507Z` 不变**（文档要求）。
  - 命令由非终态 `PUBLISHED` → `FAILED`，`errorCode=COMMAND_DEVICE_OFFLINE`、`finishedAt=17:10:11.547Z`，result 仍为 null，未伪造 result。固定结果文件中 `final.status=FAILED`、`final.availability` 见该 JSON。
- 说明：第一轮尝试时模拟 WS 客户端未回复 STOMP 心跳，约 38 s 后收到服务端 `ERROR INTERNAL_ERROR`；该轮重新用 `heart-beat:0,0` 的独立订阅验证，使 STOMP 连接不因契约外心跳要求干扰 watchdog 探针。STOMP 心跳协商/空闲断连的完整行为本轮未列为后端缺陷；后续客户端接入需按其 STOMP 心跳应答约定实现。

### 4.5 WebSocket 基本链路

- `python websocket-client` 原生 STOMP 帧 CONNECT：`accept-version:1.2`，`Authorization:Bearer <accessToken>`，`heart-beat:0,0`；服务端 CONNECTED；订阅 `/topic/events` 后收到 `MESSAGE` 帧（`subscription:sub-events`，header `message-id`）。
- 已观测事件类型：`telemetry.reading`、`config.status`（`DESIRED_UPDATED` / `APPLIED`）、`device.event`（`config_applied`）、`command.status`（多状态）、`device.availability`、`device.state`。同一 Connection 的 `sequence` 递增连续（如 9→10→11→12）。帧内 `eventId` 在每次事件变化。
- 注意：用 `receipt` header 测试 `SUBSCRIBE` 时服务端未发 RECEIPT（简单 broker 的实现未启用 receipts）。**文档未把 RECEIPT 列为必需验收条件**，本轮只记录为客户端实现注意点，不宣称 receipt 已实现。
- 未验：多个连接并发 sequence 全序（底层单线程广播设计）、连接过期、断线重订阅后的补发（协议本来不承诺补发）。

## 5. 未能覆盖/未验清单

- **真板、Wi-Fi、SNTP、LWT 真实 broker 发现、设备端 MQTT5 连接**：没有连接串口设备；`pio device list` 输出为空。固件只用主机测试/模拟校验。
- **T-HW-01…T-HW-15 / T-GPIO**：全部未测；Q-01 B3→GPIO12 与 BOM GPIO14 的冲突仍未裁决，GPIO12/14 都不初始化为按键；未上电观察 GPIO26 上电瞬态（固件只是先置 LOW，硬件下拉有原理图依据）。
- **MQTT 配额/重连/断电、Broker 挂掉时 REST 建命令（T-MQTT-08/09）**：未做故障注入；outbox 重试/退避（T-DB-07）仅走通首轮成功路径，未验失败后重启恢复。
- **保留策略真实 30 天/31 天推进（T-TEL-06/T-DB-13）**：只确认 DDL/扩展/job 存在，未做 31 天时间跳变。
- **自动化规则引擎、告警持久化**：不在本垂直切片；未实现/未验（后续 Phase）。
- **REST 全量鉴权矩阵**（USER 与 ADMIN 角色限制、禁用用户即时失效等）：本轮以管理员登录为主，只验证了无 token/伪造 token；未建 USER 账号做全量角色测试。注册被有意禁用。
- **TLS、公网、Cloud MQTT**：未配置、未验；本地明文 1883 仅限开发。
- **Android/mobile、Desktop**：无代码改动（不在 Phase 2 第一垂直切片范围）。
- **T-DOC-* 文档交叉检查**：更新本页后需重新执行链接检查与检索；旧审计与设计文档快照不会自动代表 01:32 的实现状态。

## 6. ESP32 固件 — 编译与主机测试通过，真机未验

固件源码、构建与烧录说明、协议范围和风险见 [hardware_code/README.md](https://github.com/yulutianchangjun/SmartHomeHub-hardware/blob/main/README.md)。子任务已完成写入；根代理随后在 2026-12-22 01:30 独立复跑了下列命令。

| 检查 | 实际结果 | 证据 |
|---|---|---|
| ESP32 目标交叉编译 | `pio run -e esp32dev` **SUCCESS**，退出码 0；子任务首次 61.52 s，根代理复跑 20.18 s（增量）。RAM 59,892 / 327,680 B（18.3%），Flash 578,266 / 1,310,720 B（44.1%）；`firmware.bin` 587,344 B、`firmware.factory.bin` 652,880 B | [firmware_build-log.txt](evidence/phase2/firmware_build-log.txt) |
| 主机协议/命令处理单测 | `pio test -e host` **15/15 PASSED**，退出码 0；子任务首次 16.25 s，根代理复跑 3.25 s | [firmware_host-test-log.txt](evidence/phase2/firmware_host-test-log.txt) |
| 生成载荷 schema 校验 | `python scripts/validate_outputs.py` → 16 条生成 payload 通过 `docs/protocol/schemas` 的 5 份协议：availability=2、command_ack=6、command_result=4、event=2、state=2 | [firmware_validate-outputs-log.txt](evidence/phase2/firmware_validate-outputs-log.txt) |
| 真板烧录 / 串口 / 实际动作 | ⛔ **未验**：`pio device list` 为空，无串口设备；未执行 upload、没有串口启动日志、没有真实 WiFi/SNTP/broker/继电器/风扇验证 | — |

实际工具链：PlatformIO Core 6.2.1；固定 pioarduino `55.03.313`（Arduino-ESP32 `3.3.13`）；ArduinoJson `7.4.3`。由于固定版本的 esp-mqtt 构建没有 MQTT5 能力，固件采用随仓库携带的 **wolfMQTT 2.2.0**（`WOLFMQTT_V5`，GPL-3.0-or-later，许可证与源码在 `hardware_code/lib/wolfMQTT/`）。这是对 MQTT5 约束的实现选择，不表示真实 broker 互联已验证。

已实现路径（仅源码/主机测试/交叉编译证据）：上电先把 GPIO25/26 置 LOW，**完全不初始化未确认的 GPIO12/14**；只开放 `fan.setPower` 驱动 GPIO26，其它组件只有安全默认状态。WiFi → SNTP 同步完成且年份 ≥2000 → 才 MQTT CONNECT（MQTT5、clean session、session expiry 0、keepalive 30 s、每次 CONNECT 新 messageId 的 QoS1 retained LWT）。连接后订阅 command/config/automation，依次发送 retained availability(online)、完整 retained state、首次 device_boot、30 s heartbeat。合法 `fan.setPower` 的流程是 ACK(received，accepted=true) → 写 GPIO26 → `command_result` success → 完整 retained state（即使值未变）。非法/过期命令回 accepted=false ACK；最近 32 条 messageId 去重，成功重放不重复写 GPIO；ACK 发布失败清待执行项。`command_result` 按 schema 输出 `data.state={power:...}`。

**未验与已知限制**：没有真机，无法给出 T-CMD/T-MQTT/T-GPIO/T-HW 的实物通过结论；`src/main.cpp` 只经过交叉编译，未由 host 单测覆盖。未实测 WiFi/SNTP/真实 broker CONNECT 属性、QoS1 PUBACK、retained/LWT 实际下发、断线重连退避或长时间稳定性。wolfMQTT 的 MQTT5 属性编码/自动 keepalive 只做源码核对，未做 broker 环回集成。只支持明文 `mqtt://` TCP，无 TLS。去重缓存与风扇状态不持久化（重启蒙 fan off，也不识别重启前的重复 commandId）；result/state 发布中断时不能保证后端一定收到（重连后的完整 state 可恢复）；消息队列满丢最旧，不实现 COMMAND_BUSY 回复。真实凭据不入库：需复制 `include/secrets.example.h` 到被忽略的 `include/secrets.h` 或用构建环境变量注入。因此本页对整体 Phase 2 的结论仍是：**软件垂直切片通过，真机验收未通过/阻塞**。
