# 自动化规则协议 v1.0

| 项目 | 值 |
| --- | --- |
| 状态 | v1.0-draft（Phase 1 设计，未实现） |
| 适用 | ESP32 固件本地规则（`engine=DEVICE`）与后端规则（`engine=BACKEND`） |
| 线上 schema | [automation.schema.json](schemas/automation.schema.json)、[event.schema.json](schemas/event.schema.json) |
| 相关 | [COMMAND_SPECIFICATION.md](COMMAND_SPECIFICATION.md)、[DEVICE_STATE.md](DEVICE_STATE.md)、[ERROR_CODES.md](ERROR_CODES.md)、[REST_API.md](../api/REST_API.md) |

本文是自动化语义的权威定义：规则定义、版本、边沿、迟滞、冷却、优先级、两种引擎的职责和日志。任何实现/测试以本文为准。若与旧的设计草稿冲突，以本表和线上 JSON Schema 为准。

## 1. 范围与不变量

1. **只有遥测能触发规则**。v1.0 的 trigger 只有 `metric ∈ {temperature, humidity, illuminance, pressure, presence}`。**不支持** schedule/cron/时间触发、跨设备条件、多条件 AND/OR、多个触发 metric 的复合条件、持续时间（for duration）、滞后计数或脚本表达式。文档/界面不得暗示存在这些能力。
2. 一条规则 = 一个 metric + 一个条件 + 进入边沿动作（`onTrue`，必填 1..8 条）+ 可选退出边沿动作（`onFalse`，1..8 条）+ 可选冷却 `cooldownMs`。
3. 两种引擎共用同一份定义语义，但运行位置不同：
   - `DEVICE`：快照下发给 ESP32，由设备本地边沿引擎评估并调本地执行器；断网仍生效。
   - `BACKEND`：规则只存后端，遥测入站后由后端评估并创建普通命令；规则本身不下发给设备。
4. **不自动撤销**已经执行的动作。规则改为 disabled、被删除、模式切换或条件退出时，只有当对应边沿/新规则显式给出动作时才改输出；v1.0 没有“回滚上一条规则恢复原值”的机制。
5. 规则输出不是安全保证：没有强制联锁、去抖时间窗或故障安全认证。远程控制仍须遵守 [ERROR_CODES.md](ERROR_CODES.md) 的可用性/能力检查。
6. 单个设备、单个引擎最多 **16 条 enabled 规则**；`automationVersion` 快照最多含 16 条 `DEVICE` enabled 规则。后端校验失败返回 `RULE_LIMIT_EXCEEDED` (409) / `RULE_SCHEMA_INVALID` (422)。
7. 动作白名单为 6 个（不得新增调速/模式/延时动作）：
   `fan.setPower`、`ambient_light.setPower`、`ambient_light.setBrightness`、`ambient_light.setColor`、`buzzer.setPower`、`display.setPower`。
   动作 `params` 的取值/形状复用 [command.schema.json](schemas/command.schema.json) 的相同动作定义（亮度 0..100，RGB 各 0..255，开关为 bool）。
8. 时间：冷却只用经过毫秒，不依赖墙壁时钟。设备用上电后单调毫秒（不因 SNTP 校时跳变），后端用处理时刻（数据库 `now()`/应用时钟）。重启/规则重置后冷却计时清零。

## 2. 规则定义（与线上 schema 一一对应）

```json
{
  "ruleId": "a0000000-0000-4000-8000-000000000001",
  "name": "High temperature fan",
  "version": 2,
  "priority": 100,
  "trigger": { "metric": "temperature" },
  "condition": { "operator": "gt", "value": 30, "hysteresis": 1 },
  "onTrue": [
    { "component": "fan", "action": "setPower", "params": { "value": true } }
  ],
  "onFalse": [
    { "component": "fan", "action": "setPower", "params": { "value": false } }
  ],
  "cooldownMs": 5000
}
```

| 字段 | 规则 |
| --- | --- |
| `ruleId` | 后端生成的 UUID，满足 schema 的 v1–v5 小写正则；创建后不变；在设备端是运行时状态主键。 |
| `name` | 1..80 字符，非空（trim 后须非空）；允许重复，日志保存快照名。 |
| `version` | 从 1 开始；每次**实际改变**规则内容的成功更新（包括 enabled、priority、name 变化）单调 +1；见 §3。 |
| `priority` | 0..1000；同设备同引擎内排序用。越大越晚执行、越后覆盖冲突。 |
| `trigger.metric` | 上列 5 个之一，仅一个。 |
| `condition` | 见 §5.1。 |
| `onTrue` / `onFalse` | 按数组顺序逐条执行；不允许空数组（`onFalse` 可省略，等价于无退出动作）。重复动作允许，按顺序执行。 |
| `cooldownMs` | 可选，整数 0..3 600 000，缺省 0（无冷却）；见 §5.4。 |

