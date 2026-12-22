# 端到端数据流（DATA_FLOW）

> 版本：v1.0 · 关联：[SYSTEM_ARCHITECTURE.md](SYSTEM_ARCHITECTURE.md) · [MODULE_DESIGN.md](MODULE_DESIGN.md) · [COMMAND_SPECIFICATION.md](../protocol/COMMAND_SPECIFICATION.md)

本文件把所有“东西怎么流动”画在一起。每条路径都标明**谁写、谁读、哪个是权威来源**；实现时必须遵守这些边界。

## 1. 系统总览流

```mermaid
flowchart LR
  subgraph Clients[客户端]
    F[Flutter 移动端]
    D[Desktop 管理端]
  end
  subgraph Backend[Spring Boot 模块化单体]
    API[REST API /api/v1]
    WS[STOMP WebSocket /ws/v1]
    APP[Application Services<br/>Command / Telemetry / Device / Automation]
    INB[MQTT Inbound 适配器<br/>去重 + 解析 + 类型分发]
    OUT[MQTT Outbound 适配器]
    AUTH[Spring Security / JWT]
  end
  subgraph Data[数据]
    PG[(PostgreSQL)]
    TS[(TimescaleDB<br/>iot_telemetry)]
    REDIS[(不使用 Redis)]
  end
  BROKER[EMQX<br/>MQTT 5.0, TLS]
  ESP[ESP32-WROOM-32 固件<br/>esp32-main]
  HW[传感器与执行器<br/>AHT20 / BMP280 / BH1750 / LD2410C<br/>风扇 / WS2812B / 蜂鸣器 / OLED / 按键]

  F -->|HTTPS REST| API
  D -->|HTTPS REST| API
  F <-->|WSS STOMP| WS
  D <-->|WSS STOMP| WS
  API --> AUTH --> APP
  APP --> PG
  APP --> TS
  WS --> PG
  OUT -->|"QoS1 publish /command /config /automation"| BROKER
  BROKER -->|"QoS1 publish /command/ack /command/result /state<br/>/telemetry/environment /event /availability"| INB
  INB --> APP
  APP --> OUT
  BROKER <-->|TLS MQTT 5.0| ESP
  ESP --> HW
  HW --> ESP
```

> `REDIS` 仅为“明确不使用”的标注，不是组件；v1.0 不引入 Redis、Kafka、微服务拆分。消息去重与运行状态都落在 PostgreSQL。

## 2. 远程命令流（以 fan.setPower 为例）

### 2.1 时序

```mermaid
sequenceDiagram
  autonumber
  actor U as 用户
  participant App as Flutter/Desktop
  participant API as REST API / CommandService
  participant DB as PostgreSQL
  participant OUT as MQTT Publisher
  participant B as EMQX
  participant D as ESP32 固件
  participant HW as GPIO26 → AO3400A → 风扇
  participant WS as STOMP Broker

  U->>App: 点击“风扇开”
  App->>API: POST /api/v1/devices/esp32-main/commands<br/>{component:"fan",action:"setPower",params:{value:true}}
  API->>API: 认证/角色 → 验证能力 → 验证参数 → 验证在线
  API->>DB: INSERT iot_command(status=CREATED, commandId, expiresAt)
  API-->>App: 202 Accepted + CommandDto(status=CREATED)
  API->>OUT: publish command (QoS1, messageId, correlationId=commandId)
  OUT->>B: MQTT PUBLISH .../command
  B-->>OUT: PUBACK（仅表示 Broker 接收）
  OUT->>DB: CREATED → PUBLISHED, published_at=now
  OUT-->>WS: command.status(PUBLISHED)
  B->>D: deliver command
  D->>D: JSON/type/version/expiresAt/component/action/params 校验 + 去重
  D->>DB: （经由 MQTT ack）RECEIVED
  D-->>B: command_ack accepted=true, correlationId=commandId
  B-->>OUT: .../command/ack
  D->>HW: MOSFET 导通（同时记录目标状态缓存）
  HW-->>D: 驱动完成（GPIO 已写，不代表物理回读）
  D-->>B: command_result success=true, state={power:true}
  D-->>B: .../state（Retain 完整快照，变化时立即发布）
  B-->>OUT: .../command/result
  OUT->>DB: RECEIVED → EXECUTING(可选) → SUCCEEDED；result 记录，不动 state 表
  B-->>OUT: .../state
  OUT->>DB: StateProjection 整份替换 iot_device_state
  OUT-->>WS: command.status + device.state
  WS-->>App: 实时刷新
  App->>API: GET /api/v1/commands/{commandId}（或列表）核实终态
```

