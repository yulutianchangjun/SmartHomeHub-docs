# 数据库 ER 图（V1.0）

> 配套：[DATABASE_DESIGN.md](DATABASE_DESIGN.md) · [schema.sql](schema.sql) · [seed.sql](seed.sql)
>
> 图示只列主键、外键与关键列；完整列/约束/索引见 `schema.sql`。实线是**数据库外键**；虚线是**逻辑引用（没有 FOREIGN KEY，属于设计选择）**。

## 1. 关系总图

```mermaid
erDiagram
    SYS_USER ||--o{ IOT_COMMAND : "requested_by (nullable FK)"
    SYS_USER ||--o{ IOT_OPERATION_LOG : "user_id (nullable FK)"

    IOT_DEVICE ||--|| IOT_DEVICE_CONFIG : "config 1:1"
    IOT_DEVICE ||--o{ IOT_DEVICE_CAPABILITY : "capabilities"
    IOT_DEVICE ||--o| IOT_DEVICE_STATE : "current snapshot (0..1)"
    IOT_DEVICE ||--o{ IOT_DEVICE_STATE_HISTORY : "state changes"
    IOT_DEVICE ||--o{ IOT_COMMAND : "targets"
    IOT_DEVICE ||--o{ IOT_DEVICE_EVENT : "reports"
    IOT_DEVICE ||--o{ IOT_AUTOMATION_RULE : "owns"
    IOT_DEVICE ||--o{ IOT_TELEMETRY : "telemetry (logical FK)"
    IOT_DEVICE ||--o{ LATEST_TELEMETRY : "latest per metric"
    IOT_DEVICE ||--o{ IOT_MQTT_MESSAGE : "inbound dedupe/raw"
    IOT_DEVICE ||--o{ IOT_MQTT_OUTBOX : "config/automation snapshots"

    IOT_COMMAND ||--o{ IOT_COMMAND_RESULT : "results incl. late"
    IOT_AUTOMATION_RULE ||--o| IOT_AUTOMATION_RUNTIME : "BACKEND rules only"
    IOT_AUTOMATION_RULE |o..o{ IOT_AUTOMATION_LOG : "ruleId logical, no FK"
    IOT_AUTOMATION_RULE |o..o{ IOT_COMMAND : "automationRuleId logical, no FK"
    IOT_COMMAND_RESULT }o..|| IOT_MQTT_MESSAGE : "messageId logical, no FK"
    IOT_DEVICE_EVENT }o..|| IOT_MQTT_MESSAGE : "messageId logical, no FK"
    IOT_TELEMETRY }o..|| IOT_MQTT_MESSAGE : "messageId logical, no FK"

    SYS_USER {
        bigint id PK
        varchar username UK
        varchar password_hash
        varchar display_name
        varchar role
        boolean enabled
        timestamptz last_login_at
    }

    IOT_DEVICE {
        varchar device_id PK
        varchar name
        varchar model
        varchar firmware_version
        varchar availability
        timestamptz last_seen_at
        timestamptz availability_changed_at
        integer automation_version
        integer automation_applied_version
    }

    IOT_DEVICE_CAPABILITY {
        varchar device_id PK, FK
        varchar component PK
        varchar action PK
        varchar description
        boolean enabled
        jsonb params_schema
    }

    IOT_DEVICE_CONFIG {
        varchar device_id PK, FK
        integer config_version
        integer applied_version
        integer telemetry_interval_ms
        integer heartbeat_interval_ms
    }

    IOT_DEVICE_STATE {
        varchar device_id PK, FK
        jsonb state_json
        timestamptz reported_at
        varchar last_message_id
        timestamptz updated_at
    }

    IOT_DEVICE_STATE_HISTORY {
        bigint id PK
        varchar device_id FK
        jsonb state_json
        timestamptz reported_at
        timestamptz recorded_at
    }

    IOT_COMMAND {
        uuid command_id PK
        varchar device_id FK
        varchar component
        varchar action
        jsonb params
        varchar status
        varchar source
        bigint requested_by FK
        uuid automation_rule_id
        integer timeout_ms
        timestamptz expires_at
        timestamptz created_at
        timestamptz acked_at
        timestamptz finished_at
        varchar error_code
    }

    IOT_COMMAND_RESULT {
        varchar message_id PK
        uuid command_id FK
        boolean success
        jsonb reported_state
        varchar error_code
        timestamptz reported_at
        timestamptz received_at
        boolean late
    }

    IOT_AUTOMATION_RULE {
        uuid rule_id PK
        varchar device_id FK
        varchar name
        varchar engine
        boolean enabled
        integer version
        integer priority
        jsonb trigger
        jsonb condition
        jsonb on_true
        jsonb on_false
        integer cooldown_ms
    }

    IOT_AUTOMATION_RUNTIME {
        uuid rule_id PK, FK
        boolean active
        timestamptz last_triggered_at
        timestamptz updated_at
    }

    IOT_AUTOMATION_LOG {
        bigint log_id PK
        uuid rule_id
        varchar rule_name
        integer rule_version
        varchar device_id FK
        varchar engine
        varchar edge
        boolean success
        varchar error_code
        timestamptz triggered_at
        jsonb detail
        varchar event_message_id
    }

    IOT_DEVICE_EVENT {
        bigint event_id PK
        varchar message_id UK
        varchar device_id FK
        varchar event_type
        varchar severity
        timestamptz occurred_at
        timestamptz received_at
        jsonb payload
    }

    IOT_OPERATION_LOG {
        bigint id PK
        bigint user_id FK
        varchar username
        varchar action
        varchar resource_type
        varchar resource_id
        varchar method
        varchar result
        varchar request_id
        jsonb detail
    }

    IOT_TELEMETRY {
        bigint id PK
        timestamptz recorded_at PK
        varchar message_id
        varchar device_id
        varchar metric
        double value_numeric
        boolean value_boolean
        varchar unit
        timestamptz received_at
    }

    LATEST_TELEMETRY {
        varchar device_id PK, FK
        varchar metric PK
        double value_numeric
        boolean value_boolean
        varchar unit
        timestamptz recorded_at
        timestamptz received_at
        varchar message_id
    }

    IOT_MQTT_MESSAGE {
        varchar message_id PK
        varchar message_type
        varchar device_id FK
        varchar topic
        varchar correlation_id
        timestamptz received_at
        jsonb raw_payload
    }

    IOT_MQTT_OUTBOX {
        varchar message_id PK
        varchar message_type
        varchar device_id FK
        varchar topic
        jsonb payload
        smallint qos
        boolean retain
        varchar status
        integer attempts
        timestamptz next_attempt_at
        timestamptz sent_at
    }
```

