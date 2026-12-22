# Phase 4 验证记录 — 自动化规则、评估引擎、快照下传与操作日志

> 记录：2026-12-22（Asia/Shanghai），用户确认开始 Phase 4 后完成。
> 对应 [DEVELOPMENT_PLAN.md](DEVELOPMENT_PLAN.md) §6 与 [AUTOMATION_PROTOCOL.md](../protocol/AUTOMATION_PROTOCOL.md) v1.0、[REST_API.md](../api/REST_API.md) §4.9–4.10。
> **边界**：本轮没有连接真机或串口。固件 host 测试、ESP32 交叉编译与载荷 schema 校验不等于真机自动化、NVS 掉电或真实传感器动作通过；未验项在 §5 明列。旧的 TEST_PLAN §6.4 草稿与最终 v1.0 协议的差异见 §3.6。

## 1. 结论摘要

| 项目 | 状态 | 实际证据 |
|---|---|---|
| 自动化规则 CRUD、语义校验、乐观锁、16 条 enabled 上限、DEVICE 快照 outbox | ✅ 通过 | 真实 EMQX + TimescaleDB，59/59 自动检查；[automation_e2e_result.json](evidence/phase4/automation_e2e_result.json) |
| BACKEND 评估：gt/gte/lt/lte/eq/ne、迟滞、边沿、冷却、priority、presence、离线失败日志 | ✅ 通过（模拟设备） | 同一次 59/59；进入/保持/退出边界、重复/无效遥测不重复评估、WS `automation.log` |
| 自动化命令经现有命令状态机执行、部分失败与超时 | ✅ 已走通成功/离线失败路径 | 59/59 中命令经 MQTT 模拟器 ACK→result→SUCCEEDED；离线规则记录 `DEVICE_OFFLINE` 且不建命令。**未**在本轮专项覆盖多动作部分失败 |
| DEVICE 规则快照版本、`automation_applied`、`automation_executed` 日志与删除后日志保留 | ✅ 通过（模拟设备回执） | automationVersion 递增、retain=true 的 outbox SENT、appliedVersion 追平；重复 executed 仅一条日志 |
| 操作日志写入与 ADMIN 只读查询 | ✅ 通过 | 同一真实 DB，26/26；覆盖登录成功/失败、规则/配置/命令成功与失败、分页/过滤/401/403/无凭据 |
| 新增后端单元测试 | ✅ 通过 | `mvn -q test`：19 个测试、0 失败（手工判据 6 + 规则校验 5 + schema 2 + 保留任务 6） |
| ESP32 固件 Phase 4 编译 / host 测试 / 载荷校验 / 主代理独立复验 | ✅ 通过（未烧录） | 主代理独立复跑：`pio test -e host` 45/45；`pio run -e esp32dev` SUCCESS；26 条载荷通过 7 份 schema。见 §3.4 |
| 真机、真实 NVS 掉电、真实传感器触发本地规则、retained 下发实际到板 | ⛔ 未验 / 阻塞 | 无串口设备，未烧录；设备固件只有 `fan.setPower` 走真实 GPIO26 实现，其余 5 个动作仅白名单解析/主机测试，实际上报能力掩码会拒绝。详见 §5 |

**可以说**：Phase 4 的规则管理、BACKEND 评估、DEVICE 规则快照/版本/回执与日志、以及操作日志已在真实本地 PostgreSQL/TimescaleDB 16.6 + TimescaleDB 2.17.2 + EMQX 5.8.6 上用 MQTT5 模拟设备走通；固件自动化逻辑通过 45 个 host 测试、ESP32 交叉编译和 schema 载荷校验。

**不能说**：真板已执行本地自动化、NVS 掉电保存/恢复已验证、真实传感器能触发规则、全部 TEST_PLAN 用例通过、移动端/桌面端 UI 已完成。

## 2. 本轮实现与配置

### 2.1 后端（`backend_code`）

