# 业务领域模型

> 版本：v1.0 ｜ 对齐 [SYSTEM_ARCHITECTURE.md](SYSTEM_ARCHITECTURE.md) 与 [DEVICE_STATE.md](../protocol/DEVICE_STATE.md)、[COMMAND_SPECIFICATION.md](../protocol/COMMAND_SPECIFICATION.md)、[DATABASE_DESIGN.md](../database/DATABASE_DESIGN.md)

## 1. 统一语言（Ubiquitous Language）

| 术语 | 含义 | 标识/取值 |
|---|---|---|
| Device 设备 | 一个可被后端管理、带唯一 ID 的 ESP32 终端 | `deviceId`，本机 `esp32-main` |
| Component 组件 | 设备上可被寻址的业务能力单元（不是 GPIO 引脚） | `fan`、`ambient_light`、`buzzer`、`display`，虚拟 `device` 仅承载 `setMode` |
| Capability 能力 | 某设备声明的可执行 `(component, action)` 及其参数约束 | `iot_device_capability`；如 `fan.setPower` |
| Command 命令 | 用户或远程自动化为某设备某能力创建的一次控制请求 | `commandId`（UUID，等于 MQTT `correlationId`） |
| CommandResult 命令结果 | ESP32 执行后上报的成功/失败与实际输出状态 | 一条命令可有重复传输，但业务上只有一个生效终态 |
| Telemetry 遥测 | 带采集时间的环境测量，可能部分指标无效/缺失 | metric：temperature/humidity/pressure/illuminance/presence |
| DeviceState 设备状态 | 固件上报的当前完整输出状态快照 | `…/state` 的 `data`；状态唯一权威来源 |
| Availability 可用性 | 设备是否在线 | ONLINE / OFFLINE / UNKNOWN |
| Config 配置 | 按版本下发的设备运行参数（期望值/已应用值） | `configVersion` / `appliedVersion` |
| AutomationRule 自动化规则 | 按引擎执行的控制规则；有版本、启用状态 | `ruleId`、`engine = DEVICE \| BACKEND` |
| DeviceEvent 设备事件 | 设备上报的非周期性事实（启动、配置应用、自动化执行等） | `eventType`、`severity`、`payload` |
| OperationLog 操作日志 | 用户/系统通过后端对资源做的可审计操作 | `iot_operation_log` |
| Source 来源 | 命令/消息的来源，用于追踪 | 命令 source：MOBILE/DESKTOP/AUTOMATION/SYSTEM/API；envelope source：backend/esp32 |

**严格区分**：期望（desired）≠ 已应用（applied）≠ 执行结果（result）≠ 观察状态（state）。页面显示“设备真实状态”必须来自 `state`/`availability`；按钮点击后只能先显示“发送中/已下发/等待设备”，直到 `command_result` 成功且新 `state` 到达才显示真实状态。

## 2. 限界上下文（模块化单体内的逻辑边界）

```mermaid
flowchart LR
    ID["Identity & Audit 身份与审计<br/>sys_user · operation log · auth"]
    DEV["Device Management 设备管理<br/>device · capability · config · state · availability"]
    CMD["Command / Control 命令控制<br/>create · validate · publish · lifecycle"]
    TEL["Telemetry 遥测<br/>ingest · validate · store · query · aggregate"]
    AUT["Automation 自动化<br/>rule CRUD/version · device sync · backend telemetry evaluation/log"]
    MQ["MQTT Gateway 接入<br/>connect/subscribe/publish · envelope decode/validate · dedupe · dispatch"]
    RT["Realtime Delivery 实时推送<br/>STOMP events"]

    ID -->|身份/授权| CMD
    ID -->|审计| CMD
    ID -->|身份| AUT
    MQ -->|ApplicationEvent| DEV
    MQ -->|ApplicationEvent| CMD
    MQ -->|ApplicationEvent| TEL
    MQ -->|ApplicationEvent| AUT
    CMD -->|读取/更新? 只读设备/能力/在线| DEV
    CMD -->|State/Command events| RT
    DEV -->|State/Availability events| RT
    TEL -->|Telemetry events| RT
    AUT -->|调用命令应用服务| CMD
    AUT -->|读规则配置/状态/遥测查询| DEV
    AUT -->|读取遥测| TEL
    AUT -->|Automation events| RT
    DEV -->|Config/Automation 下行消息端口| MQ
    CMD -->|Command 下行消息端口| MQ
    AUT -->|Automation 下行消息端口| MQ
```

