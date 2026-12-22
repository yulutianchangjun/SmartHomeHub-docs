# MQTT 通信协议（V1.0）

> 状态：Phase 1 定稿，v1.0 · 适用：EMS/EMQX（生产 EMQX Cloud，开发本地 EMQX）↔ Spring Boot 后端、ESP32 固件
> 相关：[MQTT_TOPIC.md](MQTT_TOPIC.md) · [MESSAGE_SCHEMA.md](MESSAGE_SCHEMA.md) · [COMMAND_SPECIFICATION.md](COMMAND_SPECIFICATION.md) · [ERROR_CODES.md](ERROR_CODES.md) · [schemas/](schemas/)

## 1. 协议目标与基线

| 项 | 约定 |
| --- | --- |
| MQTT 版本 | **MQTT 5.0**（目标与验收基线；Phase 2 客户端探针必须验证所用 Arduino/Java 客户端实际支持情况） |
| 传输 | 生产：TLS（`mqtts` / 8883，服务器证书校验 + CA，**禁止跳过证书校验**）；开发：仅 `localhost` / Compose 内网的 1883 明文，禁止对外暴露 |
| Payload | UTF-8 JSON，根对象即 [统一信封](#3-信封与校验)，字段约束以 [schemas/](schemas/) 为准；无 BOM；不得多根 JSON 拼接 |
| 内容类型 | 设置 `Content Type = application/json`；不依赖 `Payload Format Indicator`（若客户端支持可设 UTF-8） |
| QoS | 所有业务消息 **QoS 1**。不使用 QoS 2（v1.0 不引入四步握手复杂度；业务幂等由 messageId + 状态机保证） |
| Retain | 只有 `state`、`availability`、`config`、`automation` 使用 Retain；其余不回放（见 [MQTT_TOPIC.md](MQTT_TOPIC.md)） |
| Keep Alive | 设备与后端建议 30s（可在范围内配置；后端 MqttProperties 可覆盖；设备按 30s 起） |
| Payload 上限 | 单条 MQTT payload ≤ **4096 字节**；超限丢弃并记录，不得截断后转发；正常消息远小于上限（telemetry 约 500B、automation ≤16 条规则时接近上限，协议设计应保证典型规则集小于 4KB） |
| 发布确认 | 以 MQTT 客户端的 QoS1 `PUBACK` 作为“Broker 已接收”的唯一信号；**不代表设备收到，更不代表执行成功** |
| 业务语义版本 | `schemaVersion = "1.0"`；Topic 前缀 `smarthome/v1`；不兼容变更需新增 Topic 版本/消息 schema 版本，不原地改义 |
| 禁止内容 | 不以 MQTT 原生 Request/Response、共享订阅、User Properties 承载业务语义；不在 payload 放密码/token/凭据 |

> MQTT 5 的 `Message Expiry Interval`、`Session Expiry Interval`、`Clean Start` 等特性须经 Phase 2 探针确认。**v1.0 的正确性不依赖任何可选的 MQTT 5 特性**：命令是否过期由 `data.expiresAt` 应用层判断，重放/去重由 `messageId` + DB 判断。若所选客户端无法满足 MQTT 5.0，这是 Phase 2 的阻塞项，应记录并选择经验证的方案，不得静默降级或声称已支持未验证的特性。

## 2. 客户端身份与连接参数

| 客户端 | Client ID | MQTT 5 CONNECT 参数 | 说明 |
| --- | --- | --- | --- |
| ESP32 设备 | `device-{deviceId}` = `device-esp32-main` | Clean Start = 1，Session Expiry Interval = 0；ProtocolVersion=5；0/2 连接后重新订阅 | 单设备固定 Client ID；同一 ID 同时只允许一个连接（EMQX 会踢掉旧连接，固件需定义接管行为）。不使用 Broker 离线会话队列 |
| Spring Boot 后端 | `smarthome-backend-{instanceId}`（单实例 `smarthome-backend-local` 或随机短后缀） | Clean Start = 1，Session Expiry Interval = 0；启动/断线重连后重新订阅 | 单实例部署；每次重连都重订全部上行主题 |
| 管理工具/调试 | 与后端不同的独立账号和 Client ID | 不交付、不写入生产；仅 dev 通过 env 启用 | 不能用设备账号串用权限 |

- **自动重连**：设备退避 `1 → 2 → 4 → … → 60s`（带 jitter，最大 60s）；后端按 Paho/Spring Integration 的 reconnect 策略（初始 1s，指数至 30s，带 jitter），重连成功后重新订阅并触发入站恢复。重连成功只恢复连接，不代表设备在线；在线状态只看 availability + 心跳。
- **Clean Start 的选择**：v1.0 选 1 + Session Expiry 0。Broker 不保存离线期间的订阅与队列消息；设备离线期间后端不会创建命令（`DEVICE_OFFLINE`），因此不存在离线命令积压。配置/自动化是 Retain 快照，重连后再送达；state 也是 Retain，重连后设备会重发。遥测不补发离线期间数据。**不要用持久会话回放旧命令**，否则可能执行过期命令。
- **遗嘱（LWT）**：设备 CONNECT 时必须注册：
  - topic：`smarthome/v1/devices/{deviceId}/availability`，QoS 1，Retain = true；
  - payload：合法 availability 信封（`source="esp32"`、`type="availability"`、`data={"online":false,"reason":"lwt"}`，见 schema）；
  - **每次 CONNECT 都重新生成 LWT 的 `messageId`**（以及正常消息的 ID），不得跨连接复用同一 messageId，否则第一次 LWT 之后后端按 messageId 去重会把后来的离线通知丢弃。LWT 的 timestamp 可固定为本次连接注册时刻或构建时刻，仅作诊断，离线判定不得依赖设备时钟（LWT 由 Broker 在异常断开时代发）。
  - 设备正常关机发送 `online:false, reason:"shutdown"`（正常发布，不是 LWT）；LWT 触发时 Broker 发布 `reason:"lwt"`。
- **连接成功后的设备启动顺序**（强制，详见 MODULE_DESIGN §3.5）：
  1. Wi-Fi 连接成功；
  2. MQTT CONNECT 成功（已带 LWT）；
  3. **等待 SNTP 校时成功**（失败则重试；此阶段不订阅 command、不发布 online/state/telemetry）；
  4. 订阅 `…/command`、`…/config`、`…/automation`（各 QoS1）；
  5. 发布 retained availability `online:true`（`reason:"boot"` 首次启动，`reason:"reconnect"` 重连续期）；
  6. 发布当前完整 retained state 快照；
  7. 开始按 `telemetryIntervalMs` 采样并上报；启动事件 device_boot 随连接后发送。
  - 后端在 device online 之前收到并保存的 retained config/automation 不需设备在线，设备订阅后收到并应用、回 config_applied/automation_applied。
  - **没有同步时间之前不得处理 command**（即使意外收到）。设备订阅 command 晚于 SNTP 成功，正常不会收到早到 command。

## 3. 信封与校验

统一信封是 **所有** MQTT 消息的最外层结构，不因 topic 不同而省略字段：

```json
{
  "schemaVersion": "1.0",
  "messageId": "2f6c9772-0d43-4ec2-b8c8-5c9f0f4b8c11",
  "correlationId": "8b0e4a3d-6a6d-4d37-97a7-2e5d5a2a8f0e",
  "timestamp": 1797840000000,
  "source": "backend",
  "type": "command",
  "data": {}
}
```

| 字段 | 必填 | 规则 |
| --- | --- | --- |
| `schemaVersion` | 是 | 常量 `"1.0"`；不支持版本：记录/丢弃或可关联时回 NACK，不按新版本猜字段 |
| `messageId` | 是 | 发送端生成的全局唯一 ID（推荐 UUIDv4）；`^[A-Za-z0-9._:-]{8,64}$`；用于接收端去重，同一次重发必须保持相同 ID |
| `correlationId` | 按类型 | command / command_ack / command_result **必填且 = commandId**；config_applied / automation_applied 必填且等于触发配置/自动化消息的 `messageId`；其它可省略 |
| `timestamp` | 是 | Unix 毫秒整数；发送时 UTC。后端对入站做健全性检查：≥ 2000-01-01、≤ 服务器当前时间 + 5 分钟、非空/正整数；否则拒绝该消息并记录（见系统架构 §9） |
| `source` | 是 | `backend` 或 `esp32`（管理脚本不作为业务 source） |
| `type` | 是 | 9 种之一：`command` `command_ack` `command_result` `telemetry` `state` `event` `availability` `config` `automation` |
| `data` | 是 | 类型专属对象，严格字段见 [MESSAGE_SCHEMA.md](MESSAGE_SCHEMA.md)；未知字段拒绝（`additionalProperties=false`） |

- 消息类型与发布方向必须匹配 Topic 表（例如设备不能向 command 发消息；后端不能向 state 发消息）。入站适配器先校验 JSON、信封、type、data，再走业务。非法消息：不入库为业务记录，不触发 WS，写 WARN 日志（含 topic、长度、messageId 如有但**不记录敏感 payload 全文**）。如果 command 的 JSON 可解析出 `correlationId`/`messageId` 但 `data` 非法，可回 `command_ack accepted=false code=COMMAND_PARAMS_INVALID`（仅当能关联）；否则不回复。错误详情只放在消息专属的 `data.error`（`command_result`）或 `data.code`（`command_ack`）中；信封本身没有 top-level `error` 字段，额外顶层字段会被 `additionalProperties=false` 拒绝。
- 字段名大小写敏感（`ambient_light` 不是 `ambientLight`；`expiresAt` 不是 `expire_at`）。枚举区分大小写。时间戳都是整数而非字符串（仅 MQTT 信封内）。
- 禁止 JSON 数字中的 NaN/Infinity；温度等小数用 JSON number；布尔用 true/false。`null` 只有在 schema 明确允许时出现。

**完整字段级定义不在本文件重复**：以 [schemas/](schemas/) 下的 JSON Schema 为准（Draft 2020-12），示例见 [examples/](examples/)。[MESSAGE_SCHEMA.md](MESSAGE_SCHEMA.md) 是逐字段中文说明，不替代 schema。

## 4. 主题、方向、订阅与权限

完整矩阵见 [MQTT_TOPIC.md](MQTT_TOPIC.md)。摘要：

| 主题后缀（`smarthome/v1/devices/{deviceId}/…`） | 发布者 → 订阅者 | QoS | Retain | type |
| --- | --- | --- | --- | --- |
| `command` | 后端 → 设备 | 1 | 否 | `command` |
| `command/ack` | 设备 → 后端 | 1 | 否 | `command_ack` |
| `command/result` | 设备 → 后端 | 1 | 否 | `command_result` |
| `state` | 设备 → 后端 | 1 | **是** | `state` |
| `telemetry/environment` | 设备 → 后端 | 1 | 否 | `telemetry` |
| `event` | 设备 → 后端 | 1 | 否 | `event` |
| `availability` | 设备 → 后端（LWT 由 Broker 代发） | 1 | **是** | `availability` |
| `config` | 后端 → 设备 | 1 | **是** | `config` |
| `automation` | 后端 → 设备 | 1 | **是** | `automation` |

- **后端订阅**（精确通配符，不使用 `#`）：`smarthome/v1/devices/+/command/ack`、`.../+/command/result`、`.../+/state`、`.../+/telemetry/environment`、`.../+/event`、`.../+/availability`。对收到的 topic 做 deviceId 存在性/白名单校验；未知设备的非法消息记录并丢弃（不能自动建设备）。
- **设备订阅**：仅自己 deviceId 下的 `command`、`config`、`automation`，QoS1。`+`/`#` 订阅一律禁止。
- **ACL**（EMQX 5 规则，按 Username/ClientID 绑定）：
  - 设备 `device-esp32-main` 只可 publish `smarthome/v1/devices/esp32-main/command/ack`、`.../command/result`、`.../state`、`.../telemetry/environment`、`.../event`、`.../availability`；只可 subscribe `.../command`、`.../config`、`.../automation`；
  - 后端账号只可 publish `.../+/command`、`.../+/config`、`.../+/automation`，只可 subscribe 上行 6 类（见上）；
  - 每个设备独立凭据，不复用；生产使用 TLS + 用户名密码（可选客户端证书），不启用匿名；管理调试连接与后端分开。
  - 保留主题 `state`/`availability`/`config`/`automation` 的 retained 数据只在 broker 中按 ACL 可读；不使用保留消息存放大对象。
- Topic 段不能为空、不能含 `+`/`#`；deviceId 必须符合 `^[a-z0-9][a-z0-9-]{2,31}$`。消息 payload 中的 `deviceId` 不从 data 读取（由 topic 段得到），所以避免伪造跨设备。

## 5. 发布语义、重复与顺序

### 5.1 QoS1 重投/重复

- MQTT QoS1 是至少一次投递，Broker/客户端可能重投（DUP=1）或应用层重发相同 messageId。接收端必须按 messageId 幂等。
- **后端入站去重闸门**：对 `source=esp32` 的所有 6 种上行消息，业务处理事务一开始执行 `INSERT INTO iot_mqtt_message(message_id, …) VALUES (…) ON CONFLICT (message_id) DO NOTHING`；影响 0 行 = 重复 → 直接丢弃，不重复写表、不重复广播、不重复触发自动化。dedupe 行保留至少 30 天（超过重投窗口后可清理）。重复消息仍由 MQTT 客户端自动 PUBACK 给 Broker（否则会被无限重投）。
- **设备去重**：CommandManager 保留最近 N=32 个已处理 messageId 的缓存（含原 ACK/Result 内容）；重复到达仅重发缓存的 ACK/Result，不再执行。缓存按 ring/FIFO；重启清空。**同一 commandId 但新的 messageId** 按 correlationId 判断，已成功则幂等回相同终态；未过期且未成功按正常命令尝试（见 COMMAND_SPECIFICATION §6.4）。设备不无限期保存去重状态。
- **重复 ACK/Result**：后端重复消息先在 `iot_mqtt_message` 被丢弃；即使去重表失效/不同 messageId 的重复回执，也按命令终态不可变处理：不改终态、不重复日志；必要时写入 `iot_command_result.late=true` 做诊断。
- **QoS downgrade / DUP**：不因 DUP 标志改变业务语义；以 messageId 为准。

### 5.2 顺序

- 同一 TCP 连接、同一 topic 的 QoS1 消息按发布顺序投递（MQTT 规范保证单连接有序）。跨 topic（例如 result 与 state）**没有全局顺序保证**，业务必须容忍二者任意到达（result 写命令，state 写状态投影，互不覆盖）。
- 后端入站处理器对同一设备的回调串行处理（单消费者或按 deviceId 哈希的单线程队列）；不得让同一设备的多条 state 并发写库导致乱序覆盖。WS 事件在事务提交后发送；发送失败不影响事务。
- 后端重启/设备重连的保留消息可能先于实时消息到达，要依靠版本号（config/automation）与 `reportedAt`（state）判断新鲜度；state 的旧保留快照不得覆盖较新的实时快照，详见 [DEVICE_STATE.md](DEVICE_STATE.md)。

### 5.3 MQTT 5 Properties（可选）

| Property | 设置 | 说明 |
| --- | --- | --- |
| Content Type | `application/json` | 建议所有业务 publish 设置 |
| Payload Format Indicator | UTF-8（可选） | JSON 已是 UTF-8，不依赖 |
| Message Expiry Interval | 可选 | command 可设为 `max(1, ceil((expiresAt - now)/1000))` 秒；**仅辅助**。设备过期判定必须看 payload 的 `expiresAt`（防止设备时间/Broker 时钟差）。其它业务不依赖该属性 |
| Response Topic / Correlation Data | 不使用 | 业务关联用信封 correlationId；MQTT5 原生属性不承载业务状态 |

## 6. 离线、在线、心跳与时间

- **设备在线判定**（后端）：`availability.online=true` 且心跳未过期。初始 `UNKNOWN`；LWT/false → `OFFLINE`。另外后端每 ~5s 扫描，ONLINE 超过 `max(90_000ms, 3 × heartbeatIntervalMs)` 没有任何合法设备入站消息（含 heartbeat/telemetry/state/event/ack/result）则判 OFFLINE 并触发在途命令失败。默认 heartbeat 30s → 阈值 90s。设备离线/超时由后端做最终判定，不依赖客户端。
- **心跳**：设备按 `heartbeatIntervalMs`（默认 30000，范围 5000–600000）发 `eventType="heartbeat"`（`uptimeMs`）。后端的 `lastSeenAt` 在任何有效入站时刷新，不必只靠 heartbeat；heartbeat 同时用于设备健康观测。
- **时间**：设备必须 SNTP 校时成功后才上线/处理 command/发遥测；`timestamp` 用 UTC Unix ms。后端会拒绝早于 2000-01-01 或比服务器快 >5 分钟的入站遥测/状态（其它类型同样做基本校验，见 §3）。设备时间失步时停止发布带时间的遥测并重试 SNTP（保持原有已应用配置/规则运行；不要用假时间继续发）。
- **设备 busy**：命令串行执行；同一时刻只执行一个命令，其余按收到顺序排队（有界）。执行过程中仍应尽快发 ACK/RESULT；超过时限由后端超时。若入站队列/命令队列满，可回 `command_ack accepted=false code=COMMAND_BUSY`；不得静默丢命令。

## 7. Retained 消息语义

| Topic | Retain 原因 | 覆盖/清空规则 |
| --- | --- | --- |
| `state` | 后端起服/重连立即看到设备最后完整状态 | 每次设备发完整快照覆盖。**retained state 不证明在线**；以 availability+lastSeen 为准 |
| `availability` | 后端起服立即读到最后 online/offline 标志 | online/offline 均 retained；LWT 覆盖为 offline。后端起服后结合 lastSeen 超时再判 offline |
| `config` | 设备离线时配置变更，重连即收到最新期望值 | 只发更高 configVersion 的完整 desired；删除设备/停用用业务 API，不通过 MQTT 空 payload 清 retained |
| `automation` | 重连即得到最新完整规则快照 | 空规则集是合法快照（rules=[]，version+1），用于“删除全部规则”；不以空 payload 清除主题 |

- `command`、`command/ack`、`command/result`、`telemetry/environment`、`event` **不得 Retain**（防止旧命令重放/旧事件误判）。设备重启后不读 retained command，因为它不订阅旧会话；Broker 也不会给非 Retain 主题存历史。
- 订阅者处理 retained 消息与实时消息无区别（broker 会设置 retain 标志，但业务不依赖该标志）。已建立订阅的连接，后续新的 retained 发布通常作为普通实时消息投递。`config`/`automation` 按版本幂等，`state` 按 reportedAt 新鲜度，`availability` 按去重。

## 8. 限流与背压（初值，Phase 2 实测调整）

| 来源 | 典型频率 | 规则 |
| --- | --- | --- |
| telemetry | 默认每 5s 1 条（可配 2s–3600s） | 设备每周期至多一条，无法连 Broker 时**不补发历史**；恢复后仅发新数据/state |
| heartbeat | 默认每 30s（可配 5s–600s） | 不累积；离线时停发 |
| state | 变化时立即 + 重连/启动补发 | 需要节流时合并为最新快照（不得丢弃最终状态）；快速连续变化可 50–100ms 去抖后发一份最终快照，Phase 2 可调 |
| event | 启动/关键事件/按键/自动化执行/sensor_fault | 同类型事件不得刷屏：sensor_fault 每 metric 至少 30s 一条（状态变化时立即一次）；automation_executed 每条规则每次边沿一条 |
| 入站队列 | 设备建议 8 条/每 4KB 池 | 满时防止阻塞 NetworkTask；command 优先；满则丢弃并可回 COMMAND_BUSY |

- 后端对单设备入站处理有界线程池/单消费者；不得在 MQTT 网络回调里做 DB 长事务（回调只投递到队列/处理器）。
- 设备出站队列建议 16 条；QoS1 PUBACK 未确认的报文由客户端维护 inflight 窗口，命令 ACK/Result 优先于遥测；遥测在拥塞时可丢最新周期（不补发）。

## 9. 安全、日志与可观测性

- 生产：TLS 8883 + CA 校验；非匿名账号 + ACL；管理员凭据（后端到 DB/EMQX）由环境变量/密钥管理提供，不入 Git。
- 访问日志/错误日志：记录时间、topic、messageId、type、处理结果/错误码、耗时；**不记录**密码/token/完整 payload（device 数据可按需 debug 级别、脱敏）。
- 指标建议（Phase 2/7 验证）：入站消息总数/按 type/错误数、重复丢弃数、MQTT 重连次数、puback 超时、处理时延、outbox 失败、在线设备数。
- 协议版本变更：任何 topic 后缀/字段/枚举/状态机语义变化先更新本目录设计与 JSON Schema，再改代码；旧字段至少在一个大版本内兼容或明确拒绝并记录。

## 10. v1.0 明确不支持

- 多租户、设备动态配网、共享订阅、消息跨设备广播（由后端逻辑实现，不靠 MQTT 通配）；
- MQTT QoS2、离线命令队列、命令自动重发（重试=新 commandId，由用户/自动化显式触发）；
- 将 MQTT 原生 Request/Response 作为业务协议、保留历史 MQTT 流；
- 通过 MQTT 传输文件/OTA/日志大块内容。