- 新增 Maven 模块 `iot-app-automation`（依赖 common/framework/device/telemetry/command/system），并纳入父 POM 与 boot 依赖。模块内：
  - `RuleValidator.java`：按 v1.0 JSON Schema 与协议做服务端校验（5 个 metric、6 个比较符、迟滞、presence 仅 eq/ne 且无迟滞、6 个动作白名单及参数形状、`cooldownMs` 0..3600000、name≤80/description≤500 等），返回 `RULE_SCHEMA_INVALID` 的字段错误列表。
  - `AutomationRuleService.java` / `AutomationController.java`：实现 `GET/POST /api/v1/automation/rules`、`GET/PUT/PATCH /api/v1/automation/rules/{ruleId}`、`PATCH .../{ruleId}/enabled`、`DELETE .../{ruleId}?version=N`、`GET /api/v1/automation/logs`。写操作 ADMIN；实体 `version` 乐观锁与实体版本和 `iot_device.automation_version` 快照版本分离；同一 device+engine enabled 最多 16 条（第 17 条 409 `RULE_LIMIT_EXCEEDED`）；无实际变化的 PUT/PATCH 不涨版本。
  - DEVICE 规则的 create/update/enabled/delete 同事务递增 `automationVersion`、将旧 PENDING 快照置 SUPERSEDED、写入 `iot_mqtt_outbox`（topic `.../automation`、retain=true、固定 messageId）；BACKEND 规则不触碰 automationVersion/outbox。快照只含 enabled DEVICE 规则，顺序 priority ASC, ruleId ASC。
  - `BackendAutomationEvaluator.java`：监听提交后的 `TelemetryIngestedEvent`（REQUIRES_NEW），按 `trigger.metric` 候选、锁设备行、priority ASC/ruleId ASC 顺序评估。gt/gte/lt/lte 的进入用严格/闭区间语义及迟滞退出带，eq/ne 无迟滞；active 边沿变化持久化 `iot_automation_runtime`；冷却抑制 onTrue/onFalse（active 仍变化、不补发）；只对 valid 读数/去重后的新遥测评估；离线时动作失败仍记日志、不伪造命令。
  - `AutomationLogService.java`：`recordBackend` 写 BACKEND 执行日志；`@TransactionalEventListener(AFTER_COMMIT)` 消费设备 `automation_executed` 事件并按 `(deviceId,eventMessageId,ruleId,edge)` 去重写 DEVICE 日志；日志 `detail` 保留动作成功/失败与错误码；WS `automation.log` 广播 `AutomationLogDto`。
  - 新增公共事件 `TelemetryIngestedEvent`、`DeviceEventStoredEvent`；修改 `TelemetryService` 在有效遥测入库后发事件，`DeviceEventService` 在事件落库后发事件。
  - `CommandService` 增加自动化命令创建入口（source=AUTOMATION、requested_by 为空、记 `automation_rule_id`）并改为事务提交后再发布（afterCommit + REQUIRES_NEW），与人工创建共享同一命令状态机/发布失败处理/超时扫描。`OutboxDispatcher` 纳管 automation 类型。
  - 新增 `OperationLogQueryService` / `OperationLogController`：`GET /api/v1/operation-logs?userId=&action=&resourceType=&result=&from=&to=&page=&size=`，ADMIN only、按 createdAt DESC,id DESC 分页。设备配置 PUT、自动化规则写操作、命令创建的成功/失败均写 iot_operation_log（含 requestId/resourceId/errorCode），不记录密码/token 等敏感内容。系统模块原有登录成功/失败审计继续生效。
  - 新增 `backend_code/scripts/phase4_automation_e2e.py`、`scripts/phase4_operation_log_e2e.py`：凭据全部来自环境变量，不内嵌；分别产生 §3.1 / §3.2 的证据报告。
- `application-local.yml`：关闭 Druid StatFilter 的 SQL 合并（`druid.stat.mergeSql=false`，`filter.stat.merge-sql:false`），因为 Druid 1.2.28 对含 `trigger` 保留字的插入 SQL 合并解析产生 `ParserException` 日志噪音；不影响业务，生产 HikariCP 不受影响。
- 本轮启动日志到 `E:\Temp\thesis-backend-phase4.log`（仅本地验证用，不入库）；最终运行 PID 48036、端口 8080、默认 local profile。

