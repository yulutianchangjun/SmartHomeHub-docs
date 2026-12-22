# Phase 3 验证记录 — 环境遥测、历史聚合与保留策略

> 记录：2026-12-22（Asia/Shanghai），用户确认开始 Phase 3 后完成。
> 对应 [DEVELOPMENT_PLAN.md](DEVELOPMENT_PLAN.md) §5 的 P3-01～P3-04 与 [TEST_PLAN.md](TEST_PLAN.md) 的 T-TEL 用例。
> **边界**：本轮没有连接真机或串口。固件编译、host 单测和载荷 Schema 校验不等于传感器/网络/GPIO 真板通过；未验项在 §5 明列。

## 1. 结论摘要

| 项目 | 状态 | 实际证据 |
|---|---|---|
| 后端遥测链路：MQTT 入站 → 校验 → 去重 → `iot_telemetry` / `latest_telemetry` → WS | ✅ 通过（模拟设备） | 真实 EMQX + 真实 TimescaleDB，30/30 自动检查；[telemetry_e2e_result.json](evidence/phase3/telemetry_e2e_result.json) |
| 遥测历史查询 raw / 1m / 1h | ✅ 通过 | 同一次 30/30：闭区间、`avg/min/max/count`、presence `trueCount/totalCount/trueRatio`、UTC `bucketStart`、窗口上限、400/404/401；空窗口另做 REST 探针见 §3.4 |
| 无效 / 部分无效 / 重复 / 乱序读数 | ✅ 通过 | 无效不写测量、不补 0/不猜值、不产生 WS；有效部分照常入库；同 messageId 仅一次；旧读数存历史但不覆盖较新 latest；同 timestamp 按 `>=` 覆盖 |
| TimescaleDB 30 天保留 + 原始消息 30 天清理 | ✅ 通过（真实 DB） | job 1000 `policy_retention` = 30 days，`last_run_status=Success`、`total_failures=0`；旧合成数据/对应 chunk 被实际删除；原始 ledger 批清理删除 2 条过期、保留 2 条未过期。见 §3.5 |
| 新增后端保留任务单元测试 | ✅ 通过 | `mvn -q test`：8 个测试、0 失败（6 个 Schema 相关 + 2 个保留任务测试） |
| ESP32 固件 Phase 3 编译 / host 测试 / Schema 校验 | ✅ 通过（未烧录） | 主代理独立复跑：`pio run -e esp32dev` SUCCESS 14.22 s；`pio test -e host` 30/30；21 条载荷通过 6 份 schema。见 §3.3 |
| 真机传感器、I²C、GPIO27 电平、NVS 掉电、真实网络 | ⛔ 未验 / 阻塞 | 无串口设备、未烧录、未接真板；`presenceActiveHigh=true` 是未经确认的默认假设。详见 §5 |

**可以说**：Phase 3 的服务端环境遥测链路、历史聚合查询与 30 天保留策略已在真实本地 PostgreSQL/TimescaleDB 16.6 + TimescaleDB 2.17.2 + EMQX 5.8.6 上用 MQTT5 模拟设备走通；固件在主机侧通过 30 个测试、实际 ESP32 交叉编译和载荷 schema 校验。

**不能说**：真板传感器已经读到有效值；已完成真实 WiFi/SNTP/MQTT 连接或 NVS 掉电恢复；全部 TEST_PLAN 用例通过；移动端/桌面端 UI 已完成；Phase 4 自动化已实现。

## 2. 本轮实现与配置

### 2.1 后端

- `iot-app-telemetry/.../MqttMessageRetentionJob.java`：按批次清理 `iot_mqtt_message` 中 `received_at` 超过保留期的原始入站记录；默认 **每 3600000 ms 执行一次、初始延迟 60000 ms、每批 1000 条、单轮最多 1000 批、保留 30 天**。全部为 `app.telemetry.cleanup.*` 配置。
- `iot-app-boot/src/main/resources/application.yml` 增加上述默认配置；仍为默认 `local` profile，默认端口 8080。
- 新增 `MqttMessageRetentionJobTest`。`mvn -q test` 通过 8 个测试（最终 `mvn -q -DskipTests package` 成功）。
- `backend_code/scripts/phase3_telemetry_e2e.py`：不内嵌任何密码，必须由环境 `PHASE3_ADMIN_PASSWORD`、`PHASE3_MQTT_DEVICE_PASSWORD` 提供；可选参数可指向报告输出路径。脚本经真实 HTTP + Paho MQTT5 驱动，30 个检查全部通过。
- 继续使用 Phase 2 已有的 `TelemetryService`、`TelemetryController`、`MqttInboundService` 落库/去重/WS 链路，没有另起并行通道；测量单位、字段、主题完全按 `docs/protocol/schemas/telemetry.schema.json` 与 REST 文档。

