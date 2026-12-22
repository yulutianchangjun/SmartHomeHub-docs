-- =====================================================================
-- 智能环境监测与控制系统 · PostgreSQL 16 + TimescaleDB 2.x
-- V1.0 初始数据库结构（全新数据库执行一次；不是迁移脚本）
--
-- 配套说明：DATABASE_DESIGN.md / ER_DIAGRAM.md / seed.sql
-- 执行：psql "$env:DATABASE_URL" -v ON_ERROR_STOP=1 -f docs/database/schema.sql
--
-- 约定：
--   * 所有时间是 TIMESTAMPTZ（UTC 含义）；设备信封毫秒时间戳由应用转 Instant。
--   * 数据库只存投影/事实，不存 JWT、密码明文、Wi-Fi 凭据、Broker 凭据。
--   * 业务枚举用 CHECK 固化；JSON 正文的精细校验在应用 JSON Schema 层。
--   * 不建任何会悄悄修改历史数据的触发器；事务边界与锁由应用 Service 明确持有。
-- =====================================================================

CREATE EXTENSION IF NOT EXISTS timescaledb;

-- =====================================================================
-- 1. 用户与审计
-- =====================================================================

CREATE TABLE sys_user (
    id               BIGINT GENERATED ALWAYS AS IDENTITY,
    username         VARCHAR(50)  NOT NULL,
    password_hash    VARCHAR(100) NOT NULL,
    display_name     VARCHAR(80)  NOT NULL,
    role             VARCHAR(16)  NOT NULL DEFAULT 'USER',
    enabled          BOOLEAN      NOT NULL DEFAULT TRUE,
    last_login_at    TIMESTAMPTZ,
    created_at       TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at       TIMESTAMPTZ  NOT NULL DEFAULT now(),
    CONSTRAINT pk_sys_user PRIMARY KEY (id),
    CONSTRAINT uq_sys_user_username UNIQUE (username),
    CONSTRAINT ck_sys_user_username_len CHECK (char_length(btrim(username)) BETWEEN 3 AND 50),
    CONSTRAINT ck_sys_user_display_name_len CHECK (char_length(btrim(display_name)) BETWEEN 1 AND 80),
    CONSTRAINT ck_sys_user_role CHECK (role IN ('ADMIN', 'USER')),
    CONSTRAINT ck_sys_user_password_hash_present CHECK (char_length(password_hash) > 0)
);
COMMENT ON TABLE sys_user IS '登录账号；初始 ADMIN 由后端启动时按环境变量引导（不写入 seed），后端口令为 BCrypt 哈希';

CREATE INDEX idx_sys_user_role_enabled ON sys_user (role, enabled);

-- =====================================================================
-- 2. 设备、能力、期望配置、最新状态
-- =====================================================================

