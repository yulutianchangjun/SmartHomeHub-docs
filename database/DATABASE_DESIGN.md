# 数据库设计（V1.0）

> 配套：[ER_DIAGRAM.md](ER_DIAGRAM.md) · [schema.sql](schema.sql) · [seed.sql](seed.sql) · [REST_API.md](../api/REST_API.md) · [AUTOMATION_PROTOCOL.md](../protocol/AUTOMATION_PROTOCOL.md) · [COMMAND_SPECIFICATION.md](../protocol/COMMAND_SPECIFICATION.md) · [DEVICE_STATE.md](../protocol/DEVICE_STATE.md) · [MQTT_PROTOCOL.md](../protocol/MQTT_PROTOCOL.md)

## 1. 范围、选型与约定

- **数据库**：PostgreSQL 16 + TimescaleDB 2.x。普通关系表保存配置、命令、规则与审计；仅 `iot_telemetry` 是 TimescaleDB hypertable。
- **一个写入口**：只有后端 service 写数据库；四端和 ESP32 不直接连库。设备事实只来自已通过 §5 顺序校验的 MQTT 入站消息。
- **初始 DDL**：[schema.sql](schema.sql) 是新库初始化脚本（不是可重复迁移脚本，不做 `DROP`）；Phase 2 接入迁移工具后以版本化迁移执行同一结构。[seed.sql](seed.sql) 可重复执行。
- **时间**：列类型统一 `TIMESTAMPTZ`；应用把 MQTT 的 UTC epoch 毫秒转换为 `Instant`。`*_at` 的服务器列用后端时钟与同一事务的 `now()`；设备 `reportedAt`/`recordedAt`/`occurredAt` 用信封 `timestamp`。两类时间不混用。
- **标识**：`sys_user.id`、`event_id`、`log_id`、`operation_log.id` 是 BIGINT 自增，REST 中以十进制字符串输出；`command_id`/`rule_id` 是 UUID；`device_id` 匹配 `^[a-z0-9][a-z0-9-]{2,31}$`；MQTT `message_id`/`correlation_id` 匹配 `^[A-Za-z0-9._:-]{8,64}$`。
- **JSONB**：payload 先由 `docs/protocol/schemas/*.schema.json` 校验，再由应用投影到列。DB 的 CHECK 只兜底结构（对象/数组、范围、枚举）；不会用触发器替代业务状态机。
- **约束层次**：唯一/PK/外键/范围/枚举尽量在 DB；需要读其他行的规则（≤16 条 enabled 规则、在线判断、CAS 状态迁移等）在持有行锁的事务里由 Service 执行。数据库不建会隐式改历史的 trigger。
- **不存秘密**：无 JWT、明文密码、Wi-Fi 凭据、Broker 凭据。`sys_user.password_hash` 只存 BCrypt 哈希。

## 2. 表清单

| 分组 | 表 | 键 | 作用 |
| --- | --- | --- | --- |
| 身份 | `sys_user` | `id`；`username` UNIQUE | 登录账号、角色、启用状态 |
| 设备 | `iot_device` | `device_id` PK | 设备元数据、可用性、自动化 desired/applied 版本 |
| 设备 | `iot_user_device` | `(user_id,device_id)` UNIQUE；`id` PK | Phase 7：用户-设备绑定（访问隔离） |
| 设备 | `iot_device_capability` | `(device_id,component,action)` PK | 7 条命令能力白名单与 paramsSchema |
| 设备 | `iot_device_config` | `device_id` PK | 期望配置、configVersion/appliedVersion |
| 状态 | `iot_device_state` | `device_id` PK | 当前完整状态投影（仅 `state` 消息可写） |
| 状态 | `iot_device_state_history` | `id` PK | 状态实际变化时的时间线 |
| 命令 | `iot_command` | `command_id` PK | 命令状态机与来源 |
| 命令 | `iot_command_result` | `message_id` PK；每个 command 至多一条 `late=false` | 设备结果回执、迟到审计 |
| 自动化 | `iot_automation_rule` | `rule_id` PK | DEVICE/BACKEND 规则；`version` 乐观锁 |
| 自动化 | `iot_automation_runtime` | `rule_id` PK | 仅 BACKEND 的持久 `active`/冷却状态 |
| 自动化 | `iot_automation_log` | `log_id` PK | 规则执行审计（规则删除后保留） |
| 设备 | `iot_device_event` | `event_id` PK；`message_id` UNIQUE | 已校验 event.data 的投影 |
| 审计 | `iot_operation_log` | `id` PK | append-only 用户操作审计 |
| 遥测 | `iot_telemetry` | PK `(id,recorded_at)`；UNIQUE `(message_id,metric,recorded_at)` | Timescale 超表；仅 valid 读数 |
| 遥测 | `latest_telemetry` | `(device_id,metric)` PK | 最新有效值投影；不覆盖较旧 `recordedAt` |
| MQTT | `iot_mqtt_message` | `message_id` PK | 入站去重闸门 + 原始信封（含 invalid 读数）审计 |
| 可靠性 | `iot_mqtt_outbox` | `message_id` PK | config/automation 快照事务 outbox |

完整的列、默认值与 CHECK 见 [schema.sql](schema.sql)；下面说明每个字段的业务口径。

## 3. 表设计

### 3.1 `sys_user`

| 列 | 口径 |
| --- | --- |
| `id` | `GENERATED ALWAYS AS IDENTITY`；响应中序列化为字符串 |
| `username` | 唯一、**区分大小写**；trim 后 3–50 字符（REST 建议字符集）。不可修改 |
| `password_hash` | 只存 BCrypt（60 字符左右，预留 100）；不存明文、不返回 |
| `display_name` | trim 后 1–80 字符 |
| `role` | `ADMIN` / `USER`，默认 `USER` |
| `enabled` | false 后该账号已有 token 也不可用；不提供物理删除账号 API |
| `last_login_at` | 只在成功登录事务中更新（失败登录不动）；API `lastLoginAt` 可为 null |
| `created_at` / `updated_at` | 服务端写入时间 |