> `enabled` 和 `description` 是 REST 规则资源的管理字段，不在线上快照 schema 中。快照永远只打包 enabled 的 DEVICE 规则，所以无需 `enabled`；`description` 不下发设备。删除是物理删除或逻辑效果等同：新快照不再包含该规则。

### 2.1 输入校验（REST 写入时同样适用）

返回 `RULE_SCHEMA_INVALID` (422)，`data.errors` 可列 `path/message`；以下任一情况均非法：

- 任何 schema 禁止的未知字段、缺少必填字段、类型错误、枚举外值、超出长度/范围/数组上限。
- `trigger.metric` 为 presence 时：`condition.value` 必须是 JSON boolean，`operator` 只能 `eq` 或 `ne`，且 **不得出现 `hysteresis` 属性**（schema 的 presence 分支）。
- 4 个数值 metric 时：`condition.value` 必须是 JSON number（不接受布尔/数字字符串），`operator` 可为 6 个之一。数值的 `eq/ne` 如果带 `hysteresis`，只能缺省或为 0；**非 0 ⇒ 非法**（数学上没有合理死区语义，不实现）。
- `hysteresis` 对 `gt/gte/lt/lte` 为 0..100000 可选；取 0 或省略等价。允许阈值移动后为任意有限实数，不做截断。
- 动作必须是白名单中的 (component, action) 组合且 `params` 完全符合 command schema。4 个数值 metric 的 trigger 不限制 action 的 component；是否可用仍受设备已 enabled 能力约束（设备本地快照下发前可由后端校验 `iot_device_capability`；被停用则拒写 `RULE_SCHEMA_INVALID`）。**前后端不得靠展示文字判断动作是否有效。**
- 一个 PUT/PATCH 不能改变 `engine`（创建后不可变）；尝试改 engine 是 `RULE_SCHEMA_INVALID`，不隐式迁移/重建。

`engine` 缺省（创建时）按 `DEVICE` 处理；合法值为 `DEVICE`/`BACKEND`。空 `onTrue`、`onTrue` 或 `onFalse` 超过 8 条、规则超过每设备每引擎 16 enabled 限制（创建/启用/更新导致）返回 `RULE_LIMIT_EXCEEDED`。

## 3. 版本、快照与可靠性

### 3.1 三种版本不要混淆

| 名称 | 位置 | 含义 |
| --- | --- | --- |
| 规则 `version` | 每条规则 | 该规则实体自身的乐观锁版本；DB `iot_automation_rule.version`。客户端 PUT/PATCH/DELETE 必须携带当前 version（见 REST_API）。 |
| `automationVersion` | 设备级期望版本 | 后端 `iot_device.automation_version`；**每设备**从 0 开始。任何**DEVICE** 规则的成功的实际变更（创建、更新任意内容/name/enabled/priority、删除）在同一事务 +1；BACKEND 规则增删改不影响它，读也不影响。 |
| `automationAppliedVersion` | 设备回报的已应用版本 | 后端 `iot_device.automation_applied_version`（文档中的 appliedVersion）；只在收到成功 `automation_applied` 且其 `automationVersion` 合法时更新为该报告值，且只增不减；`0 ≤ applied ≤ desired`。 |

`automationVersion` 是设备级快照的序号，不等于规则 `version`。一次 update 可能同时：rule.version +1、automationVersion +1。只改 BACKEND 规则时两者都不触发设备快照。无实际字段变化的 PATCH（no-op）返回 200 但不递增任何版本。失败的校验/冲突请求不消耗版本号。

### 3.2 快照内容

- 在所有 DEVICE 规则写事务提交时由后端重建：仅 `engine=DEVICE AND enabled=true`，按 `priority ASC, ruleId ASC`（ruleId 按小写十六进制字符串字典序）排序；`rules` 可为 `[]`。
- 线上信封见 [MESSAGE_SCHEMA.md](MESSAGE_SCHEMA.md) 的 `automation` 类型：`source=backend,type=automation`，`data={automationVersion, rules:[…]}`；`timestamp` 用统一当前毫秒；**新快照每次生成新的 messageId**；topic `smarthome/v1/devices/{deviceId}/automation`，QoS 1，retain=true。
- 快照中规则字段就是 §2 的线上定义，不含 enabled/description/createdAt。规则定义中的 onTrue/onFalse/params 是浅拷贝后序列化，禁止写入数据库 id/内部状态。
- `rules` 空数组是合法快照：表示该设备当前没有已启用本地规则；应用该版本会清空本地规则。

### 3.3 Outbox（发布可靠性）

设备离线、Broker 不可达或 PUBACK 失败**不能回滚**已经 commit 的规则/配置变更。v1.0 对这两类 retained 快照使用 `iot_mqtt_outbox`（DDL 见 [DATABASE_DESIGN.md](../database/DATABASE_DESIGN.md)）：

