# 分阶段开发计划与质量门禁（V1.0）

> 依据：[init_project_doc.md](../init_project_doc.md) §16–§18、[SYSTEM_ARCHITECTURE.md](../architecture/SYSTEM_ARCHITECTURE.md)、[OPEN_QUESTIONS.md](OPEN_QUESTIONS.md)。
> **执行状态更新（2026-12-22 13:05）：Phase 0、Phase 1 已交付；用户已确认并推进了 Phase 2 第一垂直切片与 Phase 3 环境遥测的软件部分。Phase 2 的 `fan.setPower` 后端软件验证与模拟设备闭环通过，ESP32 固件通过 PlatformIO 交叉编译、15/15 主机测试和载荷 schema 校验；Phase 3 的环境遥测、历史聚合与 30 天保留通过真实数据库+MQTT 模拟设备 30/30 检查，固件通过 `esp32dev` 编译、30/30 host 测试与 21 条载荷 schema 校验。** 两个阶段仍无真机烧录/串口/实板动作或传感器读数证据，真机验收项未完成。实际实现、验证证据与未验边界见 [PHASE2_VERIFICATION.md](PHASE2_VERIFICATION.md) 与 [PHASE3_VERIFICATION.md](PHASE3_VERIFICATION.md)。下方 §2 的“未开始”、§4 的“下一阶段，未开始”及“等待确认”等句子保留为 Phase 1 计划时点的快照，不表示当前状态；本计划的阶段门禁原文仍然适用。

> **执行状态更新（2026-12-22 14:00）：Phase 4 自动化软件范围已交付**：后端规则 CRUD/校验、DEVICE 快照 outbox/版本、BACKEND 评估（迟滞/冷却/优先级）与操作日志已在真实本地 TimescaleDB/EMQX 上用模拟设备通过 59/59 + 26/26 自动检查和 19 个单测；固件自动化逻辑通过 45/45 host 测试、ESP32 编译与 26 条载荷 schema 校验。**没有真机烧录、串口、NVS 掉电或真实传感器触发证据**；真机验收项未完成。实际实现与未验边界见 [PHASE4_VERIFICATION.md](PHASE4_VERIFICATION.md)。下方 §6 及 TEST_PLAN §6.4 中与最终 v1.0 schema 不一致的早期草案字段（多条件、time window、maxTriggeredPerMinute、60 条上限等）为计划时点文字，按 v1.0 AUTOMATION_PROTOCOL/schema 实现。

> **执行状态更新（2026-12-22 19:10）：Phase 5 Flutter 移动端软件范围已完成可做验证**：`mobile_code` 建立 Flutter Android 工程，登录/安全会话、设备总览、环境实时/历史、控制、自动化规则与日志、设置及 ADMIN 操作日志均已实现；`flutter analyze --no-pub` 无 issue，`flutter test --no-pub` **26/26** 通过，`flutter build apk --debug --no-pub` 成功产出 174,727,489 B 的 `app-debug.apk`。**没有 Android 真机/模拟器，也没有真实后端/Broker 的 UI 端到端**，真机、无障碍实屏与 TEST_PLAN T-WS-09…12 全量未当作已通过；实际证据、构建排障与未验边界见 [PHASE5_VERIFICATION.md](PHASE5_VERIFICATION.md)。下方 §7 保留为计划原文；`desktop_code` / Phase 6 仍未开始。

