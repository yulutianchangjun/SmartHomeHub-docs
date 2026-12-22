# 错误码规范

> 状态：设计冻结（Phase 1）｜适用版本：协议 `schemaVersion = "1.0"`
>
> 本文定义后端 REST 错误、命令执行错误与异步处理错误。它们是**同一套稳定码**的不同使用位置；客户端必须按 `code` 分支，`message` 仅作人类可读说明。MQTT 线上格式见 [MESSAGE_SCHEMA.md](MESSAGE_SCHEMA.md)，命令语义见 [COMMAND_SPECIFICATION.md](COMMAND_SPECIFICATION.md)。

## 1. 约定

- 格式：`^[A-Z][A-Z0-9_]{2,63}$`，全大写 snake_case；一旦发布不得改义，只能新增。
- 错误码只定义一次：后端 `common.error.ErrorCode`；固件在 `protocol/ErrorCode.*` 维护命令侧子集。本文是两端唯一对照表。
- `message`、`reason` 可调整，不可被程序当作分支条件；不得把堆栈、SQL、密钥、Wi-Fi 密码回显到响应。
- 异步字段（如 `command.errorCode = null` 表示成功）是**字段**，不是 HTTP 错误响应。

### 1.1 REST 错误信封

```json
{
  "success": false,
  "code": "DEVICE_OFFLINE",
  "message": "设备当前离线，命令未创建",
  "data": null,
  "timestamp": "2026-12-21T15:00:00.000Z",
  "requestId": "b3a7d2f1-6d1d-4e0a-9e23-2f7f2f0b6a11"
}
```

- `success`：仅 HTTP 2xx 且业务成功时为 `true`，对应 `code="SUCCESS"`。
- `data`：失败时通常 `null`；`VALIDATION_ERROR` 可带 `{"errors":[{"field":"params.value","message":"..."}]}`。不得依赖 `data` 的其他形态做分支。
- 响应头 `X-Request-Id` 与报文 `requestId` 相同；与后端日志 MDC 关联。客户端传入的 `X-Request-Id` 必须匹配 `^[A-Za-z0-9_-]{8,64}$` 才沿用，否则由服务端生成。
- 本文所有 HTTP 状态码是 REST 响应的状态；MQTT/事件字段没有 HTTP 状态。
- 约定：`400` 请求格式/字段校验；`401` 未认证；`403` 已认证但无权限或账号被停用；`404` 实体不存在；`409` 当前状态冲突；`422` 字段格式正确但命令参数语义不合法；`500` 未预期服务端错误；`503` 依赖不可用。

### 1.2 统一校验规则

| 场景 | HTTP | code | 说明 |
| --- | --- | --- | --- |
| JSON 语法错误、缺必填键、未知字段、类型错误、长度/范围错误、非法枚举 | 400 | `VALIDATION_ERROR` | `data.errors` 可列字段；`timestamp`/`requestId` 不合法也归此类 |
| 路由不存在 | 404 | `ENDPOINT_NOT_FOUND` | 不含安全信息；是唯一不指向业务实体的 404 |
| HTTP 方法不支持 | 405 | `METHOD_NOT_ALLOWED` | 响应带 `Allow` 头（实现可选） |
| Content-Type 非 `application/json`（有 body 的接口） | 415 | `UNSUPPORTED_MEDIA_TYPE` | GET/DELETE 无 body 不要求 |
| 请求体超过 64 KiB | 413 | `PAYLOAD_TOO_LARGE` | 包括 JSON 解析前的限制 |
| 未处理异常 | 500 | `INTERNAL_ERROR` | 仅返回 requestId；日志可查 |
| 依赖（数据库/MQTT 管理连接）不可用 | 503 | `SERVICE_UNAVAILABLE` | 可带 `Retry-After`；`GET /health` 用组件状态说明，不作为业务成功码 |

## 2. 认证与用户（REST）