1. 规则写事务中：更新规则、递增 `automation_version`、生成完整 envelope 并以 `status=PENDING` 插入 outbox（`message_id` 唯一，与 envelope.messageId 相同，`topic=…/automation`, `retain=true`, `qos=1`）。同 topic 之前仍 PENDING 的行标记 `SUPERSEDED`，只保留最新待发快照。
2. 事务提交后，派发器（MQTT connected 时）发 PENDING 行并等待 PUBACK。成功 → `SENT` + `sent_at`；失败/超时 → `attempts+1`、记录 `last_error_code=AUTOMATION_PUBLISH_FAILED`（安全可检索；消息不丢失）、`next_attempt_at=now+min(60, 2^(attempts−1)) 秒`。
3. 派发器启动时、重连后、定时调度时扫描到期的 PENDING 重试；可以无限重试（退避封顶 60s）。同一时刻由单实例串行发送同 topic，避免多个版本乱序（即使乱序，设备端版本规则也保证不回退）。
4. `automation_applied` 到达只更新 applied 版本，**不回写/删除** outbox 成功记录；outbox 是出站尝试记录，不是已应用凭证。发布成功但设备尚未应用时界面仍是“同步中”（desired > applied）。
5. 命令（command）不走 outbox，仍按 [COMMAND_SPECIFICATION.md](COMMAND_SPECIFICATION.md) 的 CREATED→发布流程；不能把本表当作命令重试队列。

配置（config）使用同一 outbox 机制，其错误码为 `CONFIG_PUBLISH_FAILED`。REST 对规则/配置写操作在数据库提交成功后返回成功响应；broker 状态可另见 outbox/health（REST API 文档）。

### 3.4 设备的应用与回执

设备把 `automationAppliedVersion` 与规则集作为一个整体存在 NVS（校验成功才原子切换；boot 从 NVS 恢复，损坏/不存在视为 version 0、空规则集）。收到 `type=automation` 的合法 envelope（QoS1）时：

| 到达的 `data.automationVersion` | 行为 | 回报 `event automation_applied` |
| --- | --- | --- |
| `> applied` | 完整校验 schema/数量（≤16）/动作白名单 → 写入 NVS 候选 → 成功后替换内存快照与 applied；**重置全部规则运行时状态**并（仅 `mode=automatic` 时）立即评估当前有效读数。任一阶段失败：保留旧快照/旧 applied，不改运行时。 | `correlationId=` 该 automation 信封的 messageId；`data.automationVersion=` 收到的版本；成功 `success=true`；失败 `success=false,error.code=AUTOMATION_APPLY_FAILED,error.message`。 |
| `== applied` | 幂等重放：不重写 NVS、不重置边沿、不执行动作。 | `success=true`，`automationVersion=applied`，`correlationId=` 该重复信封 messageId。 |
| `< applied` | 过期/乱序：忽略内容，不写 NVS、不重置。 | `success=true`，`automationVersion=当前 applied`，`correlationId=` 该旧信封 messageId（不回退）。v1.0 **没有** VERSION_INVALID 码：旧版本永远不是业务失败。 |

- 成功/重复/过期回执的 `severity=INFO`；应用失败 `severity=ERROR`，`error` 必填；成功 `error` 省略或 null（schema 允许两者）。事件 messageId 由设备自己生成且唯一（bootNonce 序列，见 schema）。
- 只要 envelope 的 `type/automationVersion` 能被可靠解析就按上表回执；完全损坏/无法解析则丢弃并记录，不猜测版本。重复 messageId 的去重优先级见 [MQTT_PROTOCOL.md](MQTT_PROTOCOL.md)；被去重的消息不重复回执。
- `applied` 初始 0 是正常状态。注意：后端 `automation_version` 初始也为 0；因此**如果在首次下发快照前设备直接收到 automationVersion=0 的旧保留消息**，它等于 applied，按重复处理（不应用）。后端的每条新快照都必须严格 +1（首个 DEVICE 规则变更通常为 1）。
- 应用失败不更新 `automationAppliedVersion`，设备继续用旧的已应用规则集（或空）运行；应用失败不会暂停安全的手动控制。

## 4. 运行时结构与生命周期

每条（设备本地的）规则有运行时状态：

```text
RuntimeState { active: bool, lastTriggeredAt: monotonic_ms | null }
```

`active=false` 是初始/重建状态。后端规则对应 `iot_automation_runtime(rule_id PK, active bool, last_triggered_at TIMESTAMPTZ NULL, updated_at)`；后端规则写入成功时创建新 runtime（active=false, last NULL），任何规则更新（定义、enabled、priority、name）在该规则事务内重置 `active=false,last_triggered_at=NULL`；删除/禁用不评估该规则（runtime 可删，重新启用按新规则从 inactive 重建）。

**触发/重置事件表**