> **执行状态更新（2026-12-22 20:25）：Phase 6 Tauri 桌面端软件范围已完成可做验证**：`desktop_code` 建立 Tauri 2 + Rust + Vue 3 + TypeScript + Pinia + Naive UI + ECharts 工程，登录/DPAPI 会话存储、运行总览、环境/历史、设备控制、自动化规则/编辑/日志、设置及 ADMIN 操作日志均已实现；`pnpm typecheck`、**50/50** Vitest、**2/2** Rust 单测、`pnpm build` 与 `pnpm exec tauri build --no-bundle` 通过，release `app.exe` 可启动窗口（仅烟测）。**没有启动真实后端/EMQX 做 UI 端到端，没有人工点击实屏验收；MSI/NSIS 安装包未产出（WiX 下载阻塞）**，不能把 TEST_PLAN 的 T-WS-09…12 或 T-UI/T-DESK 全量当作通过；证据、排障与未验边界见 [PHASE6_VERIFICATION.md](PHASE6_VERIFICATION.md)。下方 §8 保留为计划原文。

## 1. 推进原则（硬约束）

- 严格按阶段增量开发，**不一次性生成整个项目/大量空壳模块**；每个阶段可独立构建、测试并修复，完成后输出变更清单、测试结果、遗留问题。
- 先打通一个**端到端最小垂直闭环**（Phase 2 先用 `esp32-main` 的 `fan.setPower`），再扩展到其余组件、传感器与自动化；不先铺 UI 和无人使用的模块。
- **文档、协议 schema、代码同步**：改动业务字段/端点先改文档与 schema 并升版本，再改代码。不得在代码硬编码大量协议字符串替代统一常量定义。
- 后端是业务中心；Flutter/Desktop 只调后端 REST/WebSocket，绝不直接控 GPIO 或连 Broker 控制；MQTT PUBACK ≠ 设备执行成功；QoS1 重复必须幂等；DEVICE 本地自动化不能依赖云端在线。
- 不替换技术栈、不改未确认 GPIO、不引入 Redis/Kafka/微服务集群等无必要设施，不提交密钥，不安装环境（见 [DEVELOPMENT_ENVIRONMENT.md](DEVELOPMENT_ENVIRONMENT.md)）。
- 每个阶段有清晰**退出条件（Exit Gate）**；未通过就记录阻塞和修复，不以“主要功能跑通”跳过失败项。

## 2. 当前已完成基线与不可混淆的事实

| 阶段 | 状态 | 产物 / 事实 |
| --- | --- | --- |
| Phase 0 审计 | **完成** | [PROJECT_AUDIT.md](../PROJECT_AUDIT.md)：五目录仅 `docs` 有 5 个原始文件（任务书/环境约束/BOM/原理图/3D），四个代码仓 `main` 均无提交、无源码；无现有实现可复用；工具链实查，Docker daemon 未运行 |
| Phase 1 架构协议 | **文档完成，待用户确认** | 协议/架构/领域/数据库/API/元器件/GPIO/环境/计划/测试文档 + 10 个 JSON Schema + 25 个 examples + `schema.sql`/`seed.sql`；`schema.sql` 经 sqlglot 解析及 PGlite 标准 DDL/种子检查；**未真实 PG16/TimescaleDB、未实板、未写业务代码** |
| Phase 2–7 | **未开始** | 等确认后按本计划推进；不得声称已完成任何最小闭环 |

尚未关闭的决策见 [OPEN_QUESTIONS.md](OPEN_QUESTIONS.md)：Q-01（B3 GPIO）、Q-02（display/buzzer 远程）、Q-03（是否 PWM）、Q-04（mode 语义）、Q-05（按键默认）、Q-06（认证/初始管理员）、Q-07（Docker/EMQX Cloud）、Q-08（默认参数）、Q-09（LD2410 UART）、Q-10（保留/聚合）、Q-11（多设备范围）、Q-12（后端包名/模块）、Q-13（独立告警）、Q-14（重启不保持输出）。

> 若用户没有逐条作答而只说“按建议继续”：执行者仍须在阶段开工记录里写清采用了哪些建议、对应哪些 Q‑id，并把阻塞项保留为未验证；不得把等待确认误解为已确认。

## 3. 阶段甘特/依赖总览

