# 命令规格与执行语义（V1.0）

> 相关：[command.schema.json](schemas/command.schema.json) · [command_ack.schema.json](schemas/command_ack.schema.json) · [command_result.schema.json](schemas/command_result.schema.json) · [MQTT_PROTOCOL.md](MQTT_PROTOCOL.md) · [DEVICE_STATE.md](DEVICE_STATE.md) · [ERROR_CODES.md](ERROR_CODES.md) · [REST_API.md](../api/REST_API.md)
> 硬件依据：[HARDWARE_COMPONENTS.md](../hardware/HARDWARE_COMPONENTS.md) · [GPIO_MAPPING.md](../hardware/GPIO_MAPPING.md)

## 1. 标识、来源与时间

| 名称 | 含义 | 生成 |
| --- | --- | --- |
| `commandId` | 命令业务 ID（UUID 小写），全生命周期不变 | 后端创建命令时生成 |
| `messageId` | 单条 MQTT 消息 ID，与 commandId 分离 | 每条 MQTT 消息由发送端新生成（command 信封的 messageId ≠ commandId）；设备回 ACK/Result 也各自新 messageId |
| `correlationId` | 把 ACK/Result 关联到命令的键；**command / command_ack / command_result 中都等于 commandId** | 后端设；设备原样回填 |

- `source` 是**命令来源**，枚举 `MOBILE`、`DESKTOP`、`AUTOMATION`、`SYSTEM`、`API`；它**不是** MQTT envelope 的 `source`（后者只有 backend/esp32）。普通用户经 REST 创建的命令 source 由请求声明的客户端来源决定（`MOBILE`/`DESKTOP`/`API`，默认 API；见 REST_API）；`AUTOMATION` 仅由自动化动作创建；`SYSTEM` 保留给初始化/内部运维动作，v1.0 不对外暴露。
- `requestedBy`：发起命令的用户 `user_id`（普通用户请求）；自动化为 null；`automationRuleId`：仅 `AUTOMATION` 来源非 null，其余为 null。保留来源字段用于审计。
- `timeoutMs`：从**创建时刻**起的超时，范围 1000–120000ms，默认 30000ms；**不可由设备/客户端延长**。`expiresAt = createdAt + timeoutMs`（UTC 毫秒）。
- 后端记录的所有状态时间（`created_at` / `published_at` / `acked_at` / `executing_at` / `finished_at`）使用**服务器时钟**；设备 result 的 `reportedAt` 是设备信封 timestamp，等于设备上报时刻，`receivedAt` 是后端收到时刻，两者分开保存。不能拿设备时钟写 command 生命周期时间。

## 2. 命令清单（V1.0 共 7 条）

所有命令的 MQTT `params` 形如 `{"value": ...}`（唯一字段）。`component.action` 组合必须以白名单为准；不在表中的组合一律 `COMMAND_UNSUPPORTED`（设备）/创建端拒绝（后端）。

| # | component | action | params.value | 硬件/执行语义 | 成功 result.state（仅目标组件） |
| --- | --- | --- | --- | --- | --- |
| 1 | `fan` | `setPower` | boolean | GPIO26 推挽输出：HIGH → R3 100Ω → AO3400A 栅极导通 → 风扇（+5V，低边开关）转；LOW → 停。R2 10kΩ 下拉。**无 PWM、无转速反馈**；不支持 setSpeed | `{"power": value}` |
| 2 | `ambient_light` | `setPower` | boolean | 设置灯的逻辑 power；输出引脚仅由 power/brightness/color 计算决定。不改变 brightness/color | `{"power":…, "brightness":…, "color":{r,g,b}}` |
| 3 | `ambient_light` | `setBrightness` | integer 0–100 | 只改 brightness；立即按公式重算。0=实际输出全灭，但 power 仍可保持 true；“power=true+brightness=0”合法 | 同上（完整灯状态） |
| 4 | `ambient_light` | `setColor` | `{r,g,b}` 各 integer 0–255 | 只改 color；立即重算。R/G/B 全 0 不改变 power | 同上 |
| 5 | `buzzer` | `setPower` | boolean | GPIO25 经 R1 1kΩ 驱动 S8050 低边 → 有源蜂鸣器（2.4kHz 固定）响/停。**无频率/音量/音调**；不支持 setTone/setVolume。true 会持续响直到 false/模式动作/重启 | `{"power": value}` |
| 6 | `display` | `setPower` | boolean | SSD1306 OLED **逻辑显示开关**（0xAE/0xAF 等）；VCC 始终供 3.3V，不能也不得尝试断开 VCC。true=允许本地渲染，false=关显示。**无远程内容/亮度/画面参数** | `{"power": value}` |
| 7 | `device` | `setMode` | `"automatic"` 或 `"manual"` | 设备本地自动化评估模式（不是风扇等硬件模式）。详见 §3 | `{"mode": value}` |

