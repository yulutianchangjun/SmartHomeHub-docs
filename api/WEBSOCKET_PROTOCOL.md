# WebSocket 实时推送协议（V1.0）

> 状态：设计冻结（Phase 1）｜端点：`/ws/v1`｜传输：STOMP 1.2 over WebSocket｜相关：[REST_API.md](REST_API.md) · [ERROR_CODES.md](../protocol/ERROR_CODES.md) · [DEVICE_STATE.md](../protocol/DEVICE_STATE.md) · [COMMAND_SPECIFICATION.md](../protocol/COMMAND_SPECIFICATION.md) · [AUTOMATION_PROTOCOL.md](../protocol/AUTOMATION_PROTOCOL.md) · [DATA_FLOW.md](../architecture/DATA_FLOW.md)

WebSocket 是**提交后的实时通知**，不是可靠消息队列：不重放历史、不保证离线期间送达，也不替代 REST。客户端首次进入、重连、发现序号缺口或收到不支持的协议版本时，必须用 REST 重新拉取快照；收到推送后只更新对应的 UI 状态，不能把一条推送当成“最终真值”。

## 1. 连接与鉴权

| 项目 | 约定 |
| --- | --- |
| URL | 开发：`ws://<host>:8080/ws/v1`；生产：`wss://<host>/ws/v1`（TLS 终止后可走反向代理） |
| 传输 | 原生 WebSocket + STOMP 1.2；**不使用 SockJS**、不使用裸 JSON 帧、不使用 socket.io |
| CONNECT | 客户端必须在 STOMP `CONNECT` 帧携带 `Authorization:Bearer <JWT>`；token 来源与 REST 相同 |
| 身份 | 服务端校验签名、`exp`、用户存在且 `enabled=true`，设置 Principal；不使用 query string 里的 token（会进入代理日志） |
| 过期/停用 | token 到期的连接由服务端发送 STOMP `ERROR`（`code=AUTH_TOKEN_EXPIRED`）并关闭；用户被停用后关闭该用户已有会话；客户端重新登录 |
| 心跳 | 服务端建议 `heart-beat:10000,10000`（毫秒，STOMP 1.2 协商）；客户端应发送 EOL 心跳并检测服务端心跳 |
| 跨域 | 生产仅允许配置的前端 Origin；TLS 证书校验必须开启；开发配置可放宽但不进入生产部署 |
| 业务操作 | 客户端只允许 CONNECT / SUBSCRIBE / UNSUBSCRIBE / DISCONNECT / 心跳；**业务写操作一律走 REST**，客户端 `SEND` 被拒绝 |

`CONNECT` 示例（STOMP 帧换行用 `\n`，帧尾是 NUL 字节；下表为了可读省略 NUL）：

```text
CONNECT
accept-version:1.2
host:localhost
Authorization:Bearer eyJhbGciOiJIUzI1NiJ9.<payload>.<signature>
heart-beat:10000,10000

```

成功后服务端返回 `CONNECTED`（`version:1.2`、协商后的 `heart-beat`）。鉴权失败时服务端返回 `ERROR` 帧并关闭：STOMP header `code` 使用 ERROR_CODES 中的 `AUTH_TOKEN_MISSING`、`AUTH_TOKEN_INVALID`、`AUTH_TOKEN_EXPIRED`、`AUTH_ACCOUNT_DISABLED` 之一；header `message` 仅人类可读。**不得**在没有 `CONNECTED` 的情况下发送 SUBSCRIBE。

## 2. 订阅目的地

v1.0 只有一个订阅目的地：

```text
SUBSCRIBE
id:sub-0
destination:/topic/events
ack:auto
receipt:sub-1

```