```mermaid
flowchart TD
  P0["Phase 0 审计 ✅"] --> P1["Phase 1 架构与协议 ✅(待确认)"]
  P1 --> G{"用户确认 / 必需信息"}
  G --> P2["Phase 2 ESP32↔Spring Boot 通信闭环（先风扇）"]
  P2 --> P2B["Phase 2B 其余已定命令逐个接入"]
  P2B --> P3["Phase 3 环境监测（4 传感器→telemetry→历史）"]
  P3 --> P4["Phase 4 数据库与自动化（后端规则 + DEVICE 本地规则）"]
  P4 --> P5["Phase 5 Flutter 移动端"]
  P4 --> P6["Phase 6 Tauri 桌面端"]
  P5 --> P7["Phase 7 系统联调与验收"]
  P6 --> P7
  P2 -. "失败/阻塞回退" .-> PRE["预检/决策更新"]
```

- Phase 3 可在 Phase 2 命令闭环通过后启动，与已定的 Phase 2B 命令扩展可在资源允许时并行，但**同一协议/数据库变更须单一负责人合并**，不可同时改 schema 冲突。
- Phase 5 与 Phase 6 可并行（共用 REST/WS 契约），但都不得早于 Phase 2 端到端闭环；自动化界面不得早于对应 Phase 4 接口可测。

## 4. Phase 2：ESP32 与 Spring Boot 通信闭环（下一阶段，未开始）

### 4.1 入口前置（Gate 0）

1. 用户确认 Phase 0/1 报告与要采用的 Q 建议；特别确认 Q-07 Docker/EMQX、Q-06 认证/初始管理员、Q-08 默认参数。
2. 让 Docker daemon 可用；按环境文档在项目根创建 Compose（当前没有）并验证 PostgreSQL/TimescaleDB 健康。**不能仅用 PGlite 当“数据库已完成”**。
3. PlatformIO 能列串口/编译目标；Q-01 未实测前不启用 B3；风扇闭环不依赖 B3；`GPIO26` 是唯一风扇输出。
4. 新建最小代码骨架前确认代码仓归属（四目录当前只有 `.git`、无提交）；不得删除/重建已有工程。只创建第一个垂直切片用得到的模块。

### 4.2 工作包（按顺序）；首先风扇

| 工作包 | 内容 | 产出（最小） | 完成判据 |
| --- | --- | --- | --- |
| P2-01 基础设施 | Compose + `.env.example` + 真实 DB 验证；`schema.sql`/`seed.sql` 实际导入（记录版本/表） | `docker-compose.yml` 等 + 验证记录；更新环境/审计“已验证”段 | DB 实际健康；seed 后 1 台 `esp32-main` 且 7 个 capability 存在；不提交 `.env` |
| P2-02 后端基础 | Maven 父工程 + 只建必要模块（建议名/组按 Q-12）；Spring Boot 3/Java17 配置、JWT 安全登录（Q-06 方案）、统一错误响应/日志/traceId | 能启动的最小 backend；健康检查；登录（不开放注册） | 编译+单测通过；匿名受保护 API 得 401/403；无硬编码密钥 |
| P2-03 MQTT 入站/模型 | 连接 EMQX（环境变量）、订阅 `smarthome/v1/devices/+/command/ack`、`.../command/result`、`.../state`、`.../telemetry/environment`、`.../event`、`.../availability`（精确后缀，不使用 `#`）、QoS1、envelope 校验、`iot_mqtt_message` 去重、分发处理器 | mqtt 接入 + schema 校验 + 入站记录（幂等） | 重复同一 messageId 一次处理；错误类型不崩溃；日志可定位 |
| P2-04 设备状态机 | `availability` online/LWT/offline watchdog；`state` 快照仅来自 state 消息；状态历史；WS 广播（可先最小 WS） | device 状态查看 REST/WS + DB 投影 | ACK/result/telemetry 不覆盖 state；LWT/心跳/3×heartbeat 离线路径单测通过 |
| P2-05 固件最小闭环（风扇） | PlatformIO 工程；WiFi 连接、MQTT 5.0/QoS1、遗嘱、SNTP 成功才上线、订阅命令；严格按 [COMMAND_SPECIFICATION.md](../protocol/COMMAND_SPECIFICATION.md) 解析 `fan.setPower`；安全初始化 GPIO26 LOW/GPIO25 LOW；ACK→执行→result→state | `hardware_code` ESP32 固件 + 串口日志 | 真机：能收到 fan 命令，高电平风扇转/LOW 停；一命令一 result；状态无漂移；断网/重启不误转（以实际测试记录） |
| P2-06 后端命令闭环 | JWT REST 创建命令（202）、持久状态机、MQTT 发布（`COMMAND_PUBLISH_FAILED` 处理）、ACK/result 入站、超时/离线扫描、幂等、WS `command.status`，状态查询 | 可用的风扇下发 API + 命令历史/当前状态 | 集成：HTTP 202→PUBLISHED→RECEIVED→SUCCEEDED（真实 broker+设备）；result 后 state.fan.power 与 command 一致但独立；ACK/结果迟到/重复/超时分支测试通过 |
| P2-07 观测与测试 | 结构化日志；后端单测/集成（Mock MQTT 或 Testcontainers 可选）；真机端到端证据；权限测试 | 测试报告（命令 id、时间线、结果、失败重现） | [TEST_PLAN.md](TEST_PLAN.md) 的 T-CMD/T-MQTT/T-GPIO/T-AUTH 关键项有证据；写入 [PROJECT_AUDIT.md](../PROJECT_AUDIT.md) 已验边界 |