- **初始 ADMIN 不写入 seed**：由后端启动引导读取环境变量 `ADMIN_USERNAME`/`ADMIN_PASSWORD`，BCrypt 后仅在不存在时插入；不硬编码任何密码。seed 不创建用户。
- 不允许停用/降级最后一个有效 ADMIN（Service 在同事务计数并加锁，`USER_LAST_ADMIN`）。`username` 不提供改名；账号停用不删行，`requested_by` 等历史仍可关联。

### 3.2 `iot_device`

| 列 | 口径 |
| --- | --- |
| `device_id` | `esp32-main` 等；PK |
| `sn` | Phase 7：`VARCHAR(32) NOT NULL DEFAULT` 后端生成的 `SHH-`+12 位大写十六进制；UNIQUE `uq_iot_device_sn`，CHECK `sn ~ '^[A-Z0-9][A-Z0-9-]{5,31}$'`；`DeviceSummary/DeviceView.sn` 返回 |
| `name`、`model` | 种子为「实验室环境感知与控制终端」/ `ESP32-WROOM-32` |
| `firmware_version` | 首次为 NULL；`device_boot` 事件或等价的已校验固件版本字段更新 |
| `availability` | 持久状态机结果：`UNKNOWN`（初始）/`ONLINE`/`OFFLINE` |
| `last_seen_at` | 最近一次**有效**入站设备消息的服务器时间；只前进不回退 |
| `availability_changed_at` | 最近一次 availability 实际改变的时间；未改变不刷 |
| `automation_version` | DEVICE 规则集 desired 版本，初始 **0**，每次成功的实际 DEVICE 规则变更 +1；BACKEND 规则不影响 |
| `automation_applied_version` | 设备确认应用值；从未确认 NULL（读作 0），`0 ≤ applied ≤ desired` |
| `created_at` / `updated_at` | 设备行创建/最近修改（不含 state 快照更新时间，后者在 `iot_device_state.updated_at`） |

- REST `DeviceSummary.online` 不是存储列：响应时按 `availability='ONLINE'` 且 `lastSeenAt` 未超过 `max(90000ms, 3 × heartbeatIntervalMs)` 计算；创建命令前重新判断。watchdog 翻转 `availability` 时同时写 `availability_changed_at` 并触发非终态命令失败（§4.2）。
- REST `configVersion`、`appliedVersion` 来自 `iot_device_config` 的同名版本列（只该表持有，避免双份版本漂移），`DeviceSummary.updatedAt` 取设备行更新时间。
- 版本更新一律在持有设备行 `FOR UPDATE` 的事务中进行（§5）。

### 3.3 `iot_device_capability`

- 主键 `(device_id, component, action)`；`enabled=true` 才允许后端创建命令、设备也必须按自己的白名单再检查。
- `params_schema` 是 `params` JSON 对象的 JSON Schema 子集，由 seed 写入 7 条：fan.setPower、ambient_light.setPower/setBrightness/setColor、buzzer.setPower、display.setPower、device.setMode。
- `description` 中文展示（≤200）；`updated_at` 行更新时间。已停用的行不删除，以便历史/审计可读。schema 是唯一可执行参数规范，不允许在应用代码里另行放宽。

### 3.4 `iot_device_config`

| 列 | 口径 |
| --- | --- |
| `device_id` | PK + FK → `iot_device`（CASCADE） |
| `config_version` | 期望配置版本，初始 **1**，`>=1`，只增。seed 的默认值：`telemetryIntervalMs=5000`、`heartbeatIntervalMs=30000` |
| `applied_version` | 设备确认应用版本；NULL（从未确认）；`0 ≤ applied ≤ config_version`，只增 |
| `telemetry_interval_ms` | 2000–3600000；默认 5000 |
| `heartbeat_interval_ms` | 5000–600000；默认 30000 |
| `updated_at` | desired 或 applied 行状态变化时更新 |

- `PUT /devices/{deviceId}/config`：锁设备行 → 读当前 config → 检查 `expectedVersion == config_version` → 有实际变化则 `config_version + 1`、把此前同 topic 的 PENDING outbox 置 `SUPERSEDED`、插入新的 `config` outbox → 提交返回 200。**不等于设备已应用**。
- `config_applied success=true` 且 `correlationId` 对应合法 config、版本合法才可把 `applied_version` 推进到该版本（只增）；重复旧版本不倒退。`success=false` 或失败事件不改 applied。设备应用失败由事件 `config_applied{success:false}` 留痕，`ERROR_CODES.CONFIG_APPLY_FAILED` 不表示后端请求失败。
- 版本相等幂等重发按 `AUTOMATION_PROTOCOL`/事件规范回 success=true，不分配新版本；不存在的 `< applied` 版本也不得被错误地回退（参见 ERROR_CODES 中已去除的 VERSION_INVALID 说明）。

### 3.5 `iot_device_state`

- 只有通过的 `type=state` 完整快照可写：`state_json` = envelope.data，`reported_at` = envelope.timestamp，`last_message_id` = envelope.messageId，`updated_at` = 服务端接纳当前快照的时刻（REST `stateReceivedAt`）。
- 从未收到状态 → 无行，API 返回 `state=null`；**不得用默认状态伪造**。
- 投影步骤（同一事务内按设备串行）：
  1. 入站校验/去重通过后比较 `incoming.timestamp < reported_at`：旧/乱序/旧 retained → 丢弃，不改投影，记 WARN 审计（`iot_mqtt_message` 已留原文）。
  2. `incoming.timestamp >= reported_at`：`INSERT ... ON CONFLICT (device_id) DO UPDATE ... WHERE EXCLUDED.reported_at >= iot_device_state.reported_at`；相同 timestamp 以最后收到的合法快照为准。
  3. 只有新旧 `state_json` **不相等**才向 `iot_device_state_history` 追加一行（`recorded_at=now()`）。只时间变化或重复同值不追加。
- `command_result.state` 永不写此表（ADR-02）；它只存 `iot_command_result.reported_state`。`device.state` 不包含传感器读数。
- 默认/重启语义见 [DEVICE_STATE.md](../protocol/DEVICE_STATE.md)；state 内容由 JSON schema 约束，DB 只存 JSONB 对象。

### 3.6 `iot_device_state_history`

