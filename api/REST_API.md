# REST API 设计（V1.0）

> 状态：设计冻结（Phase 1）＋ **2026-12-23 Phase 7 增量（设备 SN 绑定/访问范围，已实现）**｜Base URL：`/api/v1`｜相关：[ERROR_CODES.md](../protocol/ERROR_CODES.md) · [COMMAND_SPECIFICATION.md](../protocol/COMMAND_SPECIFICATION.md) · [DEVICE_STATE.md](../protocol/DEVICE_STATE.md) · [AUTOMATION_PROTOCOL.md](../protocol/AUTOMATION_PROTOCOL.md) · [WEBSOCKET_PROTOCOL.md](WEBSOCKET_PROTOCOL.md) · [DATABASE_DESIGN.md](../database/DATABASE_DESIGN.md) · [PHASE7_VERIFICATION.md](../development/PHASE7_VERIFICATION.md)

本文是手机端与桌面端共用的 HTTP 契约。所有业务能力都从本文件、协议文档与数据库设计中的既有字段推导而来；v1.0 **不提供**用户注册、刷新令牌、设备注册/删除、OTA、PWM 调速、蜂鸣器音调、显示文本、定时任务等接口。**2026-12-23 的 Phase 7 追加**提供 `POST /devices/bind` 与 `DELETE /devices/{deviceId}/binding`，并在 `DeviceSummary` 增加 `sn`；带 `{deviceId}` 的资源对普通 USER 只开放其已绑定设备（ADMIN 兼容全量），详见 §3.2、§4.4.1。其它 v1.0 端点语义不变。

## 1. 通用约定

### 1.1 请求与响应

- 请求体与响应体均为 UTF-8 JSON；有请求体的接口必须发送 `Content-Type: application/json`。请求体上限 64 KiB。
- 只有下表列出的路径/方法有效；未知字段、缺少必填字段、类型错误或非法枚举返回 HTTP 400 `VALIDATION_ERROR`。请求路由不存在返回 404 `ENDPOINT_NOT_FOUND`。
- 时间在 JSON 中为 **ISO-8601 UTC、毫秒**字符串（如 `2026-12-21T15:00:00.000Z`）；请求中的时间须为 ISO-8601 可解析值（带 `Z` 或偏移），统一转换为 UTC。日期时间筛选的 `from`/`to` 均为闭区间（`>= from` 且 `<= to`）。
- `commandId`、`ruleId` 为小写 UUID 字符串；`userId`、`eventId`、`logId`、`automationLogId` 等数据库自增 ID 在 JSON 中**用十进制字符串**表示，避免 JavaScript 精度丢失。
- 分页响应统一为 `PageResult<T>`：`{"items":[...],"page":1,"size":20,"total":34,"totalPages":2}`。`page ≥ 1`，`1 ≤ size ≤ 100`；缺省 `page=1,size=20`；越界或非整数为 400。`total=0` 时 `totalPages=0`。
- 列表顺序是契约的一部分。未指定时按主键/时间稳定排序；自动化规则按 `priority ASC, rule_id ASC`；日志、命令、事件列表按时间倒序。

成功信封（HTTP 2xx，业务成功）：

```json
{
  "success": true,
  "code": "SUCCESS",
  "message": "OK",
  "data": {},
  "timestamp": "2026-12-21T15:00:00.000Z",
  "requestId": "b3a7d2f1-6d1d-4e0a-9e23-2f7f2f0b6a11"
}
```

失败信封与 HTTP 状态码以 [ERROR_CODES.md](../protocol/ERROR_CODES.md) §1 为准。每种失败同时具备 HTTP 4xx/5xx、`success=false`、稳定的 `code` 与 `requestId`。`VALIDATION_ERROR` 的 `data` 为 `{"errors":[{"field":"timeoutMs","message":"must be between 1000 and 120000"}]}`；`field` 用点号表示嵌套字段（如 `params.value`）。

- 响应头 `X-Request-Id` 与 `requestId` 相同。客户端传入的 `X-Request-Id` 匹配 `^[A-Za-z0-9_-]{8,64}$` 时沿用，否则由服务端生成。
- 错误 `message` 只用于展示；客户端按 `code` 分支。响应不得泄露堆栈、SQL、口令、JWT 密钥或 Wi-Fi 凭据。
- 所有校验先于写入；失败不应留下半条命令、规则或版本变化。请求快照的并发冲突使用 `409` 与显式 `version`（见各资源）。

### 1.2 认证与角色

- 除 `POST /auth/login` 与 `GET /health` 外，所有接口需 `Authorization: Bearer <token>`。JWT 的 `sub` 为 `userId`；后端每次请求重新从数据库读取用户 `role` 与 `enabled`，不信任客户端声明的角色。
- `role` 仅 `ADMIN`、`USER`。**USER** 可读**已绑定设备**的状态/配置/遥测/事件/自动化规则与日志，并可对该设备创建命令（Phase 7；未绑定为 403 `ACCESS_DENIED`）；**ADMIN** 拥有全部权限并保持全量设备可见，另外独占用户管理、配置 PUT、自动化写接口和操作日志查询。未登录（缺失/无效/过期 token）为 401；已认证但角色不足或账号被停用为 403。
- token 默认有效期 8 小时（`JWT_TTL` 可配置）；`GET /auth/me` 可读取当前身份。v1.0 无 refresh token、无服务端 logout 状态：客户端清除本地 token 即可。