### 2.1 灯的实际输出公式与字段独立性

```
if (!ambient_light.power)  actual = (0,0,0)
else 实际通道 c ∈ {r,g,b}: actual_c = round(physical_color_c * brightness / 100)
```

- `round` 为常规四舍五入（实现建议用整数 `(channel * brightness + 50) / 100`，Phase 2 单测固定边界）。WS2812B 驱动写 RGB，单颗像素；v1.0 不做动画/多灯段/灯效。
- `setPower(false)` 只改 power=false，保留 brightness/color；`setPower(true)` 用已保存的 brightness/color 重新输出（若 brightness=0 则仍全灭，必须用 setBrightness 提亮）。
- `setBrightness(0)` 只改 brightness=0，power 保持原值（可能 true）；`setColor(...)` 只改颜色，不自动开灯。**三个灯命令之间除重算输出外没有隐式字段修改。**
- 设备端状态保存的是逻辑字段 power/brightness/color，不是实际通道读数；报告 `state.ambient_light` 是完整三字段，`command_result.state.ambient_light` 也是完整三字段（成功时）。
- 亮度 0/power=false 时硬件输出为黑；Web 不应据此推断 power=false，显示的 power 以 state 为准。

### 2.2 模式（device.setMode）语义

- `automatic`：设备按最近一次成功应用的 DEVICE 规则快照评估本地自动化。进入 automatic（包括重启默认、命令切换、按键切换）时清空并重建边沿状态，按**当前有效测量值**评估一次（成立的按进入边沿执行；不存在的读数不猜测）。
- `manual`：忽略本地自动化规则评估（不产生 activated/deactivated 动作）；**不撤销**已经执行的动作、不改变输出。切回 automatic 时按当时值重新评估，不补发错过的边沿。
- 两种模式下远程命令都允许（包括灯、风扇、蜂鸣器、显示、切回模式）。`manual` 只停 DEVICE 规则评估，不影响后端引擎规则（BACKEND 规则后端始终按 enabled 管理）。
- 规则/模式变化不会自动撤销已执行动作，除非规则的新边沿动作明确要求（v1.0 不含自动回滚语义）。

### 2.3 尚未提供/明确禁止的假想能力

不可发送：`fan.setSpeed` / PWM、`buzzer.setTone`、`display.setContent` / setText、灯效/动画/多区 setEffect、传感器采样 config 之外的能力、`device.reboot`/OTA/配网。Schema enum 会拒绝这些 action/component；后端也不会为它们建能力目录。硬件没有回读（风扇转速/电流、灯实际通道等），不得在文档/UI 声称可回读。

## 3. 命令生命周期状态机（后端权威）

`CommandStatus` 仅 7 个值：`CREATED`、`PUBLISHED`、`RECEIVED`、`EXECUTING`、`SUCCEEDED`、`FAILED`、`TIMEOUT`。终态：`SUCCEEDED`、`FAILED`、`TIMEOUT`。