- 所有已认证用户（USER 与 ADMIN）订阅权限相同，因为所有实时内容都在 REST 的登录可读范围内；不提供仅 ADMIN 的 WS 频道。
- SUBSCRIBE `id` 在本连接内唯一。可在同一连接使用多个不同的 `id` 订阅同一目的地，但客户端**不应**重复订阅（会收到重复广播；按 `eventId` 去重即可）。
- 仅允许精确目的地 `/topic/events`。其他目的地（如 `/topic/device.state`、`/user/queue/*`、`/app/*` 或旧文档中的 `telemetry.reading` 目的地）一律拒绝：STOMP `ERROR` 帧，`code=ENDPOINT_NOT_FOUND`（未知目的地）；已认证但越权场景用 `ACCESS_DENIED`。v1.0 没有按设备/事件类型的独立 destination；客户端在客户端侧按 `data.deviceId`/`type` 过滤。
- `ack:auto` 即可；v1.0 不提供手动 ACK、重投、持久订阅或队列。服务端 ERROR 后关闭该连接，客户端遵循 §5 重连。
- `receipt` 是 STOMP 可选回执：服务端返回 `RECEIPT receipt-id:sub-1` 后客户端才认为订阅已建立。订阅建立**之后**发起 REST 快照，才可保证快照不早于订阅时刻（快照与推送并发时仍按 §5 的幂等规则处理）。

## 3. 事件信封

每个 `MESSAGE` 帧：`content-type:application/json;charset=UTF-8`，`destination:/topic/events`，body 为 UTF-8 JSON。信封与 MQTT envelope 是不同层，不复用其字段名：

```json
{
  "eventId": "d6c45a2e-4ff3-4ae4-9bbb-0b2c4e6e9a01",
  "type": "device.state",
  "schemaVersion": "1.0",
  "epoch": "0c8d1fbe-7d9d-4bb3-88bd-5f6c9cc7c1a4",
  "sequence": 104,
  "occurredAt": "2026-12-21T15:00:03.123Z",
  "deviceId": "esp32-main",
  "data": {
    "deviceId": "esp32-main",
    "state": {"mode": "automatic"},
    "reportedAt": "2026-12-21T15:00:03.000Z",
    "receivedAt": "2026-12-21T15:00:03.110Z"
  }
}
```

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `eventId` | string | 每次广播新生成的 UUID v4，用于客户端去重；不是 MQTT messageId，也不是业务实体 ID |
| `type` | string | 7 种之一，见 §4 |
| `schemaVersion` | string | `"1.0"`；主版本不同客户端应回退到 REST 轮询，不得猜测字段 |
| `epoch` | string | 当前后端 **WebSocket 广播进程**启动时生成的 UUID。进程重启后变化；用于避免跨重启把序号误当连续 |
| `sequence` | integer | 该广播进程内所有订阅者共享的单调递增广播序号，从 1 开始；同一事件发给每个订阅者的序号相同 |
| `occurredAt` | string | 后端生成该通知的服务器时间（UTC ISO-8601 毫秒）；设备采集时间在 `data.reportedAt` / `recordedAt` 等字段中，不混用 |
| `deviceId` | string | 所属设备，v1.0 恒为 `esp32-main` |
| `data` | object | 按 `type` 定义，见 §4 |

**序号语义**：`epoch` 不变时，每个连接成功收到的事件 `sequence` 应严格递增且连续（1,2,3,…）；若下一条 `sequence` 不是上一条 +1 或 `epoch` 改变，客户端标记数据可能不完整，调用 REST 重新拉取并重新建立基线。`sequence` 不是持久序号：后端重启从 1 重新开始、无补发；客户端**不得**把 seq 用于跨连接排序或业务幂等，只用于同一 epoch 期间的缺口检测。v1.0 后端按单实例部署；未来横向扩容需另行设计序列与粘性路由，不在本协议范围。

**去重与顺序**：

- 广播器以单线程有序队列发送（每一提交事件取序列号并入队），因此同一连接收到的消息按 `sequence` 升序。数据库提交与广播之间可能极短延迟，但业务真值以持久层为准。
- 客户端按 `eventId` 去重；按 `type` + 业务键（commandId/ruleId+edge/messageId 等）合并；`device.state` 比较 `reportedAt`，`telemetry.reading` 比较 `recordedAt`/`messageId`，旧数据不得覆盖新快照。`command.status` 到达可能比快照旧，最终以 `GET /commands/{id}` 为准。
- 广播在数据库事务 **AFTER_COMMIT** 后执行；发送失败只记日志，不回滚业务，也不重试同一条 WS 事件。收不到 ≠ 数据没写，见 §5 的补偿。
- 仅广播已经持久化成功或事务已提交的数据（`device.availability` 的可用性变更、`config.status` 的 PUT 见 §4.7）；未通过去重/校验、旧消息、回滚事务一律不广播。