### 1.3 资源存在性与权限顺序

1. 先做认证（401）与角色检查（403）。
2. **Phase 7 数据范围**：带 `{deviceId}` 的设备资源先经 `DeviceAccessService.requireAccess` —— `ADMIN` 全部可用，普通 `USER` 必须已在 `iot_user_device` 绑定该设备，否则 403 `ACCESS_DENIED`（未绑定检查先于原 v1.0 的设备存在性判定）。`GET /devices` 只列当前用户可见设备（ADMIN 全部）；设备命令列表/详情、自动化规则读写删与日志也按同一设备可见范围约束。
3. 对带 `{deviceId}` 的设备子资源检查设备存在（404 `DEVICE_NOT_FOUND`）；对 `/commands/{commandId}` 不存在返回 404 `COMMAND_NOT_FOUND`；对规则不存在返回 404 `RULE_NOT_FOUND`。
4. 字符串 ID 找不到时直接返回对应 404；`userId` 非十进制/负数按 400 `VALIDATION_ERROR` 处理。

## 2. 角色权限矩阵

| 能力 | 匿名 | USER | ADMIN |
| --- | :---: | :---: | :---: |
| `GET /health`、`POST /auth/login` | ✅ | ✅ | ✅ |
| `GET /auth/me` | — | ✅ | ✅ |
| 设备列表/状态、能力、配置读取、遥测、事件 | — | ✅（仅已绑定；ADMIN 全量） | ✅ |
| `POST /devices/bind`、`DELETE /devices/{deviceId}/binding` | — | ✅ | ✅ |
| `POST /devices/{deviceId}/commands`、`GET /commands*` | — | ✅（仅已绑定设备） | ✅ |
| `PUT /devices/{deviceId}/config` | — | — | ✅ |
| 自动化规则读取、自动化日志读取 | — | ✅ | ✅ |
| 自动化规则创建/修改/启停/删除 | — | — | ✅ |
| 用户管理（含用户列表/详情） | — | — | ✅ |
| `GET /operation-logs` | — | — | ✅ |

## 3. 通用 DTO

以下对象均省略外层 `ApiResponse` 外壳，只写 `data` 内容。

### 3.1 UserDto

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `id` | string | 用户自增 ID 的十进制字符串 |
| `username` | string | 登录名，大小写敏感，唯一 |
| `displayName` | string | 显示名 |
| `role` | string | `ADMIN` / `USER` |
| `enabled` | boolean | 停用后已签发 token 也不可使用 |
| `lastLoginAt` | string \| null | 最近成功登录时间 |
| `createdAt`、`updatedAt` | string | 创建/更新时间 |

`passwordHash` 永不出现在 HTTP 响应中。

### 3.2 DeviceSummary 与 DeviceView

`DeviceSummary`（`GET /devices` 的数组元素）：

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `deviceId` | string | `esp32-main`，符合 `^[a-z0-9][a-z0-9-]{2,31}$` |
| `sn` | string | 设备序列号；由后端插入设备时生成/由硬件标定数据给出，唯一定位；`^[A-Z0-9][A-Z0-9-]{5,31}$`（Phase 7 增量） |
| `name`、`model` | string | 展示名与硬件型号 |
| `firmwareVersion` | string \| null | 设备最近上报的固件版本 |
| `availability` | string | `UNKNOWN` / `ONLINE` / `OFFLINE`，由可用性状态机写入 |
| `online` | boolean | 当前是否可接受命令：`availability === "ONLINE"` 且 `lastSeenAt` 未超过离线阈值 |
| `lastSeenAt` | string \| null | 最近一次有效入站设备消息的服务器时间 |
| `availabilityChangedAt` | string \| null | 最近一次可用性变更时间 |
| `configVersion` | number | 当前期望配置版本 |
| `appliedVersion` | number \| null | 设备已应用配置版本（从未确认则 null） |
| `automationVersion` | number | 当前 DEVICE 规则快照期望版本 |
| `automationAppliedVersion` | number \| null | 设备已应用自动化版本 |
| `stateReportedAt` | string \| null | 当前状态快照的设备采集时间（从未上报则 null） |
| `updatedAt` | string | 设备记录最后更新时间 |

`offlineThresholdMs = max(90000, 3 × 当前配置 heartbeatIntervalMs)`；`online` 为响应时的实时判断，`availability` 的翻转由后端 watchdog/availability 流程落库，两者短暂不同时以 `online` 作为能否创建命令的判据（创建时还会重新校验）。

`DeviceView`（`GET /devices/{deviceId}`）包含 `DeviceSummary` 的全部字段，并增加：

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `state` | object \| null | `iot_device_state.state_json` 完整对象；从未上报为 `null`，绝不用默认值伪造 |
| `stateReceivedAt` | string \| null | 后端收到当前状态快照的服务器时间 |
| `stateLastMessageId` | string \| null | 当前状态对应的 MQTT messageId |
| `config` | ConfigDto | 当前配置 |
| `capabilities` | CapabilityDto[] | 设备能力目录，按 `component,action` 升序 |