### 2.2 谁负责写什么

| 步骤 | 执行者 | 写入/发布 | 关键约束 |
| --- | --- | --- | --- |
| 创建命令 | CommandService | `iot_command` CREATED | 只有通过认证且有对应角色的用户、设备在线、能力启用、参数合法才创建；不向设备离线/能力不存在的情况创建 |
| 发布命令 | MQTT Outbound | `…/command` QoS1 非 Retain | `messageId` 新 UUID、`correlationId = commandId`、`expiresAt = createdAt + timeoutMs`；发布前检查过期则在本地直接失败，不发布 |
| 发布确认 | MQTT client callback | status COUNT → PUBLISHED | **PUBACK 只说明 Broker 收到**，不能写 RECEIVED，更不能写 SUCCEEDED |
| 接收确认 | 固件 | `…/command/ack` | `accepted=false` 带 `code`；`code=COMMAND_EXPIRED` 表示设备收到但已过期不执行 |
| 执行反馈 | 固件 | `…/command/result` | `success`+`state` 或 `error`；先执行硬件再发 result；result 的 `state` 只是反馈 |
| 权威状态 | 固件 StateManager | `…/state` 完整快照 Retain | 设备输出任何变化都发；后端只有它可写 `iot_device_state` |

### 2.3 后端状态机落库规则

```mermaid
stateDiagram-v2
  [*] --> CREATED: INSERT
  CREATED --> PUBLISHED: Broker PUBACK
  CREATED --> FAILED: 发布异常/超时 COMMAND_PUBLISH_FAILED
  PUBLISHED --> RECEIVED: command_ack accepted=true
  RECEIVED --> EXECUTING: command_ack stage=executing（可选）
  RECEIVED --> FAILED: ack accepted=false
  EXECUTING --> FAILED: ack accepted=false
  PUBLISHED --> SUCCEEDED: command_result success=true（ACK 丢失容忍）
  RECEIVED --> SUCCEEDED: command_result success=true
  EXECUTING --> SUCCEEDED: command_result success=true
  PUBLISHED --> FAILED: command_ack accepted=false / result success=false
  RECEIVED --> FAILED: result success=false
  EXECUTING --> FAILED: result success=false
  CREATED --> TIMEOUT: expires_at reached before accepted
  PUBLISHED --> TIMEOUT: expires_at reached
  RECEIVED --> TIMEOUT: accepted 后无 result 且过期
  EXECUTING --> TIMEOUT: 无 result 且过期
```

说明：
- 允许**跳级**：例如 PUBLISHED 后直接收到 result，则 `PUBLISHED → SUCCEEDED` 并补记 `executing_at` 不强制存在。
- 终态 `SUCCEEDED / FAILED / TIMEOUT` 一经写入不可变（SQL 条件更新 + 应用校验）；迟到 result 只写 `iot_command_result.late=true`，不改命令状态；迟到 ack 丢弃并记日志。
- 调度器每秒扫描非终态且 `expires_at <= now()`：→ TIMEOUT，写 `finished_at=now`、`error_code=COMMAND_TIMEOUT`。若之后才到 result，仅记录 late；若 device ack 明确 expired 之前的同一 command 已 TIMEOUT，也不再改回 FAILED。
- 发布前已经过期/重试时设备已离线：不创建或直接失败；不把过期命令发上 Broker。
- 不同的失败原因：`COMMAND_PUBLISH_FAILED`、`COMMAND_DEVICE_OFFLINE`、`COMMAND_TIMEOUT`、设备显式拒绝的 `code`（如 `COMMAND_UNSUPPORTED`、`COMMAND_PARAMS_INVALID`、`COMMAND_EXPIRED`、`COMMAND_BUSY`）以及 `COMMAND_EXECUTION_FAILED`（result success=false）。
- 在状态更新事务提交后，发布对应的 WebSocket `command.status` 事件；WS 广播失败不能回滚业务事务。