### 2.2 固件（`hardware_code`）

- 新增 `include/app/SensorHub.h`、`src/app/SensorHub.cpp`：AHT20（0x38，CRC/状态）、BMP280（探测 0x76→0x77，chip id 0x58，校准与补偿；BMP 的温度只用于气压补偿，**绝不上报为空气温度**）、BH1750（0x23）、LD2410C OUT（仅 GPIO27 输入，不启用 UART2，不碰 GPIO16/17）。
- 共享 I²C：SDA=GPIO21、SCL=GPIO22、100 kHz，启动扫描 0x08–0x77。`SensorConfig` 集中管理引脚/地址。**`presenceActiveHigh=true` 是未上真板确认的假设**。
- 新增 `SensorMath`、`Telemetry`、`TelemetryRuntime`、`ConfigController`、`ConfigStore` 及 `test/test_phase3/test_main.cpp`；`App.cpp` 接入 Phase 3；`Protocol.*` 扩展遥测主题；固件版本 `0.3.0-p3`。
- 遥测主题 `smarthome/v1/devices/esp32-main/telemetry/environment`，QoS1、不 retain；固定 temperature / humidity / pressure / illuminance / presence 五个 metric。某 metric 读/解析失败时只把该 metric 发成 `valid:false` + `unit`（无 value），同一帧其他有效 metric 仍发送；不缓存旧值、不补 0。
- `telemetryIntervalMs` / `heartbeatIntervalMs` 由 retained config 运行时配置；校验范围分别为 2000–3600000 ms、5000–600000 ms。合法更高版本才写 NVS 并回 `config_applied`；版本不高于当前版本的配置只回当前 `appliedVersion`，不降级/不重新应用；NVS 保存 `smartenv/runtime_cfg`，缺省恢复默认 `T=5000/H=30000/appliedVersion=0`。这些运行语义当前**仅 host 测试与编译验证，未真机验证**。

## 3. 实际执行的验证

### 3.1 后端遥测 E2E — 30/30

证据：[telemetry_e2e_result.json](evidence/phase3/telemetry_e2e_result.json)（最终一次在默认后端配置下执行：PID 53236，无 fast-retention 覆盖；生成时间 `2026-12-22T05:03:36.062Z`，30 passed / 0 failed）。

- 基础：health UP、管理员登录成功；先发 availability ONLINE 后 `lastSeenAt` 更新并有 WS 事件。
- 合法五指标遥测：`latest` 按 metric 字母序返回 5 项；一帧落 5 条 `iot_telemetry`，WS 只收 1 个 `telemetry.reading`，points 按 metric 排序。
- 部分无效：无效 metric 只留 `iot_mqtt_message` 原始信封，不写有效测量/不覆盖 latest；同帧有效 humidity 照常入库与广播。全无效：仅原始信封，无 WS、无 latest 改动。
- 重复 messageId（同一封包重复发布）：ledger 只 1 行、有效测量只 2 行、WS 只 1 次，幂等。
- 无效信封在写 ledger 之前被拒：缺/多字段、value 超范围/类型错、unit 不符、未知 metric、坏 timestamp 等代表用例。
- latest 时间语义：较旧有效读数仍入历史并广播，但不替换新 latest；同 timestamp 后到（`>=`）替换；仅旧 1 ms 不替换。
- raw history：3 个插入点按 recordedAt 排序；from/to 两端均闭区间。1m 数值桶 avg/min/max/count 正确、`bucketStart` 为 UTC；1m presence 桶 `trueCount/totalCount/trueRatio` 正确；1h 对同一批 3 点的数值聚合正确。
- 默认值：省略 interval 时 1m；窗口上限 raw 1h（允许至 2h）、1m 24h、1h 30d。非法 interval/metric/窗口超限/from==to/from>to/坏时间均 `400 VALIDATION_ERROR`（不是 422）；raw 恰好 2h 接受；未知设备 404；无 JWT 401；整个遥测 walk-through 期间没有 STOMP ERROR。
- 独立 REST 探针（[empty_history_probe.txt](evidence/phase3/empty_history_probe.txt)）：`metric=temperature&from=2026-12-20T00:00:00Z&to=2026-12-21T00:00:00Z&interval=1h` → HTTP 200，`points=[]`，合法空窗口不报错/不造点。

### 3.2 运行快照