```mermaid
stateDiagram-v2
  [*] --> CREATED: insert (HTTP 202 返回)
  CREATED --> PUBLISHED: MQTT PUBACK
  CREATED --> FAILED: publish 异常/未获 PUBACK 到发布期限 (COMMAND_PUBLISH_FAILED)
  CREATED --> FAILED: device offline event (COMMAND_DEVICE_OFFLINE)
  CREATED --> TIMEOUT: expiresAt 到且仍非终态
  PUBLISHED --> RECEIVED: command_ack accepted=true, stage 省略/received
  PUBLISHED --> EXECUTING: command_ack accepted=true, stage=executing（跳级，记 received/executing）
  PUBLISHED --> FAILED: command_ack accepted=false
  PUBLISHED --> SUCCEEDED: command_result success=true（ACK 丢失容忍）
  PUBLISHED --> FAILED: command_result success=false
  PUBLISHED --> FAILED: device offline event (COMMAND_DEVICE_OFFLINE)
  PUBLISHED --> TIMEOUT: expiresAt 到
  RECEIVED --> EXECUTING: ACK stage=executing（可选进度）
  RECEIVED --> SUCCEEDED: command_result success=true
  RECEIVED --> FAILED: command_result success=false
  RECEIVED --> FAILED: ACK accepted=false（迟到拒绝，仅非终态时）
  RECEIVED --> FAILED: device offline
  RECEIVED --> TIMEOUT: expiresAt 到且无 result
  EXECUTING --> SUCCEEDED: command_result success=true
  EXECUTING --> FAILED: command_result success=false
  EXECUTING --> FAILED: ACK accepted=false
  EXECUTING --> FAILED: device offline
  EXECUTING --> TIMEOUT: expiresAt 到且无 result
```

| 迁移/结果 | 触发 | 写入/动作 |
| --- | --- | --- |
| `* → CREATED` | REST CREATE（或自动化创建）通过校验并 INSERT | `status=CREATED`，`created_at=now`，`expires_at=created_at+timeout_ms`；发布后未确认前的第一个返回是 202 的命令 DTO |
| `CREATED → PUBLISHED` | MQTT QoS1 PUBACK 成功 | `published_at=now`；**不代表设备接受**；WS `command.status` |
| `CREATED → FAILED` | publish 抛异常/等 PUBACK 超过本地发布期限（建议 10s 且不超过 expiresAt） | `error_code=COMMAND_PUBLISH_FAILED`，`finished_at=now`；绝不假称已收到 |
| `PUBLISHED → RECEIVED` | 收到同 commandId 的 `command_ack.accepted=true`（默认 stage=received） | `acked_at=now`（ACK accepted 即表示设备已接收）；不另设 `received_at` 列；WS `command.status` |
| `PUBLISHED/RECEIVED → EXECUTING` | `command_ack.accepted=true, stage=executing`；也允许在 RECEIVED 后再收到 | `executing_at=now`；若此前无 acked_at 同时补 `acked_at=now`（阶段信息不是新业务事实，仅 trace） |
| `*非终 → SUCCEEDED` | 收到 command_result `success=true`（且 now ≤ expires_at） | `finished_at=now`，`error_code=null`；写 `iot_command_result` 一行 late=false；**不写 state 表**；result.state 仅存该行 reported_state |
| `*非终 → FAILED` | ack `accepted=false` | `finished_at=now`，`error_code=ack.code`，`error_message=ack.reason`（如有）；acked_at=now；无 result 行 |
| `*非终 → FAILED` | command_result `success=false` | `finished_at=now`，`error_code=error.code`，`error_message=error.message`；写 result 行 late=false |
| `*非终 → FAILED` | availability offline（含 watchdog 判离线） | `finished_at=now`，`error_code=COMMAND_DEVICE_OFFLINE`；不要伪造 result 行；迟到的真实 result 写 late=true |
| `*非终 → TIMEOUT` | 调度器发现 `expires_at <= now` | `finished_at=now`，`error_code=COMMAND_TIMEOUT`；此后 result 只写 late=true |
| 终态再收到任何回执 | 迟到/重复 | **状态不变**；ACK 忽略并日志；Result 写 `late=true`（若不同 messageId）或入站去重丢弃（同 messageId） |

### 3.1 “过期后回执”的确定性