`GET /devices/{deviceId}/state` 返回 `{"deviceId","state","stateReportedAt","stateReceivedAt","stateLastMessageId"}`；`GET …/availability` 返回 `{"deviceId","availability","online","lastSeenAt","availabilityChangedAt","offlineThresholdMs"}`。

**Phase 7 绑定 DTO**（`/devices/bind` 与 `/devices/{deviceId}/binding` 的 `data`）：

- `DeviceBindingDto`：`{"deviceId":"esp32-main","sn":"SHH-D543B5E57DA6","boundAt":"2026-12-23T00:10:00.000Z"}`。
- `UnbindResult`：`{"deviceId":"esp32-main","unbound":true,"removed":true}`；重复解绑为 `removed=false`，不区分“不存在”与“别人绑定”，均不泄漏他人绑定关系。
- 绑定的用户身份由 JWT 推导，请求体/路径不接受 `userId`；同一个用户重复绑定同一 SN 幂等（返回原 `boundAt`）。

### 3.3 CapabilityDto 与 ConfigDto

`CapabilityDto`：`{"component":"ambient_light","action":"setBrightness","enabled":true,"description":"设置环境灯亮度","paramsSchema":{...},"updatedAt":"..."}`。`paramsSchema` 是该 `component.action` 的 `params` 对象的 JSON Schema 子集；只有 `enabled=true` 的能力可创建命令。v1.0 的 7 条见 [COMMAND_SPECIFICATION.md](../protocol/COMMAND_SPECIFICATION.md) §2。

`ConfigDto`：

```json
{
  "deviceId": "esp32-main",
  "configVersion": 2,
  "appliedVersion": 1,
  "telemetryIntervalMs": 10000,
  "heartbeatIntervalMs": 30000,
  "updatedAt": "2026-12-21T15:01:02.000Z"
}
```

### 3.4 CommandDto

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `commandId` | string | UUID，创建后不变 |
| `deviceId` | string | 目标设备 |
| `component`、`action` | string | 白名单中的命令 |
| `params` | object | `{"value": ...}`，已通过 `paramsSchema` |
| `status` | string | `CREATED` / `PUBLISHED` / `RECEIVED` / `EXECUTING` / `SUCCEEDED` / `FAILED` / `TIMEOUT` |
| `source` | string | `MOBILE` / `DESKTOP` / `AUTOMATION` / `SYSTEM` / `API` |
| `requestedBy` | object \| null | `{"id":"1","username":"student"}`；自动化为 null |
| `automationRuleId` | string \| null | 仅 `source=AUTOMATION` 非空 |
| `timeoutMs` | number | 1000–120000 |
| `expiresAt` | string | `createdAt + timeoutMs`，UTC |
| `createdAt`、`publishedAt`、`ackedAt`、`executingAt`、`finishedAt` | string \| null | 后端时钟；未发生为 null |
| `errorCode`、`errorMessage` | string \| null | 终态失败时非空，语义见 ERROR_CODES §5 |
| `result` | CommandResultDto \| null | 设备 `command_result`；只在收到结果后非空 |

`CommandResultDto`：`{"success":true,"state":{...},"errorCode":null,"errorMessage":null,"reportedAt":"...","receivedAt":"...","late":false}`。其中 `state` 是 `iot_command_result.reported_state`（单组件完整状态或 null），**不是** `DeviceState`；`late=true` 的迟到结果只作审计，不改变命令终态。

### 3.5 自动化 DTO

`RuleDto`：

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `ruleId` | string | UUID |
| `deviceId` | string | 所属设备；创建后不可变 |
| `name`、`description` | string、string \| null | 展示名 1–80 字符；说明可为 null，最多 500 字符（与 DDL VARCHAR(80)/VARCHAR(500) 一致） |
| `engine` | string | `DEVICE` 或 `BACKEND`，创建后不可变 |
| `enabled` | boolean | 是否参与评估；上限按同设备同引擎 enabled 计数 |
| `version` | number | 规则实体乐观锁，从 1 开始，实际内容每次变化 +1 |
| `priority` | number | 越大越后执行；相同时按 `ruleId` 升序 |
| `trigger`、`condition`、`onTrue`、`onFalse`、`cooldownMs` | object \| object \| array \| array \| null \| number | 规则正文，结构与语义见 AUTOMATION_PROTOCOL §2–§4 |
| `createdAt`、`updatedAt` | string | 创建/更新时间 |
| `automationVersion` | number \| null | 所属设备最新 desired 自动化版本；BACKEND 规则为 null |

`AutomationLogDto`：`logId`（string）、`ruleId`、`ruleName`、`ruleVersion`、`engine`、`deviceId`、`edge`（`activated`/`deactivated`）、`success`（boolean）、`errorCode`（string \| null）、`triggeredAt`、`detail`（object，含 actions 与 `commandId` 等）、`createdAt`。`ruleName`/`ruleVersion` 是日志写入时的快照，规则删除后仍可查。

### 3.6 事件、遥测与操作日志 DTO

