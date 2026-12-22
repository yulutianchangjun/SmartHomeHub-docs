# 模块设计与依赖关系

> 版本：v1.0 ｜ 配合 [SYSTEM_ARCHITECTURE.md](SYSTEM_ARCHITECTURE.md) ｜ 代码尚未落地，本文定义 Phase 2 起必须遵守的包/目录/职责边界

## 1. 后端模块总览

父工程（建议）：`smart-home-hub-backend`，groupId `com.smartenvhub`，Java 17，Spring Boot 3.x（具体小版本在 Phase 2 通过 start.spring.io/官方 BOM 锁定并记录）。**不创建空壳模块**：按 Phase 2+ 的实现优先级逐步加入，但依赖方向自第一天起遵守下表。

| 模块 | 核心职责 | 允许依赖（编译期） | 明确禁止 |
|---|---|---|---|
| `iot-app-common` | 协议常量/枚举、Envelope 与各 payload、TopicCatalog、错误码、领域事件类、跨模块端口接口（`MqttPublisherPort`）、通用工具 | 无业务模块 | 依赖 Spring Web/数据库/其他业务模块 |
| `iot-app-framework` | Spring Security 配置、JWT 生成/校验过滤、PasswordEncoder、全局异常处理与统一响应、Jackson/OpenAPI/CORS/MyBatis-Plus 配置、RequestId | common | 依赖业务模块（通过接口/动态 Bean 解耦） |
| `iot-app-system` | 用户、登录、角色、`sys_user`；操作日志注解/切面/服务/查询 | common, framework | 依赖 device/command 等业务 |
| `iot-app-mqtt` | Paho 客户端生命周期、订阅/发布、重连、报文解码与 JSON Schema 校验、入站 messageId 去重、按类型分发 Spring 事件；实现 `MqttPublisherPort` | common | 直接调用其他模块 Mapper；在回调里做长事务 |
| `iot-app-device` | 设备信息、能力、配置（desired/applied）、最新状态快照、availability、设备事件 | common | 发布 MQTT 原语（经端口）；依赖 command/automation |
| `iot-app-command` | 命令创建/能力与参数校验/发布/状态机/ACK/Result/超时/离线失败/查询 | common, device | 直接操作 MQTT 客户端 |
| `iot-app-telemetry` | 遥测校验/落库、最新有效值、历史/聚合查询 | common | 直接读 MQTT 物理帧 |
| `iot-app-automation` | 规则 CRUD/校验/版本/启用、DEVICE 规则集下发、BACKEND 遥测条件评估、执行日志 | common, device, telemetry, command | 直接操作 ESP32 GPIO；直接调用 MQTT 客户端（经端口/outbox） |
| `iot-app-websocket` | STOMP 端点/鉴权、订阅授权、业务事件 → 规范化 WS 事件推送 | common, framework | 查询业务 Mapper 拼装原始数据库行 |
| `iot-app-boot` | `@SpringBootApplication`、`application*.yml`、装配、资源、迁移入口 | 全部模块 | 业务逻辑、Controller |

### 1.1 依赖图（无环）

`common ← framework ← system ← boot`；`common ← mqtt/device/telemetry ← boot`；`common ← websocket,framework ← websocket`；`device ← command ← automation`；`device, telemetry, command ← automation`；所有模块由 `boot` 汇聚。实现方式：

- 端口接口放 `com.smartenvhub.common.port`（如 `MqttPublisherPort`、`MessageIdGenerator`），实现放 `iot-app-mqtt`。
- 跨模块异步事件放 `com.smartenvhub.common.event`，消费用 `@TransactionalEventListener(phase = AFTER_COMMIT)` 或 `@EventListener`（按是否需要事务）。
- `iot-app-command` 只调用 `DeviceQueryService`（设备存在/在线/能力读取）与 `MqttPublisherPort`；`iot-app-device` 不反向调用 command。`iot-app-automation` 调用 command 的 `CommandApplicationService.create(...)`，反向靠领域事件。
- `iot-app-websocket` 只听 Spring 事件；事件应携带已组装好的 DTO/视图，避免 websocket 回查其他模块。若需要补充视图，可在事件中携带完整 `payload`。

### 1.2 各模块关键包与类（职责级设计，非最终代码）