### 2.4 失败与边界分支

| 场景 | 检测者 | 行为 |
| --- | --- | --- |
| Broker 不可达 / publish 超时 / 未收到 PUBACK | MQTT 出站回调 | 状态 → FAILED，`COMMAND_PUBLISH_FAILED`，`finished_at`；若后续 PUBACK 才到，不改终态，仅日志 |
| 设备离线尝试创建命令 | CommandService | 409 `DEVICE_OFFLINE`，不落 command |
| 命令已发布后设备 availability 变 offline | Availability 投影事件监听 | 所有该设备非终态命令 → FAILED，`COMMAND_DEVICE_OFFLINE`；在结果到达前就 fail，迟到 result 记 late 不改终态 |
| 设备离线期间有人重试 | CommandService | 409 `DEVICE_OFFLINE`；由用户决定恢复后重试；**不自动重发** |
| 设备收到过期的 command | 固件 | 不执行；回 `ack accepted=false code=COMMAND_EXPIRED`；后端若仍非终态按 ack 拒绝处理（或已 TIMEOUT 则保持不变） |
| 设备收到重复 command（同 messageId） | 固件去重缓存 | 不重复执行；重发上次的 ACK/Result 或幂等成功结果；后端入站层以 messageId 去重丢弃重复入站（先入库去重再处理） |
| 设备收到不同 messageId 但同 correlationId 的重发 | 固件 | 视作重试：如果已成功则回同一 success/result（幂等），不再执行；未过期可执行，已过期回 COMMAND_EXPIRED |
| ACK 丢失但 Result 到 | 后端 | 允许直接进终态（补状态）；日志标注跳级 |
| 重复 Result（同 messageId） | MQTT 入站去重 | `iot_mqtt_message` 主键冲突 → 丢弃，不重复写 result/log |
| 同 command 第二个不同 messageId 的 Result | 后端 result processing | 如果 command 已终态：记录 `late=true`（或重复反馈）并忽略；不改终态；日志 warn |
| 设备在线但 3×heartbeat 无消息 | Availability watchdog | 判 OFFLINE（不依赖 LWT）并触发在途命令失败 |
| 客户端 WS 断线 | 客户端 | 指数退避重连；重连后调 REST 拉最新 state/commands/rules 并重新订阅；不依赖缺失的 WS 消息 |
| 后端在 CREATED 后崩溃 | 重启后调度器 | 过期后 TIMEOUT；**不做自动重发**（避免重复执行风险）；需要用户重试生成新 commandId |
| 后端在发布后但更新 PUBLISHED 前崩溃 | 重启后 | 状态可能停留 CREATED，过期 TIMEOUT；不会重复发送；审计可通过 messageId 查 broker 日志（可选） |
| 固件重启 / 掉电 | 固件 | 输出回安全默认（见 DEVICE_STATE）；发 device_boot 与 state；在途命令重启后不重放；后端超时或 availability 流程处理 |

### 2.5 手动重试的语义

- 后端**不自动重发同一 `commandId` / 同 messageId**。UI 在 FAILED/TIMEOUT 后可提供“重试”，即 `POST /devices/{id}/commands` 生成**新 commandId** 的新命令；需要重新校验设备在线与参数。
- 固件去重只对收到的 messageId 有界保留（最近 32 条 + correlationId 已成功缓存）；超过窗口后重复消息可能重新执行，因此后端不依赖设备无限去重，避免无限重发。