- 调度器约每 1 秒扫描 `status IN nonterminal AND expires_at <= now()` 并转 TIMEOUT。
- 处理入站 ACK/Result 时同样检查 `now >= expires_at`：若非终态且已过期，先按 TIMEOUT 处理，再把该回执记为 late（不把 TIMEOUT 改成 SUCCEEDED/FAILED）；不能因调度器延迟几毫秒就让过期结果翻转成功。`now == expiresAt` 视为已过期。
- 设备端亦以自身 UTC `now >= expiresAt` 判定不执行/不接收（`COMMAND_EXPIRED`）。两个判断均基于各自时钟；设备时间已 SNTP 同步，后端为服务器时钟。若结果恰好在边界送达，可能后端 TIMEOUT 而设备已执行；以 `state` 快照展示真实输出，`result` 留痕 late=true 供诊断。此场景不属于“成功”，UI 应显示超时但可看最新状态。
- 设备收到已过期命令**不执行**，回 command_ack `accepted=false, code="COMMAND_EXPIRED"`。若此时后端已 TIMEOUT，该 ACK 忽略并不改终态；若仍非终态（例如时钟稍偏）按 ack 拒绝转 FAILED 且 code 为 COMMAND_EXPIRED。

### 3.2 完成一次成功命令的时间线（示例）

| 时间（ms 示意） | 事件 | DB 行为 |
| --- | --- | --- |
| t=0 | 用户 POST，INSERT | CREATED, createdAt=0, timeoutMs=30000, expiresAt=30000 |
| t=12 | Broker PUBACK | PUBLISHED, published_at=12 |
| t=60 | 设备 ACK accepted=true | RECEIVED, acked_at=60 |
| t=65 | 设备 ACK stage=executing（可选） | EXECUTING, executing_at=65 |
| t=80 | 设备 result success=true | SUCCEEDED, finished_at=80; result 行 reportedAt 设备timestamp；result.state 存 reported_state；不动 iot_device_state |
| t=82 | 设备 state 完整快照 | iot_device_state 整份替换；WS 推 device.state |
| t=83 | WS command.status | 客户端从 pending → success；最终以 GET command 为准 |

如果设备在 t=81 先发 state 后发 result 也合法（跨主题不保证顺序）；命令状态与状态投影互不阻塞。

## 4. 创建命令的校验（后端）

按顺序执行；任一失败不插入 command（无半条记录）：

1. 已认证（JWT 有效），角色允许控制设备（USER/ADMIN）；操作者取自 token，不信任请求 body 的 userId。
2. 请求体 schema：`component` 白名单、`action` 与 component 组合在 §2 白名单、`params` 严格符合（`{"value":...}`）、`timeoutMs` 1000–120000（可选，默认 30000），不携带 messageId/commandId/status/createdAt 等服务器字段。
3. 设备存在（404 `DEVICE_NOT_FOUND`）；`iot_device_capability` 中该 component/action 存在且 `enabled=true`（404 `CAPABILITY_NOT_FOUND` / 409 `CAPABILITY_DISABLED`）。
4. 设备 availability 必须为 `ONLINE` 且未过心跳（由 `DeviceCommandGuard` 判定）→ 否则 409 `DEVICE_OFFLINE`。UNKNOWN 等同不可用（DEVICE_OFFLINE，info 可用 detail 区分，不新增码）。**不创建离线命令**。
5. 生成 commandId（UUIDv4）、createdAt=now、expiresAt=createdAt+timeoutMs；在事务内 INSERT iot_command(status=CREATED) + 操作日志（如需）→ 提交。事务提交后，调用 MQTT 发布端口发 `…/command`（非 Retain，QoS1）。**若事务提交后发布抛出异常**：命令已是 CREATED，CommandService 捕获并转 FAILED `COMMAND_PUBLISH_FAILED` 并返回相应结果/可查询记录（HTTP 创建阶段首选返回 202 表示已创建但随后 WS 看失败；实现不得在插入前 publish）。
6. HTTP 响应为 202 Accepted + CommandDto（当前 status，可能是 CREATED 或已极快进入 PUBLISHED）。用 location 或 id 查询。
7. 后端创建的 `expiresAt` 若因排队/重试已 ≤ now 则不发布、直接失败，不创建或返回 conflict；v1.0 创建请求处理时间远小于最短 timeout(1s)，正常不会发生。

**自动创建**（BACKEND 规则/自动化）：source=AUTOMATION，requestedBy=null，automationRuleId 必填；同样校验在线/能力/参数；`timeoutMs` 使用默认 30000（v1.0 动作 schema 暂无 timeout 字段，后续变更须升 schema）。设备离线时创建失败，由自动化日志记录，不向设备发命令。