**common**：`common.protocol`（`MqttEnvelope`、`MessageType`、`CommandData`、`CommandAckData`、`CommandResultData`、`TelemetryData`、`StateData`、`EventData`、`ConfigData`、`AutomationData`、`ComponentId`、`ActionName`、`TopicCatalog`）；`common.error`（`ErrorCode`、`BusinessException`、`ErrorResponse`）；`common.event`（§DOMAIN §4 的事件）；`common.port`（`MqttPublisherPort`、`PublishOptions`）；`common.validation`（参数 schema 校验抽象）。**所有主题/命令名/错误码只在此定义一次，禁止业务代码散落字符串。**

**framework**：`framework.security`（`SecurityConfig`、`JwtService`、`JwtAuthenticationFilter`、`SecurityUtils`；`JwtService` 只依赖密钥/过期配置与用户声明，不依赖 `system`）；`framework.web`（`ApiResponse<T>`、`PageResult<T>`、`GlobalExceptionHandler`、`RequestIdFilter`、`CorsProperties`）；`framework.config`（Jackson：UTC/ISO-8601；OpenAPI；MyBatis-Plus 分页/自动填充）。`SecurityConfig` 通过 Spring 注入 `UserDetailsService`，实现类在 system。白名单仅：`POST /api/v1/auth/login`、`GET /api/v1/health`、WS 握手/CONNECT 认证前路径。

**system**：`system.user`（`SysUser` / Mapper / `UserDetailsServiceImpl`）；`system.auth`（`AuthController` `/api/v1/auth/login`,`/me`、`AuthService` 校验 BCrypt → 签发 JWT）；`system.log`（`OperationLog` / Mapper / `OperationLogService` / `OperationLogController` / `OperationLogAspect`）。初始管理员只从环境变量引导创建（Q-06），不写死密码。操作日志注解 `@OperationLog(action=..., resourceType=...)` 放 common；Aspect 用 SpEL 提取资源 id；记录失败也落日志（错误码/结果 FAILURE）。

**device**：`device.application`（`DeviceQueryService`、`DeviceStateService`、`DeviceConfigService`、`DeviceAvailabilityService`、`DeviceEventService`、`CapabilityService`、`DeviceCommandGuard`）；`device.interfaces`（`DeviceController`、`DeviceConfigController`、`DeviceEventController`…）；`device.infrastructure`（MyBatis-Plus Mapper/Entity、DO→DTO assembler）。职责：维护 `iot_device*`；处理 `StateReportedEvent` 完整替换快照；`AvailabilityReportedEvent`/LWT/心跳超时；`config_applied`/`automation_applied` 更新 appliedVersion；更新 `lastSeenAt`。PUT 配置：锁设备行并检查 `expectedVersion` → 有实际变化才 `config_version+1`、同事务把同 topic 旧 PENDING outbox 置 `SUPERSEDED` 并插入新 config outbox PENDING（retained）→ 提交返回 200；由 outbox dispatcher 在提交后发布，不改 `appliedVersion`，`appliedVersion` 仅在 `config_applied success=true` 时更新。不直接 `new` MQTT 客户端。

**mqtt**：`mqtt.config`（`MqttProperties`：uri/clientId/username/password/keepAlive/默认QoS 等，全部可环境变量覆盖）；`mqtt.client`（Paho `MqttAsyncClient`/`MqttClient` 封装 `MqttClientManager`：connect/retry/resubscribe/last-will 配置，连接状态事件）；`mqtt.codec`（Envelope 编解码、JSON Schema 校验、messageId 生成、payload 大小限制）；`mqtt.application`（`MqttMessageRouter`、`MessageDedupService`、`InboundMessageDispatcher`、`MqttOutboundPublisher`）。处理链：收到原始消息 → 长度/topic 合法性 → JSON 解析 → envelope schema → 按 type 的 data schema → 业务时间戳合理性（如有）→ `INSERT iot_mqtt_message ... ON CONFLICT DO NOTHING`（0 行=重复→丢）→ 发布具体 `*ReceivedEvent`。**校验失败只记日志/指标，不抛到 Paho 回调**。出站 PublishOptions 含 qos/retain/expiry；Paho PUBACK 回调触发 `CommandPublishedEvent`。

**command**：`command.application`（`CommandApplicationService` 创建与查询、`CommandLifecycleService` 状态迁移、`CommandTimeoutScheduler`、`CommandResultHandler`、`CommandAckHandler`）；`command.domain`（`CommandStatus`、迁移规则、`CommandValidator`）；`command.interfaces`（`CommandController`）；`command.infrastructure`（Mapper、Entity、`CommandRepository`）。`createCommand` 顺序：取当前用户 → 校验设备在线 → capability/params → 计算 `expiresAt` → 插入 `iot_command(CREATED)` 并提交 → 返回 202 → 提交后经 `MqttPublisherPort` 异步发布 Envelope(command)（**命令不走 outbox**）→ Broker PUBACK 成功回调→PUBLISHED；publish 异常/未收到 Broker PUBACK→FAILED(`COMMAND_PUBLISH_FAILED`)。请求线程不等待设备 ACK/Result。**状态迁移集中在 `CommandLifecycleService`**（乐观条件 UPDATE `WHERE status IN (...)`），其他模块不能直接改 `iot_command.status`。

