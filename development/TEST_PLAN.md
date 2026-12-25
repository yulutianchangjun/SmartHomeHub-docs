# 测试与验收计划（V1.0）

> 适用版本：v1.0 协议/设计基线。相关：[DEVELOPMENT_PLAN.md](DEVELOPMENT_PLAN.md)、[OPEN_QUESTIONS.md](OPEN_QUESTIONS.md)、[COMMAND_SPECIFICATION.md](../protocol/COMMAND_SPECIFICATION.md)、[MESSAGE_SCHEMA.md](../protocol/MESSAGE_SCHEMA.md)、[AUTOMATION_PROTOCOL.md](../protocol/AUTOMATION_PROTOCOL.md)、[DATABASE_DESIGN.md](../database/DATABASE_DESIGN.md)、[REST_API.md](../api/REST_API.md)、[WEBSOCKET_PROTOCOL.md](../api/WEBSOCKET_PROTOCOL.md)。
>
> **真实状态声明**：Phase 1 只完成了文档/结构校验，尚无业务代码、数据库实例或实板测试。下文 **T- 编号是待执行的验收用例**，不是已通过的结果。Phase 2 起每项要记录日期、环境/commit、命令/步骤、观察、结论和证据（日志/命令号/截图）；标为“未执行”不可写成“通过”。

> **Phase 5 进展注记（2026-12-22）**：Flutter 移动端已实现于 `mobile_code/`，本轮实际通过 `dart format` 检查、`flutter analyze`（0 issue）、26/26 unit/widget 测试与 Android debug APK 构建。**没有 Android 真机/模拟器、真实后端/EMQX 的 UI 端到端、无障碍实屏或大历史性能测试**，因此不能把本轮结果写成 T-WS-09…12 或 T-REST-11/12 等用例全部通过；实际证据与未验边界见 [PHASE5_VERIFICATION.md](PHASE5_VERIFICATION.md)。另：第 55 行摘要引用的 `T-UI-01…12` 在正文没有逐条定义，属于待补的测试编号。

> **Phase 6 进展注记（2026-12-22）**：Tauri 桌面端已实现于 `desktop_code/`，本轮实际通过 `pnpm typecheck`、50/50 Vitest、2/2 Rust 单测、`pnpm build`、`pnpm exec tauri build --no-bundle` 与进程/窗口级启动烟测。**没有真实后端/EMQX 的 UI 端到端、人工点击/无障碍实屏验收，也没有 MSI/NSIS 安装包（WiX 下载阻塞）**，因此不能把本轮结果写成 T-WS-09…12 等用例全部通过；实际证据与未验边界见 [PHASE6_VERIFICATION.md](PHASE6_VERIFICATION.md)。

## 1. 已完成的 Phase 1 静态检查（可复查）

| 检查 | 方法 / 证据 | 结果 / 边界 |
| --- | --- | --- |
| JSON Schema 语法 | 10 个 `docs/protocol/schemas/*.schema.json` 用 `JSON.parse` 解析并检查 `$id`/`$schema`/required 一致性 | 通过；不替代运行时业务校验 |
| 样例结构 | 25 个 `docs/protocol/examples/*.json` 用 AJV 2020 按对应 schema 验证 | 通过（format 警告按标注的格式阈值确认，不以警告冒充业务校验） |
| SQL 解析 | sqlglot 解析 `docs/database/schema.sql` | 通过；仅语法级 |
| 标准 DDL 可执行性 | PGlite（嵌入式 PostgreSQL）去掉 TimescaleDB 扩展/专用建索引语句后的标准 DDL + `seed.sql` 两次 | 通过；表/约束可建，种子幂等（1 台设备、7 capability）；**这不是 PG16+TimescaleDB 验证** |
| 真实 PostgreSQL 16 + TimescaleDB | 无实例（Docker daemon 未运行，psql 不在 PATH） | **未验证，Phase 2 Gate 必须补** |
| 文档互链/术语一致性 | 相对链接可解析、schema 与 MD 引用核对 | 见交付前检查记录；任何发现回改文档 |
| 硬件/固件/API/UI 运行测试 | 无业务代码 | **未执行**（本文第 4 节起） |

## 2. 测试层级、环境与数据约束

### 2.1 层级与职责

| 层级 | 测什么 | 最小工具/环境 | 何时必跑 |
| --- | --- | --- | --- |
| 静态检查 | JSON/JSON Schema、SQL 解析、文档链接、密钥扫描、格式/类型 | 脚本/CI；`ajv`/`sqlglot` 只在临时或 dev 校验环境 | 每次改协议/DDL/文档 |
| 单元测试 | 状态机、参数校验、规则评估、版控/幂等纯逻辑、时间边界 | JUnit 5（后端）、Flutter test、前端 Vitest（如建）、本地 C++ 单测 | 每次提交 |
| 集成测试 | 真实 PG16+TimescaleDB、EMQX/MQTT、Spring Web、WebSocket、数据库约束/时区 | 本地 Docker Compose + Testcontainers（可选） | 每个垂直切片合并前 |
| 硬件台架 | GPIO 电平/方向/时序、传感器、音量/亮度、启动安全 | 实物 ESP32 + 负载 + 万用表/逻辑分析仪 | 固件变更/Phase 2 Gate |
| 端到端/系统 | 真机 ↔ Broker ↔ 后端 ↔ 客户端全链路及故障注入 | 联调环境（见 DEVELOPMENT_ENVIRONMENT） | Phase 2 闭环、Phase 7 回归 |

### 2.2 测试环境/身份