| 事件 | 边沿状态与冷却 | 是否立即评估 |
| --- | --- | --- |
| 上电恢复/首次 NVS 载入快照 | 全部 `active=false,lastTriggeredAt=null` | 等第一条有效读数（无读数就不评估） |
| 更高版本快照应用成功（§3.4） | 全部规则清空（active=false,lastTriggeredAt=null） | 若 `mode=automatic`，对每个快照规则用设备已知的各 metric 最新**有效**值按 §5 顺序立即评估一次；满足进入条件的会触发 onTrue（这是设计行为，不是重复，因新版本是全新的规则集） |
| `automatic → manual` | 停止评估；可保留状态但不用 | 否。切到 manual 不撤销已执行动作 |
| `manual → automatic`（同模式重复命令不算） | 全部 active=false,lastTriggeredAt=null，然后按当前有效缓存评估 | 是；只重建不补发历史边沿 |
| BACKEND 规则更新（成功） | 该规则 active=false,last_triggered_at=NULL | 等该设备之后第一条有效遥测（不拿历史遥测追溯评估） |
| 读取/收到 invalid、缺失 metric 的 telemetry | 不变 | 否 |
| cooldown 抑制一次边沿 | active 照常变到新状态，last 不变 | 等待下一个真实边沿 |

- 设备 `mode` 的默认与切换规则、命令处理见 [DEVICE_STATE.md](DEVICE_STATE.md)；`mode` 不是自动化规则树的一部分。设备每次上电为 automatic，不跨重启持久化。`manual` 时仍接受并应用更高 automationVersion 快照，但不评估直到 automatic 再进入。
- 自动模式进入后“用当前有效缓存立即评估”的“有效缓存”是 RAM 中最近一次有效读数：重启后通常还没有任何缓存，所以第一条有效遥测才评估；快照应用时可已有缓存（例如中途收到了更高版本）。
- 后端 `iot_automation_runtime` 是持久化状态，进程重启仍存在，所以正常情况下不会因重启失去 active 而重复 onTrue。若某条 runtime 行意外缺失，视为 `active=false,last=null`（与新建相同），下一条有效样本可触发进入，不做特殊“仅建基线”。

## 5. 评估算法（两种引擎共用）

### 5.1 条件谓词

- `enter(x) = compare(x, condition.operator, condition.value)`，数值比较或布尔 eq/ne。语义直接使用操作符（`gt` 严格大于、`gte` 大于等于、`lt`、`lte`、`eq`、`ne`）。
- **迟滞只影响已经 active 时的保持条件**：定义 `h = condition.hysteresis`（缺省 0）：
  - 对 `gt/gte`（数值）：`keep(x) = compare(x, operator, value − h)`
  - 对 `lt/lte`（数值）：`keep(x) = compare(x, operator, value + h)`
  - 对 `eq/ne` 或 presence（h 必为 0/无）：`keep(x) = enter(x)`
  
  `active == false` 时：`enter(x)==true ⇒ active:=true`，触发 `activated`；否则保持 inactive。
  `active == true` 时：`keep(x)==true ⇒ 保持 active`；否则 `active:=false`，触发 `deactivated`。
- 例子：`gt 30 h=2`：>30 进入；之后只要 >28 保持；x≤28 退出。`gte 30 h=2`：≥30 进入，≥28 保持，<28 退出。`lt 20 h=2`：<20 进入，<22 保持，≥22 退出。`lte 20 h=2`：≤20 进入，≤22 保持，>22 退出。没有迟滞（h=0）时保持条件等同进入条件，每跨阈值恰好产生一次边沿。
- presence 的例子：`eq true` 第一份有效 presence=true 就从 inactive 进入并执行 onTrue；presence=false 才 deactivated。没有时间去抖（按钮/传感器的去抖是另一层，不属于本引擎）。
- 数值必须是有效有限数字；`valid=true && value!=null` 才参与评估。`value=NaN`/null/bool 错型视为无效样本，不得转换成 0。
- 对于 `ne`，初始 inactive 时第一次 x≠value 就进入（语义就是“不等于条件成立”，不是下降沿/变化检测）。v1.0 不提供变化触发（on change）。 

### 5.2 一次样本的评估顺序

设备本地（`mode=automatic` 且该规则存在）或后端收到有效 telemetry（已落库/已去重之后）：

1. 对该 telemetry 中 `valid=true` 的每个 metric，取**该 metric**的全部候选规则（设备：快照里的 enabled DEVICE；后端：该设备 enabled BACKEND），按 `priority ASC, ruleId 字典序 ASC` 排序，逐个调用 §5.1。设备快照本身已按该顺序排列，但实现仍按此键确定；优先级高（数字大）的规则在数组后面，因此冲突时后写入覆盖先写入。
2. 对每条发生状态变化的规则，更新持久化 runtime（active）。每条边沿独立处理；一次 telemetry 可触发多条规则/多个 metric，不能因一条失败而回滚其他规则的状态。
3. 若边沿对应动作数组存在（activated→onTrue；deactivated→onFalse；后者缺失则无动作），先应用 §5.4 冷却判断，再按数组顺序执行/派发动作。edge 状态已更新是第一步事实，不依赖动作是否成功。
4. 动作结果记录（§6/§7）；产生可观察的 `automation_executed`（设备）或 `iot_automation_log`（后端）。