上下文之间**不共享 Mapper/Entity**。读取用应用服务接口/DTO，写入通过命令服务；异步用领域事件。`MQTT Gateway` 是唯一知道 Broker 的上下文；`Realtime Delivery` 只订阅事件然后推送。

## 3. 聚合与实体

```mermaid
classDiagram
    direction LR
    class Device {
      +DeviceId deviceId
      +String name
      +String model
      +String firmwareVersion
      +Availability availability
      +Instant lastSeenAt
      +int automationVersion
      +int automationAppliedVersion
    }
    class Capability {
      +String component
      +String action
      +Json paramsSchema
      +boolean enabled
    }
    class DeviceConfig {
      +Json config
      +int configVersion
      +int? appliedVersion
    }
    class DeviceState {
      +Json state
      +Instant reportedAt
      +Instant updatedAt
      +String lastMessageId
    }
    class Command {
      +String commandId
      +String deviceId
      +String component
      +String action
      +Json params
      +CommandStatus status
      +CommandSource source
      +long requestedBy
      +String automationRuleId
      +int timeoutMs
      +Instant expiresAt
      +Instant createdAt
      +Instant finishedAt
      +String errorCode
    }
    class CommandResult {
      +String messageId
      +boolean success
      +Json state
      +String errorCode
      +Instant receivedAt
      +boolean late
    }
    class AutomationRule {
      +String ruleId
      +String name
      +Engine engine
      +String deviceId
      +boolean enabled
      +int version
      +int priority
      +Json definition
    }
    class AutomationLog {
      +String ruleId
      +String ruleName
      +int ruleVersion
      +Engine engine
      +Instant triggeredAt
      +boolean success
      +Json detail
    }
    class TelemetryPoint {
      +String deviceId
      +String metric
      +Double value
      +String unit
      +Instant recordedAt
      +Instant receivedAt
      +boolean valid
      +String messageId
    }
    class DeviceEvent {
      +String messageId
      +String eventType
      +String severity
      +Instant occurredAt
      +Json payload
    }
    class OperationLog {
      +long id
      +long userId
      +String username
      +String action
      +String resourceType
      +String resourceId
      +Instant createdAt
    }
    class SysUser {
      +long id
      +String username
      +String passwordHash
      +String displayName
      +Role role
      +boolean enabled
    }
    Device "1" --> "*" Capability
    Device "1" --> "1" DeviceConfig
    Device "1" --> "0..1" DeviceState
    Device "1" --> "*" Command
    Device "1" --> "*" AutomationRule
    Device "1" --> "*" DeviceEvent
    Command "1" --> "*" CommandResult : attempt/result
    AutomationRule "1" --> "*" AutomationLog : execution
    SysUser "1" --> "*" Command : requestedBy
    SysUser "1" --> "*" OperationLog
```

### 3.1 Device 聚合（设备管理）

- **身份**：`deviceId` 唯一、不可变。本机只有 `esp32-main`，但所有模型/接口按多设备设计。
- **Capability**：`(component, action) → paramsSchema`，是命令参数的后端第一道合法性依据。v1.0 能力清单见 [COMMAND_SPECIFICATION.md](../protocol/COMMAND_SPECIFICATION.md)。
- **DeviceConfig**：desired `config + version`；`appliedVersion` 由设备 `event config_applied` 更新，可能暂时落后（pending），也可能为 null。每次 PUT 必须携带期望的 `version` 做乐观并发控制。
- **DeviceState**：只保存一份最新完整快照（落库 `state_json`、`reported_at`、`last_message_id`、`updated_at`；对外读模型对应 `reportedAt` / `receivedAt`）；更新逻辑是**整份替换**。只有 `state` Topic 快照会写它；`command_result.state` 不直接写它。快照不存在时 API 仍返回 availability，但状态为 null。
- **Availability**：初始 UNKNOWN；收到 availability online/offline、LWT、心跳超时由 Device 服务维护。任何有效入站消息更新 `lastSeenAt`（心跳超时判定用）。
- **设备事件**：按 `messageId` 去重追加到 `iot_device_event`；可派生副作用（config_applied 更新 appliedVersion；automation_applied 更新 automationAppliedVersion 等）。
- **不变量**：`automationAppliedVersion ≤ automationVersion`；`appliedVersion ≤ configVersion`；`lastSeenAt` 不回退；设备删除/改名不影响历史日志（日志保存快照名称/版本）。