### 2.2 固件（`hardware_code`，主代理已独立复验）

- 新增 `lib/app_core/src/app/Automation.hpp` / `Automation.cpp`：纯逻辑解析、版本门禁、迟滞、冷却、规则排序、动作派发、`automation_applied` / `automation_executed` 事件构造。
- 新增 `include/app/AutomationStore.h` / `src/app/AutomationStore.cpp`：Preferences NVS 快照和版本、CRC 回读校验。
- 修改 `App.h` / `App.cpp`：订阅 automation 主题、加载/持久化快照、本地评估、发布 `automation_applied`/`automation_executed`/`state`；采样调度接入。`AppConfig.h`、`platformio.ini` 升版本 `0.4.0-p4`。
- 新增 `test/test_phase4/test_main.cpp`（15 用例）。固件本地引擎仅 `fan.setPower` 落到真实 `FanControl::setPower`（GPIO26）；其余 5 个动作仅作为允许动作解析/支持测试，设备当前能力掩码下会拒绝，不伪造执行。`manual/automatic` 状态机与 host 测试已有，但 ESP32 固件尚无 `device.setMode` 入站入口，实际运行为默认 automatic。
- 固件 README 更新 Phase 4 说明、NVS 语义、能力边界与未验证项。亮度上限按 `command.schema.json` 的 0..100 实现（原文档表格 1..100 已修正，见 §4）。

## 3. 实际执行的验证

### 3.1 自动化后端 E2E — 59/59

证据：[automation_e2e_result.json](evidence/phase4/automation_e2e_result.json)（最终一次 after local-profile/Druid 修复重启，`generatedAt=2026-12-22T05:56:02.547Z`，59 passed / 0 failed）与 [automation_e2e.log](evidence/phase4/automation_e2e.log)。

- 基础：health UP、管理员登录；MQTT5 模拟设备订阅 `command` 与 `automation`；availability boot 后在线。基线读取 automationVersion，然后创建 BACKEND 规则（201/version1/automationVersion=null，不涨 desired）。
- 校验与 API 边界：未知顶层字段 400；未知触发字段 422；create 带服务器字段 400；缺 trigger 422；presence 带 hysteresis 422；eq 带非零 hysteresis 422；`device.setMode` 动作 422；cooldown 超范围 422；空 name 422；失败请求不落规则不消耗版本；no-op PATCH 同版本且不产生新 automationVersion；改 priority 规则 version→2 且 BACKEND 不涨 desired；旧版本 PATCH 409 `RULE_VERSION_CONFLICT`；改 engine 422。
- 阈值/迟滞/边沿（temperature，gt 30，hysteresis 2）：
  - sample=30 不进入（没有日志/命令）；31 进入 → 1 条 `activated` 日志 + fan.setPower(true) 命令经 MQTT 模拟器执行到 `SUCCEEDED`；WS 收到 `automation.log`。
  - 29 在迟滞带内保持 active、不产生新日志；28 退出 → `deactivated` 日志 + fan.setPower(false) 成功；30 仍 inactive、31 再进入 → 第 3 条 activated。
  - 重复 telemetry messageId（同一 ledger id）被去重且不重复评估；invalid temperature 只落原始 ledger，不评估、不动作。
- 冷却：更新规则设 cooldown 后 runtime 重置；冷却内 onFalse 被抑制且重进入不补发（active 仍更新）；冷却到期后的新 deactivated 边沿正常产生日志/动作；日志 `success=true` 过滤 total=5、非法 success 参数 400。
- 删除与保留：旧版本 DELETE 409；正确版本 200、GET 404、已产生日志仍可查询（5 条）；同 sample 两条规则按 priority ASC 先后插入日志，冲突优先级自动化的两条命令均被真实 MQTT 模拟器收到并成功。
- presence eq true 进入一次、重复 true 无边沿、false 退出（无 onFalse 动作时不产生多余日志）；OFFLINE 后处理遥测仍评估：动作因 DEVICE_OFFLINE 失败、记录失败日志但不创建 iot_command；重新 online 相同条件不重复 action/edge；离线期间边沿状态保留。
- DEVICE 版本：创建 → desired+1，MQTT 收到 snapshot v1；outbox SENT/retain=true/automation topic/attempts=1；`automation_applied` (correlationId=snapshot messageId) 推进 appliedVersion。PATCH → 新快照/递增；no-op 不产生 outbox；禁用/启用/删除均产生新快照（空快照为 `rules:[]`），删除规则日志仍可查，appliedVersion 最终追平 desired。
- `automation_executed` 设备事件生成 DEVICE 日志（ruleName/version 快照），重复 messageId 只产生一条日志。
- 上限：同 device+engine 第 17 条 enabled 规则 409 RULE_LIMIT_EXCEEDED（创建与启用路径）；禁用一条不占配额后可启用第 17 条；fixture 清理成功；全程无 STOMP ERROR。