同一 telemetry 有多个 metric：按 telemetry payload 中的 metrics 顺序处理即可；跨 metric 的动作冲突依赖每个规则自己的 priority/ruleId 排序，不保证跨 metric 全局序列（无跨 metric 复合条件）。后端对同一设备的遥测处理必须串行化（避免两线程同时对同一 `iot_automation_runtime` 读-改-写），事务提交后评估；同时用 runtime 持久化避免进程内并发重复边沿。设备单任务循环 + 互斥即可。

### 5.3 状态持久化失败

- 后端评估的 runtime 更新与日志写入同一数据库事务，失败则不对外发命令（宁可不动作，不产生无记录的触发）；命令创建后到 MQTT 发布的可靠性仍按 command 规范。
- 设备 runtime 只在 RAM（重启/重置即 inactive），不写 NVS；NVS 只保存已应用快照与 applied 版本。激活边沿后若动作执行失败，不再回滚 active。

### 5.4 冷却（cooldown）

- 仅当冷却通过且该边沿**实际要执行非空动作数组**时，更新 `lastTriggeredAt=now`；没有 onFalse 的 deactivated 不更新，不消耗冷却。
- `now − lastTriggeredAt < cooldownMs` ⇒ **跳过本次边沿的全部动作**（onTrue 或 onFalse 都一样），不补发、不排队、不产生 automation_executed/log 动作记录。active 已经改变。冷却不影响“下一次真实边沿”的识别。
- 冷却只是限制动作触发频率，不是条件去抖，也不阻止边沿状态变化；冷却期间对端设备状态可能因此与条件不符（例如 onFalse 被跳过灯仍亮），v1.0 接受该语义，文档/测试必须覆盖。
- 动作派发开始（无论后续成功/失败/部分失败）都算一次触发并设置 lastTriggeredAt；一次边沿的多个动作共享一个 last。`cooldownMs=0` 表示不抑制。
- 设备时间基准 monotonic_ms，重启/快照重置后 last=null；后端 `iot_automation_runtime.last_triggered_at` 用处理时刻，规则更新时重置为 NULL。

### 5.5 算法伪代码

```text
for each rule in candidates(metric):                  # priority ASC, ruleId ASC
    x = telemetry.valid_value(metric)                  # 仅 valid=true 才调用
    was_active = rule.active
    now_active = was_active ? keep(rule, x) : enter(rule, x)
    if now_active == was_active: continue
    rule.active = now_active
    persist_active(rule)                               # 后端 DB / 设备 RAM
    actions = now_active ? rule.onTrue : rule.onFalse
    if actions missing or len(actions)==0: continue
    if rule.lastTriggeredAt is not null
       and nowMs - rule.lastTriggeredAt < rule.cooldownMs: continue
    rule.lastTriggeredAt = nowMs; persist_last(rule)   # 后端 DB；设备 RAM
    dispatch_actions(rule, edge=now_active ? activated : deactivated, actions)
```

## 6. 动作、执行结果与日志

### 6.1 六个允许动作

| component | action | params.value | 语义 |
| --- | --- | --- | --- |
| fan | setPower | boolean | 开/关风扇（硬件为无 PWM 的开关 MOSFET；不支持调速） |
| ambient_light | setPower | boolean | RGB 灯总电源 |
| ambient_light | setBrightness | integer 0..100 | 亮度百分比（100=最大，0=实际输出全灭） |
| ambient_light | setColor | `{r,g,b}` 每个 0..255 | RGB 颜色 |
| buzzer | setPower | boolean | 有源蜂鸣器开关（仅开/关；无音调参数） |
| display | setPower | boolean | OLED 电源/显示开关 |

不允许：`device.setMode`、风扇 setSpeed/PWM、延时/等待、sleep、改变 telemetry 间隔、调用系统重启等。规则 action 对设备 `capability` 的校验与普通命令一致；不存在/已禁用的能力不能出现在 DEVICE 快照的启用规则中（后端保存时拒绝）。

### 6.2 动作顺序与部分失败