- 共享 `postgresql`：`timescale/timescaledb:2.17.2-pg16`（PostgreSQL 16.6 / TimescaleDB 2.17.2）；`graduation_thesis` 已恢复到该实例，数据库 owner `thesis_app`；此前其他数据库未动。
- 共享 `emqx`：`emqx/emqx:5.8.6`，数据卷由旧 named volume 复制到 `E:\DevTools\Docker\emqx\voloumn` 后继续运行；认证用户/ACL 保持。
- 后端：`backend_code` 以默认 `local` profile 运行在 8080，PID 53236（验证期间）；health UP，DB UP，MQTT CONNECTED，outboxPending 0。
- 最终数据快照（随真实 E2E 增加）：`iot_telemetry` 67 行，`latest_telemetry` 5 行，`iot_mqtt_message` 78 行，hypertable chunk 1 个，无 recorded_at 早于 30 天的有效遥测。测试用的两条未过期合成 ledger 行（`ret-phase3-keep-*`）保留以便复查清理阈值；过期两条已删除。

### 3.3 固件验证（仅主机 / 编译）

证据：[firmware_build-log.txt](evidence/phase3/firmware_build-log.txt)、[firmware_host-test-log.txt](evidence/phase3/firmware_host-test-log.txt)、[firmware_validate-outputs-log.txt](evidence/phase3/firmware_validate-outputs-log.txt)。

| 检查 | 实测结果 |
|---|---|
| `pio run -e esp32dev`（主代理独立复跑） | SUCCESS，14.22 s；RAM 68,428 / 327,680 B = **20.9%**；Flash 1,070,222 / 1,310,720 B = **81.7%** |
| `pio test -e host`（主代理独立复跑） | **30 test cases: 30 succeeded** in 5.546 s（`test_phase3` 15 + `test_protocol` 15） |
| `python scripts/validate_outputs.py` | **OK**：21 条生成载荷通过 6 类协议 schema（availability=2、command_ack=6、command_result=4、event=5、state=2、telemetry=2） |
| `git diff --check` | 无 whitespace/冲突标记错误（仅 LF→CRLF 提示） |

Phase 3 新增 host 用例覆盖：AHT20/BMP280/BH1750 转换与 CRC/错误帧；五指标遥测 payload 形状/无效读数；调度不补发/interval 限流；config 版本门禁与 `config_applied` 形状。固件侧第一轮自测 `pio run` 为 21.28 s（RAM/Flash 数值一致）；主代理复跑数值如上。

### 3.4 保留策略（真实数据库，read-only 快照）

证据：[retention_checks.txt](evidence/phase3/retention_checks.txt)。

- `timescaledb_information.jobs` job 1000 `proc_name=policy_retention`、`schedule_interval=1 day`、`config={"drop_after":"30 days","hypertable_id":1}`，`scheduled=t`，next_start 2026-12-23 12:55:43.943626+08。
- `job_stats`：`last_run_status=Success`、`total_runs=1`、`total_failures=0`、`last_successful_finish=2026-12-22 12:55:43.943626+08`。
- 实测：插入 recorded_at 约 45 天前的合成有效行后，`CALL run_job(1000)` 删除该行与仅包含它的 chunk；之后仅保留非过期 chunk（chunk 数 1）。
- 实测：插入 2 条过期（-31d、-40d）与 2 条未过期（-29d23h、-29d）ledger 后，以测试用短间隔/小批次配置运行一次后端，日志明确 `deleted 2 rows`；仅保留未过期 2 条。之后重启回默认配置（PID 53236，无覆盖）。
- 修复的运维缺陷：从 Phase 2 dump 用 `pg_restore` 恢复后，Timescale 的 job 1000 `next_start` 为 NULL，job 1 记 “job crash detected”。执行 `SELECT timescaledb_pre_restore(); SELECT timescaledb_post_restore();` 后 job 1000 正常调度并成功。今后用逻辑 dump 恢复 TimescaleDB 必须做该对钩子（见 [PHASE3_PREPARATION.md](PHASE3_PREPARATION.md) 时点说明）。

### 3.5 对 TEST_PLAN 的覆盖