| code | HTTP | 位置 | 含义 / 客户端动作 |
| --- | --- | --- | --- |
| `AUTH_INVALID_CREDENTIALS` | 401 | 登录 | 用户名或密码错误；不透露账号是否存在 |
| `AUTH_TOKEN_MISSING` | 401 | 需认证接口 | 无 `Authorization: Bearer ...` |
| `AUTH_TOKEN_INVALID` | 401 | 需认证接口 | 签名错误、格式错误、不可解析 |
| `AUTH_TOKEN_EXPIRED` | 401 | 需认证接口 | 超过 `exp`；客户端清 token 回登录页 |
| `AUTH_ACCOUNT_DISABLED` | 403 | 登录；需认证接口 | 账号被停用；已签发 token 也因每次请求检查用户状态而失效 |
| `ACCESS_DENIED` | 403 | 角色受限接口 | 例如 USER 调用用户管理、配置 PUT、规则写接口 |
| `USER_NOT_FOUND` | 404 | `/users/{id}` | 管理目标用户不存在 |
| `USER_ALREADY_EXISTS` | 409 | 创建/改用户 | 用户名重复（大小写敏感，trim 后比较） |
| `USER_LAST_ADMIN` | 409 | 停用/降级用户 | 该操作会使启用状态的 ADMIN 数量为 0；不得允许 |

登录时先校验凭据：密码错误一律 `AUTH_INVALID_CREDENTIALS`；只有凭据正确但账号停用时才返回 `AUTH_ACCOUNT_DISABLED`。JWT 无 refresh/logout 状态；前端存储与清除见 REST_API。

## 3. 设备、配置、事件（REST）

| code | HTTP | 位置 | 含义 |
| --- | --- | --- | --- |
| `DEVICE_NOT_FOUND` | 404 | `/devices/{deviceId}/...` | 设备未注册；所有设备子资源统一用它，不泄漏表结构 |
| `CONFIG_VERSION_CONFLICT` | 409 | `PUT .../config` | 请求 `expectedVersion` 不等于当前 `configVersion`；响应 `data` 可带当前 ConfigDto，客户端刷新后重试 |
| `EVENT_NOT_FOUND` | 404 | 事件详情（若提供） | 保留；v1.0 列表接口无该项需求时可不实现 |

以下**不是** HTTP 直接返回的错误，而是事件/outbox 字段或日志检索值：

| code | 写入位置 | 含义 |
| --- | --- | --- |
| `CONFIG_APPLY_FAILED` | 设备 `event.configApplied.error.code`；后端 `iot_device_event.payload` | 设备成功收到但应用配置失败（NVS/校验失败等）；此时 `success=false` |
| `AUTOMATION_APPLY_FAILED` | 设备 `event.automationApplied.error.code` | 设备应用自动化快照失败；保留旧规则、旧 appliedVersion |
| `CONFIG_PUBLISH_FAILED` | `iot_mqtt_outbox.last_error_code`；可选运营告警 | retained 配置发布/等 PUBACK 失败，仍可重试；**不把配置 PUT 变 5xx** |
| `AUTOMATION_PUBLISH_FAILED` | `iot_mqtt_outbox.last_error_code`；可选运营告警 | retained 自动化快照发布/等 PUBACK 失败，仍可重试；**不把规则写成功回滚** |
> 配置与自动化快照都**没有** `*_VERSION_INVALID` 错误码：收到版本 `<= appliedVersion`（重复或乱序）时，设备不改内容、不回退，直接以 `success=true` 回执当前 `appliedVersion`（见 [COMMAND_SPECIFICATION.md](COMMAND_SPECIFICATION.md) 的配置/自动化版本语义与 [AUTOMATION_PROTOCOL.md](AUTOMATION_PROTOCOL.md) §3.4）。只有新版本应用失败才使用 `CONFIG_APPLY_FAILED` / `AUTOMATION_APPLY_FAILED`。

## 4. 命令创建（REST，同步返回）

创建命令校验顺序见 [COMMAND_SPECIFICATION.md](COMMAND_SPECIFICATION.md) §4。REST 码只决定「命令是否被创建」；创建后设备端的失败是另一节。