CREATE TABLE iot_device (
    device_id                   VARCHAR(32) PRIMARY KEY,
    sn                          VARCHAR(32)  NOT NULL DEFAULT ('SHH-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12))),
    name                        VARCHAR(100) NOT NULL,
    model                       VARCHAR(100) NOT NULL,
    firmware_version            VARCHAR(32),
    availability                VARCHAR(16)  NOT NULL DEFAULT 'UNKNOWN',
    last_seen_at                TIMESTAMPTZ,
    availability_changed_at     TIMESTAMPTZ,
    automation_version          INTEGER      NOT NULL DEFAULT 0,
    automation_applied_version  INTEGER,
    created_at                  TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at                  TIMESTAMPTZ  NOT NULL DEFAULT now(),
    CONSTRAINT ck_iot_device_id_pattern CHECK (device_id ~ '^[a-z0-9][a-z0-9-]{2,31}$'),
    CONSTRAINT uq_iot_device_sn UNIQUE (sn),
    CONSTRAINT ck_iot_device_sn_format CHECK (sn ~ '^[A-Z0-9][A-Z0-9-]{5,31}$'),
    CONSTRAINT ck_iot_device_availability CHECK (availability IN ('UNKNOWN', 'ONLINE', 'OFFLINE')),
    CONSTRAINT ck_iot_device_automation_versions CHECK (
        automation_version >= 0
        AND (automation_applied_version IS NULL
             OR (automation_applied_version >= 0 AND automation_applied_version <= automation_version))
    )
);
COMMENT ON TABLE  iot_device IS '设备主数据；配置版本存于 iot_device_config（不重复存放），state 存于 iot_device_state';
COMMENT ON COLUMN iot_device.availability IS '持久化的可用性状态机结果；REST online 是响应时实时判断';
COMMENT ON COLUMN iot_device.automation_version IS 'DEVICE 规则集 desired 版本，只增；BACKEND 规则写入不影响';
COMMENT ON COLUMN iot_device.automation_applied_version IS '设备确认已应用的版本；从未确认 NULL（读作 0），不得大于 desired';
COMMENT ON COLUMN iot_device.sn IS '设备唯一序列号，INSERT 时由数据库默认表达式随机生成，用户凭 SN 绑定；不随 MQTT 报文变化';

-- Phase7：用户与设备绑定关系。绑定只是归属/可见性关系，不引入设备级权限位；
-- 一个用户可以绑定多台设备，一台设备也可以被多个用户绑定。
CREATE TABLE iot_user_device (
    id          BIGINT GENERATED ALWAYS AS IDENTITY,
    user_id     BIGINT       NOT NULL REFERENCES sys_user (id) ON DELETE CASCADE,
    device_id   VARCHAR(32)  NOT NULL REFERENCES iot_device (device_id) ON DELETE CASCADE,
    bound_at    TIMESTAMPTZ  NOT NULL DEFAULT now(),
    CONSTRAINT pk_iot_user_device PRIMARY KEY (id),
    CONSTRAINT uq_iot_user_device_user_device UNIQUE (user_id, device_id)
);
CREATE INDEX idx_iot_user_device_device ON iot_user_device (device_id);
COMMENT ON TABLE iot_user_device IS '用户-设备绑定关系；POST /devices/bind 按 SN 建联，DELETE /devices/{id}/binding 解除';

CREATE TABLE iot_device_capability (
    device_id      VARCHAR(32)  NOT NULL REFERENCES iot_device (device_id) ON DELETE CASCADE,
    component      VARCHAR(32)  NOT NULL,
    action         VARCHAR(64)  NOT NULL,
    description    VARCHAR(200) NOT NULL,
    enabled        BOOLEAN      NOT NULL DEFAULT TRUE,
    params_schema  JSONB        NOT NULL,
    updated_at     TIMESTAMPTZ  NOT NULL DEFAULT now(),
    CONSTRAINT pk_iot_device_capability PRIMARY KEY (device_id, component, action),
    CONSTRAINT ck_iot_device_capability_component CHECK (char_length(btrim(component)) > 0),
    CONSTRAINT ck_iot_device_capability_action CHECK (char_length(btrim(action)) > 0),
    CONSTRAINT ck_iot_device_capability_schema_object CHECK (jsonb_typeof(params_schema) = 'object')
);
COMMENT ON TABLE iot_device_capability IS '能力目录/白名单，仅 enabled=true 的 component.action 可创建命令；params_schema 约束 params';

CREATE TABLE iot_device_config (
    device_id               VARCHAR(32) PRIMARY KEY REFERENCES iot_device (device_id) ON DELETE CASCADE,
    config_version          INTEGER     NOT NULL DEFAULT 1,
    applied_version         INTEGER,
    telemetry_interval_ms   INTEGER     NOT NULL DEFAULT 5000,
    heartbeat_interval_ms   INTEGER     NOT NULL DEFAULT 30000,
    updated_at              TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT ck_iot_device_config_version CHECK (config_version >= 1),
    CONSTRAINT ck_iot_device_config_applied CHECK (
        applied_version IS NULL OR (applied_version >= 0 AND applied_version <= config_version)
    ),
    CONSTRAINT ck_iot_device_config_telemetry_interval CHECK (telemetry_interval_ms BETWEEN 2000 AND 3600000),
    CONSTRAINT ck_iot_device_config_heartbeat_interval CHECK (heartbeat_interval_ms BETWEEN 5000 AND 600000)
);
COMMENT ON TABLE iot_device_config IS '期望配置。PUT config 锁 iot_device 行后乐观锁更新 config_version；applied_version 只由 config_applied success=true 推进';

CREATE TABLE iot_device_state (
    device_id        VARCHAR(32) PRIMARY KEY REFERENCES iot_device (device_id) ON DELETE CASCADE,
    state_json       JSONB       NOT NULL,
    reported_at      TIMESTAMPTZ NOT NULL,
    last_message_id  VARCHAR(64) NOT NULL,
    updated_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT ck_iot_device_state_object CHECK (jsonb_typeof(state_json) = 'object'),
    CONSTRAINT ck_iot_device_state_message_id CHECK (last_message_id ~ '^[A-Za-z0-9._:-]{8,64}$')
);
COMMENT ON TABLE iot_device_state IS '仅由合法 state 完整快照更新的当前投影；绝不由 command_result.state 写入';
COMMENT ON COLUMN iot_device_state.updated_at IS '后端收到并接受当前快照的服务器时间；REST stateReceivedAt';

CREATE TABLE iot_device_state_history (
    id           BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    device_id    VARCHAR(32) NOT NULL REFERENCES iot_device (device_id) ON DELETE CASCADE,
    state_json   JSONB       NOT NULL,
    reported_at  TIMESTAMPTZ NOT NULL,
    recorded_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT ck_iot_device_state_history_object CHECK (jsonb_typeof(state_json) = 'object')
);
COMMENT ON TABLE iot_device_state_history IS '完整状态快照只在 state_json 实际变化时追加一行；同值/仅时间变化不追加';

CREATE INDEX idx_iot_device_state_history_device_time
    ON iot_device_state_history (device_id, recorded_at DESC, id DESC);

-- =====================================================================
-- 3. 命令与设备回执
-- =====================================================================

CREATE TABLE iot_command (
    command_id          UUID         NOT NULL DEFAULT gen_random_uuid(),
    device_id           VARCHAR(32)  NOT NULL REFERENCES iot_device (device_id) ON DELETE RESTRICT,
    component           VARCHAR(32)  NOT NULL,
    action              VARCHAR(64)  NOT NULL,
    params              JSONB        NOT NULL,
    status              VARCHAR(16)  NOT NULL DEFAULT 'CREATED',
    source              VARCHAR(16)  NOT NULL DEFAULT 'API',
    requested_by        BIGINT       REFERENCES sys_user (id) ON DELETE SET NULL,
    automation_rule_id  UUID,
    timeout_ms          INTEGER      NOT NULL DEFAULT 30000,
    expires_at          TIMESTAMPTZ  NOT NULL,
    created_at          TIMESTAMPTZ  NOT NULL DEFAULT now(),
    published_at        TIMESTAMPTZ,
    acked_at            TIMESTAMPTZ,
    executing_at        TIMESTAMPTZ,
    finished_at         TIMESTAMPTZ,
    error_code          VARCHAR(64),
    error_message       TEXT,
    CONSTRAINT pk_iot_command PRIMARY KEY (command_id),
    CONSTRAINT ck_iot_command_status CHECK (
        status IN ('CREATED', 'PUBLISHED', 'RECEIVED', 'EXECUTING', 'SUCCEEDED', 'FAILED', 'TIMEOUT')
    ),
    CONSTRAINT ck_iot_command_source CHECK (
        source IN ('MOBILE', 'DESKTOP', 'AUTOMATION', 'SYSTEM', 'API')
    ),
    CONSTRAINT ck_iot_command_source_links CHECK (
        (source = 'AUTOMATION' AND requested_by IS NULL AND automation_rule_id IS NOT NULL)
        OR (source <> 'AUTOMATION' AND automation_rule_id IS NULL)
    ),
    CONSTRAINT ck_iot_command_params_object CHECK (jsonb_typeof(params) = 'object'),
    CONSTRAINT ck_iot_command_timeout CHECK (timeout_ms BETWEEN 1000 AND 120000),
    CONSTRAINT ck_iot_command_expiry CHECK (expires_at > created_at),
    CONSTRAINT ck_iot_command_error_pair CHECK (
        (error_code IS NULL AND error_message IS NULL) OR error_code IS NOT NULL
    )
);
COMMENT ON TABLE iot_command IS '命令写模型与审计。不建 automation_rule_id 外键：规则可物理删除，命令仍需保留规则 ID 溯源。acked_at 对应 ACK accepted；不另设 received_at 列';
COMMENT ON COLUMN iot_command.requested_by IS '普通用户发起者；AUTOMATION 必须 NULL。用户停用不删；sys_user 真删时 SET NULL';
COMMENT ON COLUMN iot_command.expires_at IS 'created_at + timeout_ms，由创建事务写入服务器时间；终态与 ACK/Result 处理均检查';

CREATE INDEX idx_iot_command_device_created
    ON iot_command (device_id, created_at DESC, command_id DESC);
CREATE INDEX idx_iot_command_created
    ON iot_command (created_at DESC, command_id DESC);
CREATE INDEX idx_iot_command_status_created
    ON iot_command (status, created_at DESC, command_id DESC);
CREATE INDEX idx_iot_command_active_expiry
    ON iot_command (expires_at)
    WHERE status IN ('CREATED', 'PUBLISHED', 'RECEIVED', 'EXECUTING');
CREATE INDEX idx_iot_command_automation_rule
    ON iot_command (automation_rule_id)
    WHERE automation_rule_id IS NOT NULL;

CREATE TABLE iot_command_result (
    message_id       VARCHAR(64) NOT NULL,
    command_id       UUID        NOT NULL REFERENCES iot_command (command_id) ON DELETE CASCADE,
    success          BOOLEAN     NOT NULL,
    reported_state   JSONB,
    error_code       VARCHAR(64),
    error_message    TEXT,
    reported_at      TIMESTAMPTZ NOT NULL,
    received_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    late             BOOLEAN     NOT NULL DEFAULT FALSE,
    CONSTRAINT pk_iot_command_result PRIMARY KEY (message_id),
    CONSTRAINT ck_iot_command_result_message_id CHECK (message_id ~ '^[A-Za-z0-9._:-]{8,64}$'),
    CONSTRAINT ck_iot_command_result_state_object CHECK (
        reported_state IS NULL OR jsonb_typeof(reported_state) = 'object'
    ),
    CONSTRAINT ck_iot_command_result_success_state CHECK (NOT success OR reported_state IS NOT NULL),
    CONSTRAINT ck_iot_command_result_error_pair CHECK (
        (success AND error_code IS NULL AND error_message IS NULL)
        OR ((NOT success) AND error_code IS NOT NULL AND error_message IS NOT NULL)
    )
);
COMMENT ON TABLE iot_command_result IS '每个通过入站校验且 messageId 未重复的 command_result 留一行；reported_state 只是单组件回执，不是 iot_device_state';
COMMENT ON COLUMN iot_command_result.reported_at IS '设备信封 timestamp；received_at 是服务器接收时间';
COMMENT ON COLUMN iot_command_result.late IS 'true=命令终态/过期后收到的审计行，不改变终态；每个 command 至多一个 late=false';

CREATE UNIQUE INDEX uq_iot_command_result_current
    ON iot_command_result (command_id)
    WHERE late = FALSE;
CREATE INDEX idx_iot_command_result_command_received
    ON iot_command_result (command_id, received_at DESC, message_id);

-- =====================================================================
-- 4. 自动化：规则、运行态、日志
-- =====================================================================

CREATE TABLE iot_automation_rule (
    rule_id        UUID         NOT NULL DEFAULT gen_random_uuid(),
    device_id      VARCHAR(32)  NOT NULL REFERENCES iot_device (device_id) ON DELETE CASCADE,
    name           VARCHAR(80)  NOT NULL,
    description    VARCHAR(500),
    engine         VARCHAR(16)  NOT NULL,
    enabled        BOOLEAN      NOT NULL DEFAULT TRUE,
    version        INTEGER      NOT NULL DEFAULT 1,
    priority       INTEGER      NOT NULL,
    trigger        JSONB        NOT NULL,
    condition      JSONB        NOT NULL,
    on_true        JSONB        NOT NULL,
    on_false       JSONB,
    cooldown_ms    INTEGER      NOT NULL DEFAULT 0,
    created_at     TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at     TIMESTAMPTZ  NOT NULL DEFAULT now(),
    CONSTRAINT pk_iot_automation_rule PRIMARY KEY (rule_id),
    CONSTRAINT ck_iot_automation_rule_name CHECK (char_length(btrim(name)) BETWEEN 1 AND 80),
    CONSTRAINT ck_iot_automation_rule_engine CHECK (engine IN ('DEVICE', 'BACKEND')),
    CONSTRAINT ck_iot_automation_rule_version CHECK (version >= 1),
    CONSTRAINT ck_iot_automation_rule_priority CHECK (priority BETWEEN 0 AND 1000),
    CONSTRAINT ck_iot_automation_rule_cooldown CHECK (cooldown_ms BETWEEN 0 AND 3600000),
    CONSTRAINT ck_iot_automation_rule_trigger_object CHECK (jsonb_typeof(trigger) = 'object'),
    CONSTRAINT ck_iot_automation_rule_condition_object CHECK (jsonb_typeof(condition) = 'object'),
    CONSTRAINT ck_iot_automation_rule_on_true_array CHECK (jsonb_typeof(on_true) = 'array'),
    CONSTRAINT ck_iot_automation_rule_on_false_array CHECK (
        on_false IS NULL OR jsonb_typeof(on_false) = 'array'
    )
);
COMMENT ON TABLE iot_automation_rule IS '规则定义。version 是实体乐观锁；DEVICE 规则成功实际变更还会在同事务把 iot_device.automation_version+1';
COMMENT ON COLUMN iot_automation_rule.priority IS '数值越大越后执行；相同 priority 按 rule_id 升序（执行顺序按升序）';
COMMENT ON COLUMN iot_automation_rule.description IS '可选说明，v1.0 上限 500 字符';

CREATE INDEX idx_iot_automation_rule_order
    ON iot_automation_rule (device_id, engine, priority, rule_id);
CREATE INDEX idx_iot_automation_rule_enabled
    ON iot_automation_rule (device_id, engine, priority, rule_id)
    WHERE enabled;
COMMENT ON INDEX idx_iot_automation_rule_enabled IS '同设备同引擎 enabled ≤16 由应用在持有 iot_device 行锁的事务中检查，不是 DB 约束';

CREATE TABLE iot_automation_log (
    log_id             BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    rule_id            UUID         NOT NULL,
    rule_name          VARCHAR(80)  NOT NULL,
    rule_version       INTEGER      NOT NULL,
    device_id          VARCHAR(32)  NOT NULL REFERENCES iot_device (device_id) ON DELETE RESTRICT,
    engine             VARCHAR(16)  NOT NULL,
    edge               VARCHAR(16)  NOT NULL,
    success            BOOLEAN      NOT NULL,
    error_code         VARCHAR(64),
    triggered_at       TIMESTAMPTZ  NOT NULL,
    detail             JSONB        NOT NULL DEFAULT '{}'::jsonb,
    event_message_id   VARCHAR(96),
    created_at         TIMESTAMPTZ  NOT NULL DEFAULT now(),
    CONSTRAINT ck_iot_automation_log_engine CHECK (engine IN ('DEVICE', 'BACKEND')),
    CONSTRAINT ck_iot_automation_log_edge CHECK (edge IN ('activated', 'deactivated')),
    CONSTRAINT ck_iot_automation_log_rule_version CHECK (rule_version >= 1),
    CONSTRAINT ck_iot_automation_log_detail_object CHECK (jsonb_typeof(detail) = 'object'),
    CONSTRAINT ck_iot_automation_log_error_pair CHECK (
        (success AND error_code IS NULL) OR ((NOT success) AND error_code IS NOT NULL)
    )
);
COMMENT ON TABLE iot_automation_log IS '规则执行审计。rule_id 无外键（规则物理删除后仍可查），rule_name/rule_version 为执行时快照';
COMMENT ON COLUMN iot_automation_log.event_message_id IS '幂等键：DEVICE 用事件 messageId；BACKEND 用稳定 trigger 键（可含 :metric），没有则 NULL';
COMMENT ON COLUMN iot_automation_log.triggered_at IS 'DEVICE 取 automation_executed 信封 timestamp；BACKEND 取处理时刻';

CREATE UNIQUE INDEX uq_iot_automation_log_event
    ON iot_automation_log (device_id, event_message_id, rule_id, edge)
    WHERE event_message_id IS NOT NULL;
CREATE INDEX idx_iot_automation_log_triggered
    ON iot_automation_log (triggered_at DESC, log_id DESC);
CREATE INDEX idx_iot_automation_log_device_triggered
    ON iot_automation_log (device_id, triggered_at DESC, log_id DESC);
CREATE INDEX idx_iot_automation_log_rule_triggered
    ON iot_automation_log (rule_id, triggered_at DESC, log_id DESC);

CREATE TABLE iot_automation_runtime (
    rule_id            UUID        PRIMARY KEY REFERENCES iot_automation_rule (rule_id) ON DELETE CASCADE,
    active             BOOLEAN     NOT NULL DEFAULT FALSE,
    last_triggered_at  TIMESTAMPTZ,
    updated_at         TIMESTAMPTZ NOT NULL DEFAULT now()
);
COMMENT ON TABLE iot_automation_runtime IS '仅 BACKEND 规则的持久边沿/冷却状态；DEVICE 规则不建行。规则更新事务内重置 active=false,last_triggered_at=NULL';
COMMENT ON COLUMN iot_automation_runtime.active IS '当前条件是否为 true；缺失行按 false 处理，不设“首次只建基线”特例';

-- =====================================================================
-- 5. 设备事件、操作日志、入站消息去重与原文
-- =====================================================================

CREATE TABLE iot_device_event (
    event_id       BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    message_id     VARCHAR(64)  NOT NULL,
    device_id      VARCHAR(32)  NOT NULL REFERENCES iot_device (device_id) ON DELETE CASCADE,
    event_type     VARCHAR(40)  NOT NULL,
    severity       VARCHAR(8)   NOT NULL,
    occurred_at    TIMESTAMPTZ  NOT NULL,
    received_at    TIMESTAMPTZ  NOT NULL DEFAULT now(),
    payload        JSONB        NOT NULL,
    CONSTRAINT uq_iot_device_event_message UNIQUE (message_id),
    CONSTRAINT ck_iot_device_event_message_id CHECK (message_id ~ '^[A-Za-z0-9._:-]{8,64}$'),
    CONSTRAINT ck_iot_device_event_type CHECK (event_type ~ '^[a-z][a-z0-9_]{1,39}$'),
    CONSTRAINT ck_iot_device_event_severity CHECK (severity IN ('INFO', 'WARN', 'ERROR')),
    CONSTRAINT ck_iot_device_event_payload_object CHECK (jsonb_typeof(payload) = 'object')
);
COMMENT ON TABLE iot_device_event IS '已通过 schema 校验的 event.data 投影。occurred_at=信封 timestamp，payload=原始 data 对象（不含信封）';
COMMENT ON COLUMN iot_device_event.message_id IS '一条 event 一行（UNIQUE），同 messageId 在 iot_mqtt_message 已先去重';

CREATE INDEX idx_iot_device_event_occurred
    ON iot_device_event (occurred_at DESC, event_id DESC);
CREATE INDEX idx_iot_device_event_device_occurred
    ON iot_device_event (device_id, occurred_at DESC, event_id DESC);
CREATE INDEX idx_iot_device_event_device_type_occurred
    ON iot_device_event (device_id, event_type, occurred_at DESC, event_id DESC);
CREATE INDEX idx_iot_device_event_device_severity_occurred
    ON iot_device_event (device_id, severity, occurred_at DESC, event_id DESC);

CREATE TABLE iot_operation_log (
    id             BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id        BIGINT       REFERENCES sys_user (id) ON DELETE SET NULL,
    username       VARCHAR(80)  NOT NULL,
    action         VARCHAR(64)  NOT NULL,
    resource_type  VARCHAR(32)  NOT NULL,
    resource_id    VARCHAR(128),
    method         VARCHAR(8)   NOT NULL,
    path           TEXT         NOT NULL,
    ip_address     VARCHAR(45),
    result         VARCHAR(16)  NOT NULL,
    error_code     VARCHAR(64),
    request_id     VARCHAR(64)  NOT NULL,
    detail         JSONB        NOT NULL DEFAULT '{}'::jsonb,
    created_at     TIMESTAMPTZ  NOT NULL DEFAULT now(),
    CONSTRAINT ck_iot_operation_log_result CHECK (result IN ('SUCCESS', 'FAILURE')),
    CONSTRAINT ck_iot_operation_log_detail_object CHECK (jsonb_typeof(detail) = 'object')
);
COMMENT ON TABLE iot_operation_log IS 'append-only 操作审计；只 INSERT，无 UPDATE/DELETE API。绝不写密码、token、Authorization 头或凭据';
COMMENT ON COLUMN iot_operation_log.username IS '事件发生时的账号/提交用户名快照；系统任务可为 system；登录失败也可写入';
COMMENT ON COLUMN iot_operation_log.ip_address IS 'IPv4/IPv6 文本，最长 45 字符；由后端可信地取连接信息，不信任转发头';

CREATE INDEX idx_iot_operation_log_created
    ON iot_operation_log (created_at DESC, id DESC);
CREATE INDEX idx_iot_operation_log_user_created
    ON iot_operation_log (user_id, created_at DESC, id DESC);
CREATE INDEX idx_iot_operation_log_action_created
    ON iot_operation_log (action, created_at DESC, id DESC);

CREATE TABLE iot_mqtt_message (
    message_id      VARCHAR(64)  PRIMARY KEY,
    message_type    VARCHAR(16)  NOT NULL,
    device_id       VARCHAR(32)  NOT NULL REFERENCES iot_device (device_id) ON DELETE CASCADE,
    topic           VARCHAR(256) NOT NULL,
    correlation_id  VARCHAR(64),
    received_at     TIMESTAMPTZ  NOT NULL DEFAULT now(),
    raw_payload     JSONB        NOT NULL,
    CONSTRAINT ck_iot_mqtt_message_id CHECK (message_id ~ '^[A-Za-z0-9._:-]{8,64}$'),
    CONSTRAINT ck_iot_mqtt_message_type CHECK (
        message_type IN ('command_ack', 'command_result', 'telemetry', 'state', 'event', 'availability')
    ),
    CONSTRAINT ck_iot_mqtt_message_correlation_id CHECK (
        correlation_id IS NULL OR correlation_id ~ '^[A-Za-z0-9._:-]{8,64}$'
    ),
    CONSTRAINT ck_iot_mqtt_message_raw_object CHECK (jsonb_typeof(raw_payload) = 'object')
);
COMMENT ON TABLE iot_mqtt_message IS '合法入站设备的 messageId 去重闸门 + 原始信封审计（含 valid=false 的遥测原始读数）。同事务先 INSERT ... ON CONFLICT DO NOTHING；本表不建业务外键';
COMMENT ON COLUMN iot_mqtt_message.message_type IS 'envelope.type 全称（command_ack/command_result/telemetry/state/event/availability），不是 ack/result 缩写';
COMMENT ON COLUMN iot_mqtt_message.raw_payload IS '完整 envelope 原样 JSONB；invalid telemetry 的读数只可在此保留，不入 iot_telemetry/latest_telemetry';

CREATE INDEX idx_iot_mqtt_message_received_at ON iot_mqtt_message (received_at);
CREATE INDEX idx_iot_mqtt_message_device_received ON iot_mqtt_message (device_id, received_at DESC);
CREATE INDEX idx_iot_mqtt_message_correlation ON iot_mqtt_message (correlation_id) WHERE correlation_id IS NOT NULL;

-- =====================================================================
-- 6. 遥测：TimescaleDB hypertable + 最新值投影
-- =====================================================================

CREATE TABLE iot_telemetry (
    id             BIGINT GENERATED ALWAYS AS IDENTITY,
    message_id     VARCHAR(64)     NOT NULL,
    device_id      VARCHAR(32)     NOT NULL,
    metric         VARCHAR(16)     NOT NULL,
    value_numeric  DOUBLE PRECISION,
    value_boolean  BOOLEAN,
    unit           VARCHAR(16)     NOT NULL,
    recorded_at    TIMESTAMPTZ     NOT NULL,
    received_at    TIMESTAMPTZ     NOT NULL DEFAULT now(),
    CONSTRAINT pk_iot_telemetry PRIMARY KEY (id, recorded_at),
    CONSTRAINT uq_iot_telemetry_sample UNIQUE (message_id, metric, recorded_at),
    CONSTRAINT ck_iot_telemetry_metric CHECK (
        metric IN ('temperature', 'humidity', 'pressure', 'illuminance', 'presence')
    ),
    CONSTRAINT ck_iot_telemetry_value_shape CHECK (
        (metric = 'presence' AND value_boolean IS NOT NULL AND value_numeric IS NULL AND unit = 'boolean')
        OR (metric = 'temperature' AND value_boolean IS NULL AND value_numeric IS NOT NULL
            AND value_numeric BETWEEN -40 AND 85 AND unit = 'celsius')
        OR (metric = 'humidity' AND value_boolean IS NULL AND value_numeric IS NOT NULL
            AND value_numeric BETWEEN 0 AND 100 AND unit = 'percent')
        OR (metric = 'pressure' AND value_boolean IS NULL AND value_numeric IS NOT NULL
            AND value_numeric BETWEEN 300 AND 1100 AND unit = 'hPa')
        OR (metric = 'illuminance' AND value_boolean IS NULL AND value_numeric IS NOT NULL
            AND value_numeric BETWEEN 0 AND 65535 AND unit = 'lux')
    )
);
COMMENT ON TABLE iot_telemetry IS '只存 valid=true 的读数，一条 telemetry 最多 5 个 metric 各一行；按 recorded_at 7 天 chunk，raw 保留 30 天';
COMMENT ON COLUMN iot_telemetry.recorded_at IS 'envelope.timestamp（采样时刻，UTC）；received_at 是后端接收时刻';
COMMENT ON COLUMN iot_telemetry.value_numeric IS 'temperature/humidity/pressure/illuminance 的有效数值；presence 时为 NULL';
COMMENT ON COLUMN iot_telemetry.value_boolean IS '仅 presence 使用；其它 metric 为 NULL';

-- 必须是普通表时先建；转换后主键/唯一约束已包含分区列 recorded_at（Timescale 要求）。
SELECT create_hypertable(
    'iot_telemetry',
    'recorded_at',
    chunk_time_interval => INTERVAL '7 days',
    if_not_exists => TRUE
);

CREATE INDEX idx_iot_telemetry_device_metric_time
    ON iot_telemetry (device_id, metric, recorded_at DESC);

-- TimescaleDB 2.x：只保留 30 天 raw chunks；不预建连续聚合，历史分桶查询即时 time_bucket()。
SELECT add_retention_policy('iot_telemetry', INTERVAL '30 days', if_not_exists => TRUE);

CREATE TABLE latest_telemetry (
    device_id      VARCHAR(32)      NOT NULL REFERENCES iot_device (device_id) ON DELETE CASCADE,
    metric         VARCHAR(16)      NOT NULL,
    value_numeric  DOUBLE PRECISION,
    value_boolean  BOOLEAN,
    unit           VARCHAR(16)      NOT NULL,
    recorded_at    TIMESTAMPTZ      NOT NULL,
    received_at    TIMESTAMPTZ      NOT NULL,
    message_id     VARCHAR(64)      NOT NULL,
    CONSTRAINT pk_latest_telemetry PRIMARY KEY (device_id, metric),
    CONSTRAINT ck_latest_telemetry_metric CHECK (
        metric IN ('temperature', 'humidity', 'pressure', 'illuminance', 'presence')
    ),
    CONSTRAINT ck_latest_telemetry_value_shape CHECK (
        (metric = 'presence' AND value_boolean IS NOT NULL AND value_numeric IS NULL AND unit = 'boolean')
        OR (metric = 'temperature' AND value_boolean IS NULL AND value_numeric IS NOT NULL
            AND value_numeric BETWEEN -40 AND 85 AND unit = 'celsius')
        OR (metric = 'humidity' AND value_boolean IS NULL AND value_numeric IS NOT NULL
            AND value_numeric BETWEEN 0 AND 100 AND unit = 'percent')
        OR (metric = 'pressure' AND value_boolean IS NULL AND value_numeric IS NOT NULL
            AND value_numeric BETWEEN 300 AND 1100 AND unit = 'hPa')
        OR (metric = 'illuminance' AND value_boolean IS NULL AND value_numeric IS NOT NULL
            AND value_numeric BETWEEN 0 AND 65535 AND unit = 'lux')
    )
);
COMMENT ON TABLE latest_telemetry IS '每个 device+metric 一条最新且 valid=true 的读数；从未收到/只有 invalid 时无行；旧 recorded_at 不得覆盖新值';

-- =====================================================================
-- 7. 可靠性 outbox（config / automation 快照；命令不走 outbox）
-- =====================================================================

CREATE TABLE iot_mqtt_outbox (
    message_id         VARCHAR(64)  PRIMARY KEY,
    message_type       VARCHAR(16)  NOT NULL,
    device_id          VARCHAR(32)  NOT NULL REFERENCES iot_device (device_id) ON DELETE CASCADE,
    topic              VARCHAR(256) NOT NULL,
    payload            JSONB        NOT NULL,
    retain             BOOLEAN      NOT NULL DEFAULT TRUE,
    qos                SMALLINT     NOT NULL DEFAULT 1,
    status             VARCHAR(16)  NOT NULL DEFAULT 'PENDING',
    attempts           INTEGER      NOT NULL DEFAULT 0,
    next_attempt_at    TIMESTAMPTZ  NOT NULL DEFAULT now(),
    last_error_code    VARCHAR(64),
    last_error_message TEXT,
    created_at         TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at         TIMESTAMPTZ  NOT NULL DEFAULT now(),
    sent_at            TIMESTAMPTZ,
    CONSTRAINT ck_iot_mqtt_outbox_message_id CHECK (message_id ~ '^[A-Za-z0-9._:-]{8,64}$'),
    CONSTRAINT ck_iot_mqtt_outbox_message_type CHECK (message_type IN ('config', 'automation')),
    CONSTRAINT ck_iot_mqtt_outbox_status CHECK (status IN ('PENDING', 'SENT', 'SUPERSEDED')),
    CONSTRAINT ck_iot_mqtt_outbox_attempts CHECK (attempts >= 0),
    CONSTRAINT ck_iot_mqtt_outbox_retain CHECK (retain = TRUE),
    CONSTRAINT ck_iot_mqtt_outbox_qos CHECK (qos = 1),
    CONSTRAINT ck_iot_mqtt_outbox_payload_object CHECK (jsonb_typeof(payload) = 'object')
);
COMMENT ON TABLE iot_mqtt_outbox IS '期望态事务 outbox；config/automation 快照保留 true + QoS1。成功 PUBACK 才 SENT；重试不会丢最新配置/规则状态';
COMMENT ON COLUMN iot_mqtt_outbox.payload IS '完整 envelope（含 schemaVersion/messageId/correlationId/type=config|automation/data）';
COMMENT ON COLUMN iot_mqtt_outbox.next_attempt_at IS '失败后按指数退避（上限 60 秒）由派发器更新；PENDING 行按此列扫描';

CREATE UNIQUE INDEX uq_iot_mqtt_outbox_pending_topic
    ON iot_mqtt_outbox (topic)
    WHERE status = 'PENDING';
CREATE INDEX idx_iot_mqtt_outbox_due
    ON iot_mqtt_outbox (next_attempt_at, created_at)
    WHERE status = 'PENDING';
CREATE INDEX idx_iot_mqtt_outbox_device_created
    ON iot_mqtt_outbox (device_id, created_at DESC);