**telemetry**：`telemetry.application`（`TelemetryIngestService`、`TelemetryQueryService`）；`telemetry.interfaces`（`TelemetryController`）；`telemetry.infrastructure`（Mapper：insert batch、latest valid、time_bucket 聚合 SQL）。接 `TelemetryReceivedEvent`：按 metric catalog 校验（名称/单位/值域/valid）；只把有效值入 `value`，invalid 行 `value NULL`；一 messageId 多行由 MQTT 去重保证不重；同事务批量 insert。`latest` 取各 metric 最新 valid 样本；`history` 仅返回 valid；`interval=raw/1m/1h` 时 raw 直接查，聚合用 `time_bucket` + avg/min/max/count。索引按 `(device_id, metric, recorded_at DESC)`。

**automation**：`automation.application`（`AutomationRuleService`、`DeviceRuleSyncService`、`BackendRuleEvaluator`、`BackendActionDispatcher`、`AutomationLogService`）；`automation.interfaces`（`AutomationController`）；`automation.infrastructure`（规则/日志/运行态 Mapper、`DeviceRuleSnapshotBuilder`、outbox 写入）。**v1.0 没有 schedule/cron/时间触发，也没有 AutomationScheduler 或 ThreadPoolTaskScheduler 规则注册**。`DeviceRuleSyncService` 唯一负责在规则写事务中生成 DEVICE 快照 payload、递增设备 `automation_version`、把同主题旧 PENDING 置 `SUPERSEDED` 并插入 `iot_mqtt_outbox`（retain true，QoS1）；真正的 publish 由统一 outbox dispatcher 在提交后异步执行。后端规则只由遥测入站触发（事务提交后）：读取该条有效遥测与 `iot_automation_runtime` → 边沿/迟滞/冷却 → 逐动作调 `CommandApplicationService.createCommand(source=AUTOMATION, requestedBy=null, automationRuleId)` → 写 `iot_automation_log`（detail 含触发值、命令 ID、错误码）→ AFTER_COMMIT 发 `AutomationExecutedEvent`。`iot_automation_runtime` 缺失行按 `active=false`、`last_triggered_at=NULL` 初始化；不存在“首条只建基线”的例外。设备端 `event automation_executed` 到达时写日志（engine=DEVICE，rule version 来自设备上报，必须验证与已知规则/版本对应）。

**websocket**：`websocket.config`（`WebSocketConfig implements WebSocketMessageBrokerConfigurer`：endpoint `/ws/v1`、simple broker、`/topic` 前缀、`setUserDestinationPrefix` 可选、心跳 10s/10s）；`websocket.security`（`StompAuthChannelInterceptor`：CONNECT 校验 `Authorization: Bearer`，设置 Principal；SUBSCRIBE 校验目的前缀/deviceId 参数）；`websocket.application`（`RealtimePushListener` 收听各事件并 `SimpMessagingTemplate.convertAndSend`；DTO 在 `common`/本模块定义，统一 `WsEvent` 结构）；`websocket.interfaces`（可无）。**只推送 AFTER_COMMIT 后数据**；推送失败只 log，不回滚业务。

**boot**：`com.smartenvhub.SmartEnvHubApplication`；`application.yml`、`application-dev.yml`（不含明文凭据，`${ENV}` 引用）；`resources/db/migration/` 或以 `schema.sql` 初始化（Phase 2 验证 Flyway 与 PostgreSQL/TimescaleDB 兼容后再定）；`bootstrap` 初始管理员（从 env，仅当表空）；配置 binder。`iot-app-boot` 不写 Controller/Service。

### 1.3 事务与事件原则