| code | HTTP | 触发 | 是否创建 `iot_command` |
| --- | --- | --- | --- |
| `DEVICE_NOT_FOUND` | 404 | 路径设备不存在 | 否 |
| `CAPABILITY_NOT_FOUND` | 404 | component/action 不在 `iot_device_capability`，或该行不存在 | 否 |
| `CAPABILITY_DISABLED` | 409 | 能力行存在但 `enabled=false` | 否 |
| `COMMAND_PARAMS_INVALID` | 422 | `component`/`action`/`params.value` 不符合该动作 schema（如亮度 101、颜色负值）+ 非法 params 形状 | 否 |
| `DEVICE_OFFLINE` | 409 | `availability != ONLINE` 或心跳已过期（UNKNOWN 同样视为不可用） | 否 |
| `VALIDATION_ERROR` | 400 | body 本身格式错误：缺 `component`、未知字段、`timeoutMs` 超出 1000–120000、非法 `source` | 否 |
| `COMMAND_NOT_FOUND` | 404 | `GET /commands/{commandId}` 不存在 | — |

`POST .../commands` 成功为 **202**，`data` 是 CommandDto；发布失败时仍可能返回 202（命令已创建为 `CREATED`，随后在响应前/后快速转为 `FAILED` 的 `COMMAND_PUBLISH_FAILED`）。客户端必须用 `commandId` 查询/WS 看最终态，不能把 HTTP 202 当执行成功。

## 5. 命令异步失败码（命令 `error_code` / ACK code / result error）

这些码由设备 ACK/Result 回传或后端状态机写入，**不作为 REST 顶层 `code`**；它们可以出现在 `iot_command.error_code`、WS `command.status.data.errorCode`、或 REST CommandDto 的 `errorCode` 字段。

| code | 来源 | 何时写入 | command.status |
| --- | --- | --- | --- |
| `COMMAND_PUBLISH_FAILED` | 后端 | 提交后 MQTT publish 抛异常，或等 PUBACK 到本地发布期限 | FAILED |
| `COMMAND_DEVICE_OFFLINE` | 后端 | 已发布后 availability 离线（含 LWT/watchdog），命令未终态 | FAILED |
| `COMMAND_TIMEOUT` | 后端调度器 | `expires_at <= now` 仍未终态（含设备无回音/回迟） | TIMEOUT |
| `COMMAND_UNSUPPORTED` | 设备 ACK `accepted=false` | 设备命令注册表不认识该命令 | FAILED |
| `COMMAND_PARAMS_INVALID` | 设备 ACK `accepted=false` | 设备侧严格校验失败（与 REST 422 同码） | FAILED |
| `COMMAND_EXPIRED` | 设备 ACK `accepted=false` | 设备收到时 `now >= expiresAt`，且后端尚未判超时 | FAILED |
| `COMMAND_BUSY` | 设备 ACK `accepted=false` | 命令队列满/忙，未执行 | FAILED |
| `COMMAND_EXECUTION_FAILED` | 设备 Result `success=false` | 驱动执行失败 | FAILED |
| `COMMAND_INTERNAL_ERROR` | 设备 Result `success=false` | 设备执行中的未预期异常 | FAILED |

补充规则：

- `COMMAND_TIMEOUT` 是状态 `TIMEOUT`；其他异步失败是 `FAILED`。二者都不是 `SUCCEEDED`。
- ACK `accepted=false` 没有规定只能使用上表「设备 ACK」来源的码；后端原样保存已知的 `code`，未知码不导致崩溃，记 WARNING 并仍转 FAILED（同时保留原文可查），但固件 v1.0 必须只发本表设备侧码。
- `COMMAND_DEVICE_OFFLINE` 与 REST 的 `DEVICE_OFFLINE` 是不同码：前者表示「命令已存在，后来设备失联」，后者表示「创建时被拒，根本没有命令」。
- 任何失败/超时都是终态；后到的 `command_result` 只写 `late=true`，不能改终态（详见 COMMAND_SPECIFICATION §6）。
- 业务重试不是改同一命令的码：必须新建 commandId 并重新走完整创建校验。

## 6. 自动化规则（REST）

| code | HTTP | 含义 |
| --- | --- | --- |
| `RULE_NOT_FOUND` | 404 | 按 ruleId 找不到（含已删除） |
| `RULE_VERSION_CONFLICT` | 409 | 更新/删除时客户端 `version` 不是当前版本；响应 `data` 可带当前规则摘要，重拉再提交 |
| `RULE_LIMIT_EXCEEDED` | 409 | 同一设备同一引擎的 `enabled=true` 规则将超过 16 条；`data` 可带 `engine,limit` |
| `RULE_SCHEMA_INVALID` | 422 | 规则 JSON（trigger/condition/onTrue/actions/cooldownMs）结构/语义不合法，含非法的动作名或条件操作数；校验错误详见 `data.errors` |

