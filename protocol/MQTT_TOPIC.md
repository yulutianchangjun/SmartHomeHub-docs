# MQTT Topic 设计（V1.0）

> 相关：[MQTT_PROTOCOL.md](MQTT_PROTOCOL.md) · [MESSAGE_SCHEMA.md](MESSAGE_SCHEMA.md) · [schemas/](schemas/)

## 1. 命名规则

```
smarthome / v1 / devices / {deviceId} / <suffix>
```

| 段 | 规则 |
| --- | --- |
| `smarthome` | 产品命名空间（全部小写） |
| `v1` | 协议大版本；不兼容变更时新增版本前缀，不原地改义 |
| `devices` | 资源集合，固定复数 |
| `{deviceId}` | 设备唯一 ID，规则 `^[a-z0-9][a-z0-9-]{2,31}$`；本机为 `esp32-main`；不得含 `/`、`+`、`#`、空格 |
| `<suffix>` | 见下表；全部小写（`telemetry/environment` 为两段） |

- Topic 大小写敏感，不使用通配符作为发布主题，不保留 `$SYS` 等系统主题。
- 不使用单数/复数混用；不使用 `state/fan`、`state/ambient_light`（任务书建议的细化子主题 **v1.0 保留但不用**，见 ADR-01）。
- 不使用 `telemetry` 单独主题；v1.0 唯一遥测主题是 `telemetry/environment`。未来新增遥测域必须新增有文档的 `telemetry/{kind}` 主题并升级 schema，不把不同结构塞入已有主题。

## 2. Topic 总表（9 个有效主题）

`{deviceId}=esp32-main` 时，完整主题如下：

| # | Topic（完整示例） | 后缀模板 | 方向/发布者 → 订阅者 | QoS | Retain | 信封 `type` | 对应 Schema |
| --- | --- | --- | --- | --- | --- | --- | --- |
| T1 | `smarthome/v1/devices/esp32-main/command` | `…/{deviceId}/command` | 后端 → 设备 | 1 | 否 | `command` | [command.schema.json](schemas/command.schema.json) |
| T2 | `smarthome/v1/devices/esp32-main/command/ack` | `…/{deviceId}/command/ack` | 设备 → 后端 | 1 | 否 | `command_ack` | [command_ack.schema.json](schemas/command_ack.schema.json) |
| T3 | `smarthome/v1/devices/esp32-main/command/result` | `…/{deviceId}/command/result` | 设备 → 后端 | 1 | 否 | `command_result` | [command_result.schema.json](schemas/command_result.schema.json) |
| T4 | `smarthome/v1/devices/esp32-main/state` | `…/{deviceId}/state` | 设备 → 后端 | 1 | **是** | `state` | [state.schema.json](schemas/state.schema.json) |
| T5 | `smarthome/v1/devices/esp32-main/telemetry/environment` | `…/{deviceId}/telemetry/environment` | 设备 → 后端 | 1 | 否 | `telemetry` | [telemetry.schema.json](schemas/telemetry.schema.json) |
| T6 | `smarthome/v1/devices/esp32-main/event` | `…/{deviceId}/event` | 设备 → 后端 | 1 | 否 | `event` | [event.schema.json](schemas/event.schema.json) |
| T7 | `smarthome/v1/devices/esp32-main/availability` | `…/{deviceId}/availability` | 设备 → 后端；LWT 由 Broker 代发 | 1 | **是** | `availability` | [availability.schema.json](schemas/availability.schema.json) |
| T8 | `smarthome/v1/devices/esp32-main/config` | `…/{deviceId}/config` | 后端 → 设备 | 1 | **是** | `config` | [config.schema.json](schemas/config.schema.json) |
| T9 | `smarthome/v1/devices/esp32-main/automation` | `…/{deviceId}/automation` | 后端 → 设备 | 1 | **是** | `automation` | [automation.schema.json](schemas/automation.schema.json) |

> 表中 `…` 只用于文档简写，实际代码/配置必须使用完整前缀 `smarthome/v1/devices/{deviceId}`。信封统一来自 [envelope.schema.json](schemas/envelope.schema.json)。

## 3. 发布/订阅 ACL 矩阵

