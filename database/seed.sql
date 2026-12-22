-- =====================================================================
-- 智能环境监测与控制系统 · V1.0 最小种子数据（可重复执行）
--
-- 用法（schema.sql 之后）：psql "$env:DATABASE_URL" -v ON_ERROR_STOP=1 -f docs/database/seed.sql
--
-- 幂等策略：
--   * 设备/配置：INSERT ... ON CONFLICT DO NOTHING —— 重跑不重置运行中的版本、
--     在线状态、last_seen、已应用版本，也不覆盖管理员后来保存的期望配置。
--   * 能力目录：以 (device_id,component,action) 为键 upsert 定义；不产生重复。
--   * 不写 sys_user（初始 ADMIN 只能由后端从 ADMIN_USERNAME/ADMIN_PASSWORD 环境变量
--     引导，禁止在 seed 中写死任何明文密码/哈希）；不写示例规则、不写遥测/命令。
-- =====================================================================

BEGIN;

-- 默认设备 esp32-main；可用性为 UNKNOWN 直至设备真正发布 availability。
INSERT INTO iot_device (device_id, name, model, firmware_version, availability,
                        automation_version, automation_applied_version)
VALUES ('esp32-main', '实验室环境感知与控制终端', 'ESP32-WROOM-32', NULL, 'UNKNOWN', 0, NULL)
ON CONFLICT (device_id) DO NOTHING;

-- 配置版本 1 = 初始合法期望快照，applied_version=NULL 表示设备尚未确认。
-- telemetryIntervalMs=5000，heartbeatIntervalMs=30000。
INSERT INTO iot_device_config (device_id, config_version, applied_version,
                               telemetry_interval_ms, heartbeat_interval_ms)
VALUES ('esp32-main', 1, NULL, 5000, 30000)
ON CONFLICT (device_id) DO NOTHING;

-- 能力目录为可执行白名单；params_schema 只约束 params 对象（与 COMMAND_SPECIFICATION §2 一致）。
-- 7 条能力全部 enabled=true；没有 setSpeed/setTone/setContent/setEffect 等假想能力。
INSERT INTO iot_device_capability
    (device_id, component, action, description, enabled, params_schema)
VALUES
    ('esp32-main', 'fan', 'setPower',
     '开关风扇（GPIO26 低边 MOSFET；仅开/关，无 PWM 调速）', TRUE,
     '{"type":"object","properties":{"value":{"type":"boolean"}},"required":["value"],"additionalProperties":false}'::jsonb),

    ('esp32-main', 'ambient_light', 'setPower',
     '设置环境灯逻辑开关（不改亮度与颜色）', TRUE,
     '{"type":"object","properties":{"value":{"type":"boolean"}},"required":["value"],"additionalProperties":false}'::jsonb),

    ('esp32-main', 'ambient_light', 'setBrightness',
     '设置环境灯亮度（0–100，按公式重算实际输出）', TRUE,
     '{"type":"object","properties":{"value":{"type":"integer","minimum":0,"maximum":100}},"required":["value"],"additionalProperties":false}'::jsonb),

    ('esp32-main', 'ambient_light', 'setColor',
     '设置环境灯 RGB 颜色（各 0–255，不自动开灯）', TRUE,
     '{"type":"object","properties":{"value":{"type":"object","properties":{"r":{"type":"integer","minimum":0,"maximum":255},"g":{"type":"integer","minimum":0,"maximum":255},"b":{"type":"integer","minimum":0,"maximum":255}},"required":["r","g","b"],"additionalProperties":false}},"required":["value"],"additionalProperties":false}'::jsonb),

    ('esp32-main', 'buzzer', 'setPower',
     '开关有源蜂鸣器（2.4kHz 固定；仅开关，无频率/音量）', TRUE,
     '{"type":"object","properties":{"value":{"type":"boolean"}},"required":["value"],"additionalProperties":false}'::jsonb),

    ('esp32-main', 'display', 'setPower',
     'OLED 逻辑显示开关（VCC 始终供电；无内容/亮度控制）', TRUE,
     '{"type":"object","properties":{"value":{"type":"boolean"}},"required":["value"],"additionalProperties":false}'::jsonb),

    ('esp32-main', 'device', 'setMode',
     '切换本地自动化模式：automatic 或 manual', TRUE,
     '{"type":"object","properties":{"value":{"type":"string","enum":["automatic","manual"]}},"required":["value"],"additionalProperties":false}'::jsonb)
ON CONFLICT (device_id, component, action) DO UPDATE
SET description   = EXCLUDED.description,
    params_schema = EXCLUDED.params_schema,
    enabled       = EXCLUDED.enabled,
    updated_at    = now();

COMMIT;