`id` 自增 PK；`device_id` FK（CASCADE）；`state_json`、`reported_at`（设备采集时刻）、`recorded_at`（服务器记录时刻）。索引 `(device_id, recorded_at DESC, id DESC)` 支持时间线。历史是“实际变化的快照”，不是每心跳的副本；v1.0 不自动清理，后续若做归档必须保留业务要求的时间线查询能力。

### 3.7 `iot_command`

状态机详见 [COMMAND_SPECIFICATION.md](../protocol/COMMAND_SPECIFICATION.md) §3；列口径：

| 列 | 口径 |
| --- | --- |
| `command_id` | UUID，后端默认 `gen_random_uuid()`，创建后不变；MQTT 信封 messageId 另生成 |
| `device_id` | FK → `iot_device`（RESTRICT，不删设备） |
| `component` / `action` / `params` | 从请求白名单验证后的值；`params` 为 object（`{"value":…}`） |
| `status` | 仅 `CREATED/PUBLISHED/RECEIVED/EXECUTING/SUCCEEDED/FAILED/TIMEOUT`；终态不可逆 |
| `source` | `MOBILE/DESKTOP/AUTOMATION/SYSTEM/API`（命令来源，不是 MQTT 信封 source） |
| `requested_by` | 发起用户 `sys_user.id`，可空；FK `ON DELETE SET NULL`；AUTOMATION 必须 NULL |
| `automation_rule_id` | 仅 `source=AUTOMATION` 非空；**无 FK**，规则物理删除后命令仍可溯源 |
| `timeout_ms` / `expires_at` | `timeout_ms` 1000–120000，默认 30000；`expires_at = created_at + timeout_ms`，创建时服务器写入 |
| `created_at` | 创建事务服务器时间 |
| `published_at` | MQTT QoS1 **PUBACK** 成功时写；不代表设备接受 |
| `acked_at` | 收到 accepted ACK（默认 stage=received）时写；不设 `received_at` 列 |
| `executing_at` | 首次 `stage=executing` 的 accepted ACK；若此前无 acked_at 同事务补齐 |
| `finished_at` | 首次进入终态（SUCCEEDED/FAILED/TIMEOUT）的服务器时间；终态后不改 |
| `error_code` / `error_message` | 终态失败的稳定错误码和展示文案；成功为 null |

约束/索引：
- `ck_iot_command_source_links`：AUTOMATION ⇔ `automation_rule_id IS NOT NULL AND requested_by IS NULL`；非 AUTOMATION 的 `automation_rule_id` 必须 NULL。`SYSTEM` 的 requested_by 可为 NULL。
- 不存 ack 单独表。`PUBLISHED→RECEIVED` 的 ACK 与后续重发只更新命令行；ACK `accepted=false`（非终态）置 FAILED，`error_code=code`。
- 超时扫描：约每秒查 `status IN non-terminal AND expires_at <= now()`；**先**在行锁下确认非终态并置 TIMEOUT，再处理回执。入站处理同时判断过期，防止调度延迟造成成功翻转。
- 索引：`(device_id, created_at DESC, command_id DESC)` 和 `(created_at DESC, command_id DESC)` 服务列表；`(status, created_at DESC, command_id DESC)`；部分索引 `(expires_at) WHERE status IN non-terminal` 服务超时扫描；`(automation_rule_id)` 供溯源。
- 说明：`ck_iot_command_expiry` 仅保证 `expires_at > created_at`；精确等值由创建事务写入（Java 用与写入的 `created_at` 同一 `now` 算 `expiresAt`）。

### 3.8 `iot_command_result`

| 列 | 口径 |
| --- | --- |
| `message_id` | PK；设备 result 的 MQTT messageId（不同重发同 ID 已在入站去重） |
| `command_id` | FK → `iot_command`（CASCADE）；索引用于取结果 |
| `success` | 设备明确回执；成功只能是设备 `success=true` |
| `reported_state` | 设备 result 单组件完整回执 JSON（对象）或 null；**绝不覆盖 `iot_device_state`** |
| `error_code` / `error_message` | `success=false` 时必填（来自 `error.code/message`）；成功时均为 null |
| `reported_at` | 设备信封 timestamp（设备上报时刻） |
| `received_at` | 后端接收/提交时间 |
| `late` | 命令已终态/已过期后才到达的 result 记 true；不改变命令终态 |

- `ck_iot_command_result_success_state`：`success=true` 必须有对象 `reported_state`；失败可为 NULL/省略（DB 仍允许对象）。
- 部分唯一索引 `uq_iot_command_result_current ON iot_command_result(command_id) WHERE late=FALSE`：每个命令至多一条生效结果；迟到的多个不同 messageId 可继续插入 `late=true` 作诊断。
- 处理：锁命令行 → 若非终态且 `now < expires_at`，根据 success 置 SUCCEEDED/FAILED、`finished_at=now`、写 error；插入 result `late=false`。若命令已终态或已过期 → 可写 `late=true` 行，但不改任何 command 状态/时间/错误码。是否过期用 `now >= expires_at` 判定为已过期。
- `result.state` 将原样转为 REST CommandResultDto.state；命令成功后设备会另行发 `state` 完整快照，客户端以 state 为准。
- 索引 `(command_id, received_at DESC, message_id)` 供查询/诊断。

### 3.9 `iot_automation_rule`

| 列 | 口径 |
| --- | --- |
| `rule_id` | UUID PK；后端生成 |
| `device_id` | FK → `iot_device` ON DELETE CASCADE；创建后不可变 |
| `name` / `description` | name 1–80（trim 非空，可重名）；description 可空，≤500 |
| `engine` | `DEVICE` 或 `BACKEND`，创建后不可改 |
| `enabled` | 默认 true；同设备同引擎 enabled ≤16（Service 在设备行锁事务中检查） |
| `version` | 规则实体乐观锁，初始 1；实际内容变更 +1（name/enabled/priority 变化也算实际变更） |
| `priority` | 0–1000；**数值越大越后执行**，相同 priority 按 `ruleId` 升序（故查询/索引升序） |
| `trigger` | JSON 对象；v1.0 只有 `{"type":"telemetry","metric":"…"}` 一种形状（DEVICE/BACKEND 相同，详见 AUTOMATION_PROTOCOL §2），不支持 schedule/cron |
| `condition` | JSON 对象（单 metric 比较，语义见 AUTOMATION_PROTOCOL §2） |
| `on_true` | JSON 数组（可空数组 = 无动作） |
| `on_false` | JSON 数组或 NULL（NULL 表示没有 deactivated 动作） |
| `cooldown_ms` | 0–3600000，默认 0，毫秒 |
| `created_at` / `updated_at` | 服务端时间 |