### 3.2 操作日志 E2E — 26/26

证据：[operation_log_e2e_result.json](evidence/phase4/operation_log_e2e_result.json)（`generatedAt=2026-12-22T05:56:13.520Z`，26 passed / 0 failed）与 [operation_log_e2e.log](evidence/phase4/operation_log_e2e.log)。

- 登录成功/失败分别写 `LOGIN_SUCCESS/SUCCESS` 与 `LOGIN_FAILURE/FAILURE`；`GET /operation-logs` 返回 PageResult<OperationLogDto>；分页按 createdAt DESC,id DESC 跨页无重复遗漏；userId/action/resourceType/result 组合过滤收窄结果集。
- 非法查询 page=0、size=101、坏 result、非数值 userId、from>to 均 400 VALIDATION_ERROR；无 JWT 401；USER 可读规则但读 operation-logs 得 403 ACCESS_DENIED。
- 写审计：CREATE_RULE 成功与失败（errorCode RULE_SCHEMA_INVALID）；UPDATE_RULE 成功及 enabled toggle；UPDATE_RULE 版本冲突失败；DELETE_RULE；UPDATE_CONFIG no-op 成功（不涨 configVersion）；配置冲突失败；CREATE_COMMAND 成功带 commandId；命令参数失败 `COMMAND_PARAMS_INVALID`。
- 短超时命令到达 TIMEOUT、设备离线后审计仍在；操作日志 detail 不含任何凭据/token/Authorization/JWT/secret 标记；日志只读无删除/更新接口，ADMIN-only，运行期间总数只增不减。

### 3.3 后端单元测试

- `mvn -q test`：**19 tests, 0 failures, 0 errors**；日志 [backend_test.log](evidence/phase4/backend_test.log) 与汇总 [backend_test_summary.txt](evidence/phase4/backend_test_summary.txt)。
- `BackendAutomationEvaluatorTest`（6）：gt/gte/lt/lte/eq/ne 与 presence 的阈值边界和迟滞上/下界；`RuleValidatorTest`（5）：动作白名单/参数、未知字段、eq/ne 禁止非零 hysteresis、数值迟滞默认保留、presence 不允许数值 hysteresis；`SchemaValidationServiceTest`（2）、`MqttMessageRetentionJobTest`（6）为前阶段回归。
- 修复后的最终 `mvn -q -DskipTests package` 成功，jar 由 PID 48036 进程实际提供本次 E2E 服务。

### 3.4 固件验证（仅主机 / 编译）

证据：[firmware_build-log.txt](evidence/phase4/firmware_build-log.txt)、[firmware_host-test-log.txt](evidence/phase4/firmware_host-test-log.txt)、[firmware_validate-outputs-log.txt](evidence/phase4/firmware_validate-outputs-log.txt)。

| 检查 | 实测结果（主代理独立复验） |
|---|---|
| `pio test -e host` | **45/45 PASSED** in 9.540 s（protocol 15 + phase3 15 + phase4 15） |
| `pio run -e esp32dev` | **SUCCESS**，28.279 s；RAM 68,436 / 327,680 B = **20.9%**；Flash 1,099,186 / 1,310,720 B = **83.9%**；firmware.bin 1,115,264 B |
| `python scripts/validate_outputs.py` | **OK**，26 payloads / 7 schemas（automation=1、availability=2、command_ack=6、command_result=4、event=9、state=2、telemetry=2） |
| `git diff --check` | exit 0（仅 LF→CRLF 提示） |