### 3.2 Command 聚合（命令控制）

- 生命周期状态机以 [COMMAND_SPECIFICATION.md](../protocol/COMMAND_SPECIFICATION.md) 为准；状态：CREATED → PUBLISHED → RECEIVED → EXECUTING(可选) → SUCCEEDED / FAILED / TIMEOUT。
- **创建校验**：设备存在、在线、能力存在且启用、`params` 通过 paramsSchema、timeout 在 1s–120s、`params` 体积上限（≤ 2 KB 序列化）→ 插入 CREATED → 发布 → PUBLISHED。任何校验失败不创建命令（或按设计返回明确错误码，不落半条命令）。
- **result 规则**：只有非终态命令可被首个合法 result 推进终态；重复 Result（同 messageId 或后续 messageId）只记录/忽略，绝不改终态；迟到 result 记 `late=true` 但 `iot_command.status` 不回退。
- **时间线字段**：created_at、published_at、acked_at、executing_at、finished_at、timeout deadline（expires_at）必须可追溯；错误 `error_code` / `error_message` 只在终态或失败时写入。
- **不变量**：`commandId` 全局唯一；终态不可逆；结果成功只能是设备明确上报 `success=true`；`source` 与 `requestedBy`/`automationRuleId` 保留来源。`expiresAt = createdAt + timeoutMs`。

### 3.3 Telemetry 聚合/读模型

- 追加型测量；同一遥测 messageId 可能携带多个 metric，去重粒度是 messageId（先去重再逐 metric 展开）。
- 每个 metric 有 `valid`、`unit`、`value`（无效时值不落数值）；无效/缺失不得当 0；`recordedAt` 是采样时刻，`receivedAt` 是服务器接收时刻，分开保存。
- 查询返回“有效数据”；无效读数只用于诊断/统计，不混入图表/最新有效值。
- 数值型 metric 的标准单位固定：temperature `celsius`、humidity `percent`、pressure `hPa`、illuminance `lux`；presence 为布尔值，时序表按 `value=1/0, unit='boolean'` 编码（API 还原为 boolean）。有效性范围见 [MESSAGE_SCHEMA.md](../protocol/MESSAGE_SCHEMA.md)。

### 3.4 AutomationRule 聚合

- 规则字段：`ruleId`, `name`, `description?`, `engine (DEVICE|BACKEND)`, `deviceId`, `enabled`, `version`, `priority`, `trigger`, `condition`, `onTrue`, `onFalse`, `cooldownMs`；冷却基准 `lastTriggeredAt` 只存在 BACKEND 的运行态 row（`iot_automation_runtime`），不是规则实体字段。
- 任何实质修改（名称/定义/启用/优先级）→ `version + 1`；客户端 PUT/PATCH 带 `version` 做乐观锁；不匹配 409 `RULE_VERSION_CONFLICT`。
- **DEVICE 规则**：后端校验后在规则写事务内重建该设备的全量启用规则集（按 priority 升序、ruleId 升序）→ `automationVersion+1` → 插 `iot_mqtt_outbox` 待发（提交后由 dispatcher 发布 retained `…/automation` 快照）。设备应用成功后 `event automation_applied` 回报 `automationVersion` → 更新 appliedVersion。规则上限 16 条/设备（enabled，同设备同引擎）。
- **BACKEND 规则**：仅存在后端，**只由遥测到达（telemetry）评估，不支持 schedule/cron/时间触发**；动作调用 Command 应用服务；记录 `iot_automation_log`。后端规则不打包进下发给 ESP32 的 automation 快照。
- **执行日志**：保存规则 ID/名称/版本快照、引擎、设备、触发时间、成功与否、detail（触发值、动作、命令 ID、错误码等）；规则删除后日志仍在（rule_id 可置空），可追溯。