- 环境隔离：测试 DB 用独立 database/schema，不复用生产/演示真实用户数据；破坏性测试先确认是 `graduation_thesis` 测试库。Docker 端口只绑本机。
- 设备：`esp32-main`（种子设备，v1.0 单台）；所有设备端测试固定一个真实板子标识，避免两个固件同时用同一 clientId 互相踢下线。
- 账号：ADMIN、USER、disabled 用户各一个（Phase 2 初始化，密码为测试专用强随机，不写入仓库）。**不得**用真实密码/Token/Broker 凭据。
- 时间：设备使用 SNTP；服务端写 `receivedAt`/`createdAt` 用受控时钟/数据库 UTC。测试边界使用固定 UTC ISO-8601 毫秒样例，断言不依赖宿主机本地时区。
- 数据样例：用 `docs/protocol/examples/` 的合法消息作为起点，按 schema 生成非法边界（长度、类型、缺失/多余字段、未知 version、未知 enum、超限数值）；随机 ID 必须符合正则（小写、长度约束见 MESSAGE_SCHEMA）。对时间敏感断言构造专用 fixture，不靠碰运气。
- 失败处理：P0（数据损坏/不安全输出/越权）立即停；P1 阻断当前阶段退出；P2 记录并可带问题过门需用户确认；“未执行/被阻塞”必须写明原因，不能以推断代替。

## 3. 需求 → 用例追踪

| 需求区（源） | 关键验收点 | 主用例 |
| --- | --- | --- |
| Phase 2 通信闭环（任务书 §16） | ESP32+后端接入、命令、ACK、result、命令记录/状态 | T-E2E-01、T-CMD-01…10、T-MQTT-01…09 |
| 安全/健康默认（DEVICE_STATE §3） | 启动输出安全、display 逻辑开关、无自动恢复 | T-HW-01…08、T-STATE-01…06 |
| 硬件能力边界（HARDWARE_COMPONENTS） | 7 条已定命令；不提供 setSpeed/setTone/setContent；OLED 不是断电 | T-CMD-11…17、T-HW-09…15 |
| MQTT 可靠性 / Topic / schema | QoS1 重复幂等、LWT、retain、版本/deviceId、非法消息 | T-MQTT-01…11、T-SCHEMA-01…05 |
| 命令生命周期 | CREATED→PUBLISHED→RECEIVED→EXECUTING→SUCCEEDED/FAILED/TIMEOUT；迟到/离线/发布失败 | T-CMD-01…15 |
| 遥测历史（Phase 3） | 有效测量入库/无效只审计/去重/聚合/保留 | T-TEL-01…12、T-DB-01…12 |
| 配置下发（DEVICE_STATE §5） | 版本单向 apply、相同/旧版本不重写、config_applied 事件 | T-CONFIG-01…08 |
| 自动化（AUTOMATION_PROTOCOL） | BACKEND/DEVICE 双引擎、边沿、优先级/冷却、版本/outbox、断网本地执行 | T-AUTO-01…20 |
| REST/WS（REST_API、WEBSOCKET_PROTOCOL） | JWT/角色、统一错误体、202 语义、WS 快照缺口/重连 | T-REST-01…18、T-WS-01…12 |
| 数据库（DATABASE_DESIGN/schema.sql） | 约束、版本锁、历史保存、事务、时区、时件保留 | T-DB-01…15 |
| 任务书 §16 Phase 7 | 正常/离线/Broker 断线/后端重启/重复/超时/持久化/客户端断线/自动化/权限隔离 | 第 7 节系统矩阵 |
| 移动端/桌面端（Phase 5/6） | 实时 UI、重连、权限/空态、可访问性、构建 | T-UI-01…12、T-DESK-01…08 |

## 4. 静态与 Schema 用例（每次变更跑）

| ID | 步骤 | 期望 |
| --- | --- | --- |
| T-SCHEMA-01 | 解析全部 schema JSON | 语法合法、$id 无重复、均声明 draft 2020-12、required 与 properties 一致 |
| T-SCHEMA-02 | 对 25 个 examples 跑对应 schema 校验 | 全部 pass（0 error）；format 只告警时逐项确认 |
| T-SCHEMA-03 | 构造非法样例：缺 envelope 必填字段、多余顶层字段、错误 kind/version、错误 deviceId 格式、invalid reading 带 value、color 越界 256/负数、unknown action、无效 enum | 均被拒（或后续业务校验按文档给明确错误码）；不能静默接受 |
| T-SCHEMA-04 | 兼容输入中非业务扩展字段/未知 metric 的约定（见 MESSAGE_SCHEMA） | 按文档：校验拒绝/隔离而非崩溃；未知版本不自动解释为 v1.0 |
| T-DOC-01 | 链接检查器扫描全部 `.md` 相对链接/锚点 | 无断链（外部链接不要求离线可达） |
| T-DOC-02 | 全文检索旧命名/冲突值：`telemetry.data`/旧主题/`telemetry/environment` 混用、`fan.setSpeed` 被当作 v1.0、GPIO14 为已定 B3、`0.0.0.0` 默认公网、`latest` 镜像无理由 | 无未解释冲突；历史/禁止语以“不做”出现可接受 |
| T-DOC-03 | 变更同步：协议 schema 的版本/字段与代码常量/示例/文档对照 | 版本一致、无未入文档的业务字段 |

## 5. 硬件台架用例（Phase 2 起，真板；不通过则阻塞相关功能）

### 5.1 上电、引脚与电平