| 客户端身份 | publish 允许 | subscribe 允许 |
| --- | --- | --- |
| 设备 `device-esp32-main` | T2, T3, T4, T5, T6, T7（只限 `devices/esp32-main/...`） | T1, T8, T9（只限自己 deviceId） |
| 后端账号 `smarthome-backend` | T1, T8, T9（任意已登记 deviceId） | T2, T3, T4, T5, T6, T7 |
| 管理员/调试账号 | 仅 dev 环境单独授权，不参与业务 | 同后端可选；不在 v1.0 生产依赖中 |

- 设备绝不能 publish T1/T8/T9，也不能 subscribe 其他设备主题。后端绝不能向 T2–T7 发布业务消息（LWT 由 Broker 发布，不是后端）。
- EMQX ACL 用 `allow` 精确主题列表并最后 `deny all`；不使用 `#` 或跨设备 `+` 授权设备账号。后端订阅可使用下面精确通配的 6 条 filter（它们只匹配各自的 type）。

后端订阅 filters：

```
smarthome/v1/devices/+/command/ack
smarthome/v1/devices/+/command/result
smarthome/v1/devices/+/state
smarthome/v1/devices/+/telemetry/environment
smarthome/v1/devices/+/event
smarthome/v1/devices/+/availability
```

取得 `deviceId` 后必须校验其为系统中已登记设备；未知设备入站消息（即使 ACL 通过异常配置）丢弃并 WARN。不要动态为未知设备创建记录。

## 4. 各主题消息语义摘要

### T1 `…/command` —— 后端 → 设备（命令请求）

- payload type `command`；信封 `correlationId` 就是该命令的业务 `commandId`（`data` 内不重复放 commandId）。**后端每次创建命令生成新 commandId（UUID）与独立 messageId**。
- 非 Retain；收到 PUBACK 仅转 `PUBLISHED`，不代表设备已执行。完整字段/动作见 [COMMAND_SPECIFICATION.md](COMMAND_SPECIFICATION.md) 与 [command.schema.json](schemas/command.schema.json)。

### T2 `…/command/ack` —— 设备 → 后端（接收确认）

- `accepted=true` 表示设备接受/排队该命令（不代表执行成功）；`accepted=false` 必须带稳定 `code`。
- 只针对 command 的接收阶段；可带 `stage=received|executing`（默认 received）做进度信息。`correlationId` = commandId。
- 不重发/不 Retain；如处理前过期：`accepted=false, code="COMMAND_EXPIRED"`，不得执行。

### T3 `…/command/result` —— 设备 → 后端（执行结果）

- 终态反馈：`success=true` 必须带 `data.state`（该命令对应的新组件/模式状态）；`success=false` 必须带 `error:{code,message}`。
- **result.state 不写 iot_device_state**（ADR-02）；设备随后会发 retained T4 完整 state。
- `correlationId` = commandId。设备执行成功先发 result，再尽快发 state。至少报告一次成功 final result；失败也要报告。

### T4 `…/state` —— 设备 → 后端（完整状态快照）

- Retain；每次为**完整** 5 组件快照（fan、ambient_light、buzzer、display、mode）；缺失任一字段非法，不能只发变更部分。
- 设备在启动、重连、任一输出变化时发布。后端整份覆盖 `iot_device_state`；旧 reportedAt 不回退。字段见 [DEVICE_STATE.md](DEVICE_STATE.md) / [state.schema.json](schemas/state.schema.json)。
- 后端不以 `command_result.state` 更新它，也不凭保留的旧 state 判断在线。

### T5 `…/telemetry/environment` —— 设备 → 后端（环境遥测）

- 非 Retain；`data` 是 metric→reading 的 map（任意非空子集，最多 5 个 metric）。`temperature`/`humidity`/`pressure`/`illuminance` 为数值读数；`presence` 为 boolean。
- 有效读数必须带 `value`+`unit`+`valid:true`；无效仅 `{valid:false,unit}`（不得伪造 0）。单位/范围以 schema 为准（见 MESSAGE_SCHEMA）。
- 后端以信封 `timestamp` 为 `recordedAt`，写入 `iot_telemetry`（每 metric 一行），并驱动最新值/历史与后端规则；不补发离线期间历史。

### T6 `…/event` —— 设备 → 后端（设备事件）