- 索引 `(device_id, engine, priority, rule_id)` 和同列的 `WHERE enabled` 部分索引，匹配顺序评估与 enabled 上限检查。
- 任何成功实际变更在**同一事务**里：更新规则行、`version`（规则实体）及 `updated_at`；若 DEVICE → `iot_device.automation_version + 1`、把旧 PENDING automation outbox 置 SUPERSEDED、插新 automation outbox（提交后 dispatcher 异步发布）；BACKEND → 只维护规则行/运行态，不写 outbox、不动 `automation_version`、无调度器注册。
- BACKEND 规则任何写（定义/enabled/priority/name）在规则事务内 upsert runtime 为 `active=false,last_triggered_at=NULL`；DEVICE 不建 runtime 行。规则禁用/删除不再评估（runtime 可删），重新启用按新规则 inactive 重建。
- 规则删除物理删除，日志保留（不建 log→rule FK）；命令上的 ruleId 也保留（无 FK）。对外必须通过 rule `version` 做乐观锁，过期/冲突 `RULE_VERSION_CONFLICT`。
- 创建/更新需应用层按 schema 校验；DB CHECK 只是结构兜底，不能代替规则/action `paramsSchema` 与 `≤16` 等检查。

### 3.10 `iot_automation_runtime`

- 仅 BACKEND 规则的行：`rule_id` PK/FK → rule ON DELETE CASCADE；`active` bool 默认 false（边沿当前状态），`last_triggered_at` nullable（冷却基准，处理时刻），`updated_at`。
- **缺失行视为 `active=false,last_triggered_at=NULL`**，下一条有效样本按正常规则可触发；没有“首次只建基线”的例外。进程重启仍保留 active，避免重复 onTrue。
- 每次后端样本处理需串行：按设备串行或事务内 `SELECT ... FOR UPDATE` runtime 行；`active` 变化先落库，再执行/派发动作。DEVICE 规则没有 DB runtime。

### 3.11 `iot_automation_log`

- `log_id` 自增 PK；`rule_id` **无 FK**（规则可删除）+ `rule_name`/`rule_version` 执行时快照；`device_id` FK → device RESTRICT（设备 v1.0 不删）；`engine`/`edge` CHECK；`success`、`error_code`（失败必填、成功必须 null）；`triggered_at`；`detail` JSONB object（BACKEND 为 `{metric,sampleValue,actions:[{component,action,params,success,commandId?,error?}]}`；DEVICE 存事件原 payload）；`event_message_id`；`created_at`。
- `triggered_at`：DEVICE 取 `automation_executed` 事件信封 timestamp；BACKEND 取评估处理时刻，不采用设备时间。
- `event_message_id` 幂等键：DEVICE 用事件 messageId；BACKEND 用稳定 trigger 键（可由 `messageId:metric` 组成）。唯一部分索引 `(device_id,event_message_id,rule_id,edge) WHERE event_message_id IS NOT NULL`，防止同一遥测/事件重复写日志。无该键的日志允许 NULL，不参与唯一性。
- `rule_name` 当规则已删除/查不到时的兜底为 `ruleId` 字符串（≤80）；DEVICE 事件无 ruleName 时亦同。`logId` 在 API 中是字符串。
- 索引：`(triggered_at DESC, log_id DESC)`、`(device_id, triggered_at DESC, log_id DESC)`、`(rule_id, triggered_at DESC, log_id DESC)`；成功/失败等过滤附加在上层，数据量大以后按需扩展。日志保留与业务审计同周期，v1.0 不自动删。

### 3.12 `iot_device_event`

- `event_id` 自增 PK；`message_id` UNIQUE；`device_id` FK → device CASCADE；`event_type`（小写 snake，≤40）；`severity`（`INFO/WARN/ERROR`）；`occurred_at`=**信封 timestamp**（v1.0 事件 data 无 occurredAt 字段）；`received_at`=服务端接收；`payload`=event.data 原 JSON 对象。REST 的 `data` 直接返回 payload，`eventType`/`severity` 是提取列。
- 仅合法 `type=event` 消息经去重后插入一条；`event_type` 的 v1.0 集合：device_boot、heartbeat、button_pressed、config_applied、automation_applied、automation_executed、sensor_fault。DB 不枚举固化 event_type，以允许向后兼容新增，但应用按 schema 验证。
- 事件同时驱动部分投影（§4.1）。索引：`(occurred_at DESC,event_id DESC)`、`(device_id,occurred_at DESC,event_id DESC)`、`(device_id,event_type,occurred_at DESC,event_id DESC)`、`(device_id,severity,occurred_at DESC,event_id DESC)`。

### 3.13 `iot_operation_log`

- `id` 自增 PK；`user_id` FK → sys_user `ON DELETE SET NULL`（停用不删，历史仍可读）；`username` 事件时快照（失败登录也可记录）；`action`（如 LOGIN_SUCCESS/LOGIN_FAILURE/CREATE_COMMAND/UPDATE_CONFIG/CREATE_RULE…常量由服务维护）；`resource_type`、`resource_id`（可空）、`method`、`path`、`ip_address`（≤45）、`result` SUCCESS/FAILURE、`error_code`（可空）、`request_id`、`detail` JSONB object、`created_at`。
- **append-only**：只 INSERT；无 UPDATE/DELETE API；绝不写密码、token、Authorization 头、Broker/Wi-Fi 凭据或传感器长文本。v1.0 不自动清理。
- 索引：`(created_at DESC,id DESC)`、`(user_id,created_at DESC,id DESC)`、`(action,created_at DESC,id DESC)`。

### 3.14 `iot_telemetry`（TimescaleDB hypertable）