- `TelemetryLatest`：`{"deviceId","metric","value":26.4,"unit":"celsius","recordedAt","receivedAt"}`。`value` 对 `presence` 为 boolean，其他为 number；只包含 `valid=true` 的最近值。从未收到某 metric 时最新值列表中没有该项。
- `DeviceEventDto`：`{"eventId":"12","deviceId":"esp32-main","messageId":"...","eventType":"button_pressed","severity":"INFO","occurredAt":"...","receivedAt":"...","data":{...}}`。`eventType`、`severity` 为 schema `data` 中对应字段的提取；`data` 保留持久化的完整事件 `data` 对象。
- `OperationLogDto`：`id`（string）、`userId`（string \| null）、`username`、`action`、`resourceType`、`resourceId`、`method`、`path`、`ipAddress`、`result`（`SUCCESS`/`FAILURE`）、`errorCode`（string \| null）、`requestId`、`detail`（object）、`createdAt`。不返回任何凭据。

## 4. 接口目录

| 方法与路径 | 权限 | 成功状态 | 说明 |
| --- | --- | --- | --- |
| `GET /health` | 匿名 | 200 | 组件状态 |
| `POST /auth/login` | 匿名 | 200 | 获取 token |
| `GET /auth/me` | 登录 | 200 | 当前用户 |
| `GET /users`、`POST /users` | ADMIN | 200 / 201 | 用户分页/创建 |
| `GET /users/{id}`、`PATCH /users/{id}` | ADMIN | 200 | 用户详情/局部修改 |
| `GET /devices` | 登录 | 200 | DeviceSummary 数组 |
| `POST /devices/bind` | 登录 | 200 | `{ "sn": "..." }` → DeviceBindingDto（绑定到当前用户） |
| `DELETE /devices/{deviceId}/binding` | 登录 | 200 | 解除当前用户自己的绑定 → UnbindResult |
| `GET /devices/{deviceId}` | 登录 | 200 | DeviceView |
| `GET /devices/{deviceId}/state` | 登录 | 200 | 当前状态快照 |
| `GET /devices/{deviceId}/availability` | 登录 | 200 | 在线可用性 |
| `GET /devices/{deviceId}/capabilities` | 登录 | 200 | CapabilityDto 数组 |
| `GET /devices/{deviceId}/config` | 登录 | 200 | ConfigDto |
| `PUT /devices/{deviceId}/config` | ADMIN | 200 | 更新期望配置（乐观锁） |
| `GET /devices/{deviceId}/telemetry/latest` | 登录 | 200 | 最新有效读数 |
| `GET /devices/{deviceId}/telemetry/history` | 登录 | 200 | 原始或分桶历史 |
| `GET /devices/{deviceId}/events` | 登录 | 200 | 事件分页 |
| `POST /devices/{deviceId}/commands` | 登录 | 202 | 创建并异步执行命令 |
| `GET /commands/{commandId}` | 登录 | 200 | 命令详情/轮询 |
| `GET /commands` | 登录 | 200 | 命令分页 |
| `GET /automation/rules`、`POST /automation/rules` | 读登录/写 ADMIN | 200 / 201 | 规则列表/创建 |
| `GET /automation/rules/{ruleId}` | 登录 | 200 | 规则详情 |
| `PUT /automation/rules/{ruleId}`、`PATCH …/{ruleId}` | ADMIN | 200 | 完整/局部更新（带 version） |
| `PATCH /automation/rules/{ruleId}/enabled` | ADMIN | 200 | 启用/停用（带 version） |
| `DELETE /automation/rules/{ruleId}?version=` | ADMIN | 200 | 物理删除并返回新自动化版本 |
| `GET /automation/logs` | 登录 | 200 | 自动化执行日志分页 |
| `GET /operation-logs` | ADMIN | 200 | 操作审计分页 |

### 4.1 健康检查

`GET /health`（匿名、无需 token）：

```json
{
  "success": true, "code": "SUCCESS", "message": "OK",
  "data": {
    "status": "UP",
    "components": {"database": "UP", "mqtt": "CONNECTED"},
    "outboxPending": 0,
    "timestamp": "2026-12-21T15:00:00.000Z"
  },
  "timestamp": "2026-12-21T15:00:00.000Z",
  "requestId": "b3a7d2f1-6d1d-4e0a-9e23-2f7f2f0b6a11"
}
```

`components.database` 为 `UP`/`DOWN`，`components.mqtt` 为 `CONNECTED`/`DISCONNECTED`；两者都正常时 `status=UP`，否则 `DEGRADED`。健康接口本身在 web 进程可响应时返回 200；数据库不可用时 `outboxPending` 为 null。业务接口遇依赖不可用返回 503 `SERVICE_UNAVAILABLE`（可带 `Retry-After`）。

### 4.2 认证

**`POST /auth/login`**

```json
{"username": "student", "password": "correct horse battery staple"}
```

成功 200：

```json
{
  "success": true, "code": "SUCCESS", "message": "OK",
  "data": {
    "accessToken": "<JWT>",
    "tokenType": "Bearer",
    "expiresAt": "2026-12-21T23:00:00.000Z",
    "user": {
      "id": "2", "username": "student", "displayName": "学生用户",
      "role": "USER", "enabled": true,
      "lastLoginAt": "2026-12-21T15:00:00.000Z",
      "createdAt": "2026-12-15T08:00:00.000Z", "updatedAt": "2026-12-21T15:00:00.000Z"
    }
  },
  "timestamp": "2026-12-21T15:00:00.000Z", "requestId": "b3a7d2f1-6d1d-4e0a-9e23-2f7f2f0b6a11"
}
```