- 同一数组内的动作按输入顺序**依次**处理；前一个动作改变状态不阻止后一个。重复动作照常执行。
- 单条动作失败不中止数组其余动作（后端继续创建后面的命令；设备继续执行后面的动作），但整体 `success=false`，`error_code`/`error` 保存**第一条**失败的原因。各动作详情（如 commandId/error）记入后端日志 `detail.actions[]`。
- 所有动作成功才 `success=true`，error 省略/null。成功动作不回滚。
- 设备本地动作不走 MQTT command，不生成 command_ack/result，不写 `iot_command`；它与手动命令一样调用 CommandManager 的内部执行接口，直接改变本地状态。动作成功后设备按其正常机制发布 state（value 变化才发；存在合并/节流见 DEVICE_STATE）。
- 后端规则动作调用 CommandService 创建普通命令：`source=AUTOMATION`, `requestedBy=null`, `automationRuleId=规则 UUID`, `timeoutMs` 默认 30000（合法范围 1000..120000）；仍需在线/能力/参数校验。若失败（如 `DEVICE_OFFLINE`），不创建 `iot_command`、不消耗 commandId；该动作失败计入日志，继续后续动作。成功创建的命令其执行结果以 command_result/状态机为准，不改变自动化日志的 success。

### 6.3 设备本地日志事件

DEVICE 引擎每个**实际执行（非冷却跳过）**的边沿，设备发一条 `event automation_executed`：

```json
{
  "schemaVersion": "1.0",
  "messageId": "24000000-0000-4000-8000-000000000006",
  "timestamp": 1797865850000,
  "source": "esp32",
  "type": "event",
  "data": {
    "eventType": "automation_executed",
    "severity": "INFO",
    "ruleId": "a0000000-0000-4000-8000-000000000001",
    "ruleVersion": 2,
    "edge": "activated",
    "success": true
  }
}
```

- 使用执行时的规则快照 `ruleId/ruleVersion`（即使之后被新版本替换也能对应）；`edge` activated/deactivated。`success=false` 时 `error:{code,message}` 必填，`code` 用 `COMMAND_EXECUTION_FAILED`（本地硬件动作失败）等 ERROR_CODES 码；全部成功 `error` 省略或 null。
- 事件**不带 correlationId**（schema 禁止其它 event 使用该字段和混用字段）。它不改变后端 runtime 状态；后端只做持久化/去重/写 `iot_automation_log(engine=DEVICE)`。
- 冷却跳过、无 onFalse、条件未变：不发事件。若设备离线无法发布该事件，则仅本地执行，事件不补发；这是 v1.0 的观测缺口（遥测/状态是最终事实）。QoS1 事件重发由 MQTT 层负责。

后端收到该事件：验证 schema、以 messageId 去重；记录 ruleName 可从当前规则/历史 log 取（若规则已删除则用 ruleId 字符串/事件快照能提供的仅 ruleId/version），`detail` 存完整事件/edge/ruleVersion；`triggered_at` 取事件 timestamp（合理性校验，非未来等，或回退 received）。不论 success，日志只记录，不回写设备 state/command 表。

### 6.4 后端日志字段（iot_automation_log）

- `engine=BACKEND` 时字段：`rule_id`, `rule_name`, `rule_version`, `device_id`, `event_message_id`（后端评估事件/trigger 的标识，可空；若只有一条遥测消息可用 `message_id:metric` 等稳定唯一键）, `triggered_at=now`, `edge`, `success`, `error_code`, `detail` JSON（`metric`, `sampleValue`, `actions:[{component,action,params,success,commandId?,error?}]`）。
- `engine=DEVICE` 时：由 automation_executed 事件映射 `rule_id=ruleId`, `rule_version=ruleVersion`, `edge`, `success`, `error_code=error.code`, `triggered_at=事件 timestamp`, `detail` 带原事件 messageId/payload。
- 同一条遥测/同一个设备事件不能重复写多条日志：唯一约束/幂等键见数据库设计（后端评估使用 `(device_id,event_message_id,rule_id,edge)` 的受控生成或事务锁）。日志是审计记录，保留至少与业务数据同周期（见数据库设计）。

## 7. 两种引擎逐项对照

| 方面 | DEVICE 本地引擎 | BACKEND 后端引擎 |
| --- | --- | --- |
| 规则存储/来源 | 后端 DB → retained automation 快照 → 设备 RAM/NVS | 仅 DB；不进快照 |
| 评估主体 | ESP32 AutomationEngine | 后端 BackendRuleEvaluator（遥测消费任务内/提交后） |
| 触发输入 | 本地刚采样的有效 telemetry metric | 入站 telemetry 中 `valid=true` 的 metric（入库/去重后） |
| 模式 | 仅 `mode=automatic` 评估；manual 停止 | 无 device.mode 概念；enabled BACKEND 始终评估（无云端全局暂停 v1.0） |
| runtime | RAM 仅在快照应用/进入 automatic 时重建；重启 reset | DB `iot_automation_runtime` 持久；缺失视为 inactive |
| 规则修改 | 新 automationVersion 快照；设备应用成功后才生效 | DB 写入事务成功即为最新，runtime 重置 |
| 动作 | 本地执行器；不走 MQTT command/ack/result/iot_command | 正常 CommandService→iot_command→MQTT command→result |
| 失败 | `automation_executed` success=false（若事件可达） | `iot_automation_log.success=false,error_code=<创建失败的 REST 码>`；继续后续动作 |
| 离线 | **继续工作**（即使无 Broker/WiFi） | 评估照常（遥测已到）；命令创建因 DEVICE_OFFLINE 失败并记日志，不重试 |
| 观测 | event automation_executed + 后续 state | 日志/WS `automation.log` + command 状态 |
| 清除规则 | 新快照（可能空）成功后清空并重置 | 删除/禁用立即停止评估该规则 |