| 列 | 口径 |
| --- | --- |
| `id` | BIGINT identity；与 `recorded_at` 组 PK（Timescale 唯一约束必须包含分区列） |
| `message_id` | 入站 telemetry messageId |
| `device_id` | 设备 ID（不建 FK，写入前设备已存在；减少 hypertable 外键负担） |
| `metric` | `temperature` / `humidity` / `pressure` / `illuminance` / `presence` |
| `value_numeric` | temperature/humidity/pressure/illuminance 的数值；presence 为 NULL |
| `value_boolean` | presence 布尔值；其它为 NULL |
| `unit` | temperature=`celsius`、humidity=`percent`、pressure=`hPa`、illuminance=`lux`、presence=`boolean` |
| `recorded_at` | = envelope.timestamp（采样/记录时刻） |
| `received_at` | 后端接收提交时刻 |

- **只插 valid=true 的读数**：一条 telemetry 的 data 有 1–5 个 metric，每个有效 metric 一行，无效 metric **不插值、不写 NULL 数值行**。invalid 的原始结构仅留在 `iot_mqtt_message.raw_payload` 审计（30 天）。
- CHECK 固化各指标的单位与合法范围：-40..85 ℃、0..100 %、300..1100 hPa、0..65535 lux、presence boolean；`value` 形状随 metric。写入前应用还需按 schema 确认 `valid=false` 不得出现在本表。
- `UNIQUE (message_id, metric, recorded_at)`（Timescale 要求包含分区列）作为重复样本兜底；同一 messageId 已在入站去重表拦住，不会重复投影。
- 建表后立即 `create_hypertable('iot_telemetry','recorded_at', chunk_time_interval => INTERVAL '7 days', if_not_exists => TRUE)`；再 `add_retention_policy('iot_telemetry', INTERVAL '30 days', if_not_exists => TRUE)`。**不预建 continuous aggregate**（ADR-09）；历史接口的 `1m`/`1h` 用 `time_bucket(interval, recorded_at)` 即时聚合；`raw` 直接按 `(device_id,metric,recorded_at)` 取数并限制窗口。
- 索引 `(device_id, metric, recorded_at DESC)` 支撑 `GET .../telemetry/history?metric=&from=&to=`；Timescale 自动维护 chunk 与 retention job。`received_at` 不用于业务时间范围（业务按 `recorded_at`）。
- 30 天 raw 保留是数据生命周期策略，不改 `raw` 接口最大窗口 2h、`1m` 24h、`1h` 30 天的校验。
- **未建连续聚合/压缩策略**：保持架构决策“不预聚合，查询即时聚合”，超表 chunk/retention 足够本轮需求；后续容量不足再单独评审。

### 3.15 `latest_telemetry`

- 每 `(device_id,metric)` 一行，PK 即此两列；FK → device CASCADE。只存 `valid=true` 最近值：`value_numeric`/`value_boolean`、`unit`、`recorded_at`、`received_at`、`message_id`。
- 入站成功投影时，仅当 `EXCLUDED.recorded_at >= latest_telemetry.recorded_at` 才 upsert（相同 recorded_at 后到者覆盖；陈旧/乱序不覆盖最新）。**从不以 invalid 值覆盖/删除**；只有 invalid 消息不会创建行。从未收到有效读数的 metric 在 `GET .../telemetry/latest` 中不存在（不捏造）。
- 与 `iot_telemetry` 的 retention 无关，latest 不会被 30 天清理；设备从未再发的情况下仍代表最后有效值。它不存历史；若要审计/查询历史必须查 `iot_telemetry`。

### 3.16 `iot_mqtt_message`（入站去重闸门 + 原文审计）

| 列 | 口径 |
| --- | --- |
| `message_id` | PK；入站信封 messageId；全局唯一 |
| `message_type` | `command_ack` / `command_result` / `telemetry` / `state` / `event` / `availability`（**envelope.type 全称**） |
| `device_id` | 已从 topic 识别并校验的设备；FK → device CASCADE |
| `topic` | 完整 MQTT topic（≤256） |
| `correlation_id` | 可空；仅 command ack/result 的 commandId、config/automation_applied 的确认 messageId 等合法值 |
| `received_at` | 后端接收/提交时刻 |
| `raw_payload` | 完整入站 envelope 的 JSONB 原样（含 schemaVersion/timestamp/source/type/data） |

- 校验顺序：长度→UTF-8/JSON→具体 type schema→topic/type 匹配→timestamp 合理（≥2000-01-01 且不早于设备超时未来 5 分钟）→**在业务事务开始 `INSERT ... ON CONFLICT (message_id) DO NOTHING`**。若 0 行（已处理）→ 直接结束，不重复业务投影/事件。通过 schema 但业务字段（如 invalid 读数）不符合语义的，也可保留原文用做审计；schema/长度/timestamp 不合格的消息不落业务表（只日志/指标）。
- **不设业务外键引用本表**，以免 30 天后清理原文时阻碍其他表；messageId 仍作为各表内的关联列。同 messageId 并发到达由 PK 保证只一个事务继续。
- 原文与去重同表；`iot_telemetry`/`latest_telemetry`/state 等业务投影在**同一事务**提交，提交后再发 WS（不把未提交数据推给客户端）。
- 保留：由后端定时/运维任务 `DELETE FROM iot_mqtt_message WHERE received_at < now() - INTERVAL '30 days'`（分批、按索引 `received_at`）；至少保留 30 天。业务去重主要靠 PK 表，超过 30 天后旧消息才可清理。

### 3.17 `iot_mqtt_outbox`（config/automation 快照的事务 outbox）

| 列 | 口径 |
| --- | --- |
| `message_id` | PK；信封 messageId（新快照新生成） |
| `message_type` | `config` 或 `automation`（不是整个 enum 的其他值） |
| `device_id` | FK → device CASCADE |
| `topic` | 目标 topic；同 device+type 的 topic 由规范确定 |
| `payload` | 完整 envelope（`schemaVersion/messageId/correlationId?/timestamp/source=backend/type/data`）JSONB |
| `retain` | v1.0 恒 TRUE（CHECK 固化） |
| `qos` | v1.0 恒 1（CHECK 固化） |
| `status` | `PENDING` / `SENT` / `SUPERSEDED` |
| `attempts` | 已失败尝试次数（≥0） |
| `next_attempt_at` | 下次可派发时间（初始 now；失败退避） |
| `last_error_code` / `last_error_message` | 最近失败原因（可空，仅诊断） |
| `created_at` / `updated_at` / `sent_at` | 创建/更新/PUBACK 成功时间（sent_at 成功后非空） |