## 4. 事件类型与 `data`

`data` 内的字段名与 REST DTO 相同；除特别说明外，时间均为 UTC ISO-8601 毫秒字符串。

### 4.1 `device.state`

`state` 投影成功提交后广播（包括 `reportedAt` 更新但 `state_json` 相同的可接受状态消息；旧 timestamp 被忽略时不广播）。`data` 固定四字段：

```json
{"deviceId":"esp32-main","state":{"mode":"automatic"},"reportedAt":"2026-12-21T15:00:03.000Z","receivedAt":"2026-12-21T15:00:03.110Z"}
```

`state` 为完整 `state_json`（不是增量，不是单组件 result.state）；`reportedAt` 为设备信封 timestamp，`receivedAt` 为后端提交/接收时间。客户端用 `state` 整份替换本地设备状态；不得由 `command.status.result.state` 拼出或覆盖该投影。

### 4.2 `device.availability`

仅当 `availability` 真正变化（UNKNOWN→ONLINE→OFFLINE 等，含 LWT 与 watchdog）并提交后广播；仅 `lastSeenAt` 变化或同一状态重复不广播。

```json
{
  "deviceId": "esp32-main", "availability": "ONLINE", "online": true,
  "lastSeenAt": "2026-12-21T15:00:05.000Z",
  "availabilityChangedAt": "2026-12-21T15:00:05.000Z",
  "offlineThresholdMs": 90000
}
```

字段与 `GET /devices/{id}/availability` 一致。`online` 是当时的实时计算结果；`offlineThresholdMs = max(90000, 3×heartbeatIntervalMs)`（desired 配置）。设备离线时后端同时使在途命令失败，并各自广播 `command.status`。

### 4.3 `command.status`

每次命令状态实际迁移并提交后广播（含创建时的 `CREATED` 至之后每次变化；无状态变化的重复 ACK/Result 不广播；迟到 result 只写 `late=true`，命令已终态时不再产生 `command.status`）。`data` 就是 REST **CommandDto**（[REST_API.md](REST_API.md) §3.4）的完整当前快照：`commandId,deviceId,component,action,params,status,source,requestedBy,automationRuleId,timeoutMs,expiresAt,createdAt,publishedAt,ackedAt,executingAt,finishedAt,errorCode,errorMessage,result`。

> `ERROR_CODES` §5 所述异步错误码在 `data.errorCode`；`data.status=TIMEOUT` 时 `errorCode=COMMAND_TIMEOUT`。一个 commandId 最终只会进入一个终态。

### 4.4 `telemetry.reading`

一条合法遥测消息持久化事务提交后，只携带本次 `valid=true` 的指标点广播；若整条消息没有任何有效点，**不广播**（仍留 `iot_telemetry` 的 `valid=false` 审计行）。数据：

```json
{
  "deviceId": "esp32-main",
  "messageId": "5a2b8e0c-2f47-4b0b-9a1f-5e2b9c6f2d11",
  "recordedAt": "2026-12-21T15:00:00.000Z",
  "receivedAt": "2026-12-21T15:00:00.120Z",
  "points": [
    {"metric": "temperature", "value": 26.4, "unit": "celsius"},
    {"metric": "presence", "value": true, "unit": "boolean"}
  ]
}
```

- `recordedAt` 是设备信封 timestamp（测量时刻），`receivedAt` 是后端接收/提交时间；`messageId` 是入站 MQTT messageId。
- `points` 只含本次有效 metric（可部分有效）；`value` 规则：`presence` 为 boolean，其余为 number。不会出现 `valid=false` 点，也不会把无效值当 0 推送。`metrics` 的排序按 metric 字母序稳定输出。
- 一条遥测的多个有效点在**同一** WS 事件里；晚到的其余指标不在后续补同一 messageId 的事件（同 messageId 重复已被去重）。

### 4.5 `device.event`