## 2. 关系与删除语义

| 关系 | 基数 | FK / 删除策略 | 说明 |
| --- | --- | --- | --- |
| `sys_user` → `iot_command.requested_by` | 0..1 用户 : 0..N 命令 | FK，`ON DELETE SET NULL` | 用户不提供物理删除 API；自动化为 NULL。`source=AUTOMATION` 与 `automation_rule_id` 的互斥由 CHECK 保证 |
| `sys_user` → `iot_operation_log.user_id` | 0..1 用户 : 0..N 日志 | FK，`ON DELETE SET NULL` | 留 `username` 快照；日志只增 |
| `iot_device` → `iot_device_config` | 1 : 1（总有一行） | PK=Fk，CASCADE | seed 创建设备与 config；没有 config 行是数据故障 |
| `iot_device` → `iot_device_capability` | 1 : N | FK，CASCADE | 元组 `(device_id,component,action)` 唯一 |
| `iot_device` → `iot_device_state` | 1 : 0..1 | PK=FK，CASCADE | 从未上报则 0 行，不伪造默认 |
| `iot_device` → `iot_device_state_history` | 1 : N | FK，CASCADE | 只在实际变化时追加 |
| `iot_device` → `iot_command` | 1 : N | FK，RESTRICT | 设备不物删 |
| `iot_command` → `iot_command_result` | 1 : 0..N（至多 1 current） | FK，CASCADE；部分唯一 `(command_id) WHERE late=false` | late=true 可多个，仅审计 |
| `iot_device` → `iot_device_event` | 1 : N | FK，CASCADE | `message_id` 全局 UNIQUE |
| `iot_device` → `iot_automation_rule` | 1 : N | FK，CASCADE | 删除设备连带删除规则（v1.0 无该 API） |
| `iot_automation_rule` → `iot_automation_runtime` | 1 : 0..1 | PK=FK，CASCADE | **只 BACKEND 规则有行**；缺失按 inactive |
| `iot_automation_rule` → `iot_automation_log.rule_id` | 1 : 0..N | **无 FK（逻辑引用）** | 规则物理删除后日志仍可查询；日志存 ruleName/ruleVersion 快照 |
| `iot_automation_rule` → `iot_command.automation_rule_id` | 0..1 : 0..N | **无 FK（逻辑引用）** | 命令来源追溯不因删规则丢失；非 AUTOMATION 必 NULL |
| `iot_device` → `iot_telemetry` | 1 : N | **无 FK** | 超表只存 valid 值；消息已校验过 device 存在 |
| `iot_device` → `latest_telemetry` | 1 : 0..5 | FK，CASCADE | 每 `(device_id,metric)` 一行，仅有效值 |
| `iot_device` → `iot_mqtt_message` | 1 : N | FK，CASCADE | 入站消息原文/去重，30 天清理只删行不级联业务表 |
| `iot_device` → `iot_mqtt_outbox` | 1 : N | FK，CASCADE | 每 topic 至多一个 PENDING（部分唯一索引） |
| `iot_mqtt_message.message_id` → 各投影表 `message_id` | 1 : 0..N（逻辑） | **无 FK** | state 的 last_message_id、command_result/event/telemetry 的 message_id 都不是外键，避免保留期清理被阻挡 |