- **写入**：config PUT、DEVICE 规则写入事务中，先 `UPDATE iot_mqtt_outbox SET status='SUPERSEDED' WHERE topic=? AND status='PENDING'`，再 insert 新 PENDING；`uq_iot_mqtt_outbox_pending_topic` 保证同 topic 最多一个 PENDING。命令不走 outbox（命令有自身状态机 + 超时）。
- **派发**：后台任务按 `next_attempt_at <= now()` + `FOR UPDATE SKIP LOCKED` 取 PENDING → QoS1 publish → 收到 PUBACK 才 `SENT`（`sent_at=now`）；失败 `attempts+1`、`last_error_*`、`next_attempt_at=now+退避`（建议指数 1→2→4→8→16→32→60s 封顶 60s）。派发成功/失败**不回写**已经提交的 config/规则 API 响应。
- `SUPERSEDED` 行保留诊断，不再发送；SENT 行不可回退。`outboxPending` 健康值=COUNT(status=PENDING)。LWT/重连后保留状态不丢：PUBACK 成功过的不必重发（Broker retained），派发前崩溃的 PENDING 会重试。
- 索引：`uq_iot_mqtt_outbox_pending_topic(topic) WHERE status='PENDING'`；`(next_attempt_at,created_at) WHERE status='PENDING'`；`(device_id,created_at DESC)`。

## 4. 入站投影路由与事务边界

### 4.1 路由表

所有类型先在**一个事务**里完成：入站校验→`iot_mqtt_message` 去重 INSERT→按下表投影→更新 `iot_device.last_seen_at=now()`（只增）→提交。提交后才广播 WS 事件；重复/被丢弃的旧数据不广播。

| inbound.type / 结果 | 必须写入/更新 | 不得做 |
| --- | --- | --- |
| `state` | `iot_device_state` 按 §3.5 upsert；实际变化才 `iot_device_state_history` | 不能由 result 推 state |
| `telemetry` | valid metric → `iot_telemetry` 每值一行 + `latest_telemetry` 条件 upsert；后端规则评估在提交后/同事务锁 runtime（§3.10） | invalid 不进 telemetry/latest；不能插补 |
| `availability` | 合法 availability 状态机更新 `iot_device.availability`、`availability_changed_at`、`last_seen_at`；offline/LWT 可导致非终态命令 `FAILED` error=COMMAND_DEVICE_OFFLINE | 不能把旧 LWT 恢复 ONLINE；online 时恢复需按状态机 |
| `event` | 插 `iot_device_event`（逐行）；按 eventType 更新：device_boot→`firmware_version`；heartbeat→last_seen；config_applied→`iot_device_config.applied_version`；automation_applied→`iot_device.automation_applied_version`；automation_executed→`iot_automation_log(engine=DEVICE)`；其它仅投影/审计 | 不能把 config/automation applied 失败当成功；不能改 command 终态（除返回外） |
| `command_ack` | 命令状态按 §3.7：accepted=true 的 received/executing 时间；accepted=false 非终态→FAILED+code/reason，acked_at=now | 不能越权改变终态；已终态 ACK 仅记录/忽略 |
| `command_result` | 需要时把命令非终态转 SUCCEEDED/FAILED 并 finished_at/error；insert `iot_command_result`；已终态/过期只 insert `late=true`，不改命令 | 绝不写 `iot_device_state`；过期的 result 不能翻盘 |

补充：
- 任何合法入站消息（含 command_ack 已被忽略的）更新 `last_seen_at`，只增；是否刷新 availability 按 [DEVICE_STATE.md](../protocol/DEVICE_STATE.md) 状态机。availability 改变写 `availability_changed_at=now`。
- `config_applied` success=true 只允许把 applied_version 推进至对应合法版本；`automation_applied` 同理只接受不超过 desired 的单调版本；失败事件不改 applied，只留事件/日志。`correlationId` 必须匹配已发出的 config/automation 消息（应用验证）。
- `telemetry` 的后端自动化评估在 telemetry 持久化成功后进行；同一设备的遥测/规则评估必须串行（§5），不能在消息事务未提交时看到半状态。
- `event` 的 `config_applied`/`automation_applied` 失败时 `error` 非空，仅审计/WS 推送和 UI 展示，不直接改期望版本。
- LWT 使用 `availability{online:false,reason:"lwt"}` 这类合法消息处理；设备重连新的 birth 消息为 `online:true`；不可仅凭 retained 旧消息“复活”。

### 4.2 关键事务与锁顺序