用户名或密码错误返回 401 `AUTH_INVALID_CREDENTIALS`，不区分账号不存在与密码错误；只有在凭据正确但账号停用时才返回 403 `AUTH_ACCOUNT_DISABLED`。成功登录写 `operation_logs` 并更新 `lastLoginAt`；失败尝试也记录（不保存明文密码）。校验失败给 400 `VALIDATION_ERROR`。

**`GET /auth/me`**：200，`data` 为 UserDto。缺 token → 401 `AUTH_TOKEN_MISSING`；无效/过期 → 401 `AUTH_TOKEN_INVALID` / `AUTH_TOKEN_EXPIRED`；账号已停用 → 403 `AUTH_ACCOUNT_DISABLED`。

### 4.3 用户管理（ADMIN）

用户名、密码等字段须 trim 后再判断；用户名区分大小写、3–50 字符，建议模式 `^[A-Za-z0-9_.-]+$`；密码 8–72 个 UTF-8 字节（BCrypt 限制），不能回显；显示名 1–80 字符。

- `GET /users?page=&size=&role=&enabled=&keyword=` → `PageResult<UserDto>`。`keyword` 对 username/displayName 做包含搜索；按 `id ASC`。
- `POST /users`，body：`{"username":"operator","password":"...","displayName":"值班员","role":"USER","enabled":true}`。`username/password/displayName` 必填，`role` 缺省 `USER`，`enabled` 缺省 `true`；201 + UserDto + `Location: /api/v1/users/{id}`。重名 409 `USER_ALREADY_EXISTS`。
- `GET /users/{id}` → UserDto；不存在 404 `USER_NOT_FOUND`。
- `PATCH /users/{id}`，body 可含 `displayName`、`password`、`role`、`enabled` 至少一个；不允许改 `username`。200 + UserDto。若会让启用状态的 ADMIN 数为 0（停用或降级最后一个有效 ADMIN）→ 409 `USER_LAST_ADMIN`。不提供 DELETE，停用使用 `enabled=false`。

### 4.4 设备、状态与能力

- `GET /devices` → `DeviceSummary[]`，按 `deviceId ASC`。v1.0 只有 seed 的 `esp32-main`，但客户端不得写死单个条目。**Phase 7**：`ADMIN` 返回全部；普通 `USER` 只返回自己的已绑定设备（新用户默认返回 `[]`，需先 `POST /devices/bind`）。每条都带 `sn`。
- `GET /devices/{deviceId}` → `DeviceView`（字段见 §3.2）。`state` 仅来自状态投影，绝不由命令结果拼装；`online=false` 时仍返回最近快照及 `stateReportedAt`，UI 必须显示离线。
- `GET /devices/{deviceId}/state` → 状态快照对象；首次无上报时 `state` 及时间字段为 null，而不是 200 错或 404。
- `GET /devices/{deviceId}/availability` → 可用性对象（§3.2）。
- `GET /devices/{deviceId}/capabilities` → `CapabilityDto[]`，按 `component,action ASC`；可用 `enabled=false` 的条目作为禁用能力展示，但创建命令时返回 `CAPABILITY_DISABLED`。

### 4.4.1 设备绑定（Phase 7 增量）

**`POST /devices/bind`**（USER 或 ADMIN）：

```json
{"sn":"SHH-D543B5E57DA6"}
```

- body 仅允许 `sn`（未知字段 400 `VALIDATION_ERROR`）；必须是字符串，trim 后转大写，长度 6–32 且匹配 `^[A-Z0-9][A-Z0-9-]{5,31}$`，否则 400。**未知 SN → 404 `DEVICE_NOT_FOUND`**（不是创建设备）。重复绑定同一设备幂等，成功返回 `DeviceBindingDto`。
- 绑定仅建立 `iot_user_device(user_id,device_id)` 关系与 `bound_at`，不授予 ADMIN 级操作；绑定后该 USER 可使用此设备全部既有业务能力（不再按 device 内能力/操作细分角色）。写操作日志 `BIND_DEVICE`，`resourceType=DEVICE_BINDING`。

**`DELETE /devices/{deviceId}/binding`**（登录）：

- 只删当前登录用户自己的绑定（`user_id` 从 token 推导）；成功返回 `UnbindResult`。`removed=false` 表示本来未绑定，不做原因枚举，避免泄漏他人关系。写 `UNBIND_DEVICE` 操作日志。删除绑定不会删设备或历史数据；`ADMIN` 也可解绑自己的绑定（ADMIN 的全量可见性不因解绑丢失）。
- 绑定/解绑前端入口：桌面端 `DeviceBindingModal.vue` 与设置页、Flutter `device_binding_dialog.dart` 与设置页；共享的 `DeviceSummary`（桌面/移动）均显示 `sn`。

### 4.5 配置读取与更新

**`GET /devices/{deviceId}/config`** → ConfigDto。任何登录用户可读。

**`PUT /devices/{deviceId}/config`**（ADMIN）

```json
{"telemetryIntervalMs": 10000, "heartbeatIntervalMs": 30000, "expectedVersion": 1}
```