## 5. 设备端接收与执行流程（必须遵循）

1. **订阅/收到**：设备只在 SNTP 成功并订阅后收到 command；NetworkTask 解析原始 payload，确认 ≤4KB、JSON/schema 合法、type=`command`、source backend、`correlationId` 存在；不合法日志（可关联时 NACK）不执行。
2. **按 messageId 去重**：在最近 32 条缓存中查；命中→重发缓存 ACK/Result（同 messageId 的入站也会被后端去重），不再执行。还要检查 correlationId 是否已成功执行（不同 messageId 重试）：若曾成功且结果缓存仍在，直接重发同一 success/state；不重复驱动。
3. **校验**：component/action 白名单（CommandRegistry 能构造）、params 严格类型/范围、payload 中 component/action/params 与注册表一致；未知→ACK `accepted=false code=COMMAND_UNSUPPORTED`；参数非法→`COMMAND_PARAMS_INVALID`。
4. **过期**：`now >= expiresAt`→ACK `accepted=false code=COMMAND_EXPIRED`，不执行；如果时间尚未同步（设计上不会）禁止执行。
5. **排队**：进入有界 CommandTask 队列；若队列满/忙且无法接受→ACK `accepted=false code=COMMAND_BUSY`（不执行）。接受则发 ACK `accepted=true, reason:null|…, stage:received`（随后如发执行进度可发 stage executing）。
6. **执行**：串行调用命令对象的 `execute()` → Manager → Driver。命令执行失败（驱动返回失败）→ Result `success=false, error={code:"COMMAND_EXECUTION_FAILED", message:"…"}`；未预期异常同路径 `COMMAND_INTERNAL_ERROR`。成功→Manager 更新 StateManager（变更时置 dirty），读取该组件完整状态→Result `success=true, state:<该组件完整新状态>`。
7. **状态发布**：若状态发生变化，Result 之后尽快发完整 `…/state`（Retained，QoS1）快照。即使结果失败但部分状态? 执行器操作是原子的 per command；失败不改变状态（除驱动已部分动作无法回滚的硬件事实外）；若状态有变则发。成功不重复发 state 若值实际未变（如 setPower(false) 已 false：仍回成功 result.state 当前值，state 可不发因为无变化）。**state 变化/重连/启动必发**。
8. **设备不做持久命令队列**：重启清空去重缓存和命令队列；重启前未完成命令由后端超时/TIMEOUT 或 offline 失败；不得在重启后重放旧 command。
9. ACK/Result 发送失败：可随发送队列重试同一 messageId（QoS1 重投），设备内存保存；若命令过期就丢弃未发的 ACK/Result，不伪造成功；后端最终 TIMEOUT。

### 5.1 设备端 `stage=executing` 的语义

- 可选；发送 `accepted=true, stage="executing"` 仅提示进入执行。后端若非终态 → 写 executing_at（若有 RECEIVED 前序则保持）；**不代表执行成功**。
- 未发 executing 也可以直接从 RECEIVED → SUCCEEDED；后端不要求 ACK 有 executing 阶段。
- 一次 accepted=true 的 ACK 不一定带 `reason` 文本；`reason` 必填键可为 null。具体 JSON 示例见 schemas。

## 6. 幂等、重复、并发与冲突

### 6.1 幂等键

- 去重键：入站 `messageId`（后端 `iot_mqtt_message.message_id` 主键；设备内存 ring）。
- 业务关联：`correlationId` = `commandId`。同 commandId 的所有 ACK/Result 只影响同一命令；不同 commandId 即使参数相同也是两条独立命令，各自执行。
- 设备收到同 commandId 不同 messageId（同一命令的合法重发）：若已成功，返回缓存的成功 Result（同 result 内容可新 messageId）不重复执行；若未执行且未过期，继续执行；若已过期则 `COMMAND_EXPIRED`。
- 设备收到未知 commandId 的 ACK/Result：后端记录丢弃并 WARN（不建新命令）。

### 6.2 并发