- config 与 DEVICE automation 的 desired 更新及 outbox PENDING 必须在同一业务事务内；命令仅 INSERT `iot_command(CREATED)` 后提交，再由 MQTT 出站异步 publish（**命令不走 outbox**；publish 失败转 FAILED/`COMMAND_PUBLISH_FAILED`）。所有 MQTT 网络 I/O 都在事务提交后，不在数据库事务中等待网络 I/O。
- 事件消费用 `@TransactionalEventListener(AFTER_COMMIT)` 推送 WS 或触发后续；监听方法捕获异常，避免影响上游已完成的事务。
- 同一命令的 ACK/Result 并发到达：对 `iot_command` 用带状态条件的 UPDATE + 行锁/乐观并发，只有一个成功；重复返回 0 行则按幂等丢弃。超时任务批量扫描 `status IN (...非终态...) AND expires_at < now`，用条件更新保证与 Result 竞争时只有一个终态胜出。

## 2. 后端关键接口/端口（概念签名）

```java
public interface MqttPublisherPort {
    /** Publish one JSON message; callback/listener reports PUBACK or failure. Never blocks request thread on device result. */
    PublishHandle publish(String topic, String payloadJson, PublishOptions options);
}
```
- `PublishOptions(qos, retain, messageExpirySeconds?, contentType="application/json")`；底层按 MQTT5 支持情况设置 properties（见 MQTT_PROTOCOL §8）。
- 生成 messageId 用 `UUID.randomUUID()`；commandId 也 UUID v4（36 字符，lowercase）；业务 ID 与 messageId 不得复用同一个值。
- 跨模块事件类不可含 Mapper 实体；用不可变 record/DTO。事件名/字段必须在 `common` 明确定义；改动需同步 `MESSAGE_SCHEMA.md` / `DOMAIN_MODEL.md`。

## 3. ESP32 固件模块设计

### 3.1 目录（遵循任务书建议并补细节）

```text
hardware_code/
├── platformio.ini                 # env: esp32dev (board 以实际 ESP32-WROOM-32 DOIT 为准)；lib_deps 验证后固定
├── include/
│   ├── config/                    # BoardPins.h, ProtocolConstants.h, DefaultConfig.h
│   └── interfaces/                # ICommand.h, ISensor.h, IOutputComponent.h 等纯接口
├── src/
│   ├── main.cpp                   # setup(): init managers/tasks；loop(): 仅 vTaskDelay/yield，不塞业务
│   ├── core/                      # DeviceController, CommandManager, CommandRegistry, StateManager, EventBus
│   ├── network/                   # WifiManager, TimeSync(SNTP), NetworkTask
│   ├── mqtt/                      # MqttClientManager, EnvelopeBuilder/Parser, MqttDispatcher
│   ├── command/                   # 7 类 Command 对象（见 COMMAND_SPECIFICATION）
│   ├── components/
│   │   ├── fan/ ambient_light/ buzzer/ display/ buttons/
│   │   └── sensors/               # aht20, bmp280, bh1750, ld2410c 驱动 + 四个传感器 Manager
│   ├── automation/                # DeviceRuleStore, RuleEvaluator, AutomationEngine
│   ├── state/                     # DeviceState 数据类、StateRepository(内存)、JSON 映射
│   └── storage/                   # NvsStore, ConfigStore, AutomationStore, BootId 等
├── test/                          # 后续 native/单元测试（Phase 3+）
└── docs/README 不放在这里，文档统一在仓库 docs/
```

`platformio.ini` 的 `board`、库名与版本将在 Phase 2 用真实板卡和 pio 工具链确认后固定并记录；**不能假定某个 MQTT 库天然支持 MQTT 5.0 全部 properties**（见 §3.8）。

### 3.2 分层与依赖

```mermaid
flowchart TD
  MQTT["mqtt/ 网络层<br/>MqttClientManager · Parser · Dispatcher"] --> NET["network/<br/>WifiManager · SNTP"]
  MQTT --> CM["core/CommandManager<br/>CommandRegistry"]
  CM --> CMD["command/*Command<br/>ICommand 实现"]
  CMD --> COMP["components/*Manager<br/>Fan · AmbientLight · Buzzer · Display · Sensors · PhysicalButtons"]
  COMP --> DRV["硬件驱动<br/>GPIO · I²C · RMT · ADC-free"]
  ST["state/StateManager"] --- CM
  ST --- COMP
  ST --- MQTT
  AUTO["automation/AutomationEngine"] --> CM
  UI["UiTask<br/>PhysicalButtons + Display"] --> CM
  SENSOR["SensorTask"] --> COMP
  SENSOR --> AUTO
  SENSOR --> ST
  NVS["storage/NvsStore"] --- ST
  NVS --- AUTO
  NVS --- CM
```