### 3.5 Identity / Audit

- `SysUser`：用户名唯一、BCrypt 密码哈希、role（ADMIN/USER）、enabled；无明文密码/无外泄。登录失败统一错误，未授权/禁用区分。
- `OperationLog`：append-only；记录用户（可空=系统）、动作、资源、路径、方法、IP、结果、错误码、detail；日志查询 ADMIN 专用。
- 领域事件（见 §4）记录业务事实；不要用日志表作为实时推送的唯一来源（先事务提交再推）。

## 4. 领域事件（Spring 进程内事件）

| 事件 | 产生方 | 主要消费方 | 说明 |
|---|---|---|---|
| `InboundMessageValidatedEvent`（按 type 再分具体事件：`CommandAckReceived`、`CommandResultReceived`、`StateReported`、`TelemetryReceived`、`AvailabilityReported`、`DeviceEventReceived`） | mqtt 模块（解析/去重后） | command / device / telemetry / automation | 只在消息通过 envelope/类型 schema 校验、messageId 第一次出现后发布 |
| `CommandStatusChangedEvent` | command | websocket、audit | 每个有效状态迁移事务提交后发布旧状态→新状态 |
| `DeviceStateUpdatedEvent` | device | websocket | 仅 `state` 快照替换成功后 |
| `TelemetryIngestedEvent` | telemetry | websocket、automation（BACKEND telemetry 触发） | 落库提交后；含规范化指标（有效值） |
| `DeviceAvailabilityChangedEvent` | device | websocket、command（离线时失败在途命令） | ONLINE/OFFLINE 变化时 |
| `DeviceConfigPublishedEvent` / `DeviceEventReceived` | device / mqtt | websocket、automation | 配置版本/应用结果 |
| `AutomationRuleChangedEvent` | automation | websocket（可选）、audit | 规则 CRUD 成功后 |
| `AutomationExecutedEvent` | automation | websocket、audit | 含 log 快照 |
| `OperationRecordedEvent` | framework aspect | system | 异步/同步落 `iot_operation_log` |

规则：**事件在事务提交后消费**（`@TransactionalEventListener(phase = AFTER_COMMIT)`），WS 推送失败不影响主事务；事件处理必须幂等/防重入；跨模块的同步查询直接调用应用服务，不依赖事件回查。事件类放在 `iot-app-common` 的 `event` 包，避免模块间编译依赖。

## 5. 业务规则与约束核对

| 约束（任务书） | 设计落点 |
|---|---|
| 命令 ID 唯一、设备 ID 唯一 | `iot_command.command_id PK`、`iot_device.device_id PK` |
| MQTT messageId 幂等去重 | `iot_mqtt_message.message_id PK`；设备端最近 messageId 缓存；结果/ACK 重复不改终态 |
| correlationId 关联命令与执行结果 | `commandId = correlationId`，ack/result envelope 必须回带 |
| 采集时间/接收时间区分 | `iot_telemetry.recorded_at` 与 `received_at`；状态同有 reported/received |
| 无效数据不得当真 | telemetry `valid=false` 不落数值，查询只返回有效；协议 valid=false 时不带 value 字段 |
| 状态必须来自 ESP32 | `iot_device_state` 仅由 `…/state` 快照写入；result 只作反馈 |
| 自动化规则版本 | `iot_automation_rule.version`；设备规则集 `iot_device.automation_version` + `automation_applied_version` |
| 命令/事件可追踪来源 | command.source/requested_by/automation_rule_id；device_event.message_id；operation_log.user/action/path/IP |
| 历史保留策略 | `iot_telemetry` TimescaleDB retention 30 天；业务表不自动删；日志按需归档（见 DATABASE_DESIGN） |
| 不得让即时本地自动化依赖云端 | DEVICE 规则在 ESP32 本地评估；配置/规则 retained 断网也可用；outbound 建议为本地 IN/OUT 引脚 |
| 不引入 Redis/Kafka | 单实例 Spring 事件 + PostgreSQL/TimescaleDB；`@Scheduled` 只用于遗留检测/命令超时/outbox 派发/数据维护，不用于自动化触发 |