- 设备 CommandTask 单线程顺序执行（FIFO）。一个设备同一时刻只一个命令执行；后续命令排队。执行很快（GPIO/LED/OLED），单命令应在毫秒~几十毫秒级完成。若某驱动阻塞，其他命令仍排队，超时由后端判。
- 后端创建并发：多请求可并发插入不同 commandId；MQTT 发布顺序按命令 service 的提交顺序/队列，不保证和 HTTP 到达顺序完全一致。同一用户重复点击应产生不同 commandId（前端可在请求未返回前禁用按钮，但不作为正确性保证）。
- 后端状态更新使用条件 UPDATE + 行锁，`WHERE status IN (...)` 更新 0 行说明已终态/并发落败→不改；数据库层面不会把终态覆盖回早期状态。
- 冲突：无“版本锁”在 command 上；设备串行决定最终顺序。后到命令的 state 会体现在 device.state 投影中。不存在因为旧 state 反而覆盖新命令的机制；以 reportedAt 防旧状态回退。

### 6.3 不自动重试

- 后端不对失败/超时命令自动再发（同 commandId 或新 commandId 都不自动）；重试由用户再次发起（生成新 commandId，重新在线/能力校验）或自动化下一次边沿触发（新 commandId）。
- MQTT 库自身的 QoS1 网络重传同 messageId 属于传输层（设备会去重），不是业务重试。
- 状态查询仍可在设备离线时展示最近一次状态（最后一次 state 快照），UI 必须标注当前离线。

## 7. 错误与状态映射速查

| 场景 | command.status | error_code | 来源 |
| --- | --- | --- | --- |
| 创建被拒（无设备/能力/离线/参数） | 不创建 | HTTP error code `DEVICE_NOT_FOUND` / `CAPABILITY_NOT_FOUND` / `CAPABILITY_DISABLED` / `DEVICE_OFFLINE` / `COMMAND_PARAMS_INVALID` | REST 4xx |
| MQTT publish 异常 / 无 PUBACK | FAILED | `COMMAND_PUBLISH_FAILED` | 后端 |
| Broker 收到但设备离线（availability/watchdog） | FAILED | `COMMAND_DEVICE_OFFLINE` | 后端 availability |
| 设备收到已过期 | FAILED（若未超时）/ TIMEOUT（若已超时；ACK 忽略） | `COMMAND_EXPIRED`（FAILED 时） | 设备 ACK |
| 设备不认识命令 | FAILED | `COMMAND_UNSUPPORTED` | 设备 ACK |
| 设备参数非法 | FAILED | `COMMAND_PARAMS_INVALID` | 设备 ACK |
| 设备队列满/忙 | FAILED | `COMMAND_BUSY` | 设备 ACK |
| 执行失败 | FAILED | `COMMAND_EXECUTION_FAILED` / `COMMAND_INTERNAL_ERROR` | 设备 Result.error |
| 超时未得到最终结果 | TIMEOUT | `COMMAND_TIMEOUT` | 后端调度器 |
| 已成功 | SUCCEEDED | null | 设备 Result.success=true |

完整错误定义、HTTP 映射与可用位置见 [ERROR_CODES.md](ERROR_CODES.md)。`reason/message` 仅人类可读，客户端按 `errorCode` 分支。

## 8. 验收/测试要点

- 正常：7 条命令每条端到端 `CREATED→…→SUCCEEDED`，result.state 正确，随后 state 完整快照更新；`PUBACK` 后仍为 PUBLISHED 而非 SUCCEEDED（直到设备 result）。
- 幂等：重发同 messageId 不重复执行；重复 ACK/Result 不改终态/不重复日志；设备重启后旧 command 不会重放；过期命令不执行且回 COMMAND_EXPIRED；重启前后同命令以 TIMEOUT/offline 结束。
- 负例：离线 409；参数越界 422；能力缺 404；publish 失败 FAILED；设备不回 result → TIMEOUT；after-timeout result → late=true 不变终态；ACK accepted=false → FAILED 带对应 code；Result 成功但 ACK 丢失也 SUCCEEDED。
- 顺序：ACK stage=executing 可选；result 先于 ack 也行；result 与 state 谁先到状态投影都正确。
- 灯具字段独立性：power、brightness、color 单独设置后的 state/result 字段互不误改；brightness=0 + power true 实际全灭；power=false 保留配置，重新 setPower(true) 恢复；公式边界见 TEST_PLAN。