| ID | 步骤 | 期望 / 测量 |
| --- | --- | --- |
| T-HW-01 | 检查原理图→B3→GPIO12 是否导通、GPIO14→按键是否导通并记录 Q-01 | 实测结果写入 OPEN_QUESTIONS 裁决；未确认前 B3 不实现/Pin12 不采样 |
| T-HW-02 | EN 复位/首次上电瞬间观测 GPIO26/风扇（多次、含带负载） | 风扇不误转；GPIO26 初始 LOW（R2 下拉）；如异常必加安全硬件/固件措施再继续 |
| T-HW-03 | 上电/复位观测 GPIO25/蜂鸣器、GPIO23/WS2812B | 蜂鸣器不误响；LED 不乱闪/按默认逻辑保持黑（或记录已知启动瞬态经用户确认）；GPIO25 尽早 LOW |
| T-HW-04 | 万用表/逻辑分析仪核对 3.3V/5V 电平、上拉电压与共地 | IO 电平不超限（ESP32 3.3V）；I²C 模块上拉是 3.3V 而非 5V |
| T-HW-05 | I²C 扫描并读各器件 ID；核对 GY-302 ADDR=GND | BH1750=0x23；AHT20、BMP280、SSD1306 实际地址记录；与表一致或按实测更新配置，不静默改文档 |
| T-HW-06 | LD2410C OUT 无人/有人电压及极性，GPIO27 读数 | 输入不超过 3.3V；presence 真值映射与实测相符；UART2 未启用且 GPIO16/17 不干扰 |
| T-HW-07 | B1/B2 内部上拉：释放/按下采样、消抖 50ms | 释放高/按下低；单次按压只产生一次事件（事件码/时间） |
| T-HW-08 | 全负载（LED 全白最亮 + buzzer 响 + 风扇开）电源/纹波/温升；AO3400A 栅压 | 5V 稳定在器件范围；无过流/异常温升；栅极≥阈值充分导通；记录缺口（如无续流保护需设计评估） |
| T-HW-09 | 全暗/全亮/已知颜色下观察 WS2812B；对比亮度公式 | 单颗颜色符合逻辑字段；power=false 或 brightness=0 无光；颜色/亮度改变不修改其他字段 |
| T-HW-10 | buzzer true/false 和模式切换/重启后的行为 | 只通断、无频率/音量；true 持续至 false/状态切换规则/重启；重启默认 false |
| T-HW-11 | display.setPower(false/true) | 屏幕显示关/开；3.3V 始终有电；无文本/亮度命令；默认按设备状态文档 |
| T-HW-12 | 风扇 on/off 连续 50 次、长开 10 分钟 | 开关响应稳定、不重启；无异常发热；若抖动/电机会顿记录 |
| T-HW-13 | 未实现能力边界 | 发送 setSpeed/setTone/setContent 被 schema/业务拒绝，无任何 GPIO 动作 |
| T-HW-14 | 断网/断电恢复后 observe 输出 | 安全重启默认；不擅自恢复旧亮度/手动状态（Q-14 采用建议）；规则重新评估条件符合文档 |
| T-HW-15 | 传感器故障场景（断开 I²C 某线/读超时） | 设备不崩溃/阻塞安全控制；发 valid=false 的对应 metric；不把旧值当有效新值 |

## 6. 协议、命令、遥测与自动化用例

### 6.1 MQTT 与消息

| ID | 步骤 | 期望 |
| --- | --- | --- |
| T-MQTT-01 | 订阅全部主题清单，逐一发布合法 envelope | 主题、方向、QoS1、retain 标志与 MQTT_TOPIC 一致；错误主题不进入业务 |
| T-MQTT-02 | 设备 normal connect/online/状态/心跳 | connect 后 SNTP 成功才 online；online 最后遗愿为 offline；正常断开收到 LWT/离线处理；offline 后无主动 fake online |
| T-MQTT-03 | 同 messageId 同 payload 重发（同/异设备） | 只产生一次业务副作用；第二次不入库重复；索引 `(deviceId,messageId,messageType)` 生效 |
| T-MQTT-04 | 同 messageId 不同 payload | 按 MESSAGE_SCHEMA 的冲突策略拒绝/记录异常，不覆盖原业务事实 |
| T-MQTT-05 | 未知 deviceId 的已签名设备消息；deviceId 与 topic 不同 | 拒收/隔离审计，不创建未知设备/不更新别的设备；不能泄露凭据 |
| T-MQTT-06 | MQTT user/ACL | `esp32-main` 只能发布其自身主题并订阅自身命令/配置/自动化；后端凭据合法订阅全部；匿名被拒 |
| T-MQTT-07 | 非法 JSON/缺字段/错 schemaVersion/错 kind/超限 | 记录原始入站或告警，不崩溃、不更新状态/命令、不执行副作用；错误可定位 messageId/traceId |
| T-MQTT-08 | Broker 断线 ≥ 重连间隔，期间继续产生遥测/命令 | QoS1 重连后无重复业务；(order 按时间入站记录)；设备重连重新 sub，无丢失静默 |
| T-MQTT-09 | broker 挂掉时 REST 建命令 | 发布失败进入 `COMMAND_PUBLISH_FAILED`（或按状态机终态 TIMEOUT），不能停留假 PUBLISHED/假 SUCCEEDED；恢复后补发遵循命令不自动重试（迟到 result late） |
| T-MQTT-10 | Retained config/automation/state/online/offline | 新订阅者只拿到应按 retain 的 config/automation；state/heartbeat/telemetry 不 retain；online/offline 的 LWT retain 语义正确 |
| T-MQTT-11 | envelope timestamp 与 receivedAt；时钟偏移样例 | 设备侧时间/接收时间语义不混；排序/保留使用 `recordedAt`（`timestamp` 映射）而非接收时间；合理偏差处理有测试 |

### 6.2 命令（核心；状态机真值以 COMMAND_SPECIFICATION 为准）