Phase 4 host 用例覆盖快照版本门禁（高/等/低版本）、四种迟滞边界、presence、invalid 不触发、cooldown（含动作失败也计时）、priority/部分失败排序、模式重建、离线本地评估、事件形状。**主代理亲自复跑**上述 host 测试与 `pio run` 并确认成功；固件自动化逻辑由子任务实现，主代理已独立复跑上述验证并纳入 Phase 4 提交。一次 ESP32 构建曾被 `AutomationStore` 的静态断言（offsetof 期望 28 实为 24）拦截，已修正后重跑成功。

### 3.5 运行快照

证据：[runtime_snapshot.txt](evidence/phase4/runtime_snapshot.txt)。

- 后端 health：UP，database UP，mqtt CONNECTED，outboxPending 0；进程 PID 48036；本地 TimescaleDB 2.17.2 / PostgreSQL 16.6（共享实例），EMQX 5.8.6。
- 最终数据快照（时序 E2E 后）：`iot_command` 52（FAILED 4 / TIMEOUT 5 / SUCCEEDED 43）、`iot_command_result` 47、`iot_device_event` 10、`iot_telemetry` 145、`latest_telemetry` 5、`iot_mqtt_message` 304、`iot_mqtt_outbox` 13（全部 SENT）、`iot_device_state_history` 5、`iot_automation_log` 45、`iot_operation_log` 161；测试规则/测试用户各清为 **0**，`iot_automation_runtime` 0（测试规则已删），pending outbox 0。设备 `esp32-main` 当时 OFFLINE（看门狗判定）、`automation_version` 12、`automation_applied_version` 12、firmware_version 1.0.0。
- 快照是证据时点，不代表当前持续在线；含本次 E2E 的测试日志与命令，属本地验证数据，不提交数据库内容。

### 3.6 对 TEST_PLAN 的覆盖与文档澄清

- [TEST_PLAN.md](TEST_PLAN.md) §6.4 的 T-AUTO-01..20 是 Phase 1 早期草案，其中 `time_window_ms`/`debounceMs`/`maxTriggeredPerMinute`/多条件 AND 等字段在最终 v1.0 [AUTOMATION_PROTOCOL.md](../protocol/AUTOMATION_PROTOCOL.md) 与 automation.schema 中并不存在（v1.0 为单 trigger/单 condition、最多 16 条 enabled、无 schedule/mode 条件）。本次实现和验收以最终 v1.0 schema/协议为准；TEST_PLAN 该节已加时点注记，未将这些旧草案计为通过。
- 本轮实测覆盖：规则校验/限制与 JSON 形态（对应 T-AUTO-01 的 v1.0 等价面）、DEVICE 快照/outbox/applied（02、14–16 的 v1.0 版本语义）、BACKEND 边沿/迟滞/冷却/priority、presence/invalid/重复遥测不重复触发、删除/禁用后不再触发、日志查询过滤（04、06 的 v1.0 面、07 的一部分、12–14、18–20）。**未**在本轮覆盖：真机断网本地执行（T-AUTO-10）、manual→automatic 真机路径（11）、多动作部分失败专项、调度（v1.0 不支持，不计）。
- [AUTOMATION_PROTOCOL.md](../protocol/AUTOMATION_PROTOCOL.md) 原先把亮度写成 1..100，与权威 command.schema.json 的 0..100 和 COMMAND_SPECIFICATION.md 不一致；已按 schema 改为 0..100（两处），实现不变。

## 4. 本轮修复与纠错