- **禁止**：MQTT 层直接 `digitalWrite`，UART callbacks 直接操作 Manager，Command 对象直接调用 `ledcWrite`/`digitalWrite`，组件 Manager 直接拼 JSON。Manager 负责业务状态并把输出应用交给 Driver；Driver 是纯硬件适配（`IActuatorDriver` 等）；上层只通过 Manager 接口。
- **状态管理**：`StateManager` 是唯一内存状态源（`DeviceState`，所有字段），用 `SemaphoreHandle_t`/mutex 保护。它提供只读 `snapshot()` 与由 Command 执行成功后调用的 `applyXxx()` 方法；每次变化递增 `stateRevision` 并置 dirty 标记请求发布快照。UI 与遥测只能读快照，不能直接改状态。
- **命令接口**（任务书原文，须保持一致）：
```cpp
class ICommand {
public:
    virtual ~ICommand() = default;
    virtual bool execute() = 0;
};
```
  每个具体命令对象封装**已校验的参数**（如 `FanSetPowerCommand(Fan&, bool value)`），`execute()` 调对应 Manager 的方法并返回硬件动作是否成功。命令对象不负责 JSON/ MQTT/状态发布；这些由 `CommandManager` 统一。
- **CommandRegistry**：启动时把键 `"<component>.<action>"` 映射到工厂；未知键拒绝。`CommandManager::handleIncoming(messageId, correlationId, component, action, params, expiresAt)`：校验 → 去重命中则重发缓存 ACK/Result → 验过期/参数 → 入 `CommandTask` 队列 → 发 ACK(received, accepted) → 按注册表构建 `ICommand` → 可选 ACK(executing) → 执行 → 读取对应组件新状态 → 回填 `StateManager`（若变更）→ 发 Result（成功 success=true, state=完整组件状态）→ 若状态改变尽快发新 state 快照。
- **线程模型**：`CommandManager` 只在 `CommandTask` 上下文创建/执行命令；其他任务不得同时执行硬件动作（保证串行与幂等）。Command 参数非法/过期 → ACK accepted=false + code，不执行。执行失败 → Result success=false + error.code，ACK 已接受过不能改成拒绝。

### 3.3 组件 Manager 职责与业务接口

| 业务名（对外） | 类（建议） | 硬件驱动 | 业务方法 / 语义 |
|---|---|---|---|
| Fan | `Fan` / `FanManager` | `FanDriver`：GPIO26，推挽输出；init 先 LOW | `setPower(bool)`；HIGH→AO3400A 导通→风扇转；无转速反馈，状态 `{"power":bool}` |
| AmbientLight | `AmbientLight` | `Ws2812bDriver`：GPIO23→SN74AHCT125D→WS2812B；单像素 | `setPower(bool)`、`setBrightness(0..100)`、`setColor(r,g,b 0..255)`；保存 power/brightness/color；实际 RGB 输出 = `power ? round(color*max(brightness,0)/100) : 0`；亮度 0 时输出灭但 power 值可保持 true；无回读 |
| Buzzer | `Buzzer` | `BuzzerDriver`：GPIO25，经 R1/S8050 驱动有源蜂鸣器 | `setPower(bool)`；HIGH 响、LOW 停；固定 2.4kHz，无 tone/volume；状态 `{"power":bool}` |
| Display | `Display` | `Ssd1306Driver`：I²C，SSD1306 显示 on/off（0xAE/0xAF）+ 本地渲染 | `setPower(bool)` **逻辑显示开关**；VCC 不可断；状态 `{"power":bool}`；显示温湿度/气压/光照/presence/网络与模式等（本地） |
| TemperatureHumidity | `TemperatureHumidity` | AHT20 over I²C（0x38 待扫描确认） | 周期读取 temperature(°C)、humidity(%)；失败/越界→该 metric `valid:false` 且不带 value |
| AtmosphericPressure | `AtmosphericPressure` | BMP280 over I²C（0x76/0x77 待扫描） | 只上报 pressure(hPa)，不使用 BMP280 温度作为主温度 |
| AmbientLightSensor | `AmbientLightSensor` | GY-302 BH1750 over I²C（0x23） | 上报 illuminance(lux) |
| PresenceDetection | `PresenceDetection` | LD2410C OUT→GPIO27（数字量，去抖/最短确认） | 上报 presence(bool)；v1.0 不使用 UART（Q-09/C-02） |
| PhysicalButtons | `PhysicalButtons` | 3 路 GPIO 输入 INPUT_PULLUP，按下 LOW | 去抖 50ms，产生 `mode/up/down` 按键事件给 UiTask；默认动作见 Q-05；B3 暂缓 Q-01 |
| DeviceController | `DeviceController` | 组合上述 + `DeviceState` | 初始化顺序、版本信息、启动/状态协调；不直接绕 Command |