合法事件消息（`type=event`）处理并提交后广播；`data` 为 REST `DeviceEventDto` 的完整字段：`eventId,deviceId,messageId,eventType,severity,occurredAt,receivedAt,data`。`data.data` 是该事件原始的 `event.data` 对象（含 `eventType`、`severity`、错误详情等）。

```json
{
  "eventId": "128",
  "deviceId": "esp32-main",
  "messageId": "487a2456-5c35-4b3b-bcbd-0ce2e6a35cde",
  "eventType": "config_applied",
  "severity": "INFO",
  "occurredAt": "2026-12-21T15:02:00.100Z",
  "receivedAt": "2026-12-21T15:02:00.160Z",
  "data": {"eventType": "config_applied", "severity": "INFO", "configVersion": 2, "success": true}
}
```

注意 `occurredAt` 是设备 envelope timestamp；信封顶层 `occurredAt` 是后端通知产生时间，两者不相同且不应互换。

### 4.6 `automation.log`

`iot_automation_log` 新行持久化并提交后广播（DEVICE 规则由设备 `automation_executed` 事件生成日志时、BACKEND 规则在评估产生边沿日志时都适用；成功与失败均广播）。`data` 是 REST `AutomationLogDto` 的完整字段：`logId,ruleId,ruleName,ruleVersion,engine,deviceId,edge,success,errorCode,triggeredAt,detail,createdAt`。

`detail` 为对象（含动作列表、每动作 commandId/error 等）；同一 `event_message_id` 的重复设备事件已被去重，不会重复广播同一日志。

### 4.7 `config.status`

配置状态变化成功提交后广播。`data` 为 ConfigDto 字段（[REST_API.md](REST_API.md) §3.3）**加上**变更元数据：

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `deviceId`、`configVersion`、`appliedVersion`、`telemetryIntervalMs`、`heartbeatIntervalMs`、`updatedAt` | 同 ConfigDto | 事件发生提交后的当前配置视图 |
| `cause` | string | `DESIRED_UPDATED`：PUT 实际变更并写入 outbox 后；`APPLIED`：设备 `config_applied success=true` 且 applied 推进；`APPLY_FAILED`：设备回报应用失败 |
| `errorCode` | string \| null | `APPLY_FAILED` 时为设备上报的 `error.code`（通常 `CONFIG_APPLY_FAILED`）；其他 null |
| `messageId` | string \| null | 该原因对应的 MQTT messageId：PUT 时为新 config 下行 messageId；APPLIED/FAILED 时为设备 `config_applied` 的 messageId |
| `reportedAt` | string \| null | 设备 `config_applied` 的 envelope timestamp；PUT 时为 null |
| `receivedAt` | string \| null | 后端处理该设备事件的接收时间；PUT 时为 null |

```json
{
  "deviceId":"esp32-main", "configVersion":2, "appliedVersion":1,
  "telemetryIntervalMs":10000, "heartbeatIntervalMs":30000,
  "updatedAt":"2026-12-21T15:01:02.000Z",
  "cause":"DESIRED_UPDATED", "errorCode":null,
  "messageId":"b0b0b6d4-4b5e-4c5e-8e20-af4f1e6e3c11",
  "reportedAt":null, "receivedAt":null
}
```

- `PUT /config` 实际变更（非 no-op）提交后广播 `cause=DESIRED_UPDATED`；no-op 200 不广播。
- 仅当设备 `config_applied` 合法入站使 `appliedVersion` 实际上推时广播 `cause=APPLIED`；旧/重复版本 success=true 回执不改变投影则不广播。应用失败（`success=false`）写入事件后广播 `cause=APPLY_FAILED`，此时 `appliedVersion` 保持旧值。
- 设备 `config_applied` 同时会产生 `device.event`；客户端可能同时收到 `config.status` 与 `device.event`，按各自业务键幂等处理，不规定两者相对顺序。`config.status` 不代替 `GET config` 的最终值。
- `automation_applied`/`automation_executed` 不产生本事件：前者通过 `device.event` 报告，后者通过 `automation.log`/`command.status` 观察；客户端需要规则 applied 版本时以 `GET /devices/{id}` 的 `automationAppliedVersion` 为准。

## 5. 重连、恢复与缺口处理

