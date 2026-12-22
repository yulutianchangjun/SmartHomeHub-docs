# 设备状态模型与上报规范（V1.0）

> 相关：[state.schema.json](schemas/state.schema.json) · [result.schema.json](schemas/command_result.schema.json) · [MQTT_PROTOCOL.md](MQTT_PROTOCOL.md) · [COMMAND_SPECIFICATION.md](COMMAND_SPECIFICATION.md) · [AUTOMATION_PROTOCOL.md](AUTOMATION_PROTOCOL.md) · [HARDWARE_COMPONENTS.md](../hardware/HARDWARE_COMPONENTS.md)

## 1. 什么是权威“设备状态”

- 设备状态是 `esp32-main` **已经实际应用的当前输出与模式**，由设备固件生成并上报；它不是用户的愿望，不是目标态（desired），也不是最后一次命令 DTO。后端 `iot_device_state` 与 Web 展示的只是**最后一次有效 `state` 消息的投影**。
- 唯一的状态上报通道：topic `smarthome/v1/devices/esp32-main/state`，`type="state"`，`data` 为**完整快照**（5 个组件全部出现），见 `state.schema.json`。QoS 1、**Retain=true**，不是命令或 ACK 的替代品。
- `command_result.state` 是**命令成功时的单组件回执**，只能用于填命令记录（`reported_state`）与解释该次操作；**不得写入或覆盖 `iot_device_state`**。命令成功但随后 state 未到期间，投影仍是旧值；以 state 为准，界面可显示“执行成功，等待状态同步”。（架构 ADR-02）
- 传感器读数**不在**设备状态里：温湿度/气压/光照/人体存在只在 `telemetry/environment`；它们的最后值及历史在独立的 `latest_telemetry` / `iot_telemetry`。不要从状态读取传感器，也不要把传感器字段塞进 state。
- 状态里没有的东西 = 不声称支持：没有风扇转速/PWM、没有蜂鸣器频率/音量、没有 OLED 远程文本、没有 WS2812 动画/多灯段、没有读取实际灯色等。

## 2. 完整结构与约束

```json
{
  "schemaVersion": "1.0",
  "messageId": "6f0cda30-2a5e-4a80-9c07-5f2986a4e901",
  "timestamp": 1797900005000,
  "source": "esp32",
  "type": "state",
  "data": {
    "fan": { "power": false },
    "ambient_light": {
      "power": false,
      "brightness": 100,
      "color": { "r": 255, "g": 255, "b": 255 }
    },
    "buzzer": { "power": false },
    "display": { "power": true },
    "mode": "automatic"
  }
}
```

- 信封必填字段及校验见 [MESSAGE_SCHEMA.md](MESSAGE_SCHEMA.md)；状态消息无需 `correlationId`（省略），不携带顶层 error。
- 每一份 state 都必须包含 `fan`、`ambient_light`、`buzzer`、`display`、`mode` 全部 5 项；`ambient_light` 必须包含 `power`、`brightness`、`color{r,g,b}` 全部。任何字段缺失/多余/类型错即整条无效丢弃并 WARN，不能“只更新有的字段”。

| 字段 | 类型/枚举 | 语义与来源 | 默认/说明 |
| --- | --- | --- | --- |
| `fan.power` | boolean | GPIO26 输出锁存：true=HIGH（AO3400A 导通，风扇转）；false=LOW（停）。唯一风扇能力 | 启动/重启 `false`。无速度/转速反馈；state 是固件已知输出，不是测得的转速 |
| `ambient_light.power` | boolean | 灯的逻辑开关；与 brightness、color 共同决定输出，不代表三者之一 | 启动/重启 `false` |
| `ambient_light.brightness` | integer 0–100 | 逻辑亮度百分比（不是 PWM 占空比）；0–100 合法 | 默认 `100`；即使 power=false 也保留当前配置值 |
| `ambient_light.color` | `{r,g,b}` 各 integer 0–255 | 逻辑颜色（未乘 brightness）；单颗 WS2812B RGB | 默认 `(255,255,255)` |
| `buzzer.power` | boolean | GPIO25 输出锁存：true=HIGH→S8050 导通，有源蜂鸣器持续 2.4kHz；false=停 | 默认 `false`；无 duration/频率字段，连续响到关闭 |
| `display.power` | boolean | SSD1306 的**逻辑显示开关**：false=发送显示 off（睡眠/黑屏）但模块 VCC 仍 3.3V；true=显示本地 UI | 默认 `true`（上电显示，内容随后渲染）。不是电源开关，不可远程改内容 |
| `mode` | `"automatic"` / `"manual"` | 本地 DEVICE 自动化评估模式，不是风扇速度/模式；两种模式都允许远程命令 | 默认 `automatic`；不跨重启持久化 |