- **I²C 共享总线**：AHT20、BMP280、BH1750、SSD1306 共用 GPIO21/22。`SensorTask` 与 `UiTask` 的 I²C 访问必须经同一个 `TwoWire` 总线互斥锁；每次读有超时，失败快速返回，不允许永久阻塞。建议 I²C 频率按实际接线/模块上限选择（100k/400k 实测），Phase 2 做扫描确认地址。
- **启动安全**：FanDriver init 先把 GPIO26 设 LOW（R2 已有 10k 下拉）；Buzzer init LOW；WS2812B 上电全灭后不载入旧输出状态（输出状态不跨重启持久化，默认 power=false/brightness=100/白色）；Display 逻辑开显示但内容稍后刷新；mode 默认 automatic。默认值、持久化边界与重启规则见 `protocol/DEVICE_STATE.md` §3（Q-14）。严禁上电毛刺误触发。
- **传感器失败语义**：单次读取失败或值超出协议范围 → 该项 `valid:false`，不写入 `value`，不要用 0/上一次值冒充新值；可以发 `event sensor_fault`（仅诊断）。修复后继续正常读数。

### 3.4 任务/队列模型（FreeRTOS on Arduino ESP32）

| 任务 | 主要职责 | 等待/触发 | 阻塞约束 |
|---|---|---|---|
| `NetworkTask`（含 MQTT 所有者） | Wi-Fi 重连、SNTP、MQTT 连接/重连/保活、订阅、收发报文 | 事件位/队列 + keepalive | 仅此任务调用 MQTT client 的 API；回调只入队 |
| `SensorTask` | 按 `telemetryIntervalMs` 读传感器、组装 telemetry 入站内部队列、将有效读数交给 AutomationEngine 触发评估 | 周期 `vTaskDelay`/通知 | I²C 读有超时，不让其他任务无限等 |
| `CommandTask` | 消费入站 command 队列：去重、校验、创建/执行 Command、产出 ACK/Result | inbound queue | 一次只执行一个 command；不阻塞在 MQTT 网络等待 |
| `AutomationTask` | 消费 telemetry 更新；在 `mode==automatic` 时评估规则并执行动作、发 automation_executed | 遥测通知/队列 | 规则数量上限 16；评估快照，不在持锁期间做 I/O 长操作 |
| `UiTask` | 按键扫描/去抖（50ms）、模式/亮度本地调整、OLED 刷新 | 周期/事件 | OLED I²C 与 SensorTask 共享总线锁；不阻塞 CommandTask |
| `loop()` | 仅 `vTaskDelay(portMAX_DELAY/1s)` 等 yield | — | 不得把主循环当业务执行线程 |

- **队列**：全部 `xQueueCreate` 有界；建议初值 Inbound 8 条（每条最大 4KB 的固定缓冲/池化）、Outbound 16 条、Telemetry 内部事件 4 条；Phase 2 实测调。满时：控制入站丢弃并记录原因（QoS1 会重投/由后端超时）；出站重要 ACK/Result 优先，按 message 去重；绝不无界 malloc。
- **发队列**：`MqttClientManager` 单一发送入口 `enqueue(OutboundMessage)`，NetworkTask 取出后调用 Paho publish；QoS1 publish 失败/离线→返回到重试环（有界次数/过期丢弃），**不阻塞 CommandTask**。离线期间遥测不补发历史（不伪造历史），恢复后只发最新 state 与 availability；有界缓存中未过期的命令 ack/result 可尝试一次，过期即丢弃。
- **同步**：StateManager 互斥；I2C 总线互斥；日志（串口）用无阻塞/短临界；所有任务栈大小在 Phase 2 通过 `uxTaskGetStackHighWaterMark` 验证（先给安全初值，实测再调）。
- **看门狗**：启用任务看门狗策略在 Phase 2 决定并验证，长 I/O 要喂狗或分片；不得因看门狗重启循环导致严重数据问题。

### 3.5 MQTT 层（设备）