## 3. 设备状态流

```mermaid
sequenceDiagram
  participant D as ESP32 固件
  participant B as EMQX
  participant I as MQTT Inbound
  participant S as StateProjection
  participant DB as PostgreSQL
  participant WS as WebSocket Broadcaster
  D->>D: 执行器/模式变化（command、按键、本地自动化）
  D->>B: .../state Retain，QoS1，完整快照
  B->>I: 当前 snapshot
  I->>I: 去重 messageId（iot_mqtt_message）
  I->>S: StateReceived
  S->>S: validate data（schemaVersion/字段/范围）
  S->>DB: UPDATE iot_device_state SET state_json=完整快照, reported_at=信封 timestamp, last_message_id=信封 messageId, updated_at=now()
  S->>WS: device.state {deviceId, state, reportedAt, receivedAt}
```

- 只有 `state` 会写 `iot_device_state`。`command_result.state` 保存在 `iot_command_result.reported_state`，供审计/展示，**绝不直接覆盖当前状态**。
- 收到 state 时以整份 JSON 替换，不做 JSON 字段合并（缺失字段=无效消息，拒绝并告警；不会产生“半份状态”）。
- 更新时间 `reported_at` 不是“状态变化时间”而是固件发送时刻；`updated_at` 是后端落库时刻。迟到/乱序旧 state：仅当 MQTT 入站新消息时处理；若收到比当前 `reported_at` 更早的快照，记录但不降级当前状态（保留最新）。同一 millis 的重复快照可更新 updated_at/last_message_id；不产生重复事件。
- Retain 用途：新订阅后端启动时能立即读到设备最近一份状态（last known）；**不把 Retain 当作设备在线证明**，在线由 availability + 心跳判断。
- 设备重连先 SNTP 成功后发 availability online，再发一份完整 state 快照（启动也会发）；所以即使旧 retain 丢失也能恢复。
- 状态消息格式、默认值见 [DEVICE_STATE.md](../protocol/DEVICE_STATE.md)。

### 3.1 在线状态（availability）流

```mermaid
sequenceDiagram
  participant D as ESP32
  participant B as EMQX
  participant I as MQTT Inbound
  participant A as AvailabilityProjector
  participant DB as PostgreSQL
  participant WS as WebSocket
  D->>B: CONNECT (clean start, LWT .../availability {online:false,reason:"lwt"} retained)
  B-->>I: availability online=true {reason:"boot"|"reconnect"}
  I->>A: 校验+去重
  A->>DB: availability=ONLINE, last_seen_at=now, changed_at=now
  A->>WS: device.availability
  loop 心跳/任意合法入站
    D-->>B: .../event device.heartbeat 或 telemetry/state
    B-->>A: last_seen_at 更新（不改变 availability）
  end
  Note over A: 每 ~5s 扫描：ONLINE 且 now-last_seen_at > max(90s, 3×heartbeatInterval) → OFFLINE
  D--xB: 异常断开 → Broker 发布 retained LWT online=false reason=lwt
  B-->>A: availability offline
  A->>DB: availability=OFFLINE；对该设备非终态命令 FAILED COMMAND_DEVICE_OFFLINE
  A->>WS: device.availability
```

- 初次状态 `UNKNOWN`（设备从未见过）；收到 online 后 ONLINE；任何合法设备入站消息更新 `last_seen_at`。
- `chatty` 心跳与遥测都可能续期；v1.0 后端以 `last_seen_at` 在任意有效设备入站时刷新（含 state/event/telemetry/ack/result），不只看 heartbeat。
- 超时阈值基于当前 `heartbeatIntervalMs`（desired 配置）与 90 秒取大；配置变小时取 max 仍避免误判。默认 30s → 90s。
- 设备主动正常关机发 availability false reason=shutdown；LWT reason=lwt。后端收到 offline 重复消息幂等（已 OFFLINE 不重复事件）。
- 上线/下线时更新 WS 事件；WS 不负责持久 backlog，客户端断线要靠 REST 拉最新。