`RULE_SCHEMA_INVALID` 与通用 `VALIDATION_ERROR` 的边界：字段缺失/多余字段/JSON 类型错误用 `RULE_SCHEMA_INVALID`（422）更精确；HTTP body 层未知顶层字段、`version` 缺失/非正数用 `VALIDATION_ERROR` 400。实现统一异常映射时必须保持这个区分，客户端只按码展示。`engine` 创建后不可变：尝试在 PUT/PATCH 中改成另一引擎按 `RULE_SCHEMA_INVALID` 422 处理，不做隐式迁移。不提供 `RULE_ENGINE_CHANGE_FORBIDDEN` 单独码。

自动化运行失败（非 REST 请求失败）：

- BACKEND 规则动作创建命令失败时，`iot_automation_log.success=false`，`error_code` 取该次创建失败的 REST 码（如 `DEVICE_OFFLINE`、`CAPABILITY_DISABLED`、`COMMAND_PARAMS_INVALID`），并继续后续动作；
- 设备上报的 `automationApplied/AutomationExecuted` 中的 `error.code` 仅允许 `AUTOMATION_APPLY_FAILED` / `COMMAND_*` / `VALIDATION_ERROR` 等本表码；未知码保存原文并可检索，但不据此做状态机回退。

## 7. 与 WS / event 的对应

- WS 只转发已经持久化的事件（`device.state`、`device.availability`、`command.status`、`telemetry.reading`、`device.event`、`automation.log`、`config.status` 等）；其 `data.errorCode` 使用本表。完整目录见 [WEBSOCKET_PROTOCOL.md](../api/WEBSOCKET_PROTOCOL.md)。
- MQTT `command_ack.data.code` 与 `command_result.data.error.code` 使用 §5 的同一码；MQTT `automation_applied` / `config_applied` 的 `error.code` 用 §3 / §6。信封层没有 `errorCode` 字段，不能把失败码写到信封顶层。
- `messageId` 重复被去重、送达但不属于已知命令的 ACK/Result：不改变任何业务错误码，只记日志/指标；UIs 不显示「错误」提示。

## 8. 快照与维护

- 本文是错误码权威表；其他文档中的码必须能在本表找到（或明确标注保留/不实现）。新增错误码的 PR 必须同时更新：本表、schema `$defs`（若出现在线上）、固件枚举（若设备可发）、测试用例。
- v1.0 未定义的错误码：保留 `RETRY_LATER` 等否定式命名；通用失败统一 `INTERNAL_ERROR`，不要发明同义的 `UNKNOWN_ERROR`/`FAILED`。
- `SUCCESS` 不是错误但用于 REST 成功信封的 `code`；不出现在 `error_code` 列。

## 9. 验收清单

- [ ] 任意失败 REST 响应同时有 HTTP 4xx/5xx、`success=false`、稳定 `code`、`requestId`。
- [ ] `DEVICE_OFFLINE`（409，未创建）与 `COMMAND_DEVICE_OFFLINE`（命令 FAILED）用反例分别测试。
- [ ] 创建命令 `timeoutMs` 越界返回 400；亮度/颜色越界返回 422；能力禁用 409；设备不存在 404。
- [ ] 停用最后一个 ADMIN 返回 409 `USER_LAST_ADMIN`；停用用户已签发 token 后续请求被拒绝。
- [ ] ACK `accepted=false`、Result `success=false`、TIMEOUT、late result 的状态和码严格符合 §5 与 COMMAND_SPECIFICATION §7。
- [ ] outbox 发布失败只写 `last_error_code` 并重试，不回滚已成功提交的配置/规则修改，也不要求客户端重试 PUT。

## 10. 修订记录

| 日期 | 版本 | 变更 |
| --- | --- | --- |
| 2026-12-21 | 1.0-draft | 初版：与 COMMAND_SPECIFICATION、REST_API、AUTOMATION_PROTOCOL、数据库设计对齐 |