- `MqttClientManager`：加载 env/secret 配置（Wi-Fi SSID/密码、Broker URI、设备账号、CA），连接参数：clientId `device-esp32-main`、MQTT 5 Clean Start=1 且 Session Expiry Interval=0（每次重连重新订阅）、keepAlive 30s、LWT=保留 availability offline 消息（**每次 CONNECT 都新生成该 LWT 信封的 messageId 和其他消息 ID**；payload 模板预先构造，不能跨连接复用同一 messageId，否则第二次 LWT 会被后端去重丢弃），自动重连退避 1→2→4…→60s（带 jitter）；连接成功回调触发“onConnected”事件。MQTT 5 的具体 property 以 Phase 2 客户端探针为准。
- 连接成功后顺序（NetworkTask）：MQTT `CONNECT` 成功 → **先等待 SNTP 校时成功**（失败则重试，期间不订阅 command、不发布 online/state/telemetry）→ `subscribe(command, qos1)` → `subscribe(config, qos1)` → `subscribe(automation, qos1)` → `publish(availability online retained, qos1)` → 发布 `state` 快照（retained, qos1）→ 开始按间隔遥测；retained config/automation 到达后依次应用并回 event。
- `MessageParser`：按 `MESSAGE_SCHEMA` 严格校验 envelope（版本/字段/类型/大小 ≤4KB）；解析 JSON 文档需控制堆内存，解析后释放；未知 type/非法字段记录并忽略（command 除外：若 envelope 可关联则回 NACK 错误码）。命令处理必须检查 `data.expiresAt`（与当前已同步 UTC 比较），过期不执行。**设备没有同步时间之前不处理、不执行 command**；上面的连接顺序保证设备在 SNTP 成功之后才订阅 command 且才发布 online，后端不会向未在线设备下发。若在同步前意外收到 command，只丢弃并记录，不进入执行路径、不发布伪造结果。
- `MqttDispatcher`：仅把已解析的 command/ config/ automation 放进对应队列或调用配置应用（配置应用可做于 NetworkTask/CommandTask 但必须串行）。不在 Paho 回调里做重活。
- 入站去重：`CommandManager` 内存环保存最近 N（建议 32）个已处理 `messageId` → 原 ACK/Result（按 messageId 找）；重复到达时仅重发缓存结果、不再执行。设备重启后缓存清空，重启前命令由后端超时处理，不保证跨重启去重（文档明确）；固件用启动 nonce 保证 messageId 跨重启不重复。 
- 遥测/状态/事件发布为 QoS1（非 retain）；availability/state/config/automation 为 retain（见 Topic 文档）。内容编码 UTF-8 JSON。

### 3.6 配置、自动化与存储（设备）

- `ConfigStore`/`AutomationStore` 使用 NVS（Preferences）：存 `configVersion` + config JSON（或结构体）、`automationVersion` + 规则集 JSON；保存前后做长度/校验（如 CRC/JSON 反序列化校验），写失败回滚/不切换内存版本，回 event success=false + `CONFIG_APPLY_FAILED`/`AUTOMATION_APPLY_FAILED`。NVS 只有收到更高版本才写；**不要每次遥测写 NVS** 以免磨损。
- 启动载入 NVS → 校验 → 内存 → 失效/缺失使用 compile-time 默认值（记录故障事件可选）。
- `AutomationEngine`：在 `mode==automatic` 时对每条有效 telemetry 更新触发状态；规则评估与边沿/迟滞见 [AUTOMATION_PROTOCOL.md](../protocol/AUTOMATION_PROTOCOL.md)。命中时调用 CommandManager 的内部执行接口（生成内部 correlationId/不走 MQTT command，不发送 command_ack/result；不伪造用户命令），然后 publish `event automation_executed`。本地规则执行不应依赖 Broker 在线。进入 automatic 时重置边沿状态并按当前有效测量评估一次（会触发当前成立条件的 activated 边沿）。`manual` 模式忽略触发且不改变既有输出。规则/模式变化不自动撤销已执行动作，除非规则的新边沿动作明确要求。
- 版本化应用：若收到 `configVersion <= appliedVersion` 的重复 retained，只回 `config_applied`（success=true，当前版本）不重复写；`automationVersion` 同理。若版本较高于当前：先完整校验/应用成功后原子切换；失败保持旧版本并回 success=false。
- 日志：串口可选调试，不依赖；事件/结果均通过 MQTT 回报供后端日志。

### 3.7 固件错误处理

- 传感器读取失败：valid:false，不崩溃；连续失败计数与恢复；若需要可 `sensor_fault` 事件（限流）。
- JSON 过大/溢出/字段错：丢弃并计数；堆内存不足以不重启为默认（记录），关键路径避免 String 失控拷贝。
- OTA 不在 v1.0 范围。
- 内存/任务泄漏：队列、缓冲区固定生命周期；Phase 7 长跑检查 heap 最低水位。