## 4. 遥测流

```mermaid
flowchart LR
  S1[AHT20 温湿度] --> F[固件 TelemetryService<br/>默认 5s 采样]
  S2[BMP280 气压] --> F
  S3[BH1750 光照] --> F
  S4[LD2410C presence] --> F
  F -->|telemetry/environment QoS1 非 Retain| B[EMQX]
  B --> I[MQTT Inbound<br/>schema校验 → messageId去重]
  I --> T[(iot_telemetry<br/>每 metric 一行)]
  I --> L[(latest_telemetry<br/>每设备每 metric 最新有效值)]
  I --> E[BackendRuleEvaluator<br/>仅 enabled BACKEND 规则]
  E --> C[CommandService.createCommand<br/>source=AUTOMATION]
  I --> W[WS telemetry.reading]
  T --> Q[REST history raw / 1m / 1h]
  T --> P[time_bucket 即时聚合<br/>1m / 1h]
```

1. 固件按 `telemetryIntervalMs` 周期采样（默认 5000 ms，可在 2000–3600000 范围配置），每次生成一条 `type=telemetry` 消息，`data` 为 metric→reading 对象（可部分成功）。`timestamp` 使用 SNTP 校准后的 UTC 毫秒。**SNTP 未同步前不发布带时间的遥测/状态**。
2. 传感器读值失败或明显越界（超 schema 范围）时：该项写 `{valid:false, unit}`，不带 `value`；不能以 0 填充。`valid:true` 必须有 `value`。
3. 后端入站：
   - schema / timestamp 校验（缺失/非正/早于 2000-01-01/超前服务器 5 分钟 → 丢弃并告警）；
   - `INSERT INTO iot_mqtt_message ... ON CONFLICT (message_id) DO NOTHING` 先做幂等闸；重复 → 丢弃不处理；
   - 一个 telemetry 消息有 1–5 个指标，每个 valid 指标插入 `iot_telemetry` 一行（同 `message_id` 多行）；invalid 只保留在原始消息/诊断日志，不落 value、不参与查询/自动化；
   - 更新最近值查询；写 telemetry 与后续 WS 发布在同一事务提交后；自动化评估在落库成功后，且规则按 `deviceId` 取 enabled BACKEND 规则。
4. 最新值接口按 metric 取最近一条 `valid=true` 并按 `recorded_at` 倒序；若没有则 null。历史仅返回 valid 数据（invalid 不返回数值）。
5. 聚合查询（ADR-09）：v1.0 **不预建 continuous aggregate**，历史接口在查询时用 TimescaleDB `time_bucket` 对 `recorded_at` 做即时分组：`interval=1m` 用 60 秒桶，`interval=1h` 用 1 小时桶，聚合列为 avg/min/max/count（按 metric 的数值型；`presence` 只做 count，或 avg 0/1 为见 REST_API 的聚合表）。`raw` 返回原始 valid 点；默认/上限/范围限制见 REST_API。因为只在 30 天 raw 上查询，Phase 4/7 再按实测决定是否引入连续聚合，不改变协议。
6. WS 实时推送 `telemetry.reading`：一条消息包含该次 telemetry 的有效 points（invalid 可不推；诊断需要可推但 `value` 缺省）。客户端不把 invalid 当 0。
7. 任何一条遥测写入失败只回滚该消息事务；MQTT 已 PUBACK 无法撤回，日志记录错误；不得在同一事务中因 WS 客户端错误而回滚数据。

### 4.1 后端自动化触发（不入设备）