### 2.1 灯具派生输出（state 存逻辑值，不存实际通道）

```
actual_rgb = power ? ( round(r*brightness/100), round(g*brightness/100), round(b*brightness/100) ) : (0,0,0)
```

- state/result 保存 `power`、`brightness`、`color` 的逻辑值（无需上报 actual_rgb）。`power=true`、`brightness=0` 是合法状态，硬件实际全灭；UI 必须显示“开/亮度0”，不能擅自把 power 改成 false。
- 三条灯命令只改自己的字段；详细语义与边界见 COMMAND_SPECIFICATION §2.1。任何一条改动后设备按公式写 WS2812B。
- 这是单颗 WS2812B，三通道之外没有独立白光；`(255,255,255)` 是 RGB 合成，不是额外硬件通道。

### 2.2 什么是“状态发生变化”

状态变化指上述任一字段的值发生改变（含 mode 切换）。以下**不算**变化、不产生新 state：同值命令成功（如已 fan=false 再 setPower(false)）、仅 telemetry 到达、仅亮度重算后实际 RGB 相同（例如 brightness 已 0 再 setBrightness(0) 同值）、配置下载未影响状态字段。

成功命令即使未造成状态变化，仍须返回 `command_result success=true` 与当前该组件状态；只有状态真正改变时才需要紧跟 state 快照。

## 3. 重启默认状态与持久化边界

**不跨重启/断电恢复任何输出状态或 mode。** 设备初始化完成后（SNTP 成功并连上 MQTT 前）采用安全默认：

| 项目 | 默认值 |
| --- | --- |
| fan.power | false（GPIO26 LOW，AO3400A 截止） |
| ambient_light.power | false（上电全灭） |
| ambient_light.brightness | 100 |
| ambient_light.color | r=255,g=255,b=255 |
| buzzer.power | false（GPIO25 LOW，S8050 截止） |
| display.power | true（OLED 逻辑开，本地 UI 随后渲染） |
| mode | automatic |

- 持久化到 NVS 的只有：用户配置（`sensor_interval`、`telemetry_interval`、`heartbeat_interval`、阈值）、自动化规则快照（及版本）、必要配置元数据。**输出状态、mode、命令队列、messageId 去重环、待发结果不写入 NVS**（模块设计的“载入 NVS 状态”表述已按此修正：WS2812B 上电全灭，不载入旧输出）。
- 重启后：
  - 命令队列清空，重启前未完成命令不会重放；后端最终 TIMEOUT 或由 offline/TIMEOUT 结束。
  - 自动模式会以“进入 automatic”的规则重新评估当前有效测量：若规则条件在启动后新样本上成立，规则可把风扇等再次打开——这是规则输出，不是恢复旧状态。若当时无有效测量则保持默认，直到有效遥测到达。
  - 首份 state 为默认值（或其后的规则结果）；随后正常按变化上报。重启前的 state 在 broker 上被新 retained 快照替换。
- 如需“断电记忆”属需求变更，不在 V1.0 已确认范围；已列 [OPEN_QUESTIONS.md](../development/OPEN_QUESTIONS.md) 的补充问题 Q-14。

## 4. 何时发布、重发与排序

设备在以下时机发布完整 state（每次都是新 `messageId`；QoS1，Retain true）：