| ID | 前置/操作 | 期望 |
| --- | --- | --- |
| T-CMD-01 | 登录 USER 通过 REST 创建 `esp32-main` `fan.setPower {"power":true}`，设备在线 | HTTP **202** + Location + DTO `CREATED`；DB 一条 command；顺序到 PUBLISHED→RECEIVED（ACK accepted）→SUCCEEDED（result）；最终 `state.fan.power=true`；WS 收到每次状态迁移 |
| T-CMD-02 | 同上下发 `power:false`；停止状态观测 | 结果 SUCCEEDED；设备硬件实际停；`state.fan.power=false`；`ambient_light` 等其它字段不变（除非文档定义的整快照） |
| T-CMD-03 | 非法能力/action：`fan.setSpeed`、`buzzer.setTone`、`display.setContent`、参数多/缺/类型错/亮度 101/颜色 256 | 422 `COMMAND_PARAMS_INVALID`/相应错误码；无命令记录/无 MQTT；无 GPIO 动作 |
| T-CMD-04 | 设备离线或可用性 OFFLINE 时创建 | 202 后按状态机（若已建）到 `FAILED/COMMAND_DEVICE_OFFLINE` 或文档定义的即时拒绝错误；无硬件执行；不假的 result 行。以最终实现的文档契约断言 |
| T-CMD-05 | 设备收到后 ACK accepted=false 带 reason/code | 状态→FAILED，error_code(ack)，无 result；硬件不执行；终态锁不可被随后 result 改回 |
| T-CMD-06 | 设备 result success=false | 状态→FAILED；`errorCode/errorMessage` 取 error；`iot_command_result` 行有；state 表不被覆盖 |
| T-CMD-07 | 不返回 ACK/result，超过 expiresAt | 状态→TIMEOUT；`finished_at` 有；无假 SUCCEEDED；此后真实 result 写入 `late=true` 但不产生 `command.status` 新终态；不覆盖 state |
| T-CMD-08 | ACK accepted=true 已到但 result 迟到（expiresAt 后） | TIMEOUT 终态保持；result late=true 审计；若 result 在期限内则正常→SUCCEEDED；边界 ±1ms 测试 |
| T-CMD-09 | 设备 PUBLISHED 后离线（LWT/watchdog 3×heartbeat） | 非终态→FAILED `COMMAND_DEVICE_OFFLINE`，不伪造 result；不自动重发旧 command 给重连设备 |
| T-CMD-10 | 同 messageId 重复 ACK/result；不同 commandId 同业务 | 幂等只写一次/无重复 WS；**REST 重复点击创建两个独立 commandId**（v1.0 无幂等创建键），两个各自推进，不能互改 |
| T-CMD-11 | result success 在 ACK 前到达（PUBLISHED→SUCCEEDED 允许） | 允许按状态机跳终态（ACK 可容忍丢失），但记录真实时间线；不得把 PUBLISHED 当成功 |
| T-CMD-12 | ACK stage=executing 或之前 stage 的重复/乱序 | acked_at/executing_at 补齐按文档；终态后不改；非法 stage 拒绝/审计 |
| T-CMD-13 | command_result.state 与 state 表不同 | 命令成功不直接写 state 表；`result.state` 只保存该行 reported_state；state 只能由设备后续完整 state 快照更新 |
| T-CMD-14 | light 独立字段：power=false 后 setBrightness，再 setPower(true)；brightness=0；round 边界（0,1,49,50,99,100） | 按 `actual_c=round(color*brightness/100)` 的整数实现；setBrightness 不改 power/color；setColor 不改 power/brightness；power=false 实际全黑；报告的是逻辑字段 |
| T-CMD-15 | `device.setMode`/`buzzer`/`display` 远程命令分别通过（前提 Q-02/Q-04 接受） | ack/result/state 字段正确；display 不断 VCC；buzzer 仅通断 |
| T-CMD-16 | ACK 报告成功但硬件执行失败/超时（台架拔线） | 设备必须发 result success=false+error 码；后端显示 FAILED 不是 SUCCEEDED；验证状态不撒谎 |
| T-CMD-17 | 命令队列/超时任务并发扫描与入站 ACK 竞争 | 允许的终态只一个；不出现从 SUCCEEDED 回写 RECEIVED/重复 TIMEOUT；用 DB 行锁/条件更新验证 |

### 6.3 设备状态、配置与遥测

| ID | 步骤 | 期望 |
| --- | --- | --- |
| T-STATE-01 | 设备首次 boot（无 NVS 输出） | `state` 依 DEVICE_STATE §3：fan false、buzzer false、ambient light power=false/brightness=100/color[255,255,255]/mode automatic、presence 等完整字段；看到 display 逻辑开；发布 `device_boot`/首状态 |
| T-STATE-02 | 状态快照缺少/多出 component、错误类型、只包含局部 | 完整快照要求；缺必填拒绝；不把部分更新当完整；新完整上报才覆盖；记录 rejected 原因 |
| T-STATE-03 | 先发 state，再收到 command_result 成功带 state、再 telemetry | state 表始终只被 state 消息改；result 仅存自身 reported_state；telemetry 不改 state；`reportedAt/receivedAt` 来源正确 |
| T-STATE-04 | state 消息重复/乱序 timestamp | messageId 去重；是否接受更旧快照以文档/领域规则为准（不得用旧时间覆盖新）；测试 time_travel |
| T-STATE-05 | availability online/LWT/离线 watchdog | offline 事件/可用性列/WS；30s 心跳×3 的 90s 阈值；收到心跳恢复 online；不依赖 state 更新率。重连`messageId`等细节符合 MQTT 文档 |
| T-STATE-06 | config/state 模式与启动安全（Q-14 建议） | 重启后输出回到默认关闭；NVS 只保存 config/automation 和元数据，不保存旧输出把风扇恢复为 true |
| T-CONFIG-01 | 更新 desired config（telemetry/heartbeat 合法范围），发布 config 命令→设备 config_applied→state | 后端 desired/version 与 appliedVersion；设备确认后才 applied；telemetry 间隔实际按新值（至少可观察）；WS `config.status`；无假 applied |
| T-CONFIG-02 | 重复下发同版本/较低版本 | 设备不重新应用；`config_applied` 报 success=true 并给当前 applied 版本；不得把旧版本降回去 |
| T-CONFIG-03 | 下发时设备离线/无 ACK/超时 | 按 outbox/config 约定重试同一 messageId 或超时错误；不生成多个版本语义；最终回 202 不表示已应用 |
| T-CONFIG-04 | 设备应用参数无效或无传感器/存储错，发送 success=false | 后端 appliedVersion 不前进；status/日志/可见错误；可重试；不请求声称已应用 |
| T-CONFIG-05 | 同时两个管理员 PATCH config | 版本锁/412（按 REST 约定）；只允许期望版本更新；不得丢更新 |
| T-TEL-01 | 合法 5 metric telemetry（温度/湿度/气压/照度/presence） | 通过 schema；入 `iot_telemetry` 有效行；`latest_telemetry` 更新；WS `telemetry.reading`；返回 |
| T-TEL-02 | 一个 reading valid=false（无 value）；其余 valid=true | valid=false 不写有效遥测（仅原始入站记录）；后端不会把它当 0 值；仍按消息整体处理其余合法 reading；正确告警/字段 |
| T-TEL-03 | 重复 telemetry messageId | 仅一次持久化/WS/自动化触发；唯一约束生效；重启后仍去重 |
| T-TEL-04 | 缺 metric、缺 data、value 超范围/类型错、unit 不符 | schema 拒绝/隔离；不能补 0 或猜值；不产生聚合/规则触发 |
| T-TEL-05 | 超时时间窗 `from/to`、`interval=1m/1h`、空区间 | `time_bucket` 结果 avg/min/max/count 正确，含/不含边界符合闭区间约定；空返回空数组；非法 interval → `400 VALIDATION_ERROR` |
| T-TEL-06 | 保留政策：时间推进 31 天后有效遥测被删、无效原始保留按文档 | 实际 TimescaleDB policy 验证或 Phase 4 记录为未验；不得用 SQLite/PGlite 代替证据 |
| T-TEL-07 | 注入无效 JSON/超长 payload/高频突发 | 长度上限 256KiB 等限制有效；系统限流/记录，不 OOM；不会持久化巨量垃圾 |
| T-TEL-08 | 后端重启/设备断线期间遥测 | 重连后 QoS1 无重复/无明显永久丢；旧遥测不覆盖更新的 latest（按时间语义） |