- `expectedVersion` 必填且等于当前 `configVersion`； `telemetryIntervalMs` 与 `heartbeatIntervalMs` 至少给一个，取值分别为 2000–3600000、5000–600000（整数）。字段类型/范围错误 400；未知字段 400。
- 版本不匹配 409 `CONFIG_VERSION_CONFLICT`，`data` 可带当前 ConfigDto，客户端应刷新后重提。
- 若给定值与当前 desired 完全相同（无实际变化）返回 200 当前 ConfigDto（含原版本、`appliedVersion`），**不递增版本、不写 outbox**。
- 有实际变化时在同一事务把 desired 值写入并 `configVersion+1`，写一条 `config` outbox（`message_type=config`，payload 为完整最新期望快照）；`appliedVersion` 只在收到设备 `config_applied success=true` 后更新。成功 200 返回新 ConfigDto，**不等设备应用成功，不停留等待**。
- 发布失败不回滚 API 成功结果：outbox 保留 PENDING、记录 `CONFIG_PUBLISH_FAILED` 并重试；客户端无需重试 PUT。配置应用结果通过设备事件/WS `config.status` 查询。

### 4.6 遥测

**`GET /devices/{deviceId}/telemetry/latest`** → `TelemetryLatest[]`，按 metric 名升序。仅 `valid=true` 的最近值；`valid=false` 不覆盖旧值也不参与聚合。无数据时为 `[]`。

**`GET /devices/{deviceId}/telemetry/history?metric=&from=&to=&interval=`**

- `metric` 必填，取值 `temperature`、`humidity`、`pressure`、`illuminance`、`presence`。
- `interval` 省略为 `1m`，可取 `raw`、`1m`、`1h`。`to` 省略为服务器当前时间；`from` 省略：`1m` → `to-24h`，`raw` → `to-1h`，`1h` → `to-30d`。`from<to`，否则 400 `VALIDATION_ERROR`。
- 窗口上限：`raw` 最多 2 小时，`1m` 最多 24 小时，`1h` 最多 30 天。超限 400 `VALIDATION_ERROR`，不静默截断。只返回 `valid=true` 的读数；无效读数不写 `iot_telemetry`、不进入 `latest_telemetry`、不进入 API 响应、不参与平均，其原始信封只保留在 `iot_mqtt_message.raw_payload` 供诊断/审计。

`interval=raw`：

```json
{
  "deviceId": "esp32-main", "metric": "temperature", "unit": "celsius",
  "interval": "raw", "from": "2026-12-21T14:00:00.000Z", "to": "2026-12-21T15:00:00.000Z",
  "points": [
    {"recordedAt": "2026-12-21T14:59:55.000Z", "receivedAt": "2026-12-21T14:59:55.100Z", "value": 26.4}
  ]
}
```

`interval=1m` 或 `1h`（数值指标）：

```json
{
  "deviceId": "esp32-main", "metric": "temperature", "unit": "celsius",
  "interval": "1m", "from": "2026-12-21T14:00:00.000Z", "to": "2026-12-21T15:00:00.000Z",
  "points": [
    {"bucketStart": "2026-12-21T14:59:00.000Z", "avg": 26.4, "min": 26.1, "max": 26.8, "count": 12}
  ]
}
```

`metric=presence` 分桶返回 `{"bucketStart","trueCount","totalCount","trueRatio"}`（`trueRatio = trueCount / totalCount`，0–1 的浮点数）。空桶不返回；`count`/`totalCount` 只计有效样本。`unit` 按指标固定（celsius/percent/hPa/lux/boolean）。分桶使用 TimescaleDB `time_bucket` 即时聚合，桶起点按 UTC 对齐；不预建连续聚合，也不把无效值插值成数值。

### 4.7 设备事件

**`GET /devices/{deviceId}/events?eventType=&severity=&from=&to=&page=&size=`** → `PageResult<DeviceEventDto>`。

- `eventType` 可选：`device_boot`、`heartbeat`、`button_pressed`、`config_applied`、`automation_applied`、`automation_executed`、`sensor_fault`。
- `severity` 可选：`INFO`、`WARN`、`ERROR`。`from`/`to` 按设备 `occurredAt` 筛选（闭区间）；缺省不限。
- 默认按 `occurredAt DESC, eventId DESC`。v1.0 不提供事件详情端点（`EVENT_NOT_FOUND` 保留不用）。

### 4.8 命令

**`POST /devices/{deviceId}/commands`**（USER 或 ADMIN）

```json
{
  "component": "ambient_light",
  "action": "setBrightness",
  "params": {"value": 50},
  "timeoutMs": 30000,
  "source": "MOBILE"
}
```

- `component`、`action`、`params` 必填；`timeoutMs` 省略默认 30000（整数 1000–120000）；`source` 省略默认 `API`，只能为 `MOBILE`/`DESKTOP`/`API`。客户端不得指定 `requestedBy`、`automationRuleId`、`commandId`、`status`、`createdAt`、`expiresAt` 等服务器字段（出现即 400 `VALIDATION_ERROR`）。
- 校验顺序与错误码严格按 [COMMAND_SPECIFICATION.md](../protocol/COMMAND_SPECIFICATION.md) §4 与 ERROR_CODES §4：能力不存在 404 `CAPABILITY_NOT_FOUND`；能力禁用 409 `CAPABILITY_DISABLED`；参数语义非法 422 `COMMAND_PARAMS_INVALID`；设备离线 409 `DEVICE_OFFLINE`，均**不创建命令**。未知 `component.action` 在创建端按 `CAPABILITY_NOT_FOUND`（目录白名单）处理，不伪造能力。
- 成功返回 **202 Accepted**，`Location: /api/v1/commands/{commandId}`，`data` 为刚创建的 CommandDto（状态可能已是 `PUBLISHED`，也可能在发布异常后很快变为 `FAILED`）。202 只表示命令已创建并被接受处理，**不表示已执行**；客户端通过轮询 `GET /commands/{commandId}` 或 WS `command.status` 观察终态。v1.0 不提供幂等创建键：同一用户重复点击会创建新的 commandId。
- 服务端事务提交后才发布 MQTT；发布异常/超时不改写为“创建失败”，而是状态机把命令置 `FAILED/COMMAND_PUBLISH_FAILED`。发布成功且收到 PUBACK 后状态转 `PUBLISHED`；其余转移见 COMMAND_SPECIFICATION。
- `source`/`requestedBy` 从 token 与请求体白名单推导；自动化内部创建的命令不出现在此接口的调用者身份中（`source=AUTOMATION`，`requestedBy=null`，`automationRuleId=...`）。

