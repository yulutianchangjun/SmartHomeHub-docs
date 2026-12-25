# SmartHomeHub · 智能家居控制系统 · 文档索引

> 版本：v2.1（Phase 0–6 的软件范围已交付；另有 2026-12-22 Spring Security 登录认证修复与连接故障修复；2026-12-23 完成「Phase 7 启动前工作」；2026-12-26 完成 Phase 8 本地面板与 EMQX 局域网排障记录）
> 硬件对象：一块基于 ESP32-WROOM-32 的智能家居开发板（`esp32-main`）
> 业务范围：环境监测、远程控制、设备状态、自动化规则（设备本地 / 后端）、告警记录

## 1. 当前阶段

- **Phase 0（现有项目审计）已完成**，结论见 [PROJECT_AUDIT.md](PROJECT_AUDIT.md)（该报告是 2026-12-21 的时点快照）。
- **Phase 1（架构与协议设计）已完成**，即本索引列出的设计文档、JSON Schema 与数据库 DDL。
- **Phase 2 已获用户确认开始（2026-12-22）**，实际进度、证据与未验边界以 [PHASE2_VERIFICATION.md](development/PHASE2_VERIFICATION.md) 为准；范围与采用的默认见 [PHASE2_KICKOFF.md](development/PHASE2_KICKOFF.md)。当前 `backend_code` 已有 Spring Boot 多模块后端，`hardware_code` 已有 ESP32 固件源码（构建/配置见 [hardware_code/README.md](https://github.com/yulutianchangjun/SmartHomeHub-hardware/blob/main/README.md)）；`mobile_code` 与 `desktop_code` 均已有业务代码（进展见下方 Phase 5 / Phase 6 条目）。
- Phase 2 的第一个垂直切片只做 `fan.setPower`。后端已在真实本地 TimescaleDB/EMQX 上用模拟设备走通；固件已通过 PlatformIO 交叉编译（`pio run -e esp32dev`）、15/15 主机协议测试和 schema 载荷校验。**没有真机烧录、串口、WiFi/SNTP/MQTT 实连或真板风扇动作证据，未确认的 GPIO12/14 不驱动**。其他业务命令、移动端、桌面端尚未开始（自动化规则自 2026-12-22 起进入 Phase 4，见下）；不能把设计文档当作已实现事实。
- **Phase 3 启动前准备（2026-12-22）已完成**：本地基础设施迁到 `E:\DevTools\Docker` 共享 PostgreSQL/TimescaleDB 与 EMQX；后端新增 `local`/`prod` profile，本地默认启用 Swagger UI（Bearer Authorize）与 Druid SQL 监控（`prod` 不注册）；`hardware_code` 按 `xxx.h`/`xxx.cpp` 拆分模块。实际验证与边界见 [PHASE3_PREPARATION.md](development/PHASE3_PREPARATION.md)。
- **Phase 3（环境监测，2026-12-22 获用户确认开始）已完成可做的软件范围**：后端环境遥测入站、校验、去重、最新值、历史查询与 30 天保留链路，已在真实本地 TimescaleDB/EMQX 上用 MQTT5 模拟设备通过 30/30 自动检查；固件增加传感器驱动、遥测/配置运行逻辑，通过 `esp32dev` 编译、30/30 host 测试与 21 条载荷 schema 校验。**没有真机烧录、串口或真实传感器读数证据**；未验边界、证据和 TEST_PLAN 覆盖见 [PHASE3_VERIFICATION.md](development/PHASE3_VERIFICATION.md)。当时移动端/桌面端 UI、自动化规则尚未开始；自动化规则在随后的 Phase 4 实现。
- **Phase 4（自动化规则与设备联动，2026-12-22 获用户确认开始）已完成可做的软件范围**：后端规则 CRUD/校验、DEVICE 快照 outbox/版本、BACKEND 实时评估（迟滞/冷却/优先级）、DEVICE applied/executed 日志与操作日志查询，已在真实本地 TimescaleDB/EMQX 上用 MQTT5 模拟设备通过 59/59 + 26/26 自动检查、后端单测 19/19；固件自动化引擎通过 45/45 host 测试、ESP32 编译与 26 条载荷校验。**没有真机烧录、串口、NVS 掉电、真实传感器触发或实板本地自动化证据**；未验边界与证据见 [PHASE4_VERIFICATION.md](development/PHASE4_VERIFICATION.md)。该阶段结束时移动端/桌面端 UI 仍未开始；移动端随后在 Phase 5 实现。
- **Phase 5（Flutter 移动端，2026-12-22 获用户确认开始）软件范围已实现**：`mobile_code` 已有完整 Flutter Android 工程，含登录/会话安全存储、设备总览、环境实时/历史曲线、远程控制、自动化规则与日志、设置及 ADMIN 操作日志；通过 `flutter analyze`（0 issue）、**26/26** unit/widget 测试和 Android debug APK 构建（174,727,489 B）。**没有 Android 真机或模拟器运行、没有真实后端/WS UI 端到端**；未验边界、证据和复现命令见 [PHASE5_VERIFICATION.md](development/PHASE5_VERIFICATION.md)。该阶段结束时 `desktop_code`（Phase 6）仍未开始，随后在 Phase 6 实现。
- **Phase 6（Tauri 桌面端，2026-12-22 获用户确认开始）软件范围已实现**：`desktop_code` 已有 Tauri 2 + Rust + Vue 3 + TypeScript + Pinia + Naive UI + ECharts 工程，含 DPAPI 会话存储、登录/路由守卫、运行总览、环境/历史、设备控制、自动化规则/编辑/日志、设置及 ADMIN 操作日志；通过 `pnpm typecheck`（exit 0）、**50/50** Vitest、2/2 Rust 单测、Vite 生产构建与 Tauri release `--no-bundle` 构建（`app.exe` 21,866,461 B），并完成进程/窗口级启动烟测。**没有真实后端/EMQX 的 UI 端到端、人工点击实屏验收，也没有 MSI/NSIS 安装包（WiX 下载阻塞）**；未验边界、证据和复现命令见 [PHASE6_VERIFICATION.md](development/PHASE6_VERIFICATION.md)。
- **登录认证修复（2026-12-22）**：新增 `DatabaseUserDetailsService` 将 Spring Security `UserDetailsService` 映射到 `public.sys_user`，Spring Boot 不再生成默认 `user` 内存用户及启动临时密码；后端 22/22 单测、重新打包与真实启动/REST 登录验证通过。修复记录见 [SECURITY_LOGIN_FIX.md](development/SECURITY_LOGIN_FIX.md)；**本机登录账号、EMQX Dashboard 与 MQTT 账号密码只写在不入库的本机 `docs/LOCAL_ACCOUNTS.md`**（已忽略）。
- **连接故障修复（2026-12-22）**：用户反馈桌面端、移动端都连不上后端。根因之一是 `SecurityConfig` 禁用了 CORS，桌面端 Tauri WebView 的预检因无 Token 被 401 拦下；已启用 `/api/**` 的 CORS（允许 Tauri/Vite 来源，大小写敏感的生产来源显式配置），新增 4 个 CORS 单测，`mvn -q test` **26/26** 通过，重打包并重启 8080 后实测带 Origin 的预检与实际登录/设备请求均成功。**移动端不是 CORS**：地址必须带 `:8080`，模拟器用 `http://10.0.2.2:8080`，同 Wi‑Fi 真机用 `ipconfig` 的 WLAN 2 地址（不是 WSL 的 `172.31.240.1`）。无手机实机验证；记录与证据见 [CONNECTIVITY_FIX.md](development/CONNECTIVITY_FIX.md) 及 [evidence/connectivity_fix](development/evidence/connectivity_fix/)。
- **Phase 7 启动前工作（2026-12-22 用户追加，2026-12-23 完成软件范围）**：后端 MyBatis-Plus 持久化 + yudao 风格模块目录；`iot_device.sn` 与 `iot_user_device` 绑定、`/devices/bind` 等接口及设备访问隔离；固件本地 SoftAP/串口配网、NVS 持久化与 `IClock`/`INvsStore`/`IWifiLink`/`IMqttTransport`/`IWifiProvisioning` 接口；桌面/移动端 SN 绑定与统一 **SmartHomeHub** 品牌；已发布四个 GitHub 公开仓库与辅助文档仓，均为 `v1.0.0` release：[backend](https://github.com/yulutianchangjun/SmartHomeHub-backend)、[desktop](https://github.com/yulutianchangjun/SmartHomeHub-desktop)、[mobile](https://github.com/yulutianchangjun/SmartHomeHub-mobile)、[hardware](https://github.com/yulutianchangjun/SmartHomeHub-hardware)、[docs](https://github.com/yulutianchangjun/SmartHomeHub-docs)。本轮只做 host/编译与模拟设备 E2E（绑定 35/35，回归 59/59、26/26、30/30）和客户端构建，**无真机烧录/手机实测配网、无本轮 UI 真机点击**。范围、证据与边界见 [PHASE7_VERIFICATION.md](development/PHASE7_VERIFICATION.md)；这不是 DEVELOPMENT_PLAN §9 的完整系统验收。
- **Phase 8（2026-12-26，用户《当前问题.md》追加）软件范围**：固件新增 B1/B2/B3（GPIO32/33/12）本地面板状态机、SSD1306 128×64 在线离线状态显示、WS2812B（GPIO23）离线氛围灯，以及配网门户预填；host **93/93**、`esp32dev` 构建成功、协议样例校验通过。文档同时明确 EMQX 需 **`1883:1883`**（不能只映射 `127.0.0.1:1883`）及 `deviceId` 配 `esp32-main`（避免 `device-device-esp32-main` 被 ACL 拒绝，SUBACK 135）。**没有真机烧录/串口/实体按键/传感器读数/门户手机实测**。详见 [PHASE8_VERIFICATION.md](development/PHASE8_VERIFICATION.md)。

## 2. 文档权威性与冲突处理

1. 原始任务书 [init_project_doc.md](init_project_doc.md)、[元器件清单列表.md](元器件清单列表.md)、[下载环境约束.md](下载环境约束.md) 是需求背景与约束来源，**不改写原文**。
2. 本目录中的 v1.0 设计文档是对任务书的**细化与定稿**：凡任务书用“建议”而本套文档明确写为约定的，以本套文档为准；任务书中与硬件事实或本套协议冲突的地方，见 [PROJECT_AUDIT.md](PROJECT_AUDIT.md) 的冲突表。
3. 业务字段的唯一机器可读定义是 [protocol/schemas/](protocol/schemas/) 下的 JSON Schema；字段说明在 [MESSAGE_SCHEMA.md](protocol/MESSAGE_SCHEMA.md)。
4. 某个主题同时出现在概览与专项文档时，**专项文档 + JSON Schema 优先**；发现不一致应在同一提交内同步修订所有引用处。
5. 所有未获用户确认的设计选择集中在 [OPEN_QUESTIONS.md](development/OPEN_QUESTIONS.md)，不是既成硬件事实。

## 3. 文档地图

### 3.1 审计与架构

| 文档 | 内容 |
| --- | --- |
| [PROJECT_AUDIT.md](PROJECT_AUDIT.md) | 工作区审计、已有内容、缺失、冲突、需修改项、硬件事实证据 |
| [architecture/SYSTEM_ARCHITECTURE.md](architecture/SYSTEM_ARCHITECTURE.md) | 系统上下文、四端职责、部署/通信拓扑、非功能、ADR |
| [architecture/DOMAIN_MODEL.md](architecture/DOMAIN_MODEL.md) | 业务领域模型、术语、聚合、状态机、领域事件与规则 |
| [architecture/MODULE_DESIGN.md](architecture/MODULE_DESIGN.md) | 模块边界、依赖、事务边界、MQTT 消息流水线与各端模块 |
| [architecture/DATA_FLOW.md](architecture/DATA_FLOW.md) | 端到端数据流：命令、状态、遥测、配置、自动化、离线/超时/重复 |
| [development/OPEN_QUESTIONS.md](development/OPEN_QUESTIONS.md) | 需要用户确认/硬件实测的问题、当前建议默认值 |

### 3.2 统一协议（V1.0）

| 文档 | 内容 |
| --- | --- |
| [protocol/MQTT_PROTOCOL.md](protocol/MQTT_PROTOCOL.md) | MQTT 5.0 连接、主题、QoS、Retain、LWT、订阅、去重、限流、安全 |
| [protocol/MQTT_TOPIC.md](protocol/MQTT_TOPIC.md) | Topic 模板、方向、发布/订阅者、QoS/Retain 矩阵、设备清单 |
| [protocol/MESSAGE_SCHEMA.md](protocol/MESSAGE_SCHEMA.md) | 统一信封、9 种消息类型逐字段说明、校验规则、示例索引 |
| [protocol/COMMAND_SPECIFICATION.md](protocol/COMMAND_SPECIFICATION.md) | 7 条命令、参数、状态机、ACK/Result 语义、超时、幂等 |
| [protocol/DEVICE_STATE.md](protocol/DEVICE_STATE.md) | 完整状态模型、状态与命令/配置/模式的关系、固件持久性 |
| [protocol/AUTOMATION_PROTOCOL.md](protocol/AUTOMATION_PROTOCOL.md) | 本地规则快照、版本、边沿/迟滞/冷却、优先级、后端规则、日志 |
| [protocol/ERROR_CODES.md](protocol/ERROR_CODES.md) | 统一错误码、HTTP 映射、ACK/Result/Event 中的用法 |
| [protocol/schemas/](protocol/schemas/) | 10 份 JSON Schema 文件（envelope + 9 类消息） |
| [protocol/examples/](protocol/examples/) | 25 份合法示例 JSON（每份都可直接对照原文） |

### 3.3 API 与数据库

| 文档 | 内容 |
| --- | --- |
| [api/REST_API.md](api/REST_API.md) | REST 资源、请求/响应 DTO、状态码、鉴权、分页、操作审计 |
| [api/WEBSOCKET_PROTOCOL.md](api/WEBSOCKET_PROTOCOL.md) | STOMP over WebSocket 连接、订阅目的地、事件信封、序号与重连 |
| [database/DATABASE_DESIGN.md](database/DATABASE_DESIGN.md) | PostgreSQL + TimescaleDB 表设计、约束、索引、保留策略、投影逻辑 |
| [database/ER_DIAGRAM.md](database/ER_DIAGRAM.md) | Mermaid ER 图与关系说明 |
| [database/schema.sql](database/schema.sql) | 可执行 DDL（v1.0） |
| [database/migrations/phase7_device_binding.sql](database/migrations/phase7_device_binding.sql) | Phase 7 增量迁移：设备 SN 与用户-设备绑定（可重复执行） |
| [database/seed.sql](database/seed.sql) | 默认设备、配置版本 1、能力目录种子（幂等） |

### 3.4 硬件

| 文档 | 内容 |
| --- | --- |
| [hardware/HARDWARE_COMPONENTS.md](hardware/HARDWARE_COMPONENTS.md) | 元器件清单、原理图/3D 观察、模块能力映射、限制与待核实项 |
| [hardware/GPIO_MAPPING.md](hardware/GPIO_MAPPING.md) | ESP32 引脚分配（来源/用途/方向/电平）、复用与冲突、启动电平风险 |

### 3.5 开发过程

| 文档 | 内容 |
| --- | --- |
| [development/DEVELOPMENT_ENVIRONMENT.md](development/DEVELOPMENT_ENVIRONMENT.md) | 工具链实测、目录约定、依赖版本兼容性、Docker Compose/凭据规范 |
| [development/DEVELOPMENT_PLAN.md](development/DEVELOPMENT_PLAN.md) | 从 Phase 0 到 Phase 7 的分阶段计划、交付物、退出条件与模块依赖；附 Phase 8 增量注记 |
| [development/TEST_PLAN.md](development/TEST_PLAN.md) | 测试分层、关键用例、联调矩阵、验收标准 |
| [development/PHASE2_KICKOFF.md](development/PHASE2_KICKOFF.md) | Phase 2 开工范围、实际采用的默认决定、证据落点 |
| [development/PHASE2_VERIFICATION.md](development/PHASE2_VERIFICATION.md) | Phase 2 实际验证结果、失败修复、证据 JSON 与未验边界 |
| [development/PHASE3_PREPARATION.md](development/PHASE3_PREPARATION.md) | Phase 3 启动前准备：共享环境迁移、local/prod profile、Swagger/Druid、固件结构重构与验证 |
| [development/PHASE3_VERIFICATION.md](development/PHASE3_VERIFICATION.md) | Phase 3 遥测/历史查询/30 天保留验证、固件编译与 host 测试、证据及未验边界 |
| [development/PHASE4_VERIFICATION.md](development/PHASE4_VERIFICATION.md) | Phase 4 自动化规则/评估/快照/操作日志验证、固件 host 与编译、证据、修复与未验边界 |
| [development/PHASE5_VERIFICATION.md](development/PHASE5_VERIFICATION.md) | Phase 5 Flutter 移动端实现清单、26 个测试、debug APK 构建证据、构建排障与未验边界 |
| [development/PHASE6_VERIFICATION.md](development/PHASE6_VERIFICATION.md) | Phase 6 Tauri 桌面端实现清单、50 个 Vitest + 2 个 Rust 单测、release exe 证据、打包阻塞与未验边界 |
| [development/SECURITY_LOGIN_FIX.md](development/SECURITY_LOGIN_FIX.md) | Spring Security UserDetailsService 映射 sys_user、去除默认内存用户、22/22 后端单测与登录验证；本机明文账号说明不入库 |
| [development/CONNECTIVITY_FIX.md](development/CONNECTIVITY_FIX.md) | 桌面端 CORS 预检修复、26/26 后端单测与真实 CORS 验证；移动端地址说明与边界 |
| [development/PHASE7_VERIFICATION.md](development/PHASE7_VERIFICATION.md) | Phase 7 启动前工作：MyBatis-Plus/目录重整、SN 绑定与访问隔离、配网/NVS 接口、前端适配与品牌、最终验证和未验边界 |
| [development/PHASE8_VERIFICATION.md](development/PHASE8_VERIFICATION.md) | Phase 8：B1/B2/B3 本地面板、离线 OLED/WS2812B、配网页预填、EMQX 局域网端口与 deviceId/ACL 排障、host/编译证据与未验边界 |

## 4. 快速约定（所有文档共同遵守）

- **设备 ID**：`esp32-main`（规则 `^[a-z0-9][a-z0-9-]{2,31}$`）；**消息 ID**：UUID v4 或匹配 `^[A-Za-z0-9._:-]{8,64}$` 的唯一字符串，接入端生成，全局唯一用于去重。
- **关联 ID**：`correlationId` 在 command / command_ack / command_result 中等于 `commandId`；在 config_applied / automation_applied 中等于对应 config / automation 消息的 `messageId`（见 [MESSAGE_SCHEMA.md](protocol/MESSAGE_SCHEMA.md) 的逐类型规则）。
- **时间**：MQTT 信封 `timestamp` 为 Unix 毫秒（UTC）；REST/WS 的 JSON 时间字段为 ISO-8601 UTC 毫秒 `yyyy-MM-dd'T'HH:mm:ss.SSS'Z'`；数据库为 `TIMESTAMPTZ`。字段名以各 DTO 表为准。
- **主题前缀**：`smarthome/v1/devices/{deviceId}`；完整矩阵见 [MQTT_TOPIC.md](protocol/MQTT_TOPIC.md)。
- **状态机**：命令 `CREATED → PUBLISHED → RECEIVED → EXECUTING → SUCCEEDED / FAILED / TIMEOUT`；终态不可逆；**MQTT Publish/PUBACK 从不等于硬件执行成功**。
- **真值**：设备输出状态只由设备发布的 `…/state` 完整快照更新；`command_result.state` 仅是反馈，不写状态表。
- **版本号**：配置 `configVersion` / `appliedVersion`；本地规则快照 `automationVersion` / `automationAppliedVersion`；规则实体 `version`（乐观锁）。版本递增只发生在文档规定的情形。
- **错误码**：统一大写 `SNAKE_CASE`，完整清单见 [ERROR_CODES.md](protocol/ERROR_CODES.md)。
- **安全**：不向 Git 提交任何密码、JWT 密钥、Broker 凭据；文档示例里的值均为占位符。生产必须 TLS + MQTT 账号 ACL；REST/WS 必须认证。
- **不要凭空扩硬件**：所有命令都必须能在 [HARDWARE_COMPONENTS.md](hardware/HARDWARE_COMPONENTS.md) 找到硬件依据；未确认的引脚（GPIO12/GPIO14）不得写入固件常量。

## 5. 应该先读什么

1. 新产品/新成员：本页 → [PROJECT_AUDIT.md](PROJECT_AUDIT.md) → [SYSTEM_ARCHITECTURE.md](architecture/SYSTEM_ARCHITECTURE.md) → [DATA_FLOW.md](architecture/DATA_FLOW.md) → [DOMAIN_MODEL.md](architecture/DOMAIN_MODEL.md)。
2. 固件开发： [HARDWARE_COMPONENTS.md](hardware/HARDWARE_COMPONENTS.md) → [GPIO_MAPPING.md](hardware/GPIO_MAPPING.md) → [MQTT_PROTOCOL.md](protocol/MQTT_PROTOCOL.md) → [COMMAND_SPECIFICATION.md](protocol/COMMAND_SPECIFICATION.md) → [DEVICE_STATE.md](protocol/DEVICE_STATE.md) → [AUTOMATION_PROTOCOL.md](protocol/AUTOMATION_PROTOCOL.md) → [MODULE_DESIGN.md](architecture/MODULE_DESIGN.md) 的硬件/设备部分。
3. 后端开发： [SYSTEM_ARCHITECTURE.md](architecture/SYSTEM_ARCHITECTURE.md) → [MODULE_DESIGN.md](architecture/MODULE_DESIGN.md) → [DATABASE_DESIGN.md](database/DATABASE_DESIGN.md) → [REST_API.md](api/REST_API.md) → [WEBSOCKET_PROTOCOL.md](api/WEBSOCKET_PROTOCOL.md) → [MQTT_PROTOCOL.md](protocol/MQTT_PROTOCOL.md)。
4. Flutter / Desktop： [REST_API.md](api/REST_API.md) → [WEBSOCKET_PROTOCOL.md](api/WEBSOCKET_PROTOCOL.md) → [DEVICE_STATE.md](protocol/DEVICE_STATE.md) → [COMMAND_SPECIFICATION.md](protocol/COMMAND_SPECIFICATION.md)。
5. 联调测试： [TEST_PLAN.md](development/TEST_PLAN.md) → [COMMAND_SPECIFICATION.md](protocol/COMMAND_SPECIFICATION.md) → [MQTT_PROTOCOL.md](protocol/MQTT_PROTOCOL.md) → [ERROR_CODES.md](protocol/ERROR_CODES.md)。

## 6. 变更与版本

- 当前全部设计文档为 **v1.0（2026-12-21 定稿，待确认）**。
- 消息信封 `schemaVersion` 固定 `"1.0"`；MQTT 主题前缀含 `v1`。不兼容的字段删除/改名/语义变化必须升级 major 版本并新增主题命名空间，**不原地修改已发布语义**。
- 任何协议调整都应同时更新：JSON Schema、示例、本索引相关说明、后端 DTO/校验、固件校验、客户端解析与测试用例。实现必须与文档保持同步（任务书约束 19）。
- 未决事项见 [OPEN_QUESTIONS.md](development/OPEN_QUESTIONS.md)；Phase 2 按 [PHASE2_KICKOFF.md](development/PHASE2_KICKOFF.md) 记录的建议默认执行，任何默认都不是用户逐项确认的事实；阻塞的真板/引脚问题仍未关闭。