## 3. 关键可选性与状态

- `iot_device_state` 可 0 行；`iot_device_state_history` 也随之为 0。
- `iot_device.automation_applied_version`、`iot_device_config.applied_version`、`sys_user.last_login_at`、`iot_device.firmware_version`、`iot_device.last_seen_at` 等可为 NULL；REST 用 `null` 表示「从未发生」，不能用 0/默认值伪造。
- `iot_command` 的 `published_at` / `acked_at` / `executing_at` / `finished_at` 按状态迁移才非 NULL；终态未必有所有时间。
- `iot_command_result.late=true` 的多个行属于审计历史；`late=false` 的行**至多一条**（唯一部分索引）。
- `iot_automation_log.event_message_id` 可 NULL；只在非 NULL 时参与 `(device_id,event_message_id,rule_id,edge)` 的幂等唯一约束。
- `iot_mqtt_outbox.status='PENDING'` 时每个 `topic` 仅一行（`uq_iot_mqtt_outbox_pending_topic`），supersede 旧 PENDING 后才能插新行。
- `iot_mqtt_message` 只存通过入站校验的 6 类设备消息（`command_ack` / `command_result` / `telemetry` / `state` / `event` / `availability`）；backend 发出的消息原文在 outbox（config/automation）中，不在本表。

## 4. TimescaleDB 特别说明

`iot_telemetry` 是 hypertable，分区列 `recorded_at`；其主键 `(id, recorded_at)` 和唯一约束 `(message_id, metric, recorded_at)` 都包含分区列，满足 TimescaleDB 对 hypertable 唯一约束的要求。其余 16 张表是普通表。`create_hypertable` 在表创建后由 [schema.sql](schema.sql) 调用；retention policy 30 天亦在那里设置。