**`GET /commands/{commandId}`** → CommandDto。未知 UUID 返回 404 `COMMAND_NOT_FOUND`。`GET /commands?deviceId=&status=&source=&from=&to=&page=&size=` → `PageResult<CommandDto>`，`from`/`to` 按 `createdAt` 筛选，默认 `createdAt DESC, commandId DESC`。任意登录用户可读所有设备命令（v1.0 统一数据访问模型，见 OPEN_QUESTIONS Q-06）。

### 4.9 自动化规则与日志

规则资源的路径与语义与 [AUTOMATION_PROTOCOL.md](../protocol/AUTOMATION_PROTOCOL.md) §8 完全一致；此处只定义 HTTP 接口。创建/更新/启停/删除均为 ADMIN。

- **`GET /automation/rules?deviceId=&engine=&enabled=&page=&size=`** → `PageResult<RuleDto>`；过滤参数可省略。返回包括 disabled。默认按 `deviceId ASC, engine ASC, priority ASC, ruleId ASC`。
- **`POST /automation/rules`**，body：`{"deviceId":"esp32-main","name":"高温开风扇","description":"...","engine":"DEVICE","enabled":true,"priority":10,"trigger":{...},"condition":{...},"onTrue":[...],"onFalse":[...],"cooldownMs":5000}`。`deviceId/name/priority/trigger/condition/onTrue` 必填；`engine` 缺省 `DEVICE`；`enabled` 缺省 true；`onFalse`/`cooldownMs`/`description` 按规则 schema 可省略。**请求不得带 `ruleId`/`version`/时间戳等服务器字段**（400）。成功 201 + RuleDto；version=1，新规则 ruleId 为服务端 UUID。DEVICE 规则成功后 response 的 `automationVersion` 为设备最新 desired 版本。
- **`GET /automation/rules/{ruleId}`** → RuleDto；已删除/不存在 404 `RULE_NOT_FOUND`。
- **`PUT /automation/rules/{ruleId}`**：完整替换可编辑正文，**body 必须带 `version`**（当前实体版本）；也带 `name/priority/trigger/condition/onTrue/onFalse/cooldownMs/enabled/description`。`deviceId`/`engine` 不可变：PUT 不提供改绑；出现不同 `engine` 或 `deviceId` 已改 → 422 `RULE_SCHEMA_INVALID`（沿用 ERROR_CODES §6，不另造码）。成功 200 + RuleDto，`version` +1；无实际变化的 PUT/PATCH 返回当前 DTO，不消耗版本。
- **`PATCH /automation/rules/{ruleId}`**：顶层字段局部更新，body 必须有 `version`；嵌套对象（trigger/condition 等）出现即整块替换，不做深度合并。结构与语义不合法 422 `RULE_SCHEMA_INVALID`；`version` 不匹配 409 `RULE_VERSION_CONFLICT`，`data` 可带当前规则摘要。
- **`PATCH /automation/rules/{ruleId}/enabled`**，body `{"enabled": true, "version": 3}` → RuleDto。同样受 env 数量上限与乐观锁约束；启用第 17 条 → 409 `RULE_LIMIT_EXCEEDED`（`data` 可带 `{"engine":"DEVICE","limit":16}`）。禁用不删除规则。
- **`DELETE /automation/rules/{ruleId}?version=N`**：成功 200，`data: {"ruleId":"...","deleted":true,"automationVersion":K}`。省略 version → 400；不匹配 → 409。已删除规则再操作 → 404。
- **`GET /automation/logs?deviceId=&ruleId=&engine=&success=&from=&to=&page=&size=`** → `PageResult<AutomationLogDto>`；`from`/`to` 按 `triggeredAt` 闭区间；按 `triggeredAt DESC, logId DESC`。删除规则后仍可按 `ruleId` 查询历史日志（日志不设外键级联）。

规则校验边界（完整定义见 AUTOMATION_PROTOCOL §3–§4）：缺必填或字段/类型/枚举不合法属 422 `RULE_SCHEMA_INVALID`；HTTP 层未知顶层字段、`version` 缺失/非正数属 400 `VALIDATION_ERROR`。`engine=BACKEND` 的规则不走 `automationVersion` 下发，响应中的该字段为 null。一次成功的 DEVICE 规则写操作与 outbox 同事务；如果 MQTT 发布失败，不回滚规则 DTO/版本，只由 outbox 记录重试与失败码。