1. **启动/重连**：SNTP 同步成功后，完成 command/config/automation 订阅 → 发布 availability online → 发布当前完整 state（即使全部为默认值，必须发首帧）。
2. **本机状态改变**：任何命令成功导致某字段变化、按钮/本地 UI 动作改变状态、本地自动化动作改变状态时，在相应的 Result 之后立即发布更新后的完整快照（一个触发只发一份最终快照；若同一轮规则执行多个动作导致多个字段变化，可在全部应用后发一份，也可逐个发，均须是完整快照且反映当时实际值）。
3. **Retained 恢复**：broker 有 retained state 时，后端重订阅会收到最后状态；设备无需额外定时发 state。
4. 不单独为 state 设心跳定时器；在线心跳由 availability 负责（见 MQTT_PROTOCOL）。

**不发布的情形**：同值命令成功（除非需要重发以供恢复）、无效命令拒绝、命令失败且无任何状态改变、仅 telemetry。设备重连后必须重新发布 state，即使内存状态与断线前相同，以覆盖可能陈旧的 retained 值。

**顺序**：设备对同一 clientId 的 publish 串行入队，state/result/telemetry 的发布顺序由发送队列保证 FIFO；不同 topic 之间 broker/订阅端仍可能交错，后端不得假定 ACK 必在 result 前或 result 必在 state 前（见 COMMAND_SPECIFICATION §3）。state 与命令状态互不阻塞。

## 5. 后端状态投影规则（iot_device_state）

字段（与 DDL 对齐）：`device_id` PK、`state_json`(jsonb 完整 data)、`reported_at`(设备 timestamp, timestamptz)、`last_message_id`、`updated_at`(服务器收到时间)。

收到合法 state 消息（并通过 messageId 入站去重与信封时间校验）后：

1. 与 `iot_device_state.reported_at` 比较：`incoming.timestamp < reported_at` → **丢弃，不改投影**，写 WARN/审计（乱序或旧 retained）；`incoming.timestamp >= reported_at` → `INSERT ... ON CONFLICT (device_id) DO UPDATE SET state_json=EXCLUDED..., reported_at=..., last_message_id=... WHERE EXCLUDED.reported_at >= iot_device_state.reported_at`。同 timestamp 以最后收到的有效快照为准（同值重复不会改变数据）。
2. 当新旧 `state_json` **不相等**时，追加一行 `iot_device_state_history(device_id, state_json, reported_at, recorded_at)`；只有时间更新/重复相同则只更新 `iot_device_state` 或忽略，不写历史。历史用于状态变化时间线，**不是**每个心跳的副本。
3. 不写 `iot_command`、`iot_command_result`，也不改变 `iot_device.availability`；只更新状态投影/历史并广播 WebSocket `device.state`（见 WEBSOCKET_PROTOCOL）。
4. 离线只改 availability；保留最近一次 `state_json` 供展示，但 UI 显式标注离线与 `reportedAt`，不能把它当作此刻读数。

**首次无状态**：设备从未发 state 时，`iot_device_state` 无行、GET 可返回 `state=null`；不要用默认值伪装成设备已报告。设备连接后先收到 state 再显示在线快照。

设备断线重连后可能发同值 state；后端比较 timestamp（新 messageId、设备新 time）通常更新 reported_at 而不新增 history（state_json 相等）。

## 6. 状态改变入口（谁可以改 state）

| 入口 | 说明 | 是否产生 iot_command | 是否产生 state |
| --- | --- | --- | --- |
| 远程命令（APP/Web/自动化） | 经 MQTT command → CommandTask → Manager → Driver；成功才改变 | 是（每条 commandId） | 值变化则发 |
| 本地按钮 B1/B2/B3 | InputTask 去抖后直接调用同一服务/管理器（不是写 GPIO 旁路）；建议默认仅 Q-05，待确认 | 否（设备无 command 记录；仅可能产生 event） | 值变化则发 |
| 本地 DEVELOPMENT 规则动作 | AutomationEngine 在 automatic 下触发，调用同一 Manager 接口 | 否（设备本地规则；不产生后端 command 记录） | 值变化则发 |
| 后端 BACKEND 规则 | 后端创建 source=AUTOMATION 的 MQTT 命令 | 是 | 值变化则发 |
| 启动/重启 | 默认状态 | 否 | 启动首帧必发 |
| 恢复配置/规则 | 不改直接输出字段；规则改变后自动模式重评估可能触发动作 | 否（自动动作可能有后续命令若 BACKEND） | 规则动作改变时发 |