1. **断线检测**：STOMP 心跳连续两个周期没有收到服务端帧，或 TCP 断开，即视为断线。客户端停止把 UI 标记为实时。
2. **重连退避**：指数退避 `1 → 2 → 4 → 8 → 16 → 30s` 封顶，加随机 jitter（±20%）。网络成功但认证错误（`AUTH_TOKEN_EXPIRED` 等）不要盲目退避重试，先走 REST 登录或提示用户。
3. **重连后**：新连接重新 CONNECT（当前有效 token）→ SUBSCRIBE `/topic/events`（等 RECEIPT，如实现）→ 调 REST 重建快照。建议顺序：`GET /devices` → `GET /devices/{id}`（DeviceSummary/state/stateReceivedAt）→ `GET telemetry/latest` → `GET /commands?status=...`（活跃命令，及当前 UI 进行中的 commandId）→ `GET /automation/rules`、必要的历史/日志分页。之后才开始应用收到的 WS 增量。
4. **缺口**：同一连接内若 `seq` 不连续（或 `epoch` 变化），标记“数据可能滞后”，重新拉快照并把第一帧新 seq 设为基线。客户端不得依赖 WS 补齐丢失帧。
5. **幂等**：重试/重复事件必须可合并：状态按 `reportedAt`（旧丢弃）、遥测点按 `recordedAt`/`messageId`、命令按 `commandId` 的当前 `status`（终态不回退）、日志按 `logId`，未知 `type` 忽略。快照可能比刚收到的 WS 旧：采用快照前应先记下快照请求时间或比较事件里的时间/版本；若不确定则以最新一次 REST 读为准，并在下一次 WS 事件更新。
6. **不可重放**：服务端重启（`epoch` 改变）、离线窗口、事务回滚或广播丢弃的事件，都不会补发。REST 是恢复的唯一入口；告警/控制必须基于轮询或事件后的回读确认。
7. **容量保护**：客户端收到未知/超大帧按断开并重连处理（实现可限制单帧上限）；服务端发送失败只记日志断该连接，不影响业务事务或其他订阅者。

## 6. 与 REST 的职责边界

| 需求 | 使用 |
| --- | --- |
| 拿初始值/重连补偿/所有列表分页 | REST |
| 实时环境读数、状态、命令进度、配置应用结果 | WS（失败/丢失则 REST 回读） |
| 创建/修改命令、配置、规则、用户 | 仅 REST |
| 自动化规则变更（其他管理员） | v1.0 无 WS 通知；下一次 REST 读取或重连刷新（可后续加新 type，旧客户端应忽略未知 type） |
| 操作日志/用户管理 | REST（仅 ADMIN），不通过 WS 推送 |
| 音视频/原始高采样流 | v1.0 不提供；仅已校验的规范化遥测 |

## 7. 验收清单

- [ ] 无 token/伪 token/过期 token 的 CONNECT 被拒绝（STOMP ERROR + 关闭），且 query 带 token 不被接受。
- [ ] SUBSCRIBE `/topic/events` 成功；`/topic/device.state` 或任何非白名单目的地失败且不收到业务消息。
- [ ] 同一事件广播的 `eventId`/`sequence` 所有订阅者一致；每一进程内 sequence 连续；重启后 `epoch` 改变且 seq 重新从 1 开始。
- [ ] 同一连接按序收到 7 类事件；`device.state` 旧 `reportedAt` 不覆盖客户端新快照；`telemetry.reading` 不含 invalid 点；`command.status` 含 `data.errorCode`。
- [ ] 回滚事务、被去重消息、旧状态消息不产生广播；广播失败不回滚业务。
- [ ] 断线重连后按 §5 拉取 REST 快照，重复事件不造成重复计数/重复命令；`seq` 缺口能触发补偿。
- [ ] `config.status` 的三种 cause 与 no-op、旧版本不广播规则符合 §4.7；`automation.log` 对 enabled/-失败与设备侧日志均能广播。

## 8. 修订记录

| 日期 | 版本 | 变更 |
| --- | --- | --- |
| 2026-12-21 | 1.0-draft | 初版：STOMP over WebSocket `/ws/v1`、单目的地 `/topic/events`、epoch+sequence、7 类事件与重连语义 |