1. **入站消息**：`INSERT iot_mqtt_message ... ON CONFLICT DO NOTHING` 是事务第一道闸门。之后对同一 device 的投影行可 `SELECT ... FOR UPDATE`（state/state_history、command、runtime）。建议同设备入站串行（Keyed lock/串行队列或行锁），保证状态、运行态评估无读改写竞争。提交后发 WS。
2. **PUT config**：`SELECT ... FROM iot_device WHERE device_id=? FOR UPDATE` → 读/锁 `iot_device_config` → 检查 expectedVersion → 实际差异才版本 +1、supersede outbox、insert 新 PENDING → touch device.updated_at → COMMIT。锁设备行也序列化同设备的规则写入。
3. **DEVICE 规则写**：锁 `iot_device` 行 → `SELECT ... FOR UPDATE` 规则行 + 计数 enabled → 校验 version/≤16（仅针对 enabled）→ 更新规则/插入/删除 → 若实际影响 DEVICE 规则集：`automation_version=automation_version+1`，supersede 旧 automation outbox，插入新完整快照 outbox → COMMIT。**BACKEND 规则不影响 automation_version 也不发 automation 快照。**
4. **BACKEND 规则写**：锁设备/规则行，版本检查；更新后 upsert runtime(rule_id, active=false,last=null)（定义/enabled/priority/name 均重置），删除时删 runtime/规则；不碰 automation_version。调度器的注册/重载在提交后/事务事件中更新（进程内状态非权威）。
5. **Command 状态迁移**：锁 `iot_command` 行（或 CAS `UPDATE ... WHERE status IN(nonterminal) RETURNING`）再做状态机；结果行插入同事务。终态后的任何 ACK/Result 必先读已提交终态以确定 late。入站收到过期的 result 时先执行超时迁移（TIMEOUT）再写 late 行。
6. **Outbox 派发**：worker 每轮 `FOR UPDATE SKIP LOCKED` 领取到期 PENDING；publish→等 PUBACK→在事务内置 SENT/sent_at。失败更新 attempts/backoff，不把行删。多实例 worker 安全。
7. **后端自动化评估**：以设备粒度串行，事务内锁 runtime 行（缺失则 insert 默认 false 行），条件边沿→更新 active/last_triggered_at→写 log（唯一键去重）→创建命令（source=AUTOMATION, requestedBy null, ruleId、timeoutMs=30000）→提交。所有动作/日志原子性以协议 §6/§7 为准；失败的命令创建写 success=false 日志并继续后续动作。
8. **删除规则**：规则行删除 + 同事务 DEVICE automation_version+1+outbox（DEVICE 才需要）；日志/命令不留 FK 可存续。`iot_automation_runtime` 随规则级联删除。
9. 隔离级别默认 PostgreSQL `READ COMMITTED` + 上面的显式行锁/唯一约束；不依赖应用内不跨实例的锁。

## 5. 索引与查询对应（摘要）

| 查询 | 使用索引 |
| --- | --- |
| 命令列表 `deviceId`、`createdAt DESC, commandId DESC` | `idx_iot_command_device_created` 或 `idx_iot_command_created` |
| 状态筛选命令 | `idx_iot_command_status_created`；超时扫描部分索引 `idx_iot_command_active_expiry` |
| 命令结果（最多一条 current + 若干 late） | `uq_iot_command_result_current`、`idx_iot_command_result_command_received` |
| 遥测历史 metric 时间窗 | `idx_iot_telemetry_device_metric_time`（Timescale chunk 裁剪） |
| 最新有效值 | `latest_telemetry` PK `(device_id,metric)` |
| 事件列表 | `idx_iot_device_event_device_occurred` / `(occurred_at,event_id)` |
| 规则评估顺序 | `idx_iot_automation_rule_enabled`（device,engine,priority,rule_id） |
| 自动化日志 | `idx_iot_automation_log_*` 按 `triggeredAt DESC, logId DESC`；唯一 `uq_iot_automation_log_event` |
| 自动去重/原文清理 | `iot_mqtt_message` PK；`idx_iot_mqtt_message_received_at` |
| outbox 到期扫描 | `idx_iot_mqtt_outbox_due`；每 topic 唯一 PENDING |

## 6. 数据保留、清理与备份

| 数据 | 保留策略 |
| --- | --- |
| `iot_telemetry` | TimescaleDB 2.x retention policy：**30 天** raw chunks。`SELECT add_retention_policy(... INTERVAL '30 days')`；无连续聚合 |
| `iot_mqtt_message` | 后端任务按 `received_at < now() - 30 days` 分批删除（含 raw 原始遥测/所有入站原文）。保留至少 30 天；无 FK 阻挡 |
| `latest_telemetry` | 不过期（最后有效值），不因 raw 清理改变 |
| `iot_device_state` / state_history | 当前快照不过期；历史不自动清理（v1.0），未来归档另立需求 |
| `iot_command` / `iot_command_result` | 不自动清理，审计永久（v1.0）；数据增长到需要归档时单独评审 |
| `iot_automation_rule` / runtime | 规则由管理员显式删除；runtime 级联；日志保留（无 FK） |
| `iot_device_event` / `iot_automation_log` / `iot_operation_log` | 不自动清理（审计/追溯），与业务数据同周期 |

- `iot_telemetry` 的 retention job 依赖 TimescaleDB background worker；若数据库镜像关闭 job scheduler，部署必须验证 job 运行（Phase 2 验收）。
- `iot_mqtt_message` 清理要考虑自动化延迟评估窗口；30 天远大于处理时延，不会删到刚到的 pending。清理 SQL 由后端定时任务执行并记录失败/进程退出可重试。
- 备份：`pg_dump` 需同时包含 TimescaleDB 元数据扩展；不在本轮执行。备份频率/恢复目标为 Phase 2+ 运维任务。

## 7. Seed 与初始化

[seed.sql](seed.sql) 在一个事务中：

| 对象 | 种子值 |
| --- | --- |
| `iot_device` | 1 行 `esp32-main`：name=`实验室环境感知与控制终端`、model=`ESP32-WROOM-32`、firmware/ last_seen 空、availability=`UNKNOWN`、automation_version=`0`、automation_applied_version=NULL |
| `iot_device_config` | 1 行：config_version=`1`、applied_version=NULL、telemetry_interval_ms=`5000`、heartbeat_interval_ms=`30000` |
| `iot_device_capability` | 7 行全 enabled=true，params_schema 精确约束 value 类型/范围（合法参数清单见 COMMAND_SPECIFICATION §2） |
| `sys_user` | **0 行**（初始管理员只按环境变量引导创建；不写默认密码/哈希） |
| 规则、命令、遥测、事件等 | 0 行 |

- 幂等：设备和 config `ON CONFLICT DO NOTHING`（不重置运行中版本/在线状态/期望配置），能力 upsert 定义。重复执行不产生重复行。
- 完成后可核对：`SELECT count(*) FROM iot_device` =1；`iot_device_config.config_version=1`；`iot_device_capability` 按 7 条 key 齐全。seed 之后 `automation_version` 仍=0、applied_version 仍 NULL。
- 用 seed 的 capabilities 校验请求示例：全部 7 条 value schema 合法；`fan.setSpeed`、`buzzer.setTone`、`display.setContent`、`ambient_light.setEffect` 不在目录中，不可创建命令。capacity params_schema 不替代设备端自己的范围校验/在线/超时。