### 6.4 自动化（按 AUTOMATION_PROTOCOL 的分引擎/版控/outbox）

> **时点注记（2026-12-22）**：本表 T-AUTO-01..20 是 Phase 1 早期草案，包含 `time_window_ms`、`debounceMs`、`maxTriggeredPerMinute`、多条件 AND 等最终 v1.0 [AUTOMATION_PROTOCOL.md](../protocol/AUTOMATION_PROTOCOL.md) 与 automation.schema.json 中**不存在**的字段（v1.0 为单 trigger + 单 condition、同 device+engine 最多 16 条 enabled、无 schedule）。Phase 4 实现与验收以最终 v1.0 契约和 [PHASE4_VERIFICATION.md](PHASE4_VERIFICATION.md) 的 59 项自动化 E2E 为准；本表只保留为草稿历史，**不把旧草案用例计为通过**。

| ID | 步骤 | 期望 |
| --- | --- | --- |
| T-AUTO-01 | 规则 JSON schema/字段 base：非法阈值范围、未知 metric、空 condition、`trigger` 唯一、多于 6 条件(AND 上限)、mode 非白名单、schedule 或 not-notAllowed | 422 `RULE_SCHEMA_INVALID`/具体；无持久化；v1.0 无 schedule，不暴露调度；规则定义上限 6 |
| T-AUTO-02 | 创建设备级 DEVICE 规则 enabled | 校验 capacity：单设备 ≤60；automationVersion 递增；事务 outbox 入自动化设置；调用后状态明确 pending/成功；发布结果事件更新 appliedVersion |
| T-AUTO-03 | 相同/重复 rule 更新（同一 expected version） | 乐观锁；冲突 412/版本错误；不会双版本分支；下一次版本 +1 |
| T-AUTO-04 | BACKEND 规则 metric 进入 threshold → activated；退出→deactivated | `telem`触发, condition/edge 正确；只边沿执行；触发优先者最小 priority 数（tie ruleId? 按文档） |
| T-AUTO-05 | 按 `time_window_ms` 连续成立才触发 | 不早于窗口；中断重置；边界等于窗口测试；不将单次尖峰触发 |
| T-AUTO-06 | cooldown/恢复触发 & `debounceMs`、`maxTriggeredPerMinute`(≤60) | 超限被抑制并记录原因（文档约定）；不循环刷命令；下个窗口恢复 |
| T-AUTO-07 | 多动作、actions 数量上限、target capability 不存在/禁用 | 按文档：规则校验拒或部分失败日志；不向不存在 capability 发；动作逐条状态有记录 |
| T-AUTO-08 | BACKEND 规则在设备 `mode=manual` | BACKEND 继续按 enabled 管理（文档明确）；不因设备手动模式停止；确认最终命令记录 |
| T-AUTO-09 | DEVICE 规则下发后真机在线；遥测条件进入/离开（automatic 模式） | 只本地执行命令、ACK/result 正常；BACKEND 不重复创建同一命令；记录 automation_executed |
| T-AUTO-10 | 设备断网/后端关机/Broker 离线，本地规则条件触发 | DEVICE 本地引擎照样执行；本地不依赖云；重连后结果/事件可幂等上报（不得重复执行第二次） |
| T-AUTO-11 | 进入 manual 后条件变化再回 automatic | manual 不执行 DEVICE 规则不撤销已有输出；回 automatic 按当前有效测量重新评估；不补发错过的边沿 |
| T-AUTO-12 | 遥测缺失/valid=false 时规则是否成立 | 不把无效值 0 参与；保留上次/不动作按文档阈值定义；有 sensor_fault 记录；恢复后合理 |
| T-AUTO-13 | 规则删除/停用/禁用设备后执行动作 | 不再触发新的动作；进行中的命令按命令状态机不强行撤；自动化日志/操作日志有记录 |
| T-AUTO-14 | 多条规则同时触发 | 按优先级顺序；可执行命令/受限动作串行逻辑一致；日志关联 ruleId/version；同规则 version 记录正确 |
| T-AUTO-15 | 规则更新版本冲突/设备回 old version applied | 不存在旧版本回滚覆盖；设备忽略旧版本或 success 报当前版本；数据库 appliedVersion 单调 |
| T-AUTO-16 | outbox 重试/同一 messageId 重复、publisher crash | 只有一次业务副作用；同 messageId 重发可去重；发布超时标记失败/重试策略符合文档；重启可续 |
| T-AUTO-17 | `automation_applied` success=false | desired 版本不前进/appliedVersion 不变/错误可见；重试上限/取消行为；不假装已生效 |
| T-AUTO-18 | 自动化命令 timeout/设备离线/late result | 自动化日志记录 failed/timeout 原因；不会无限重试动作；与后端命令状态一致 |
| T-AUTO-19 | 规则字段语义 `mode`（equal/above/below/any 等按 schema） | schema 允许的所有比较符都用边界值验证；`and` 的所有条件 AND；trigger 字段可空/条件唯一 |
| T-AUTO-20 | 日志分页/查询过滤 | automation logs/source rule/log id 正确关联、分页无漏；普通 USER 读权限符合文档 |