- BACKEND 规则被禁用/删除后，之前已创建的命令不受影响、不取消、不回滚；没有待执行的调度器任务（v1.0 无调度）。
- 设备长时间离线：后端活跃规则可在设备离线时评估但无法创建命令；冷却/active 已消耗，设备恢复在线不会补发当时错过的动作，要等条件重新进入下一次边沿。文档不承诺离线期间云规则动作生效。
- 云端不可用不影响 DEVICE 规则本地执行。两类引擎同时存在时动作冲突按各自到达/执行顺序覆盖，不提供跨引擎优先级仲裁；部署/界面应避免对同一设备设置语义冲突的 DEVICE 与 BACKEND 规则（这是运维约定而非引擎保证）。

## 8. 与 REST 管理面的契约（详见 REST_API.md）

- 规则资源（与任务书 §8.3 的路径一致）：`GET /api/v1/automation/rules?deviceId=&engine=&enabled=&page=&size=`、`POST /api/v1/automation/rules`、`GET/PUT/PATCH/DELETE /api/v1/automation/rules/{ruleId}`、`PATCH /api/v1/automation/rules/{ruleId}/enabled`；日志查询 `GET /api/v1/automation/logs?deviceId=&ruleId=&engine=&success=&from=&to=&page=&size=`。写接口 ADMIN-only，登录用户都可读（v1.0 统一设备访问模型见 REST）。
- 创建：body 的 `deviceId` 必填；`engine` 可省略，缺省 `DEVICE`。后端生成 UUID、version=1；创建请求不允许带 ruleId/version。更新/删除必须带 `version`（乐观锁；PUT/PATCH 在 body，DELETE 在 query），不匹配返回 409 `RULE_VERSION_CONFLICT` 并附当前规则摘要。
- 对 DEVICE 规则的成功写操作：同步响应即 DB 已提交；同时 `automationVersion` +1 并写入 outbox（异步发布）。响应 `RuleDto` 的 `version` 是该规则实体的乐观锁版本，`automationVersion` 是所属设备最新 desired 版本（BACKEND 规则为 `null`）；不等待设备应用。失败/冲突不产生版本/outbox。
- 仅当 enabled 数量（同 deviceId 同 engine）将超过 16 时拒绝（409 `RULE_LIMIT_EXCEEDED`）；更新一条 enabled→enabled 不增加计数。
- 对 BACKEND 规则写成功不需要 outbox；不允许/不会触发 automation 快照。
- 日志查询：`GET /api/v1/automation/logs?deviceId=&ruleId=&engine=&success=&from=&to=&page=&size=`（返回字段见 REST_API）。v1.0 不提供单规则 logs 别名，日志保留在规则删除后仍可按 ruleId 检索。

## 9. 典型时序

### 9.1 设备本地（高温开风扇）

1. ADMIN 创建/更新 `engine=DEVICE` 规则（temperature `gt 30 h=1`，onTrue fan on，onFalse fan off）成功：rule.version=N，device.automationVersion=K，outbox PENDING。
2. MQTT 发布 retained automation K；设备校验并保存，回 `automation_applied(K, success=true)`。若 mode=automatic，且当前有效 temperature=29：29>30 否，active=false，无动作。后端 appliedVersion=K。
3. 后续有效温度 31：inactive→active，onTrue 执行 fan.setPower(true)（本地）；发 `automation_executed{ruleId,ruleVersion,edge:activated,success:true}`，随后 state fan=true。若冷却内回到 29.5：active→false，onFalse 被冷却跳过（灯/风扇仍开）；再升到 31（冷却已过）再次 onTrue。若冷却已过 29.5：onFalse 执行关风扇。
4. 其间无网络：步骤 3/4 仍执行（仅事件无法上传）。

### 9.2 后端规则（高湿度开灯）

1. 创建 `engine=BACKEND` 规则（humidity `gte 70 h=3`, onTrue ambient_light.setPower(true), priority 10）；不改变 automationVersion、不下发快照。runtime active=false。
2. 遥测 humidity=72（valid）持久化后评估：inactive→active，创建命令 `source=AUTOMATION,requestedBy=null,automationRuleId=…,timeoutMs=30000` 并通过 command 通道发送；日志 edge=activated success=true，detail.actions[0].commandId=…；命令结果/状态走 command 通道（不等待命令成功才更新日志的 success）。
3. 下一次 humidity=69 仍 active（gte 70 带 h3 → 保持阈值 ≥67）；69<67? 否，保持。到 66：active→false，触发 onFalse（若规则定义）。若设备离线：创建命令被拒 DEVICE_OFFLINE，日志 success=false，active 仍改为 false，不重试。