## 8. 验收清单与本轮验证边界

- [ ] `schema.sql` 在 PostgreSQL 16（已加载 TimescaleDB 2.x）新库执行无错；`\dt` 有 17 张表（含超表子表）；`timescaledb_information.hypertables` 有 `iot_telemetry` 且 `num_dimensions=1`、retention job 存在。
- [ ] seed 重复执行 2 次行数不增；`config_version` 仍 1；capabilities 7 条；不创建管理员、规则、遥测。
- [ ] command 的 `source=AUTOMATION` 无 requested_by 且 rule_id 非空；非 AUTOMATION 的 rule_id NULL；并发 `command_result` 只有一条 late=false；过期/终态后再到 result 只能 late=true 且 command 不变。
- [ ] state 旧 timestamp 不改 state_history；同 timestamp 最后到达覆盖；JSON 相同只 upsert current 不新增 history；result.state 永不进 state 表。
- [ ] invalid telemetry 不入 `iot_telemetry`/latest，但同事务 raw_payload 留在 `iot_mqtt_message`；raw 原文 30 天清理不会因外键失败；telemetry retention 30 天 job 生效。
- [ ] 配置更新同事务 supersede PENDING 并插入新 PENDING；同 topic 最多 1 PENDING（partial unique）；PUBACK 后 SENT；失败退避上限 60s；命令不写 outbox。
- [ ] 规则同设备同引擎 enabled ≤16、version 乐观锁、DEVICE 成功实际变更仅 +1 automation_version、BACKEND 写入不 + automation_version；日志唯一键防重复、规则删除后日志/命令可查。
- [ ] `latest_telemetry` 旧 recordedAt 不覆盖新值；从未收到/只有 invalid 的 metric 不在 REST latest 列表；30 天 raw 清理后 latest 仍保留。

**本轮验证边界（诚实披露）**：已用 sqlglot PostgreSQL 方言解析通过（无语法错误），并用临时安装的 PGlite（嵌入式 PostgreSQL/WASM，只用于校验，不进入项目依赖）实际执行了 **删去 `CREATE EXTENSION timescaledb`、`create_hypertable(...)`、`add_retention_policy(...)` 三处 TimescaleDB 专用语句后**的标准 DDL 与 `seed.sql`：成功创建 17 张表，seed 连续执行两次后仍为 1 台设备、1 条 config（config_version=1）、7 条 capability，未写入管理员。**这没有验证 TimescaleDB 扩展本身、超表转换、retention job 或真实 PostgreSQL 16 的环境行为**——当前机器没有可用 PostgreSQL 实例（`psql` 未安装且 Docker daemon 未运行）。Phase 2 首日必须在带 TimescaleDB 2.x 的 PostgreSQL 16 镜像中执行原始 `schema.sql` + `seed.sql`，通过上列验收并记录实际版本/输出；若用其他版本需先确认 `create_hypertable` / `add_retention_policy` 的签名与权限。

## 9. Phase 7 增量：设备 SN 与用户-设备绑定（2026-12-23）

本节是实际实现后对 v1.0 表结构的增量；`schema.sql` 已同步，线上/旧库用
[migrations/phase7_device_binding.sql](migrations/phase7_device_binding.sql) 应用。原有 17 张表 + 新 `iot_user_device` 共 18 张任务表。

### 9.1 `iot_device.sn`

- `VARCHAR(32) NOT NULL`，`DEFAULT 'SHH-' || upper(substr(replace(gen_random_uuid()::text,'-',''),1,12))`（新增时自动生成 16 位 SN）。
- `UNIQUE (sn)` 约束名 `uq_iot_device_sn`；`CHECK (sn ~ '^[A-Z0-9][A-Z0-9-]{5,31}$')` 约束名 `ck_iot_device_sn_format`。
- 现有种子设备 `esp32-main` 在迁移中回填，值 `SHH-D543B5E57DA6`；新 INSERT 未指定 SN 时用默认值。SN 是用户绑定/展示所用的业务标识，`device_id` 仍是协议主键。
- 迁移使用 `ADD COLUMN IF NOT EXISTS` + 回填 + SET DEFAULT/NOT NULL + 以 `pg_constraint` 存在性检查后补唯一/CHECK 约束，并包在事务里可重复执行。

### 9.2 `iot_user_device`

| 列 | 口径 |
| --- | --- |
| `id` | `BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY` |
| `user_id` | `BIGINT NOT NULL REFERENCES sys_user(id) ON DELETE CASCADE` |
| `device_id` | `VARCHAR(32) NOT NULL REFERENCES iot_device(device_id) ON DELETE CASCADE`；索引 `idx_iot_user_device_device` |
| `bound_at` | `TIMESTAMPTZ NOT NULL DEFAULT now()`；响应 `boundAt` |

- `UNIQUE (user_id, device_id)`（`uq_iot_user_device_user_device`）；主键约束 `pk_iot_user_device`；绑定用 `INSERT ... ON CONFLICT (user_id, device_id) DO NOTHING` 幂等（重复绑定返回原 boundAt），解绑 `DELETE ... WHERE user_id=? AND device_id=?` 返回“是否删除”；不删设备/历史。
- `DeviceAccessService`：`ADMIN` 绕过绑定表可访问全部设备；普通 `USER` 的 `GET /devices` 按 `selectByUserId` 过滤，带 `{deviceId}` 的读/写/命令/自动化接口统一 `requireAccess`（未绑定 403 `ACCESS_DENIED`）。绑定后无 device 内细粒度权限。
- 迁移末尾的种子体验绑定：仅当存在 `admin` 用户和 `esp32-main` 设备时 `INSERT ... ON CONFLICT DO NOTHING` 绑一条；新用户/新设备不自动绑定。本地已执行，`iot_user_device` 仅 1 行（user_id=1 → esp32-main）。
- 审计动作码 `BIND_DEVICE` / `UNBIND_DEVICE`，资源 `DEVICE_BINDING`；`iot_operation_log` 表结构不变。
- 未做自动备份/回滚演练；生产 apply 前需备份。本文档不声称生产库已迁移（仅本地开发库已迁移并实测）。