### 6.5 数据库约束/事务/持久化（真实 PG16+TimescaleDB）

| ID | 步骤 | 期望 |
| --- | --- | --- |
| T-DB-01 | 在空库执行 schema.sql、seed.sql；重复 seed | 初始化幂等；17 张表按要求存在；seed 仍 1 device/7 capabilities；不默认建密码用户；重复不报错 |
| T-DB-02 | 检查 TimescaleDB：extension、hypertable、compression? retention? chunk | `iot_telemetry` 为 hypertable，分区/保留符合 DATABASE_DESIGN；`latest_telemetry` 普通表；其它约束生效 |
| T-DB-03 | 外键/check 违反：负亮度颜色、长度超限、非法 availability、status、version<0、duplicate messageId | 数据库拒绝；合法边界通过；错误清晰；不依赖应用层唯一防御 |
| T-DB-04 | state 投影与 history 同步事务；state 与 config versions 的 CHECK | 同一 transaction 写入；rollback 后不残留；applied<=desired；`updated_at/reported_at` 正确 |
| T-DB-05 | iot_command 迁移原子性/并发 ACK vs 超时 | 单终态；不合法迁移违约检查；row lock/条件 UPDATE；无“终态翻转”行；updated_at 正确 |
| T-DB-06 | command_result 唯一键、late 标记、FK/级联/拒绝策略 | 重复重复键冲突可预期；late 不抹除原结果；删除/保留策略不破坏审计（如按约束） |
| T-DB-07 | 出站 outbox 与配置/规则版本同事务，发布确认/重试状态 | 事务提交后才会发布；失败重试/退避/最后错误/次数按文档；崩溃恢复后不丢不重 |
| T-DB-08 | 自动化 runtime/priority/rule 删除后的 FK 行为 | runtime 唯一 (ruleId,targetDeviceId)；rule 删除清 runtime（按约定）但历史上 automation_log 保真；无悬空 |
| T-DB-09 | `iot_mqtt_message` messageId 去重与冲突策略；raw_payload/长度 | 唯一约束精确到 device/messageType/messageId；同 id 不同内容不静默覆盖；原始存储可审计；TTL/保留按文档 |
| T-DB-10 | 时间字段/时区：数据库 UTC 比较、JSON ISO、聚合边界 | 跨时区返回一致；以 `recorded_at` 排序/分桶；`received_at` 不冒充时间序列点 |
| T-DB-11 | 持久化：后端重启、DB 容器重启（不删卷）后查询 | 数据保持；任务恢复不重复；outbox 未完成继续处理；时间序列查询完整 |
| T-DB-12 | 操作日志记录：每次写 API 记录用户/动作/资源、失败不落/按文档 | ADMIN 可读；USER 不可越权；日志不含密码/token |
| T-DB-13 | 保留/清理作业（30 天）与数据删除 | 只删到期表/行符合 DATABASE_DESIGN；保留原始无效审计按文档；无全库误删；先测试备份恢复 |
| T-DB-14 | TimescaleDB 连续聚合/压缩未启用项 | 不依赖不存在的 continuous aggregate；聚合走 time_bucket 查询（若 Phase 4 启用需另行验收） |
| T-DB-15 | 迁移/变更管理（后续） | 任何后续 schema 变更都有脚本、备份、回滚/恢复验证；禁止直接在生产改表 |

## 7. 接口、客户端与系统级验收

### 7.1 REST 与认证（详细响应体以实现对齐 REST_API）

| ID | 步骤 | 期望 |
| --- | --- | --- |
| T-REST-01 | 未登录访问 `/devices`/命令/遥测/日志等（除 health） | 401 `AUTH_TOKEN_MISSING`/`AUTH_TOKEN_INVALID`；统一 JSON envelope `{success:false,error:{code,message,details?},requestId,timestamp}`；无业务数据泄露 |
| T-REST-02 | 登录成功/错误密码/禁用用户/匿名 | 正确返回 token/当前用户；错误与不存在用户统一模糊错误；禁用 403；不通过不同响应枚举用户名；密码无误写日志 |
| T-REST-03 | 过期/改签名 token、角色 USER 访问 ADMIN 端点（用户管理/操作日志） | 401/403 规定码；不泄露存在性；用户被禁用后旧 JWT 立即失败 |
| T-REST-04 | `POST devices/{id}/commands` 的 202/Location/requestId；重复派发 | 202 仅为已接收；无幂等键；重复点击产生两个 commandId；Location 指向可查询 DTO |
| T-REST-05 | `GET /commands`/devices/telemetry/rules/logs 分页/filter/sort | 默认/最大 size（≤100）、page≥1、数据排序规范；超限 422；total/pages 与实现一致，不漏不重 |
| T-REST-06 | 遥测历史 interval/时间窗边界/from>to/未来时间/最大跨度 | 参数字段按文档返回；最大窗口超限错误；`raw` vs `1m/1h` 格式正确；时区与闭区间正确 |
| T-REST-07 | `PATCH config` & `PATCH automation/rule` 带 expected version：对/错/缺 | 411/412 或文档约定错误 code；冲突不覆盖；成功 desired 版本递增且返回 pending；同步申请 outbox |
| T-REST-08 | 非法 JSON/Content-Type/过长 body/未知字段/无效 UUID/未知资源 | 400/404/405/413/415/422 按表；不 500、不堆栈泄露；所有响应有 requestId |
| T-REST-09 | 用户列表/禁用/重置密码（ADMIN）和自我降级边界 | 不可禁用/降级最后一个 ADMIN；审计记录；登录会立即失效；普通 USER 不能 |
| T-REST-10 | 操作日志/健康 | `/health` 允许匿名且明确数据库/broker 状态（不泄密）；日志可查（ADMIN）；敏感字段脱敏 |
| T-REST-11 | CORS/安全头/HTTPS 生产配置 | 生产限制 Origin、HTTPS/WSS 强制、cookie 若用 secure；开发宽松不带到生产 |
| T-REST-12 | 授权统一数据范围（Q-06 确认） | USER 与 ADMIN 业务读写按约定；设备参数路径越权和不存在都合理处理（先 404 按文档） |

