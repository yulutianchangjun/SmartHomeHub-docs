-- =====================================================================
-- Phase 7 增量迁移：设备 SN + 用户-设备绑定表（适用已有 graduation_thesis 数据库）
-- 执行：psql "$env:DATABASE_URL" -v ON_ERROR_STOP=1 -f docs/database/migrations/phase7_device_binding.sql
-- 可重复执行（IF NOT EXISTS / ON CONFLICT）。
-- =====================================================================
BEGIN;

ALTER TABLE iot_device ADD COLUMN IF NOT EXISTS sn VARCHAR(32);

-- 为既有设备逐行生成不重复的 SN；后续新增设备由列默认表达式自动生成。
UPDATE iot_device
   SET sn = 'SHH-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12))
 WHERE sn IS NULL;

ALTER TABLE iot_device ALTER COLUMN sn SET DEFAULT ('SHH-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12)));
ALTER TABLE iot_device ALTER COLUMN sn SET NOT NULL;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'uq_iot_device_sn') THEN
        ALTER TABLE iot_device ADD CONSTRAINT uq_iot_device_sn UNIQUE (sn);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_iot_device_sn_format') THEN
        ALTER TABLE iot_device ADD CONSTRAINT ck_iot_device_sn_format CHECK (sn ~ '^[A-Z0-9][A-Z0-9-]{5,31}$');
    END IF;
END $$;

COMMENT ON COLUMN iot_device.sn IS '设备唯一序列号，INSERT 时由数据库默认表达式随机生成，用户凭 SN 绑定；不随 MQTT 报文变化';

CREATE TABLE IF NOT EXISTS iot_user_device (
    id          BIGINT GENERATED ALWAYS AS IDENTITY,
    user_id     BIGINT       NOT NULL REFERENCES sys_user (id) ON DELETE CASCADE,
    device_id   VARCHAR(32)  NOT NULL REFERENCES iot_device (device_id) ON DELETE CASCADE,
    bound_at    TIMESTAMPTZ  NOT NULL DEFAULT now(),
    CONSTRAINT pk_iot_user_device PRIMARY KEY (id),
    CONSTRAINT uq_iot_user_device_user_device UNIQUE (user_id, device_id)
);
CREATE INDEX IF NOT EXISTS idx_iot_user_device_device ON iot_user_device (device_id);
COMMENT ON TABLE iot_user_device IS '用户-设备绑定关系；POST /devices/bind 按 SN 建联，DELETE /devices/{id}/binding 解除';

-- 兼容旧版使用体验：现有 ADMIN 自动绑定当前已存在的默认设备，后续新用户/其他设备仍需 SN 绑定。
INSERT INTO iot_user_device (user_id, device_id)
SELECT u.id, d.device_id FROM sys_user u CROSS JOIN iot_device d
 WHERE u.username = 'admin' AND d.device_id = 'esp32-main'
ON CONFLICT (user_id, device_id) DO NOTHING;

COMMIT;