- 对 `valid=true` 的每个数值/布尔 metric，找 `engine=BACKEND&enabled=true` 且 `trigger.metric` 匹配的规则，按 `priority ASC, rule_id ASC` 依次评估：使用 [AUTOMATION_PROTOCOL.md](../protocol/AUTOMATION_PROTOCOL.md) 的边沿/迟滞规则；状态持久化 `iot_automation_runtime`；满足进入边沿则对 `onTrue` 逐个调用 CommandService（`source=AUTOMATION, requestedBy=null, automationRuleId=ruleId, timeoutMs` 默认 30s），退出边沿调用 `onFalse`；写 `iot_automation_log`（engine=BACKEND，success 依据入队动作是否成功，detail 记录每个 action 的 commandId/结果/错误）。**触发产生的命令执行结果以命令回执为准；自动化日志的 success 表示动作命令已成功创建/入队，不表示设备已执行物理动作**——detail 里区分 requested/accepted/executed 如需要，但 v1.0 字段以日志 DTO 为准。
- 若设备离线，CreateCommand 抛出 DEVICE_OFFLINE，自动化日志 success=false + detail error=DEVICE_OFFLINE；不重试；下次边沿需重新进入。
- BACKEND 自动化用于云侧编排；设备本地基础自动化（DEVICE 引擎）不得依赖它。

## 5. 配置流（desired / applied）

```mermaid
sequenceDiagram
  actor Adm as ADMIN
  participant API as Config API
  participant DB as PostgreSQL
  participant OUT as MQTT Publisher
  participant B as EMQX
  participant D as ESP32
  Adm->>API: PUT /devices/esp32-main/config {expectedVersion:1, config:{telemetryIntervalMs:5000, heartbeatIntervalMs:30000}}
  API->>DB: SELECT ... FOR UPDATE; version==expectedVersion?
  alt version 不匹配
    API-->>Adm: 409 CONFIG_VERSION_CONFLICT
  else
  API->>DB: UPDATE desired config, config_version=new；同事务把旧 PENDING outbox 置 SUPERSEDED，插入新 config outbox (PENDING, messageId=M, 完整快照)
  DB-->>API: COMMIT
  API-->>Adm: 200 ConfigDto {configVersion:new, appliedVersion:old, ...}
  end
  Note over DB,OUT: 提交后由独立 Outbox Dispatcher 异步派发，HTTP 响应不等待发布
  OUT->>DB: 取 next_attempt_at 到期的 PENDING 行
  OUT->>B: publish .../config retained QoS1 (messageId=M, data.configVersion=new)
  B-->>OUT: PUBACK
  OUT->>DB: outbox.status=SENT（失败则保留 PENDING 并记录 last_error_code / next_attempt_at）
  B->>D: config snapshot (retained, delivered at subscribe/reconnect)
  D->>D: configVersion > appliedVersion 才校验/应用并写 NVS
  D-->>B: event config_applied correlationId=M {configVersion:new, success:true}
  B-->>API: 合法入站 → appliedVersion=new
  API-->>Adm: WS config.status (cause=APPLIED)
```

- 配置更新、`config_version+1`、把同主题旧 PENDING outbox 置 `SUPERSEDED`、插入新的 `PENDING` outbox 行在**同一个数据库事务**提交（详见 [DATABASE_DESIGN.md](../database/DATABASE_DESIGN.md) §3.10）。HTTP 200 只表示 desired 已提交，不等待 MQTT 发布或设备应用。提交后独立 Outbox Dispatcher 异步发布；Broker 不可达或 PUBACK 失败不回滚 desired/HTTP 成功结果，`last_error_code=CONFIG_PUBLISH_FAILED`，保留 PENDING 并按退避重试同一 messageId。仅最新待发快照保留为 PENDING。
- 设备只在 `configVersion > appliedVersion`（首次 appliedVersion 为 null 也视为小于任何 ≥1 的版本）时校验、应用并写入 NVS，成功后 applied 更新；对相同或更低版本不重写 NVS，回 `config_applied` `success=true` 且 `configVersion=当前 appliedVersion`（保证乱序重放幂等）。应用失败回 `success=false, error.code=CONFIG_APPLY_FAILED`。
- 应用失败（NVS 写入/校验失败）回 `config_applied success=false error.code=CONFIG_APPLY_FAILED`，appliedVersion 保持旧值并继续用旧可用配置运行（若连旧配置都没有则用编译默认并告警）。
- 后端 `appliedVersion` 只由 `config_applied` 更新；UI 显示 desired vs applied 差异与“同步中”。设备离线时修改 config 允许（retained 在它重连时送达）。

