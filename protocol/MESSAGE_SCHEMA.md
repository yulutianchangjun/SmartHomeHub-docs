# 统一消息 Schema（V1.0）

> 相关：[MQTT_PROTOCOL.md](MQTT_PROTOCOL.md) · [MQTT_TOPIC.md](MQTT_TOPIC.md) · [COMMAND_SPECIFICATION.md](COMMAND_SPECIFICATION.md) · [DEVICE_STATE.md](DEVICE_STATE.md) · [AUTOMATION_PROTOCOL.md](AUTOMATION_PROTOCOL.md) · [ERROR_CODES.md](ERROR_CODES.md)
> 机器可读定义：`protocol/schemas/*.schema.json`（**Draft 2020-12**）；合法样例：`protocol/examples/*.json`

本文件解释字段含义和约束；如果本文件与 JSON Schema 出现偏差，以 JSON Schema 为准并立即修正本文件。Schema 中跨文件 `$ref`（如 `envelope.schema.json#/$defs/errorCode`）要求校验器能按同目录文件解析；编译时建议把所有 schema 注册为同一个 registry。

## 1. 校验总则

1. 任何 MQTT payload 都是且仅是**一个 JSON 对象**（UTF-8，≤4096 字节）；不接受 JSON 数组/数字作为根、BOM、注释、尾部逗号或 NaN/Infinity。
2. **严格模式**：每一层 `additionalProperties=false`（schema 未写 false 的 `params` 占位由具体子定义约束，必须按下表组合校验）。未知字段→拒绝该消息，不“尽量读取”。未知 `type`/未知 `schemaVersion`→拒绝并记录；command 可关联时可回 NACK。
3. 枚举大小写敏感；所有必填字段必须存在且非 null（除非明确 `null` 允许）；数值必须满足范围，时间/ID 需匹配 pattern。
4. 一次只允许一种 `type`；`type` 必须与 Topic 匹配（见 [MQTT_TOPIC.md §2](MQTT_TOPIC.md#2-topic-总表9-个有效主题)）；`source` 方向见各类型。
5. 语义校验在 schema 之后：例如 `command.correlationId` 必须等于后端已记录的 commandId；`command_result.state` 必须是同 component 对应形态且与 action 结果一致；`config_applied.correlationId` 必须等于收到的 config 信封 messageId。
6. 入站校验顺序：长度→UTF-8/JSON→具体类型 schema（内含 envelope）→topic/type 匹配→时间戳合理性→messageId 去重闸门→业务校验/投影。时间戳合理性：`timestamp >= 946684800000`（2000-01-01Z），且不超前服务器时间 5 分钟（设备时间尚未同步时先不发）。

## 2. 统一信封（envelope.schema.json）

```json
{
  "schemaVersion": "1.0",
  "messageId": "5e1e5d6e-3f1b-4d19-a50f-a6ab4f6c8d10",
  "correlationId": "7d1f0d4d-9782-4dd1-983f-7e55a9c8e6aa",
  "timestamp": 1797840000000,
  "source": "backend",
  "type": "command",
  "data": {}
}
```

| 字段 | 必填 | 类型 | Schema 约束 | 说明 |
| --- | --- | --- | --- | --- |
| `schemaVersion` | 是 | string | `const "1.0"` | 消息结构版本；不兼容变更升主版本，不原地修改 |
| `messageId` | 是 | string | `^[A-Za-z0-9._:-]{8,64}$` | 每条 MQTT 消息唯一，由发送端生成。后端用 UUIDv4；设备可用 bootNonce+序号。重投/重发保持同 ID，用于去重 |
| `correlationId` | 按类型 | string | 同 messageId pattern | command / command_ack / command_result：等于 commandId。config_applied / automation_applied：等于所确认的 config / automation 信封 messageId。其它类型可省略（建议不带）；**它不等于 messageId** |
| `timestamp` | 是 | integer | 毫秒 epoch，≥946684800000 | 发送时 UTC Unix 毫秒；后端做合理性检查。遥测用作 recordedAt（UTC 毫秒）；不是接收时间 |
| `source` | 是 | string | `backend` \| `esp32` | 消息来源。后端发布源必须 backend；设备上行源必须 esp32；不因 topic 推断而跳过校验 |
| `type` | 是 | string | `command` `command_ack` `command_result` `telemetry` `state` `event` `availability` `config` `automation` | 与 Topic 一一对应；各具体 schema 会收紧为 const |
| `data` | 是 | object | 各 type 专属，严格 | 见下文字段表 |

- **信封本身没有任何其它顶层字段**（没有 top-level `error`、`deviceId`、`qos` 等）；所有业务数据在 `data`。`deviceId` 从 Topic 段取，不放进 data。
- `epochMillis` 是整数毫秒，不是秒，也不是 ISO 字符串；REST/WS 用 ISO 字符串是另一层表示（见各 API 文档）。
- 错误对象 `payloadError`（`$defs/payloadError`）：`{ "code": "<ERROR_CODES>", "message": "≤256 字符的人类可读说明" }`，两字段均必填、无额外字段；`code` pattern `^[A-Z][A-Z0-9_]{2,63}$`，必须来自 [ERROR_CODES.md](ERROR_CODES.md)（稳定错误码，不解析 message 判断）。`message` 只作日志/展示，可能本地化或技术细节，**不得**用于程序分支。

## 3. 消息类型速查

| type | Schema 文件 | 方向（发布者→订阅者） | 严格 source / type const | 必须有 correlationId |
| --- | --- | --- | --- | --- |
| command | [command.schema.json](schemas/command.schema.json) | 后端→设备 | backend / command | 是（=commandId） |
| command_ack | [command_ack.schema.json](schemas/command_ack.schema.json) | 设备→后端 | esp32 / command_ack | 是（=commandId） |
| command_result | [command_result.schema.json](schemas/command_result.schema.json) | 设备→后端 | esp32 / command_result | 是（=commandId） |
| telemetry | [telemetry.schema.json](schemas/telemetry.schema.json) | 设备→后端 | esp32 / telemetry | 否（省略） |
| state | [state.schema.json](schemas/state.schema.json) | 设备→后端 | esp32 / state | 否（省略） |
| event | [event.schema.json](schemas/event.schema.json) | 设备→后端 | esp32 / event | config_applied、automation_applied 必须；其余省略 |
| availability | [availability.schema.json](schemas/availability.schema.json) | 设备→后端（或 Broker LWT） | esp32 / availability | 否（省略） |
| config | [config.schema.json](schemas/config.schema.json) | 后端→设备 | backend / config | 否（省略） |
| automation | [automation.schema.json](schemas/automation.schema.json) | 后端→设备 | backend / automation | 否（省略） |

## 4. 逐类型字段

### 4.1 `command`（后端 → 设备）

`data` 必填字段：`component`、`action`、`params`、`expiresAt`；无其它字段。

| 字段 | 类型/约束 | 说明 |
| --- | --- | --- |
| `component` | enum `fan`、`ambient_light`、`buzzer`、`display`、`device` | 目标组件；`device` 只用于模式 |
| `action` | enum `setPower`、`setBrightness`、`setColor`、`setMode` | 允许组合见 [COMMAND_SPECIFICATION.md §2](COMMAND_SPECIFICATION.md#2-命令清单)（JSON Schema 为子集，后端只发白名单组合） |
| `params` | object，`required:["value"]`，无额外字段 | 所有命令均使用 `{ "value": ... }`；取值见下 |
| `expiresAt` | integer epoch ms ≥946684800000 | 绝对过期时刻（UTC ms）= createdAt + timeoutMs（1000–120000，默认 30000）。设备 `now > expiresAt` 不执行。由 schema 只做类型/下界约束 |

| action | value 类型 | 约束 | 适用 component |
| --- | --- | --- | --- |
| `setPower` | boolean | — | fan、ambient_light、buzzer、display |
| `setBrightness` | integer | 0–100（0=全灭，100=满亮度） | ambient_light |
| `setColor` | object `{r,g,b}` | 三项都是整数 0–255，无额外字段 | ambient_light |
| `setMode` | enum `automatic` \| `manual` | — | device（`component="device"`）；其它组合非法 |

允许的 7 条完整命令以 COMMAND_SPECIFICATION 清单为准；`buzzer.setPower` 是开/关（无频率/音量参数，硬件有源 2.4kHz 固定）；`display.setPower` 仅 OLED 显示逻辑开关（不是断电，OLED VCC 一直供电）；fan 仅 `setPower`（无 PWM 调速；不造假调速参数）。`ambient_light.setBrightness/setColor` 只改变对应字段，功率状态/其它字段保持；详见 DEVICE_STATE。

样例：`examples/command.fan.setPower.json` 等 7 份。

### 4.2 `command_ack`（设备 → 后端）

`data` 必填：`accepted`、`reason`；可选 `stage`、`code`。

| 字段 | 类型/约束 | 说明 |
| --- | --- | --- |
| `accepted` | boolean | 设备是否接受该命令（排队/开始处理）；`true` **不代表已执行成功** |
| `reason` | string(≤256) \| null | 必填键，可 null；人类可读补充。不用于判断错误类型 |
| `stage` | enum `received` \| `executing` | 可选；省略等价 `received`；`executing` 只是可选进度提示，不是终态 |
| `code` | errorCode 字符串 \| null（可缺省） | `accepted=false` 时**必须存在且非 null**；accepted=true 可省略或 null。来自 ERROR_CODES.md（如 COMMAND_EXPIRED、COMMAND_UNSUPPORTED、COMMAND_PARAMS_INVALID、COMMAND_BUSY） |

- 收到命令并完成合法性、过期、去重检查后发 ACK。`accepted=false` 是命令终态失败（后端转 FAILED，errorCode=code）；不再发 result。
- 样例：`examples/command_ack.accepted.json`、`examples/command_ack.rejected.json`。

### 4.3 `command_result`（设备 → 后端）

`data` 必填：`component`、`action`、`success`；可选 `state`、`error`（但下列条件使其在成功/失败时实际必填）。

| 字段 | 类型/约束 | 说明 |
| --- | --- | --- |
| `component` | enum 同 command（fan、ambient_light、buzzer、display、device） | 必须与 command 一致 |
| `action` | enum `setPower`、`setBrightness`、`setColor`、`setMode` | 必须与 command 一致 |
| `success` | boolean | true=执行成功；false=执行失败 |
| `state` | object 或 null；成功时**必须对象**且对应该 component 的完整状态：`fan→{power}`，`ambient_light→{power,brightness,color}`，`buzzer→{power}`，`display→{power}`，`device→{mode}` | **仅反馈该命令后的目标组件新状态**；不写 `iot_device_state`。失败时可为 null/省略 |
| `error` | `payloadError` 或 null；失败时**必须对象** `{code,message}` | 如 `COMMAND_EXECUTION_FAILED` / `COMMAND_INTERNAL_ERROR`。成功时可为 null/省略 |

- 成功后设备照常发完整 `state`（T4）；后端以 T4 为唯一状态权威。result 中 `state` 对 component 形状不符 → schema 拒绝。
- 样例：`examples/command_result.success.json`、`examples/command_result.failure.json`。

### 4.4 `telemetry`（设备 → 后端）

`data` 是对象：至少 1 个、最多 5 个 metric 键；键只能是下列 5 个；无额外字段。每个读数是一个 oneOf 分支，**valid=true 必须带 `value`**；**valid=false 不允许 `value`**（或允许 null？schema 不允许 value 字段）。

| metric 键 | `value` 类型 | 范围 | `unit` 常量 | 备注 |
| --- | --- | --- | --- | --- |
| `temperature` | number | -40 .. 85 | `celsius` | AHT20 温度 |
| `humidity` | number | 0 .. 100 | `percent` | AHT20 相对湿度 |
| `pressure` | number | 300 .. 1100 | `hPa` | BMP280 气压（以 hPa 上报） |
| `illuminance` | number | 0 .. 65535 | `lux` | BH1750 光照度（v1.0 数值范围上限 65535） |
| `presence` | boolean | true/false | `boolean` | LD2410C OUT 数字量，映射为布尔存在 |

- 有效读数：`{"value": 23.4, "unit": "celsius", "valid": true}`；无效读数：`{"unit": "celsius", "valid": false}`。**无效不能以 0 代替**，不能参与自动化或历史曲线（见 DATA_FLOW §4）。
- 同一样本可只带已成功读取的 metric（部分成功合法）；尚未尝试/尚未读取的 metric 是省略，不等同 valid=false。
- 信封 timestamp 是同一采样批次的 recordedAt；后端 receivedAt 另记。一个样本最多一个周期读数，不支持同 metric 数组。
- 样例：`examples/telemetry.json`、`examples/telemetry.invalid_reading.json`。

### 4.5 `state`（设备 → 后端）

`data` **必须包含全部 5 个成员**（缺少一个→schema 失败）；无额外字段。它是设备执行后的**输出锁存状态**，不是传感器回读（无风扇转速/电流等）。初始/安全默认与持久性见 [DEVICE_STATE.md](DEVICE_STATE.md)。

| 成员 | 字段 | 约束 |
| --- | --- | --- |
| `fan` | `power` | boolean；true=风扇开启（GPIO26 高，MOSFET 导通） |
| `ambient_light` | `power` boolean；`brightness` int 0–100；`color` `{r,g,b}` 整数各 0–255 | 三者都必须存在；输出由 power/brightness/color 共同派生（见 DEVICE_STATE） |
| `buzzer` | `power` boolean | true=蜂鸣器持续鸣响（有源 2.4kHz 固定）；v1.0 只支持开关 |
| `display` | `power` boolean | true=OLED 显示开启逻辑；false=清屏/关显示（不切断 VCC） |
| `mode` | enum `automatic` \| `manual` | 设备本地自动化评估模式；**不是**风扇模式 |

- 完整快照是唯一能更新后端 `iot_device_state` 的消息；设备在启动/重连/任何输出变化时发，不变化不刷周期 state。
- 样例：`examples/state.json`。

### 4.6 `event`（设备 → 后端）

所有 event 的 `data` 都有 `eventType`（判别器，常量）与 `severity`（enum `INFO`/`WARN`/`ERROR`）。不同 eventType 的字段通过 `oneOf` 选择，禁止混用字段。`config_applied` 与 `automation_applied` 的顶层 `correlationId` 必填（等于对应配置/自动化信封的 `messageId`）。

| eventType | 必填字段（除 eventType/severity） | 可选字段 | 说明 |
| --- | --- | --- | --- |
| `device_boot` | `bootId`（8–64，pattern `^[A-Za-z0-9._:-]{8,64}$`，每次启动新的 nonce）、`firmwareVersion`（1–32 字符） | — | 启动事件；之后应发 state/availability online |
| `heartbeat` | `uptimeMs`（integer ≥0） | — | 按 heartbeatIntervalMs 发；用于在线兜底和健康 |
| `button_pressed` | `button` enum `mode`、`up`、`down` | — | 本地按键事件（B1/B2/B3 功能见 GPIO_MAPPING；仅确认可用的按键） |
| `config_applied` | `configVersion`（int≥1）、`success`（bool） | `error`（payloadError\|null） | 顶层 correlationId=config 消息 messageId；success=false 时 error 必填（且 code 建议 CONFIG_APPLY_FAILED） |
| `automation_applied` | `automationVersion`（int≥0）、`success`（bool） | `error`（payloadError\|null） | correlationId=automation 消息 messageId；false 时 error 必填（AUTOMATION_APPLY_FAILED） |
| `automation_executed` | `ruleId`（小写 UUID 规范 pattern）、`ruleVersion`（int≥1）、`edge` enum `activated`\|`deactivated`、`success`（bool） | `error`（payloadError\|null） | 设备本地规则执行回报；success=false 时 error 必填（如 COMMAND_EXECUTION_FAILED/COMMAND_INTERNAL_ERROR） |
| `sensor_fault` | `metric` enum 5 个 metric | `code`（errorCode）、`message`（1..256 字符串） | 传感器读取失败/越界上报；需要限流（每 metric ≥30s 一条） |

- `severity` 是发送方给出的级别（正常启动/心跳为 INFO，降级为 WARN，错误为 ERROR）；后端不因 severity 自动改变业务状态，除 sensor_fault 用于诊断展示。上述 nullable 字段在 schema 中允许 `null` 或省略（除成功/失败条件的 error 必填）。
- 样例：`examples/event.*.json` 共 8 个（7 种 eventType，其中 config_applied/automation_applied 各 1 个）。

### 4.7 `availability`（设备 → 后端，含 LWT）

| 字段 | 必填 | 约束 | 说明 |
| --- | --- | --- | --- |
| `online` | 是 | boolean | true=设备已就绪；false=离线 |
| `reason` | 否 | enum `boot`、`reconnect`、`shutdown`、`lwt` | `online=true` 只能是 boot/reconnect；`online=false` 只能是 shutdown/lwt。首次开启用 boot，重连续期用 reconnect；正常关机 shutdown；Broker 代发 LWT 用 lwt |

- 信封 source=esp32、type=availability；Retain=true、QoS1、topic `…/availability`。LWT 的 messageId 每次 CONNECT 都不同（后端按 messageId 去重）。设备离线判定还结合 lastSeen 超时（见 DEVICE_STATE §6）。
- 样例：`examples/availability.online.json`、`examples/availability.lwt.json`。

### 4.8 `config`（后端 → 设备）

`data` 必填：`configVersion`、`telemetryIntervalMs`、`heartbeatIntervalMs`；无额外字段。

| 字段 | 约束 | 默认 | 说明 |
| --- | --- | --- | --- |
| `configVersion` | integer ≥1 | 1 | desired 配置版本，单调递增；设备应用到 NVS 后 appliedVersion 追平 |
| `telemetryIntervalMs` | integer 2000..3600000 | 5000 | 遥测采样间隔（毫秒），2s–1h |
| `heartbeatIntervalMs` | integer 5000..600000 | 30000 | 心跳间隔（毫秒），5s–10min |

- Retain/QoS1 后端→设备；设备只应用比当前 applied 更高的版本；重复/低版本不重写 NVS，只回 config_applied success=true 当前版本；应用失败回 success=false error.code=CONFIG_APPLY_FAILED 并保留旧配置。详见 DATA_FLOW §5。
- 样例：`examples/config.json`。
- v1.0 不通过 config 下发 Wi-Fi 密码、Broker 凭据、GPIO、规则等敏感/其它域；仅这两个运行参数和版本。

### 4.9 `automation`（后端 → 设备）

`data` 必填 `automationVersion`（integer ≥0）与 `rules`（array，maxItems 16；可为空 `[]`）。`rules` 仅包含 enabled 的 DEVICE 引擎规则，**不含 BACKEND 规则**；已按 priority 升序、ruleId 升序排序（后端保证，设备应接受并可按自身顺序评估）。快照顶层 description 明示：**priority 越大越后执行，从而覆盖冲突**。

每条 rule 必填：`ruleId`、`name`、`version`、`priority`、`trigger`、`condition`、`onTrue`；可选 `onFalse`、`cooldownMs`；无额外字段。

| 字段 | 约束 | 说明 |
| --- | --- | --- |
| `ruleId` | 小写 UUID 字符串（pattern 见 schema） | 规则业务 ID，与后端 iot_automation_rule.rule_id 一致 |
| `name` | string 1..80 | 仅展示/日志，不用于匹配 |
| `version` | integer ≥1 | 规则实体版本，变更递增；与自动化快照版本不同 |
| `priority` | integer 0..1000 | 值小先执行，大后执行覆盖；默认 100；同优先级按 ruleId 升序 |
| `trigger.metric` | enum 五个 metric | 仅该指标的有效读数驱动；presence 用布尔 |
| `condition.operator` | enum `gt` `gte` `lt` `lte` `eq` `ne` | 比较语义见 AUTOMATION_PROTOCOL |
| `condition.value` | number 或 boolean | 数值 metric→number（条件/迟滞语义），presence→boolean 且仅 eq/ne |
| `condition.hysteresis` | number 0..100000，可省略（默认 0） | 只对 gt/gte/lt/lte 数值条件生效；presence 规则禁止（只能省略或 false） |
| `onTrue` | array 1..8 个 action | condition 进入（activated 边沿）时按序执行 |
| `onFalse` | array 1..8 个 action，可省略 | 条件离开（deactivated 边沿）时执行；省略=离开不动作 |
| `cooldownMs` | integer 0..3600000，可省略（默认 0） | 一次边沿后冷却；冷却期间不触发边沿（保留状态，期满后下一有效样本重评），见 AUTOMATION_PROTOCOL |

`action` 对象必填 `component`、`action`、`params`；无额外字段；仅允许以下 component/action 组合（与 command 的 params 定义完全一致，均为 `{value:...}`）：

| component | 允许 action（params） |
| --- | --- |
| `fan` | `setPower`（boolean） |
| `ambient_light` | `setPower`（boolean）、`setBrightness`（0–100 int）、`setColor`（{r,g,b} 0..255 int） |
| `buzzer` | `setPower`（boolean） |
| `display` | `setPower`（boolean） |
| `device` | **不在自动化动作中**：规则不能切 mode（防止自我禁用/循环） |

- `rules` 最多 16 条（后端也强制 enabled DEVICE 规则 ≤16；超限 409 RULE_LIMIT_EXCEEDED）；snapshot 中不会出现 disabled 规则。删除一条规则=新快照中不包含它并递增 automationVersion。版本规则/边沿算法详见 [AUTOMATION_PROTOCOL.md](AUTOMATION_PROTOCOL.md)。
- 样例：`examples/automation.json`。

## 5. 示例索引（25 份，均通过对应 schema 验证）

| 文件 | 覆盖 |
| --- | --- |
| `examples/command.fan.setPower.json` | 风扇开（完整 command 信封） |
| `examples/command.ambient_light.setPower.json` | 灯开 |
| `examples/command.ambient_light.setBrightness.json` | 亮度 0–100 |
| `examples/command.ambient_light.setColor.json` | RGB 颜色 |
| `examples/command.buzzer.setPower.json` | 蜂鸣器开/关 |
| `examples/command.display.setPower.json` | OLED 开关 |
| `examples/command.device.setMode.json` | 自动/手动模式 |
| `examples/command_ack.accepted.json` | accepted=true |
| `examples/command_ack.rejected.json` | accepted=false + code（过期/不支持等） |
| `examples/command_result.success.json` | success=true + 目标状态 |
| `examples/command_result.failure.json` | success=false + error |
| `examples/state.json` | 完整五组件状态 |
| `examples/telemetry.json` | 有效温湿度/气压/光照/presence |
| `examples/telemetry.invalid_reading.json` | valid=false 无 value |
| `examples/config.json` | 配置快照 configVersion=1 |
| `examples/automation.json` | DEVICE 规则快照（含 onTrue/onFalse/cooldown） |
| `examples/availability.online.json` | online true |
| `examples/availability.lwt.json` | online false reason=lwt |
| `examples/event.device_boot.json` | 启动事件 |
| `examples/event.heartbeat.json` | 心跳 |
| `examples/event.button_pressed.json` | 按键 |
| `examples/event.config_applied.json` | 配置应用成功回报 |
| `examples/event.automation_applied.json` | 规则应用成功回报 |
| `examples/event.automation_executed.json` | 本地规则执行回报 |
| `examples/event.sensor_fault.json` | 传感器故障 |

> 示例只是合法形态之一（不覆盖所有分支；例如 command_ack rejected 的 code 也是示例值）。示例中的时间戳是固定的演示值；运行时必须满足各自时间窗口（尤其 command.expiresAt 不得过期）。验证任何示例 schema 时建议用支持 2020-12 的校验器循环验证全部 examples 与对应 schema。