### 4.10 操作日志

**`GET /operation-logs?userId=&action=&resourceType=&result=&from=&to=&page=&size=`**（ADMIN）→ `PageResult<OperationLogDto>`，按 `createdAt DESC, id DESC`；`from`/`to` 按 `createdAt`。只读，无删除/更新接口。记录范围至少包括：登录成功/失败、用户创建/修改、配置 PUT、自动化规则写操作、命令创建（成功与失败）；不记录密码、token、Authorization 头、传感器原始值长文本。`action` 由后端常量表给出（如 `LOGIN_SUCCESS`、`LOGIN_FAILURE`、`CREATE_COMMAND`、`UPDATE_CONFIG`、`CREATE_RULE`、`UPDATE_RULE`、`DELETE_RULE`）。

## 5. 典型调用顺序

1. `POST /auth/login` 取 token → 客户端保存（生产环境建议内存/系统密钥库；不写日志）。
2. `GET /devices` → `GET /devices/esp32-main` → 展示 online/state/telemetry latest；随后订阅 WebSocket 获取增量（见 [WEBSOCKET_PROTOCOL.md](WEBSOCKET_PROTOCOL.md)）。
3. `POST /devices/esp32-main/commands` 返回 202/commandId → 客户端轮询 `GET /commands/{id}`（≤1s 间隔）或等 WS `command.status`；到达终态后从 `GET /devices/{id}/state` / WS `device.state` 读新状态，不以命令结果直接覆盖整份状态。
4. ADMIN `PUT /config`（带 expectedVersion）→ 响应新 desired configVersion；等待 WS `config.status`/`GET config` 中 `appliedVersion` 追平（可能因离线延后，界面显示“待应用”）。
5. ADMIN 新建/修改 DEVICE 规则 → 响应带 `automationVersion`；同理等待 `automationAppliedVersion` 或 `config.status`/`device.event` 回报。无 MQTT 连接时接口仍 200/201，outbox 重试直到连接恢复。

## 6. 事务与实现注意

- 命令创建：校验 → `INSERT iot_command(status=CREATED)` + 操作日志（可选同事务）→ 提交 → 返回 202 → 发布；任何创建前失败不留记录。PUBACK/ACK/Result 的更新必须带旧状态条件，终态不可逆（详见 COMMAND_SPECIFICATION §6）。
- 配置 PUT：锁设备行 → 检查 `expectedVersion` → 更新 desired + `configVersion+1` + outbox → 提交。仅在 outbox 派发 PUBACK 成功后标 SENT；重试与失败码不影响 PUT 结果。no-op 不占版本。
- 规则写操作：锁设备行检查同设备同 engine enabled 上限 → 按 `version` 乐观锁更新（`UPDATE ... WHERE rule_id=? AND version=?`）→ DEVICE 时 `automationVersion+1` 与 outbox PENDING 同事务 → 提交。BACKEND 不影响 automationVersion/outbox。
- 遥测 history 的聚合结果仅是查询视图，不落预聚合表；数据库表结构、索引、hypertable 与保留策略见 DATABASE_DESIGN。
- 所有接口返回的 `online`、`configVersion`、`automationVersion` 以同一数据库事务快照为准；HTTP 202/200 不等于设备已执行/已应用。

## 7. 验收清单（Contract Test）

- [ ] 未认证/无权限/未知设备/未知命令/未知规则的 HTTP 状态与 `code` 分别正确，且所有失败带 `success=false`、`requestId`、同一 `X-Request-Id`。
- [ ] `GET /devices/{id}` 从未收到 state 时 `state=null`，离线时不隐藏旧 `reportedAt`；`GET state` 与 DeviceView 的 state 来源一致。
- [ ] 配置 `expectedVersion` 冲突 409 且返回当前 ConfigDto；no-op 不增版本；实际变更后 appliedVersion 不变直到 config_applied。
- [ ] telemetry latest 不包含 invalid；history 不返回 invalid 点；时间窗口超限 400；presence 分桶字段为 trueCount/totalCount/trueRatio。
- [ ] 命令创建成功 202，不是 200 也不是执行成功；能力禁用/参数越界/离线分别得到规定码且不落命令；迟到/重复结果遵守 late 规则。
- [ ] 自动化路径为 `/api/v1/automation/rules`，没有 `/api/automation` 旧路径；PUT/PATCH/enabled/DELETE 的 version 冲突均为 409 `RULE_VERSION_CONFLICT`；第 17 条 409 `RULE_LIMIT_EXCEEDED`。
- [ ] `GET /operation-logs` 仅 ADMIN 可读；普通 USER 即使知道 URL 也得到 403 `ACCESS_DENIED`。

## 8. 修订记录

| 日期 | 版本 | 变更 |
| --- | --- | --- |
| 2026-12-21 | 1.0-draft | 初版：与 ERROR_CODES、COMMAND_SPECIFICATION、AUTOMATION_PROTOCOL、DOMAIN_MODEL 对齐 |
| 2026-12-23 | 1.1-phase7 | Phase 7：DeviceSummary 增 sn；新增 `/devices/bind`、`DELETE /devices/{deviceId}/binding`；设备资源对 USER 按绑定隔离（ADMIN 全量）；含绑定 DTO 与错误边界 |