### 7.2 WebSocket 与客户端

| ID | 步骤 | 期望 |
| --- | --- | --- |
| T-WS-01 | 无 JWT/过期 JWT STOMP CONNECT | ERROR `AUTH_TOKEN_MISSING/EXPIRED` 等并关闭；不得先 CONNECTED |
| T-WS-02 | 认证后 SUBSCRIBE `/topic/events` + receipt，再 REST 快照 | RECEIPT 后订阅成立；接收 `device.state`/`command.status` 等信封字段：eventId UUID、type、epoch、sequence 单调、occurredAt、deviceId 可空、data；与快照去重策略正确 |
| T-WS-03 | SUBSCRIBE 非法目的地/重复/大量 | 非法目的地 ERROR `ENDPOINT_NOT_FOUND` 关连接；重复订阅去重；无未授权频道 |
| T-WS-04 | sequence 缺口、WS 断线重连 | 客户端检测 gap 用 REST 重拉快照，不依赖队列重放；服务端 epoch 变化识别；重连不重放旧事件 |
| T-WS-05 | 服务端主动断开/心跳 | 客户端检测心跳超时重连/重新鉴权；token 过期收到 ERROR 关闭且回登录 |
| T-WS-06 | 客户端断线期间业务继续 | 后端不阻塞不堆积无限 per-user 队列；重连后 REST 快照正确补齐；系统内存有界 |
| T-WS-07 | 事件映射：command.status 每次实际迁移（含创建 CREATED）且终态后不重复；telemetry.reading 只推 valid 或按文档；device.state 完整快照；automation.log；config.status | 原始及 parsed data 与 REST DTO 一致；无状态变化不广播；late result 不推 status；事件发生在 DB commit 后 |
| T-WS-08 | WS broker 消息/业务广播顺序与 DB 读一致性 | 收到事件后 REST 可查到（不会先到后未提交）；序列/epoch 语义对 |
| T-WS-09 | 移动端/桌面端 UI：状态/在线/数据更新、pending、成功/失败、空态 | 命令 202 不立即显示成功；WS 更新/快照去重正确；重连后恢复；不直连 MQTT/GPIO |
| T-WS-10 | 移动端 `flutter analyze`/单元/widget 测试；桌面 `pnpm` build/`cargo test` | 0 error；目标构建验证记录；权限/时区/中文编码正确 |
| T-WS-11 | 移动端/桌面端断网→恢复、token 过期、后端重启 | 显示离线/重试/登录；无假在线；数据无重复/错位；恢复后快照正确 |
| T-WS-12 | ECharts 大历史、移动端小屏/暗色、可访问性 | 不冻结/不溢出；空数据/异常不崩溃；颜色/对比度可读 |

### 7.3 系统级故障矩阵（Phase 7，必须有可复现证据）

| 编号 | 场景 | 主要断言 |
| --- | --- | --- |
| SYS-01 正常通信 | ESP32 online + 传感器有效 + MQTT + REST/WS 全链路 | 状态/遥测/命令成功端到端，UI 实时可见 |
| SYS-02 设备离线 | 拔电/断网/LWT/watchdog | availability=OFFLINE、在途命令按状态机 FAILED/TIMEOUT、UI 离线、不假结果；恢复自动 online |
| SYS-03 Broker 断线 | 停/重启 EMQX 或断网 | 后端/设备重连、再订阅、发送失败命令转 FAILED 或等待；不重复副作用、不丢有效 QoS1 |
| SYS-04 后端重启 | 命令处理中 kill -9；outbox pending | DB 状态不丢进度；重启恢复扫描正确：超时 overdue→TIMEOUT、outbox 重试不重复业务、WS 客户端重连 |
| SYS-05 重复命令 | 同 messageId 重发/重复 ACK/result/重复 HTTP 点击 | 消息级幂等；HTTP 每次新 commandId；同请求导致两个不同命令是预期，须区分 |
| SYS-06 命令超时 | 屏蔽 result/ACK | 到时 TIMEOUT；不误报成功；late result 仅审计；超时扫描无早/漏 |
| SYS-07 数据持久化 | 重启 DB（不删卷）/后端；查询旧遥测/命令/日志 | 数据保留、时区/排序正确、种子幂等、无全表清空 |
| SYS-08 客户端断线 | Flutter/Desktop 网络断开→重连 | UI 显示离线、不假数据、重连快照与 WS 去重正确、不断后端 |
| SYS-09 自动化执行 | BACKEND 规则 + DEVICE 本地规则各一 | 边沿只触发一次、状态/日志/命令链完整；断网时 DEVICE 仍执行；版本/重试无重复 |
| SYS-10 权限隔离 | USER 访问 ADMIN API、匿名 REST/WS、设备伪造 topic | 401/403/拒绝；日志/审计；不能跨设备控制或看到密钥 |
| SYS-11 配置下发 | 改 telemetry/heartbeat → config_applied → 新周期生效 | 版本/事件正确、未确认不 applied、旧版本不覆盖 |
| SYS-12 重启/电源 | 断电、EN 复位、只有硬件默认 | 输出安全默认、不误转/误响、NVS 仅配置/规则、重连不重复执行 |

## 8. 测试报告模板（每阶段/PR 必须填）

```text
阶段/日期/commit/环境（OS、JDK、Node、PlatformIO、镜像 tag）：
用例 ID | 输入/命令摘要 | 预期 | 实际 | 证据路径/日志 | 结论（通过/失败/阻塞/未执行）
缺陷：ID/严重级 P0–P3/重现步骤/根因/状态/关联用例
未执行项及原因：...
未验证边界：...
变更文件清单 & 文档版本同步：...
```

### 8.1 阶段最低 Gate 速查