**风扇闭环验收的“完成”必须同时有**：真实硬件动作、设备发出 `command_result`、后端命令状态与 `state` 一致（字段级）、Power outage/重复/超时行为通过、无未解释 P0/P1 缺陷。

### 4.3 随后在 Phase 2 扩展其余元件（同一闭环套路）

1. `ambient_light.*`（WS2812B 一颗；验证 color/brightness 公式与逻辑字段独立）→ 有功功率/实际通道可目视或拍照记录（不声称能回读）。
2. `buzzer.setPower`（仅在 Q-02 确认允许远程时；true 持续响、命令安全关断/超时恢复行为按状态文档）。
3. `display.setPower`（仅 Q-02 允许时；SSD1306 逻辑显示开/关，VCC 不断电）。
4. `device.setMode` + B1 本地切换（按 Q-04/Q-05）；B3 在 Q-01 裁决并实测前不实现；B2 UP 的 manual 亮度调整按确认实现。

每个元件独立小 PR：补能力测试、硬件命令执行器、界面/文档同步；不得用一次性大重写塞满所有元件。

## 5. Phase 3：环境监测

| 工作包 | 内容 | 验收 |
| --- | --- | --- |
| P3-01 传感器驱动 | I²C 扫描确认地址；AHT20 温湿度、BMP280 气压（只用气压指标，温度不冒充）、GY-302 照度、LD2410 OUT presence（仅 GPIO27，不启用 UART） | 真机各传感器读到有效值；故障时发 `telemetry` valid=false 对应 metric 形状，不臆造数值 |
| P3-02 遥测链路 | 按 [telemetry.schema.json](../protocol/schemas/telemetry.schema.json) 生成 5s（可配置）遥测、SNTP 校时；后端校验+按 `(deviceId,messageId)` 去重落金丝雀 | 真实 telemetry 落 `iot_telemetry`/模板；无效 reading 只存原始 envelope 审计不写有效测量；重复不重复计数 |
| P3-03 查询与展示数据 | 历史查询 REST（时间范围/指标/1m 1h 即时聚合）、最新值（`latest_telemetry`）；REST 文档字段对齐 | 时间窗、空数据、跨设备越权、最大窗口限制测试通过；时区/ISO-8601 UTC 正确 |
| P3-04 保留与运维 | 真实 TimescaleDB hypertable/retention 配置，验证 chunk/retention 作业；无效原始数据 30 天保留策略 | 在真实 PG16+TimescaleDB 检查 `timescaledb_information`；审计写入“已验证” |