1. **BACKEND 阈值严格性缺陷（已修）**：首次自动化 E2E 在 gt 30 / hysteresis 2 的 sample=30 时错误进入 active。根因是数值比较进入判断对 gt/lt 用了闭区间；改为严格大于/小于进入、迟滞边界保持 inclusive，并补 6 个 Evaluator 单测锁定边界；修复重打包重启后 59/59 通过。
2. **Druid 日志噪音**：`iot_automation_rule.trigger` 触发 Druid 1.2.28 mergeSql 解析 ERROR（不影响 SQL 执行）；在 local profile 关闭 mergeSql 后重启复验，最终日志无 ERROR/WARN。
3. **文档与 schema 冲突**：AUTOMATION_PROTOCOL 亮度 1..100 与 command.schema 0..100 不一致，按权威 schema 统一为 0..100；TEST_PLAN §6.4 的 v1.0 前旧草案加注记。旧计划中 60 条上限/多条件/time window 草案不适用于本轮实现。
4. **E2E 脚本自身错误（测试代码，不是产品缺陷）**：resourceType 映射（COMMAND / DEVICE_CONFIG / AUTOMATION_RULE）、USER 夹具 token 顺序、用非法 condition 值构造 422 等，均修正后重跑并保留最终报告；脚本不存凭据。
5. 另外保留此前阶段已修的 Phase 2 lastSeenAt、Phase 3 保留等记录，不重复计入本轮。

## 5. 未验 / 阻塞清单

- **无真机/无串口**：未 `pio run -t upload`、无串口或实板证据。因此以下都未验：真实 WiFi/SNTP/MQTT 连接；真实 broker 的 retained automation 快照到板；NVS 真正写入、掉电重启恢复和 CRC；真实传感器采样触发本地规则；GPIO26 真板风扇动作；长期运行/看门狗。
- **固件能力边界**：DEVICE 固件只对 `fan.setPower` 落真实执行，其他五个动作只在 host 白名单解析；固件无 `device.setMode` 入站入口，因此 `manual` 模式与 entry rebuild 只在 host 逻辑验证；不能声称设备本地全能力完成为真机事实。
- **未做专项**：多动作部分失败的真实 E2E（协议规定继续执行已列，但本轮 59 项没有独立断言）；严格事务并发/双管理员竞争 stress；设备端 executor 关闭/数据保留、跨时钟偏移；后端重启/网络中断期间 outbox 恢复的专项自动化测试（outbox SENT 与重试只有之前阶段及本轮正常路径证据）。
- 移动端、桌面端 UI 未开始（Phase 5/6，不在本轮范围）。
- 真机与多动作部分失败等项为后续硬件条件允许时执行；本页不把它们算作通过。

## 6. 证据文件

- [automation_e2e_result.json](evidence/phase4/automation_e2e_result.json) — 59 个自动化 E2E 断言详情（无凭据）；[automation_e2e.log](evidence/phase4/automation_e2e.log) — 同次控制台摘要。
- [operation_log_e2e_result.json](evidence/phase4/operation_log_e2e_result.json) — 26 个操作日志 E2E 断言详情；[operation_log_e2e.log](evidence/phase4/operation_log_e2e.log) — 控制台摘要。
- [backend_test.log](evidence/phase4/backend_test.log)、[backend_test_summary.txt](evidence/phase4/backend_test_summary.txt) — 19 个后端单元测试结果与汇总。
- [firmware_build-log.txt](evidence/phase4/firmware_build-log.txt)、[firmware_host-test-log.txt](evidence/phase4/firmware_host-test-log.txt)、[firmware_validate-outputs-log.txt](evidence/phase4/firmware_validate-outputs-log.txt) — 主代理独立复验的 PlatformIO/载荷校验日志。
- [runtime_snapshot.txt](evidence/phase4/runtime_snapshot.txt) — health、PID、表计数、设备版本、清理核对。
- 可复现脚本：`backend_code/scripts/phase4_automation_e2e.py`、`backend_code/scripts/phase4_operation_log_e2e.py`（凭据由环境变量输入；勿把真实凭据写入仓库或日志）。

关联：[PHASE3_VERIFICATION.md](PHASE3_VERIFICATION.md)、[PHASE2_VERIFICATION.md](PHASE2_VERIFICATION.md)、[DEVELOPMENT_PLAN.md](DEVELOPMENT_PLAN.md)、[TEST_PLAN.md](TEST_PLAN.md)、[AUTOMATION_PROTOCOL.md](../protocol/AUTOMATION_PROTOCOL.md)。