- **Phase 2**：T-HW-01/02/03/05/06/07；T-MQTT-01/02/03/07/08；T-CMD-01…11/13/17；T-STATE-01/02/03/05；T-REST-01/02/03/04；T-WS-01/02/04/07；T-DB-01/02/03/04/05/08/10/11；SYS-01/02/03/04/05/06/10。
- **Phase 3**：T-HW-05/06/15；T-TEL-01…08；T-CONFIG-01…04；T-DB-02/10/13；SYS-11。
- **Phase 4**：T-AUTO-01…20；T-CONFIG-01…05；T-DB-06/07/08/13；SYS-09/11；以及真实 TimescaleDB 保留/聚合。
- **Phase 5/6**：T-WS-09…12、T-REST-11/12、T-TEL-05（UI 历史）、完整 Phase 7 回归。
- **Phase 7**：SYS-01…12 全部有结果；P0/P1 清零或用户接受偏差；文档/代码一致。

### 8.2 Phase 7 启动前工作（2026-12-23 追加）实测覆盖

以下是用户追加的“Phase 7 启动前工作”增量测试，**不等同于上方 SYS-01…12 完整系统验收**：

- **T-P7-01 设备 SN 与迁移**：`schema.sql` / `migrations/phase7_device_binding.sql` 的 SN 列默认值、唯一/格式约束与 `iot_user_device` 唯一对、FK 级联；本地库已迁移并核对 1 台设备 SN=`SHH-D543B5E57DA6`、admin 有 1 条绑定。
- **T-P7-02 绑定 REST/权限**：`phase7_binding_e2e.py` **35/35**：未绑定 USER `GET /devices → []`、访问未绑定设备 403 `ACCESS_DENIED`、非法/未知 SN 400/404、大小写/trim、重复绑定幂等、USER 绑定后可读/可下发命令、解绑后失效、ADMIN 全量、`BIND_DEVICE`/`UNBIND_DEVICE` 审计（详见 [evidence/phase7/binding_e2e_result.json](evidence/phase7/binding_e2e_result.json)）。
- **T-P7-03 ORM 回归**：`mvn -q test` **26/26**；真实本地 TimescaleDB + EMQX 的 Phase4 自动化 59/59、操作日志 26/26、Phase3 遥测 30/30。曾因 OffsetDateTime/Instant 混用报 `DateTimeException`，已修复并重验（见 [PHASE7_VERIFICATION.md](PHASE7_VERIFICATION.md) §2.2）。
- **T-P7-04 固件配网/NVS 接口**：host **66/66**（新增 T-P7 21 项：SoftAP 首次启动判定、网页/串口 save/clear、NVS CRC/回滚、接口 fake、不改 Phase3/4 NVS 键）、`esp32dev` 编译 SUCCESS、schema 校验 OK；**未烧录/未实测真实 Wi-Fi/NVS 掉电**。
- **T-P7-05 前端绑定**：桌面 `pnpm typecheck`/`pnpm test`（50/50）/`pnpm build`/`tauri build --no-bundle` 通过；Flutter `flutter analyze`（0 issue）/`flutter test`（26/26）/`flutter build apk --debug` 通过；SN 显示/绑定/解绑在两端 UI 中均有入口。无 Android/桌面 UI 实机端到端。
- **T-P7-06 品牌/打包**：末轮 `desktop` exe 21,865,429 B，`mobile` debug APK 209,876,304 B，均记录 SHA256；四个 public 仓库与 v1.0.0 release 以最终交付说明及仓库 tag 为准。

### 8.3 Phase 8 增量（2026-12-26，用户《当前问题.md》）实测覆盖

以下仅为本轮固件增量与文档排障记录的实测，**不等同于 SYS 真机验收**；未新增线上协议用例：

- **T-P8-01 按键与菜单**（host）：`test_phase8` 覆盖 40 ms 去抖、释放→按下沿、Dashboard → ResetConfirm → PowerMenu → ColorMenu → BrightnessMenu 的 B1/B2/B3 路径、B1 清配网标志、B2 取消、15 s 超时回 Dashboard、亮度/颜色预览与确认、确认后的 state 修改。
- **T-P8-02 离线显示/氛围灯**（host + 交叉编译）：Dashboard 有/无有效率、presence YES/NO、三页菜单文案（最多 21 列）；`App::serviceLocalPanel` 在主循环联网分支前执行；WS2812B 亮度缩放与去重由适配层编译通过验证。**无实体屏/灯/传感器/真机验证**。
- **T-P8-03 配网页预填**：`IWifiProvisioning::setFormPrefill` 默认接口与 ESP32 门户模板替换/空密码保留逻辑；配网门户真实浏览器与局域网访问未实测。
- **T-P8-04 回归/校验**：`pio test -e host` **93/93**（protocol 15 + phase3 15 + phase4 15 + phase7 21 + phase8 27）、`pio run -e esp32dev` SUCCESS（RAM 53,964 B 16.5%、Flash 1,204,441 B 91.9%）、`validate_outputs.py` 26 payload/7 schema OK；证据见 [evidence/phase8](evidence/phase8/host-test.log)。
- **T-P8-05 排障结论**：EMQX Docker 端口应为 `1883:1883`（不是 `127.0.0.1:1883:1883`）；配网页 Device ID 填 `esp32-main`，避免 `device-device-esp32-main` 的 ACL SUBACK 135（Paho 复现记录见 [PHASE8_VERIFICATION.md](PHASE8_VERIFICATION.md) §1）。用户已确认其本机 Docker 已改为 `1883:1883`；未做真机验证。

## 9. 修订记录

| 日期 | 版本 | 说明 |
| --- | --- | --- |
| 2026-12-21 | 1.0 | Phase 1 测试计划初版：静态检查、台架/协议/命令/遥测/自动化/DB/REST/WS/系统故障验收与 Gate |
| 2026-12-23 | 1.1-phase7 | 追加用户“Phase 7 启动前工作增量”的 T-P7-01…06 实测覆盖；与 SYS-01…12 完整验收区分 |
| 2026-12-26 | 1.2-phase8 | 追加 Phase 8 本地面板/离线显示/配网页预填的 T-P8-01…05 host/编译证据与 EMQX 端口/deviceId 排障记录；无真机验收 |