Phase 3 完成后，UI 只通过 REST/WS 消费环境数据；后端新增测量指标若需要 schema 新字段须升协议版本（v1.1+），不在代码偷偷扩字段。

## 6. Phase 4：数据库与自动化（后端规则 + 设备本地规则）

> **v1.0 实现口径（2026-12-22 时点注记）**：本节第 2 项中的「最多 6 条件、mode 白名单、`maxTriggeredPerMinute`、共 60 条上限、调度」是 Phase 1 计划初稿。最终 v1.0 [AUTOMATION_PROTOCOL.md](../protocol/AUTOMATION_PROTOCOL.md) 与 JSON Schema 为**单 trigger + 单 condition、同 device+engine 最多 16 条 enabled、无 schedule**；本轮按最终 v1.0 契约实现，实测见 [PHASE4_VERIFICATION.md](PHASE4_VERIFICATION.md)。

1. **数据库完整落地**：把已设计的 17 张表在真实实例验证；补全种子默认 capability；state 历史/自动化日志/操作日志有写读；不得破坏已积累有效数据（迁移要有序）。
2. **BACKEND 引擎**：规则 CRUD（[REST_API.md](../api/REST_API.md) 与 [AUTOMATION_PROTOCOL.md](../protocol/AUTOMATION_PROTOCOL.md)）、`isValidRule` 校验（metric 枚举、阈值范围、最多 6 条件、mode 白名单、`trigger` 唯一、v1.0 不支持 schedule）、调度/评估（`automation_runtime`、`telemetry_recorded` 事件）、priority（小=高）、`maxTriggeredPerMinute` 受控、共 60 条上限、只计量已创建的命令结果。
3. **出站可靠性**：`iot_mqtt_outbox` 事务内入队 + 发布确认/重试/超时/ACK/失败回执；config/automation 命令的 messageId 固定、超时 `expiresAt` 语义、apply 结果事件；命令状态机与 outbox 不混为“MQTT PUBACK=成功”。
4. **DEVICE 本地引擎**：ESP32 接收并持久化 `automation` 快照及配置（NVS 仅配置/规则），上报 `automation_applied`；自动评估只在 automatic mode，遥测边沿触发；进入模式按当前有效测量重新评估；不撤销 prior actions；BACKEND 引擎服务器端无论 mode 都按 enabled 工作。
5. **配置与保留**：配置版本更新、设备 applied 确认、遥测周期可调、有效遥测 30 天/无效原始数据保留、日志查询分页；操作日志记录写操作主体。
6. **验收**：用一个最简规则（如照度<50 开灯）端到端验证 BACKEND 规则与 DEVICE 规则各一条；以及“断网后本地自动化仍执行”“duplicate telemetry triggers once”“fault sensor value not trigger”的测试。

## 7. Phase 5：Flutter 移动端

- 技术：Flutter 3.47.6/Dart 3.13.5 + Riverpod + Material 3；使用 [REST_API.md](../api/REST_API.md) 与 [WEBSOCKET_PROTOCOL.md](../api/WEBSOCKET_PROTOCOL.md)，不直接连 MQTT/GPIO。
- 增量顺序：登录/会话安全存储（不存明文）、设备概览与在线状态、环境实时/历史、远程控制（命令后显示 pending→结果，不把 HTTP 202 当成功）、WS 重连/快照补齐、自动化规则管理（若 Q 允许）、错误/空态/离线态。
- 验收：android/Windows 可运行目标至少一个按实际环境验证；`flutter analyze` + widget/unit 测试；WS 断线恢复、过期 token 登出；不写死 IP/密钥；视觉遵循 Material 3（暗/亮可读）。
- 权限：ADMIN 看操作日志/用户管理，USER 仅业务（若 Q-06 确认）；不把 JWT 输出到日志。