## 6. 自动化流

### 6.1 DEVICE（设备本地）

```mermaid
sequenceDiagram
  actor Adm as ADMIN
  participant API as RuleService
  participant DB as PostgreSQL
  participant OUT as MQTT Publisher
  participant B as EMQX
  participant D as ESP32 RuleEngine
  participant HW as 执行器
  Adm->>API: POST/PUT/PATCH rule (engine=DEVICE)
  API->>DB: 校验规则定义/版本/最多16条 enabled；更新 version，automation_version+1
  API->>OUT: 重建该设备 enabled 全量 rules 快照 → .../automation retained (automationVersion)
  OUT->>B: publish snapshot
  B->>D: 上线/重连即接收 retained snapshot
  D->>D: automationVersion>appliedVersion? 校验/替换 → 重新初始化边沿状态 → 评估
  D-->>B: event automation_applied correlationId=M
  B-->>API: 更新 automationAppliedVersion
  loop 每个遥测采样 / 本地传感器更新
    D->>D: automatic 时按 metric 更新边沿/迟滞/冷却
    D->>D: 满足进入/退出 → actions → 执行器 → 更新 state
    D-->>B: event automation_executed {ruleId,ruleVersion,edge,success,...}
    D-->>B: state（若输出变化）
  end
```

- 规则快照由后端在 DEVICE 规则成功新增/删除/修改或 enabled 集合实际变化时重建；`automationVersion` **按设备**单调递增（只有会产生新快照的实际变更才能使该设备版本 +1；只读或 BACKEND 规则写入不影响该版本，以 [AUTOMATION_PROTOCOL.md](../protocol/AUTOMATION_PROTOCOL.md) 为准）。
- 设备仅应用 `automationVersion > appliedVersion` 的更高版本；重放旧 retain 不覆盖新规则；相同版本幂等。应用失败保留旧规则并报告 `automation_applied success=false error=AUTOMATION_APPLY_FAILED`。
- 规则一旦下发与云端无关：ESP32 断网仍按最近一次成功的本地规则快照运行。**这是约束：不得将本地基础自动化改为依赖云端**。
- 只有 `mode=automatic` 时评估；切到 manual 立即停止评估、不撤销已执行动作；切回 automatic 按当前值重建边沿（不补发历史触发）。
- `automation_executed` 事件后端只记账/写日志，不回写设备状态（设备自己会发 state）。

### 6.2 BACKEND（后端）

- 后端规则保存于 `iot_automation_rule`（engine=BACKEND），不进入设备快照；只由已落库的有效遥测入站（§4.1）触发；动作是创建 `source=AUTOMATION` 的命令并走正常命令流（需要设备在线；离线 → 日志失败）。
- v1.0 的 trigger 只有 `telemetry`（metric 为 temperature/humidity/pressure/illuminance/presence 之一）的边沿条件；**明确不支持 schedule/cron/时间触发、跨设备条件、多条件复合或持续时间**，文档和界面不得暗示这些能力。
- 后端规则也受 `enabled` 控制，与设备模式无关；本地 `manual` 只影响 DEVICE 规则。
- 评估引擎重启后 `iot_automation_runtime` 持久化边沿状态，避免重启误触发。若运行时行缺失，按 `active=false`、`last_triggered_at=NULL` 的初始状态处理；**下一条合法遥测即按正常边沿规则评估，没有“首条只建立基线”的例外**。完整语义见 [AUTOMATION_PROTOCOL.md](../protocol/AUTOMATION_PROTOCOL.md) §3.10。

## 7. 消息级幂等与顺序