### 3.8 依赖/版本（Phase 2 第一件事验证，不在 Phase 1 定死）

- 需验证项目：Arduino core for ESP32 版本（ArduinoJson、MQTT 5.0 客户端、传感器/OLED/WS2812B 库、RMT 驱动兼容性）、PlatformIO 包、`c++17` 编译选项。**先做一个 MQTT 5.0 能力探针**（CONNECT properties、Message Expiry Interval、Clean Start/Session Expiry、LWT、PUBACK callback、QoS1 重复投递）并记录结果；若库不支持某 property → 使用应用层等价机制（`expiresAt` + 后端超时；应用层去重），**不得声称已用不支持的 MQTT 特性**。
- 依赖版本写入 `platformio.ini` 并锁死；结论更新 `DEVELOPMENT_ENVIRONMENT.md`。

## 4. Flutter 移动端设计（Phase 5）

目录遵循任务书：`lib/core/{network,websocket,config,error}`、`lib/features/{dashboard,environment,device_control,automation,settings}`、`lib/data/{models,repositories,services}`、`lib/main.dart`。

- **分层**：`features/.../presentation`（Widget/Page）→ `providers/controllers`（Riverpod）→ `data/repositories` → `services`（`ApiClient` dio/http、`SocketService` STOMP over WebSocket、`SecureStorage`）→ `models`（与 REST DTO 一一对应，枚举用统一名）。禁止在 Widget 里拼 URL/JSON 或解析原始 MQTT；JSON 字段名取自 API 文档。
- **状态**：每个页面 `AsyncValue` 处理 loading/data/error；连接状态单独 provider。设备真实状态与命令操作状态分离：点击后只进入 `pending`（显示发送中 spinner/按钮禁用），收到 WS `command.status` 或重新 GET 后更新；离线设备禁用控制按钮并显示离线条。WS 断线：指数退避重连 → 重连成功后全量拉 state/telemetry/rules 并重新订阅。 
- **页面最小范围**：Dashboard（概览/在线/环境/KPI）；Environment（温湿度/气压/光照历史、时间范围、图表用 fl_chart）；Device Control（fan 开关、灯开关/亮度滑块/颜色、buzzer/display 如允许）；Automation（规则列表、启停、创建/编辑简单表单）；Settings（服务器地址、登录/退出、用户信息）。 
- 权限/错误：401 → 重新登录；403/404/409/422 按统一错误码显示文案；网络错误可重试；不要乐观覆盖设备状态。

## 5. Tauri 桌面端设计（Phase 6）

目录遵循任务书：`src/{components,features/{dashboard,devices,environment,automation,history,settings},stores,services}`、`src/main.ts`、`src-tauri/{src/{main.rs,lib.rs,commands/}}`。

- Rust：只做桌面系统能力与暴露 Tauri commands（窗口/文件保存/通知等可选）；**不实现 MQTT**。`services` 封装 HTTP REST；`Pinia stores` 存认证/设备/实时事件；ECharts 做 history 聚合图；Naive UI 组件；Lucide 图标。 
- 流程：启动 → 读配置（后端地址）→ 登录/恢复 token → 拉取设备/状态/规则 → 订阅 WS → 断线重连+重拉快照。操作日志页（ADMIN）调用 `/operation-logs`；普通用户隐藏入口。批量控制（若有）逐条命令并展示每条状态，不假设全部成功。
- 与移动端共用同一套 REST/WS 契约和错误码；跨端 UI 设计规范（design tokens）在 Phase 5 前补 `docs/design_system/`（任务书建议，不属 Phase 1 必交付），Phase 1 仅约定界面必须区分 device state 与 command status（见任务书 UI 约束）。

## 6. 跨端一致性检查清单（实现前）

1. 任何接口/命令/字段的新增先改 `docs/protocol`/`api` 并更新 schema；四端从同一文档复制常量/枚举，命名一致（snake_case 协议，camelCase REST/JSON API 的 Java/TS/Dart 习惯需在 DTO 映射明确）。
2. 不允许把 `component`/`action`/`errorCode`/topic 字符串散落在业务代码；后端 `common`、固件 `ProtocolConstants`、客户端生成/手写常量均引用同一值集。
3. 新硬件能力 → 先确认硬件存在 + 更新 `HARDWARE_COMPONENTS.md`/`GPIO_MAPPING.md`/`COMMAND_SPECIFICATION.md` → 再实现 Manager/Command/能力数据。
4. 测试门禁：协议 schema 校验；命令状态机单测；重复/超时/离线/重连；本地自动化的断网测试。