## 8. Phase 6：Desktop（Tauri + Rust + Vue 3 + TypeScript + Pinia + Naive UI + ECharts）

- 增量顺序：Tauri 壳与环境验证（Rust/WebView2/Node 实际兼容）、登录/权限、设备管理/能力、实时状态与控制、环境历史图表（ECharts）、自动化管理与日志、系统配置/操作日志。
- 验收：`pnpm` lock + `cargo test`/Tauri build 在目标平台通过（若工具链不满足先记录阻塞，不凭空声称）；路由权限与 API 约束一致；图表重采样/时区正确；大历史查询不冻结 UI；不重复实现业务流程在后端之外。
- Desktop 和 Flutter 共享同一 OpenAPI/WS 约定；若字段/接口变化必须两者一起更新。

## 9. Phase 7：系统联调与验收

按 [TEST_PLAN.md](TEST_PLAN.md) 执行完整系统级清单并出报告。至少覆盖任务书要求：正常通信、设备离线、Broker 断线、后端重启、重复命令、命令超时、数据持久化、客户端断线、自动化执行、权限隔离。还要包括：Schema 兼容/版本、untrusted input、时钟/时区、迁移回滚、资源限制、断电/上电安全（风扇不误转）、真实数据库/真实硬件验证记录和未完成项清单。

验收门槛：P0/P1 缺陷清零；所有非阻塞测试通过或有用户接受的已知限制；无密钥入库；文档与代码/部署版本一致；有可复现的演示脚本（启动→状态→控制→遥测→自动化→查询/WS）。

## 10. 工作分解与并行/合并规则

- 角色化包：基础设施（Compose/DB）、后端域（device/mqtt/command/telemetry/automation/websocket）、固件（hardware）、Flutter、Desktop、校准/测试。每包独立分支/变更，通过接口契约汇合；**禁止多人同时编辑同一协议/DB DDL 文件**。
- 顺序：P2 基础设施 → P2 后端骨架+MQTT → P2 固件风扇 → P2 后端闭环 → P2B 其余命令 → P3 传感器 → P4 自动化 → P5/P6 → P7。
- 每个 PR 要求：变更清单、关联文档/契约版本、测试命令及结果、遗留问题；不夹带无关重构。
- 代码仓落点：`backend_code/`（Spring/Maven）、`hardware_code/`（PlatformIO）、`mobile_code/`（Flutter）、`desktop_code/`（Tauri）。`docs/` 为文档仓；跨目录用相对路径/绝对明确位置，不用在代码里引用临时目录。

## 11. 风险与应对

| 风险 | 影响 | 应对 / 触发条件 |
| --- | --- | --- |
| Docker daemon 未运行 / 无 EMQX Cloud 凭据（C-12/Q-07） | 无法真实集成 DB/Broker | Phase 2 前处理；先本地 Compose 测试，上云需用户提供 TLS/凭据；无凭据不假称已云联调 |
| GPIO12/B3 冲突 + strapping（C-01/Q-01） | 按键不能用/启动异常 | 不先写 B3；万用表实测后选 A/B；上电测试是 Gate |
| 只读 OUT，无 UART presence 细节（C-02/Q-09） | 只能 binary presence | v1.0 仅布尔；后续要距离先改接线/协议升版 |
| BOM 与原理图不一致（C-05 等） | 误定能力/引脚 | [HARDWARE_COMPONENTS.md](../hardware/HARDWARE_COMPONENTS.md)、[GPIO_MAPPING.md](../hardware/GPIO_MAPPING.md) 的冲突表为源；实板验证优先 |
| 无真实 DB 验证 / Timescale 语句 | SQL 可能在实际 PG 失败/超期 | Phase 2 Gate 必须用 TimescaleDB 真容器复跑 schema/seed 并记录；PGlite 仅前期解析 |
| 时序库要求 `recorded_at` 分区（JSON envelope 只认 timestamp 的映射） | 时间/保留策略错误 | 以 [DATABASE_DESIGN.md](../database/DATABASE_DESIGN.md)、schema.sql 为准；写集成测试跨 chunk/保留 |
| Node 25/Rust 1.99/Flutter 3.47 组合未验证 | 构建设备失败 | 阶段开始做环境体检；不兼容按约束装到 `E:\DevTools` 并固定版本；不擅改已有 |
| MQTT 5.0 客户端库/Spring Integration 支持有限 | 仅 3.1.1 或协议不符 | Phase 2 先做兼容性 spike，确认库版本/特性；不得默默降级协议 |
| 自动化边界复杂（BACKEND vs DEVICE、版本、重试） | 重复执行/漏执行 | 按 [AUTOMATION_PROTOCOL.md](../protocol/AUTOMATION_PROTOCOL.md) 的版本/outbox/幂等契约实现；先最小闭环单测再集成 |
| 范围膨胀（PWM、定时规则、独立告警） | 工期/质量 | 未列入 v1.0 能力的一律不做，先提问收录 |