| 用例 | 本轮结果 |
|---|---|
| T-TEL-01 合法五 metric 遥测 | ✅ 30/30 中覆盖：schema → 有效行 → latest → WS |
| T-TEL-02 单个 invalid reading | ✅ 部分无效/全无效均有实际断言，无效不当作 0；固件 host 也覆盖生成形状 |
| T-TEL-03 重复 messageId | ✅ 同次运行重复封包幂等（ledger/有效测量/WS 均为一次）；**未**在本轮重做后端重启后重复封包测试 |
| T-TEL-04 坏字段/值/单位 | ✅ 代表用例在 ledger 写入前被拒；**未**在本轮重测超长 payload/高频突发（T-TEL-07） |
| T-TEL-05 时间窗、1m/1h、空区间 | ✅ raw/1m/1h 聚合、边界闭区间、窗口上限、非法参数 400；空窗口 200+`points=[]` |
| T-TEL-06 保留政策 | ✅ 真实 Timescale job 成功 + chunk 删除 + ledger 30 天批清理（见 §3.4）；不依赖 SQLite/PGlite |
| T-TEL-07 无效 JSON/超长/高频 | ⚠️ 本轮未重新执行；Phase 2 的 256KiB 入站上限与 schema 拒绝仍在代码/既有记录中，不把本轮结果扩展为该项通过 |
| T-TEL-08 重启/断线期间遥测 | ⚠️ 未做后端重启期间遥测重连专项；本轮仅验证了在线期间乱序/旧时间戳语义 |
| P3-01 真机传感器 | ⛔ 仅编译/host 逻辑；未烧录，没有真实 I²C/GPIO 证据 |
| P3-02 遥测链路 | ✅ 后端软件链路（模拟设备）；⚠️ 固件真实 SNTP/MQTT/发布未上板 |
| P3-03 查询/展示数据 | ✅ 后端历史/最新接口；未见前端 UI（本阶段范围外）；单设备库下未做跨设备越权专项 |
| P3-04 保留/运维 | ✅ 真实 DB 验证，见 §3.4 |

## 4. 本轮修复与纠错

1. **Timescale 恢复钩子**（运维流程）：`pg_restore` 恢复后必须先 `timescaledb_pre_restore()`/`timescaledb_post_restore()`，否则 retention 作业不调度。已做并记录于上。
2. **测试文档的 422 笔误**：T-TEL-05 写“非法 interval 422”，与 REST_API/ERROR_CODES 的 `400 VALIDATION_ERROR` 不一致；按实际接口改正为 400（实现没有改）。
3. **E2E 脚本默认值凭据清理**：提交前把本地开发密码从 argparse 默认值移除，改为必须用环境变量传入；不将任何真实凭据写入仓库或证据；带环境变量重跑仍 30/30。
4. 固件 README 中一处 `smartenv/...` 主题前缀笔误改为 `smarthome/v1/devices/<id>/config`（运行时代码本来就是 `smarthome`）。
5. 未发现后端遥测主链路需修改的功能缺陷；`DeviceActivityService` 的 `lastSeenAt` 修复属 Phase 2，见 [PHASE2_VERIFICATION.md](PHASE2_VERIFICATION.md)。

## 5. 未验 / 阻塞清单

- **无真机**：没有执行 `pio run -t upload`、没有串口日志、没有真实 AHT20/BMP280/BH1750/I²C 读数；`presenceActiveHigh=true` 为假设，须上板确认。
- 未验证真实 WiFi/SNTP/MQTT5 broker 连接、retained config 下发、NVS 断电恢复、30 s 传感器故障限流的长稳；无 TLS，默认 broker 为本地占位 host。
- T-TEL-07（超长/突发）、T-TEL-08（断线重连遥测）未在本轮重测；本页不把它们算作通过。
- `docs` 中的移动端/桌面端 UI、自动化规则不在 Phase 3 本轮实现范围。

## 6. 证据文件

- [telemetry_e2e_result.json](evidence/phase3/telemetry_e2e_result.json) — 30 个后端遥测断言原始结果（无凭据）。
- [retention_checks.txt](evidence/phase3/retention_checks.txt) — jobs/job_stats、清理后的快照与操作备注。
- [firmware_build-log.txt](evidence/phase3/firmware_build-log.txt) — 主代理独立复跑的 PlatformIO esp32dev 构建尾部。
- [firmware_host-test-log.txt](evidence/phase3/firmware_host-test-log.txt) — 30/30 host 测试原始尾部。
- [firmware_validate-outputs-log.txt](evidence/phase3/firmware_validate-outputs-log.txt) — 21 条载荷/6 schema 结果。
- [empty_history_probe.txt](evidence/phase3/empty_history_probe.txt) — 合法空窗口 REST 探针。

关联：[PHASE3_PREPARATION.md](PHASE3_PREPARATION.md)（启动前环境迁移）、[PHASE2_VERIFICATION.md](PHASE2_VERIFICATION.md)（上一阶段实测历史）、[DEVELOPMENT_PLAN.md](DEVELOPMENT_PLAN.md)、[TEST_PLAN.md](TEST_PLAN.md)。