本地入口不写 `iot_command`；若需要审计，可发 `event`（如 `system_start`）或读 `iot_device_state_history`。后端不能凭本地进入 manual 等去猜测命令状态。

## 7. 本地按键与显示（建议默认，依据 Q-05 / Q-01 / Q-02）

以下行为是 [OPEN_QUESTIONS.md](../development/OPEN_QUESTIONS.md) 中的**建议默认**，用户确认前不应当作已确认需求；Phase 2 可按建议实现除 B3 以外部分。

- B1（GPIO32）短按（去抖 50ms）：切换 `device.mode`（automatic↔manual）。通过 Manager 改 mode → 重置/重建自动化边沿 → 立即评估或不评估（见 DEVICE_STATE/AUTOMATION_PROTOCOL）；值变化发 state。长短按/双击 v1.0 不定义（只响应短按）；切换 mode 本身不会撤销已执行输出。
- B2（GPIO33，BOM 名 UP）：在 **manual** 模式下，短按将 `ambient_light.brightness = min(100, brightness+10)`；若 `ambient_light.power=false` 则同时置 power=true（开灯以便看到效果）。automatic 模式下忽略。
- B3（BOM 名 DOWN，网络标号 D12=GPIO12）：按建议 manual 下 `brightness=max(0, brightness-10)`，power 不动（降到0仍 power=true）。**因 Q-01 原理图/原理图间冲突及 GPIO12 strapping 风险，硬件实测确认前不初始化、不把 B3 计入可执行验收**；文档只列为待确认候选。
- 按键事件驱动，不做阻塞轮询；按住自动重复不定义。按键动作与远程命令走同一状态管理器，因此在并发时按设备串行事件顺序生效。
- OLED（display.power=true）显示本地 UI（模式、网络、读数、状态、IP 等由 UI 设计）；`display.setPower(false)` 只发 SSD1306 显示开关命令，VCC 不断。本地显示内容不在协议消息中，远程不能下发文本。UI 的精确页面/排版不属于本协议 V1.0 的规范性要求。

## 8. 与 REST/WS/DB 的映射（约定）

- `GET /api/v1/devices/{deviceId}` 的 DeviceView 包含 `state`（完整 state data 对象或 null）、`stateReportedAt`、`online`、`lastSeenAt` 等（详见 REST_API）。`state` 来源是 `iot_device_state.state_json`，绝不是从 `iot_command_result` 拼出。
- WebSocket `device.state` 数据为 `{deviceId, state, reportedAt, receivedAt}`（详见 WEBSOCKET_PROTOCOL）；只在投影成功更新时广播；旧 timestamp 忽略的不广播。
- 数据库：`iot_device_state`（当前）、`iot_device_state_history`（变化历史）；`iot_command_result.reported_state` 单列单组件回执；`latest_telemetry`/`iot_telemetry` 独立。表结构见 DATABASE_DESIGN。
- 状态里的“电源/模式”为设备镜像状态；命令的 `SUCCEEDED` 是操作结果。两者可能一处新一处旧，界面分别显示，不可用命令结果把 state 强行覆盖。

## 9. 快速判定例

| 之前状态 | 操作（成功） | 结果 result.state | 新 state 差异 | 实际硬件 |
| --- | --- | --- | --- | --- |
| 默认 | `ambient_light.setColor {255,200,0}` | ambient_light `{power:false,brightness:100,color:{255,200,0}}` | color 改；power 仍 false | 灯全灭（power false） |
| 上 | `ambient_light.setPower true` | 同上，power=true | power 改 | 显示 (255,200,0) |
| 上 | `setBrightness 0` | power=true, brightness=0, color 同上 | brightness 改 | 灯全灭，状态仍开/亮度0 |
| 上 | `setPower false` | power=false, brightness=0, color 保留 | power 改 | 仍灭；以后 setPower true 仍亮度0，需调亮 |
| 任意 | `fan.setPower false` 且已 false | fan `{power:false}` | 无 | 不变；成功即可，不必发新 state |
| 任意 | `device.setMode manual` | `{mode:"manual"}` | mode 改；后续进入 manual 无本地规则动作 | 已开设备不因切模式自动关 |
| 任意 | 仅新 telemetry 到达 | 无 result | state 不变 | 测量值变，不重发 state |