## 12. 每阶段完成的 Definition of Done / 汇报模板

- [ ] 该阶段范围矩阵全部实现，无伪造“已验”；没有跳阶段/搭空壳。
- [ ] 编译/静态检查通过；新代码有必要的接口注释；不对 `@SuppressWarnings` 之类静默问题。
- [ ] 单测/集成/硬件测试有命令和结果；P0/P1 缺陷关闭或明确阻塞。
- [ ] 文档与 schema/常量/端点同步，版本号说明；更新 PROJECT_AUDIT 的“已验事实/未验边界”。
- [ ] 密钥未入 Git；无破坏性数据操作。
- [ ] 输出：变更文件清单、测试结果、遗留问题/下一阶段前置条件。

**下一次进入开发的起点**：用户确认 → 确认 Q-07/Docker 可用 → 执行 P2-01；在写任何 Phase 2 业务代码前再次汇报该阶段计划内的 scope/验收基线。

> **2026-12-23 执行注记（与 §9 完整系统验收区分）**：用户另以《Phase 7启动前工作》追加了一轮前置改造并已实现：MyBatis-Plus 持久层与 yudao 风格目录、设备 SN 与 `iot_user_device` 绑定/访问隔离、固件 SoftAP+串口配网/NVS/接口声明、桌面与移动端 SN 绑定入口、统一 SmartHomeHub 品牌、四个 public 仓库及 v1.0.0 release。该轮成果见 [PHASE7_VERIFICATION.md](PHASE7_VERIFICATION.md) 与 [TEST_PLAN.md](TEST_PLAN.md) §8.2（T-P7-01…06）；**它不代表 §9 的 SYS-01…12 全部系统级验收（尤其真机烧录/断电/故障注入）已经通过**，原 §9 仍保留待后续完整联调执行。

> **2026-12-26 Phase 8 增量注记（不代替 §9）**：用户以《当前问题.md》追加本地面板与离线显示需求并已实现固件部分：B3(GPIO12) 循环进入重置 Wi‑Fi 确认 → 氛围灯亮灭 → 颜色 → 亮度，B1 确认/B2 取消或切换，15 s 超时回主界面；SSD1306 离线显示传感器状态，WS2812B 离线可用；配网门户预填当前配置（密码不回显）；并记录 EMQX 必须映射 `1883:1883` 以及 deviceId 用 `esp32-main` 避免双前缀 ACL 拒绝。验证为 host 93/93、ESP32 编译通过与 schema 校验，**没有真机验收**。详见 [PHASE8_VERIFICATION.md](PHASE8_VERIFICATION.md) 与 [TEST_PLAN.md](TEST_PLAN.md) §8.3（T-P8-01…04）。