- **入站去重唯一闸门**：`iot_mqtt_message.message_id` 主键。所有 `source=esp32` 的入站消息（ack/result/telemetry/state/event/availability）在同一事务中先 `INSERT ... ON CONFLICT DO NOTHING`，影响 0 行即视为重复并丢弃，不再做业务处理和 WS 推送（可以 DEBUG 日志）。
- **入站处理顺序**由 MQTT 客户端回调串行化（至少保证**每设备**严格串行，也允许全局单线程），避免同一设备的 state 与 result 乱序并发写库。
- **出站**：同一逻辑消息只使用一个 messageId。`command` 在发布失败/未得到 PUBACK 时**不自动重试**（过期即 TIMEOUT，需用户以新 commandId 重试）；`config`/`automation` 由 outbox 以同 messageId 退避重试到 PUBACK（设备与后端均按 messageId 幂等）。
- **跨主题乱序**：result 可能先于 state 到达，两者写不同表；`successful result` 不改 state；state 到达后才会刷新当前状态。UI 在 result 已成功但 state 未到时可以 `command success` + 旧 state 短暂并存，这是符合 ADR-02 的最终一致，不报错。
- **迟到判定**：以消息 `timestamp` 与服务器收到时间比较不做业务拒绝（除极端未来/过去）；late 在 command_result 处理阶段基于当前终态判定，不在入站时丢弃（晚到但设备仍执行成功的结果应保留诊断）。

## 8. 安全与凭证流

- 用户登录 `POST /api/v1/auth/login` → 校验 BCrypt 哈希 → 返回 JWT（HS256 或更高，仅在 header `Authorization: Bearer` 发送）→ 每次 API 请求经 Spring Security 校验签名/有效期/账户启用；REST 与 WS CONNECT 共用同一 JWT 校验器。
- 设备 MQTT 使用独立账号，ACL 只允许 publish 自己的 ack/result/telemetry/state/event/availability，subscribe 自己的 command/config/automation；后端使用后端账号发布 command/config/automation 并订阅上行。禁止 `#` 通配 subscribe、匿名访问。
- 密码、JWT secret、Broker 凭证从环境变量/`.env` 读取，不写代码/文档正文/提交 Git。文档中的 `dev-only` 示例仅为本地占位。

## 9. 事务边界（后端关键不变量）

| 操作 | 必须原子 |
| --- | --- |
| inbound 去重 | `iot_mqtt_message` insert + 该消息投影/结果记录/日志写入同一事务 |
| telemetry | 去重 + 多指标 insert + `latest_telemetry` 条件 upsert 同事务；WS 在提交后 |
| command 创建 | `iot_command` insert（CREATED）+ 审计日志同事务；MQTT publish 在提交后（非事务资源） |
| command 状态迁移 | 条件 UPDATE `WHERE status IN(nonterminal)` 行锁；同事务写 result/时间戳/审计；提交后再 WS |
| state | 去重 + 整份覆盖 `iot_device_state` + 实际变化时插 `iot_device_state_history` + 刷新 `last_seen_at` 同事务；提交后 WS |
| config 更新 | 锁设备/配置行 + 校验 expectedVersion + desired 更新/config_version+1 + supersede 旧 PENDING + 插新 config outbox 同事务；提交后由 dispatcher 异步发布；appliedVersion 只由 config_applied 更新 |
| 规则更新 | 锁设备行 + 规则实体乐观锁 + DEVICE 快照版本递增 + outbox supersede/insert 同事务；BACKEND 规则只写规则/运行态，不写 outbox；提交后由 dispatcher 异步发布 |
| command 发布（非 outbox） | 先 COMMIT CREATED → 直接 publish → PUBACK 后无事务条件 UPDATE 为 PUBLISHED；失败/未知留痕，不做自动重试 |
| outbox 派发 | 不把 MQTT I/O 放入数据库事务：提交后 dispatcher 取 PENDING → publish → 仅 PUBACK 成功后标记 SENT；失败保留 PENDING 记录错误/退避；业务事务从不等待它 |

> 详细模块/类职责与事务注解见 [MODULE_DESIGN.md](MODULE_DESIGN.md)；表字段见 [DATABASE_DESIGN.md](../database/DATABASE_DESIGN.md)。