## 10. 边界清单（实现与测试必须一致）

| 场景 | 期望 |
| --- | --- |
| 同一版本快照重复 delivered | 回执 success=true 当前版本；不重置边沿，不重复 onTrue；即使多次重试也不副作用。 |
| 收到比 applied 小的旧保留快照 | 忽略，回 success=true 当前版本；永不回退。 |
| 更高版本快照应用失败（JSON/动作/写 NVS） | 保留旧规则和 applied；回 success=false `AUTOMATION_APPLY_FAILED`；仍在旧规则上运行。 |
| 新快照（higher）成功 | 清空 active/last；立即（仅 automatic）用现有有效样本评估；可能立即触发 onTrue。 |
| invalid reading / 缺失 metric / 非有限值 | 不评估、不改变 active、不触发。 |
| 有效读数从 false 到 true 再到 true | 只在第一次变化进入时触发 activated；不变不重复。 |
| `h=0` 且值恰为阈值 | 按操作符语义（如 gt 30 时 30 不进入）。 |
| presence 带 hysteresis / 数值 eq 带非零 hysteresis / bool 用于数值比较 | 写规则时 422 RULE_SCHEMA_INVALID；设备侧快照本应被后端拒绝，若仍收到则应用失败。 |
| 冷却内边沿 | active 更新，动作/事件/日志均无；不延迟补发；冷却过后新边沿正常。 |
| 同 telemetry 多规则冲突 | 按 priority ASC, ruleId ASC 评估；最后一个执行/覆盖。 |
| 一条规则 onTrue 两个动作第二个失败 | 第一个已生效；success=false error=第一条失败；后面的仍尝试；back log detail 每条记录。 |
| 设备规则删除/禁用 | 新 automationVersion 快照不含它；成功后设备清空其状态；v1.0 不自动关闭其先前已开启的输出。 |
| 后端规则禁用/删除 | 停止未来评估；不清历史日志、不取消已建命令；ruleId 后续历史日志仍可查。 |
| 重复 telemetry / 重复 event | 不重复评估/写入；按 messageId 去重。 |
| 两个 worker 同时评估同设备遥测 | 串行/锁 + DB runtime；只有一个能观察到 inactive→active 边沿；不可各发一条 onTrue。 |
| 升级/重启后 runtime | backend runtime 持久所以不重发 onTrue；device 重启 runtime 重置，因此第一条有效样本按新状态可 onTrue（设计可接受，因为设备 offline 期间可能已失步）。 |
| 16 条上限 | 同 device 同 engine 的 enabled ≤16；第 17 条拒绝，不改版本。 |

## 11. 验收清单

- [ ] 类型检查/JSON Schema 验证通过：§2 的样例与 `examples/automation.json`（多条 DEVICE 规则）一致，event 样例符合 event.schema。
- [ ] 新建/更新/删除 DEVICE 规则都生成新的 automationVersion 且 outbox PENDING；BACKEND 规则不改变 automatioVersion；失败的校验/冲突不消耗版本。
- [ ] outbox 失败重试为 `AUTOMATION_PUBLISH_FAILED`，旧 PENDING 被 SUPERSEDED，规则接口不因 broker 失败而回滚。
- [ ] 设备应用 higher/equal/lower 版本三路径与失败路径全部测试（§3.4）。
- [ ] 迟滞的 4 个数值操作符边界（等于阈值）、presence eq/ne、无迟滞 eq/ne 初始进入、invalid 不改变状态均有单测。
- [ ] cooldown 抑制 onTrue 与 onFalse、active 仍改变、不补发、动作失败也设置 last 都有单测。
- [ ] priority 冲突、同 priority 同 ruleId 序、部分动作失败继续后续、日志 success 语义（后端仅创建动作成功）符合 §5/§6。
- [ ] 本地规则断网仍执行（可用 mock 时钟/无 MQTT 单测或集成测试）；云端规则设备离线失败记 DEVICE_OFFLINE 不重试且 active 已消耗。
- [ ] 重启后后端 runtime 无重复 onTrue；设备重启/重进 automatic/新快照后按 §4 重建，第一条有效样本正确。
- [ ] 规则 limit、engine 不可变、未知字段/非法动作/hysteresis 规则校验返回码与 ERROR_CODES/REST_API 一致。

## 12. 修订记录

| 日期 | 版本 | 变更 |
| --- | --- | --- |
| 2026-12-21 | 1.0-draft | 初版：范围、规则定义/版本、快照/outbox、apply 幂等、进入/退出边沿、迟滞、cooldown、两种引擎、日志、验收。 |