- 非 Retain；`data.eventType` 为判别器：`device_boot`、`heartbeat`、`button_pressed`、`config_applied`、`automation_applied`、`automation_executed`、`sensor_fault`。每个子类型字段严格见 event.schema。
- `config_applied` / `automation_applied` 必带 `correlationId` = 对应的 config/automation 消息 `messageId`；用于更新 applied 版本（见 DATA_FLOW §5/§6）。
- 设备本地自动化执行回报 `automation_executed`（ruleId、ruleVersion、edge 等）；后端只记录日志，不回写状态。

### T7 `…/availability` —— 设备 → 后端（可用性）

- Retain；`data.online` bool。上线：`{online:true, reason:"boot"|"reconnect"}`；正常关机：`{online:false, reason:"shutdown"}`；Broker LWT：`{online:false, reason:"lwt"}`。`online:true` 时不得带 shutdown/lwt。
- 后端维护 `ONLINE/OFFLINE/UNKNOWN` + lastSeenAt；离线（LWT/显式/心跳超时）会把该设备未完成命令标 FAILED `COMMAND_DEVICE_OFFLINE`。详细状态机见 [DEVICE_STATE.md §6](DEVICE_STATE.md#6-在线可用性availability-模型)。

### T8 `…/config` —— 后端 → 设备（期望配置全量快照）

- Retain；`data.configVersion` 单调递增 + `telemetryIntervalMs` + `heartbeatIntervalMs`；后端在版本变化时发布新快照。设备只应用更高版本，回 T6 `config_applied`。应用失败不切换（保留旧版本）。详见 DATA_FLOW §5。

### T9 `…/automation` —— 后端 → 设备（本地规则全量快照）

- Retain；`data.automationVersion` 单调递增 + `rules[]`（enabled 的 DEVICE 引擎规则，按 priority 升序、ruleId 升序，≤16 条）。空数组是合法快照（清空规则）。设备只应用更高版本，回 T6 `automation_applied`；执行回报 `automation_executed`。详见 [AUTOMATION_PROTOCOL.md](AUTOMATION_PROTOCOL.md)。

## 5. Retain / 重连行为速查

| 情况 | 预期行为 |
| --- | --- |
| 后端启动，设备 retained state/availability 存在 | 收到 retained 两条；availability online 还须通过 lastSeen 心跳检查才最终 ONLINE；state 作为最后已知状态展示，不独立证明在线 |
| 设备重连（Clean Start） | 重订 command/config/automation；Broker 立即投递 retained config/automation（如有）；设备按序 SNTP→订阅→availability online→state→遥测 |
| 设备离线期间改配置 | 后端保存 desired 新版本并发布 retained T8；设备重连订阅后收到 → 应用 → 回 config_applied → applied 追赶 |
| 设备离线期间改规则 | 同上，retained T9 |
| 设备离线期间有人创建命令 | 后端直接 `409 DEVICE_OFFLINE`，不产生 MQTT 消息；没有离线命令队列 |
| 设备异常掉线 | LWT → availability offline（retained）；后端离线处理+在途命令失败+心跳兜底 |
| 后端想“清除” retained | v1.0 不支持空 payload 删 retained；以新版本空规则集替代（automation）或业务停用。设备注销需管理员显式流程+broker运维，不在协议中隐式清空 |
| 订阅者收到 `retain=true` 的实时发布 | 业务一视同仁，按 messageId 去重/版本/时间校验 |

## 6. 主题命名检查清单（实现的测试须覆盖）

- [ ] 发布用 topic 与 type 不匹配 → 入站拒绝并日志；不写业务表。
- [ ] `smarthome/v1/devices/ESP32-MAIN/state`（大写）不匹配规范 → 丢弃；deviceId 应全小写。
- [ ] `deviceId` 缺失、含 `+`/`#`/空格 → 非法。
- [ ] `telemetry`（无 `/environment`）、`state/fan`、`telemetry/air` 均不作为 v1 有效业务主题（未知 topic 忽略）。
- [ ] 设备账号尝试 publish `command` 被 ACL 拒绝；订阅其它设备被拒绝。
- [ ] Retain 位：T4/T7/T8/T9 为 true；T1/T2/T3/T5/T6 为 false。
- [ ] 设备 LWT 的 topic/QoS/Retain/payload 符合 T7；每次 CONNECT 的 LWT messageId 不同。
