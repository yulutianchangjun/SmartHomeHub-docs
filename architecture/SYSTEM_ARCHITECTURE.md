# Smart Environment Hub 系统架构

> 版本：v1.0（Phase 1）｜ 状态：待确认 ｜ 规范依据：`docs/init_project_doc.md`、`docs/PROJECT_AUDIT.md`

## 1. 目标与原则

构建一个**架构清晰、模块解耦、协议统一、可持续扩展**的端云协同 IoT 系统：ESP32 负责实时感知、执行、本地反馈与断网可用的基础自动化；Spring Boot 是唯一业务入口，负责设备、命令、遥测、自动化、日志与实时推送；Flutter / Tauri 桌面端只消费后端 HTTP + WebSocket API。

设计原则：

1. **单一事实来源**：设备状态取自 ESP32 上报的完整状态快照；遥测只取有效测量；命令执行结果以设备 `command_result` 为准。MQTT Publish/PUBACK 不等于执行成功。
2. **分层与依赖倒置**：表现层不碰协议细节，协议层不碰 GPIO，领域/应用层不依赖具体传输。命令由 Command 对象封装，组件 Manager 封装硬件能力。
3. **契约先行**：Topic、Envelope、字段名、错误码、时间格式、状态模型、REST DTO 在 Phase 1 固化；代码与文档必须同步，变更先改文档并升版本。
4. **简单优先、按需演进**：单实例模块化单体；不引入 Redis/Kafka/微服务；PostgreSQL + TimescaleDB 同时承担关系与时序数据；规则引擎分本地/远程，各司其职。
5. **安全默认**：TLS、禁止匿名 MQTT、最小权限 ACL、JWT、BCrypt、凭据只走环境变量/忽略文件。
6. **可验证增量**：先风扇贯通全链路，再扩传感器与自动化、移动端、桌面端。

## 2. 总体架构图

```mermaid
flowchart TB
    subgraph CLIENT["客户端（不直连 MQTT / 不直连 ESP32）"]
        M["Flutter Mobile<br/>Riverpod · Material 3"]
        D["Tauri Desktop<br/>Vue 3 · Pinia · ECharts"]
    end

    subgraph BACKEND["Spring Boot 3 后端（唯一业务入口，单实例 v1.0）"]
        HTTP["REST /api/v1<br/>Spring Security JWT"]
        WS["Spring WebSocket / STOMP<br/>/ws/v1"]
        APP["业务模块<br/>system · device · command · telemetry · automation"]
        BEV["Spring 事件总线 ApplicationEvent + AFTER_COMMIT"]
        MQ["iot-app-mqtt<br/>Eclipse Paho · 收发/校验/去重/分发"]
        DB[("PostgreSQL 16 + TimescaleDB<br/>业务表 + iot_telemetry hypertable")]
    end

    B["EMQX Cloud / 本地 EMQX (开发)<br/>MQTT 5.0 over TLS 8883<br/>device-esp32-main · backend-iot-server"]

    subgraph DEV["ESP32-WROOM-32 固件"]
        NET["network + mqtt<br/>Wi-Fi · MQTT 5 · 重连"]
        CMD["command<br/>CommandManager/Registry + ICommand"]
        CORE["components · state · storage · automation<br/>Manager + Hardware Drivers · NVS"]
        HW["传感器 / 显示器 / 风扇 / 灯 / 蜂鸣器 / 按键"]
    end

    M -->|HTTPS REST| HTTP
    D -->|HTTPS REST| HTTP
    M -->|WSS STOMP| WS
    D -->|WSS STOMP| WS
    HTTP --> APP
    WS --> BEV
    APP --> BEV
    BEV --> WS
    APP --> DB
    MQ --> DB
    APP <-->|MqttPublisherPort / 应用事件| MQ
    MQ <-->|MQTT 5.0 TLS，QoS 1，按类型 Retain| B
    B <-->|MQTT 5.0 TLS，QoS 1| NET
    NET --> CMD --> CORE --> HW
    CORE --> CMD
    CMD --> NET
```

### 2.1 信任边界

- **Internet / 客户端边界**：只有后端 REST/WS 暴露给客户端；全部需 JWT（登录与健康检查除外）。客户端不持有 Broker 凭据，也不解析原始 MQTT JSON。
- **设备边界**：ESP32 只持有自己的 MQTT 账号，仅能订阅自己的 command/config/automation，发布自己的上行 Topic（ACL 最小权限）。不使用 ESP32 蓝牙。
- **云端边界**：EMQX 只接收设备/后端两个身份；管理员凭证不进入客户端。Cloud 的账号/密码/CA/主机名只走环境变量和未入库文件。

## 3. 分层视图

| 层 | 后端 | ESP32 固件 | Flutter / Desktop |
|---|---|---|---|
| Presentation | Controller、DTO、统一响应、OpenAPI、STOMP 推送端点 | OLED 页面、按键交互事件（本地反馈） | 页面 / 组件 / 状态管理（Pinia / Riverpod） |
| Communication | MQTT 收/发、STOMP 消息、REST 映射 | MQTT 客户端、MessageParser、Envelope 编解码、MqttDispatcher | HTTPS Repository、WebSocket Service |
| Application | CommandService、DeviceService、TelemetryService、AutomationService、ConfigService | CommandManager、AutomationEngine 调度、StateManager 协作 | Use case / Repository 调用，加载/错误/重连处理 |
| Domain | 设备/命令/规则/遥测/日志模型与状态机、校验规则 | 组件状态模型、Command 对象、规则触发/边沿判定 | 领域 DTO / 展示模型（不自定义协议字段） |
| Infrastructure | Paho、Spring Security、调度器、NTP（设备） | FreeRTOS 任务/队列、定时器、NTP、NVS Preferences、I²C/RMT/GPIO 驱动 | 网络、本地存储、平台能力（Tauri Rust 命令） |
| Persistence | MyBatis-Plus Mapper、PostgreSQL、TimescaleDB | NVS（配置、规则、必要序列号）；内存状态 | 仅客户端本地缓存/设置（不承担归档） |

## 4. 四端职责与边界

### 4.1 ESP32 固件（hardware_code）

- 采集 AHT20 温湿度、BMP280 气压、BH1750 光照、LD2410C 存在（OUT）；在 OLED 本地显示；扫描三颗按键。
- **所有**执行器操作经 Command 层：`Fan`（GPIO26 开关）、`AmbientLight`（单颗 WS2812B：开关/亮度/颜色）、`Buzzer`（有源通断）、`Display`（逻辑开关）；组件 Manager 不直接暴露给 MQTT 层。
- MQTT 5.0 接入 EMQX：收 command/config/automation，发 telemetry/state/event/availability/command ack/result。
- 本地规则存 NVS；在 `automatic` 模式、断网时仍按本地规则执行基础联动（温度→风扇、有人→灯、无人一段时间→关灯）；报告 `automation_executed` 事件供后端记录。
- 处理在线/离线恢复：重连后重订主题、重新发布 retained 状态与 availability、应用 retained 配置/规则；队列与任务不能阻塞硬件主循环。

### 4.2 Spring Boot 后端（backend_code）

- 唯一与 EMQX 打交道的业务方：订阅上行 Topic、发布下行 Topic；入站去重、JSON Schema 校验、消息路由。
- 对外提供认证、设备/状态/能力/配置、命令、遥测、自动化、事件/日志等 REST API 与 STOMP 实时事件。
- 命令全生命周期：创建 → 发布 → ACK → 执行结果 → 超时/离线失败；写入 `iot_command`/`iot_command_result`。
- 遥测校验与持久化（TimescaleDB）、查询、聚合；自动化规则管理、版本、下发/执行日志；设备在线判断（availability + LWT + 心跳超时）；操作日志。
- 不直接访问 GPIO，不把业务逻辑放入 Controller/MQTT 回调；MQTT 回调只做解析校验与事件分发。

### 4.3 Flutter 移动端（mobile_code，Phase 5）

Riverpod 状态管理、Material 3、fl_chart、Lottie。页面：Dashboard（设备概览/环境状态）、Environment（温湿度/气压/光照历史）、Device Control（风扇/氛围灯等）、Automation（规则）、Settings（设备连接/用户设置）。所有设备操作走 Repository → HTTP API；WebSocket 收实时数据；必须处理网络异常、断线重连、加载/提交状态、命令发送中/成功/失败/超时；**不得自行拼 MQTT 报文，不得猜测后端字段**。

### 4.4 Tauri 桌面端（desktop_code，Phase 6）

Rust 负责桌面系统能力与 Tauri Command；Vue 3 + TypeScript + Pinia + Naive UI + ECharts + Lucide。页面：Dashboard、Devices、Environment、Automation、History、Settings；加上操作日志。所有业务数据由 Spring Boot 提供；不实现第二套 MQTT Broker 客户端，不做 MQTT 归档职责。

## 5. 后端模块化单体

Maven 多模块（父工程）按任务书命名：`iot-app-common`、`iot-app-framework`、`iot-app-system`、`iot-app-device`、`iot-app-mqtt`、`iot-app-command`、`iot-app-telemetry`、`iot-app-automation`、`iot-app-websocket`、`iot-app-boot`。当前 `backend_code/` 为空，Phase 2 从零建立（见 Q-12）。

```mermaid
flowchart BT
    common["iot-app-common<br/>协议模型/事件/错误码/端口接口"]
    framework["iot-app-framework<br/>Security/JWT/Web/异常/配置"]
    system["iot-app-system<br/>用户/登录/操作日志"]
    mqtt["iot-app-mqtt<br/>Paho 接入/编解码/去重/分发"]
    device["iot-app-device<br/>设备/能力/配置/状态/在线"]
    command["iot-app-command<br/>命令生命周期"]
    telemetry["iot-app-telemetry<br/>遥测写入/查询"]
    automation["iot-app-automation<br/>规则/调度/执行日志"]
    websocket["iot-app-websocket<br/>STOMP 推送"]
    boot["iot-app-boot<br/>启动类/配置/迁移入口"]

    common --> framework
    common --> mqtt
    common --> device
    common --> telemetry
    framework --> system
    common --> websocket
    framework --> websocket
    common --> command
    device --> command
    common --> automation
    device --> automation
    telemetry --> automation
    command --> automation

    framework --> boot
    system --> boot
    mqtt --> boot
    device --> boot
    command --> boot
    telemetry --> boot
    automation --> boot
    websocket --> boot
```

- 箭头 `A → B` 表示“B 依赖 A”。**依赖是单向的，无环**；`common` 不依赖任何业务模块。
- 跨模块调用只允许：① 通过 `common` 定义的端口接口（例如 `MqttPublisherPort`，由 `iot-app-mqtt` 实现）；② 通过 Spring `ApplicationEvent`。禁止直接访问其他模块的 Mapper/Entity。
- `iot-app-boot` 只放启动类、`application.yml`、数据库迁移资源、装配配置；不放业务逻辑。
- 各业务模块内部按 `interfaces`（Controller/Listener，可省）→ `application` → `domain` → `infrastructure` 组织；DTO 与协议对象在 `common` 共享。详细见 [MODULE_DESIGN.md](MODULE_DESIGN.md)。

## 6. ESP32 固件架构概览

- PlatformIO（`framework = arduino`），优先 C++17（以工具链验证为准）；Wi-Fi + MQTT 5.0；不用蓝牙。
- 分层：`core`（DeviceController/命令管理/状态）← `components`（Manager + 驱动）← `command`（ICommand/Registry/Manager）← `mqtt`（客户端/解析/分发）← `network`（Wi-Fi/时间/重连）；`automation`、`storage`、`state` 横切。
- FreeRTOS 多任务协作（不把一切塞进 `loop()`）：`SensorTask`、`NetworkTask`（MQTT 唯一拥有者）、`CommandTask`、`AutomationTask`、`UiTask`（按键/OLED）；任务间只通过有界队列传递不可变消息/事件，共享状态由 `StateManager` + 互斥保护。
- MQTT 回调只做长度/边界检查并入队，不做长 I/O；出站统一走发送队列。命令的执行、ACK/Result 由 Command 层串行处理，保证同一设备命令可重复/幂等。
- 驱动接口层：`TempHumiditySensor`、`PressureSensor`、`LightSensor`、`PresenceSensor`、`DisplayDriver`、`LedDriver`、`BuzzerDriver`、`FanDriver`、`ButtonInput`；Manager 层业务名：`TemperatureHumidity`、`AtmosphericPressure`、`AmbientLightSensor`、`PresenceDetection`、`Display`、`AmbientLight`、`Buzzer`、`Fan`、`PhysicalButtons`、`DeviceController`。
- 大规模细节（类职责、目录、命令对象、任务表）见 [MODULE_DESIGN.md](MODULE_DESIGN.md#3-esp32-固件模块设计)。

## 7. 数据与通信平面

| 平面 | 通道 | 说明 |
|---|---|---|
| 遥测 | 设备 → MQTT `…/telemetry/environment` → 后端 → `iot_telemetry` → REST/WS | 5s 采样（可配置），QoS1 非 Retain；`recordedAt` 与 `receivedAt` 分开 |
| 状态 | 设备 → MQTT `…/state`（Retain）→ 后端 `iot_device_state` → REST/WS | 完整快照；变化时立即发，重连/启动补发；后端状态唯一权威源 |
| 命令 | 客户端 → REST → command → MQTT `…/command` → 设备 → ack/result → 后端 | 完整状态机见 [COMMAND_SPECIFICATION.md](../protocol/COMMAND_SPECIFICATION.md) |
| 设备事件 | 设备 → MQTT `…/event` → `iot_device_event`；部分派生操作日志/自动化日志/WS | boot/heartbeat/config_applied/automation_* /sensor_fault 等 |
| 可用性 | 设备 → MQTT `…/availability`（Retain + LWT）→ 后端 → WS | online/offline；另加后端心跳超时兜底 |
| 配置 | 客户端 → REST PUT config → MQTT `…/config`（Retain）→ 设备 → event `config_applied` | 版本化 desired/applied；重连重新生效 |
| 自动化 | 后端规则 CRUD → `…/automation`（Retain 全量规则集）→ 设备；本地执行 → `event automation_executed`；后端规则由调度器/遥测触发 | 区分 `DEVICE` / `BACKEND`；详见 [AUTOMATION_PROTOCOL.md](../protocol/AUTOMATION_PROTOCOL.md) |
| 实时推送 | 后端 Spring `ApplicationEvent`（AFTER_COMMIT）→ `iot-app-websocket` → STOMP `/topic/...` | 只推规范化 DTO，不推原始 MQTT 报文 |

## 8. 关键设计决策（ADR 摘要）

| # | 决策 | 理由 / 取舍 |
|---|---|---|
| ADR-01 | 状态主题只保留 `…/state` 完整快照与 Retain；任务书建议的 `state/fan`、`state/ambient_light` 子主题 **v1.0 保留但不用** | 避免多主题拆分状态导致顺序错乱/局部缺失；一份快照原子更新，重连即得完整状态。未来要分量主题须另立 version |
| ADR-02 | `command_result.state` 只记入命令结果，不直接覆盖 `iot_device_state`；设备状态只由 `…/state` 快照更新 | 状态唯一权威来源；避免 result 与 state 跨主题乱序互相覆盖。固件执行成功→发 result→尽快发新 state |
| ADR-03 | 命名统一 snake_case：component/state key `ambient_light`；time 见 §9 | 任务书示例 `ambientLight` 与 Topic `ambient_light` 混用，统一消除歧义（C-04） |
| ADR-04 | 配置与自动化规则用**保留的版本化全量快照**（带 version）下发；设备应用到 NVS 后回 event | 断网/重连即可恢复；删除规则=新快照不含它；版本单调；不依赖 Broker 历史 |
| ADR-05 | 本地自动化**边沿触发** + 可选迟滞；只在 `automatic` 模式运行；`manual` 不评估 | 避免每周期重复写 GPIO 与手动操作被持续覆盖；断网基础联动不依赖云端 |
| ADR-06 | 一条命令 `commandId` 全程作为 envelope `correlationId`；每条消息另有独立 `messageId`；收发两端对 `messageId` 去重 | correlation 串起 request/ack/result；messageId 处理 QoS1 重投；幂等键与业务 ID 分离 |
| ADR-07 | 后端单实例、模块化单体；`@Scheduled`/Spring 调度器；事件用进程内 `ApplicationEvent` + `@TransactionalEventListener(AFTER_COMMIT)` | 不引入 Redis/Kafka；避免 WS 推送未提交/回滚数据；单实例限制写入文档 |
| ADR-08 | 后端不发送依赖网络的硬实时控制；本地基础联动由设备 NVS 规则完成 | 任务约束：不得让即时响应基础自动化依赖云端 |
| ADR-09 | 存储：PostgreSQL + TimescaleDB `iot_telemetry` hypertable，7 天 chunk；raw 保留 30 天（默认），聚合即时 `time_bucket` | 对应任务建议；避免预建 continuous aggregate 的额外风险；参数可配置，Phase 4 实测调优 |
| ADR-10 | v1.0 仅 6 类真实能力命令 + `device.setMode`（7 个）；未确认能力不做 | 见 [COMMAND_SPECIFICATION.md](../protocol/COMMAND_SPECIFICATION.md) 与 Q-01~Q-05 |
| ADR-11 | 设备在线 = online availability 且心跳不过期；LWT 设 offline；应用层另有 `3×heartbeat` 无消息判离线 | 处理 Broker 瞬断/后端重启后 retained availability 不准确；LWT 是首选信号，轮询是兜底 |
| ADR-12 | 客户端接入 WebSocket 用 **STOMP over WebSocket**（`/ws/v1`），CONNECT 帧头带 JWT；只订阅不发送业务消息；断线由客户端重连并 REST 重新拉快照 | Spring 原生支持；跨 Flutter/JS 可用；简化鉴权与订阅路由，不自己发明传输帧 |

### 8.1 明确不做（v1.0 范围外）

- 多租户/家庭共享/设备配网扫码、OTA、蓝牙、（未确认的）风扇 PWM、蜂鸣器调频/音量、屏幕远程内容、彩色灯效动画/灯带多段、短信/邮件/APP 推送、消息中心、Redis 缓存、集群/主从、消息重放平台。
- 未验证的传感器详细 UART 帧（LD2410C 的 OUT 即可满足 v1 presence；UART 见 Q-09）。
- 不保留物理量传感器读数以外的“状态回读”：状态是 ESP32 固件执行后的输出锁存反馈，不是转速/电流/颜色测量。

## 9. 横切约定

- **时间**：DB `TIMESTAMPTZ`；MQTT envelope `timestamp`/`data.expiresAt` 用 UTC Unix 毫秒整数（`long`）；REST/WS 时间字段用 ISO-8601 UTC 毫秒 `yyyy-MM-dd'T'HH:mm:ss.SSS'Z'`。设备采样需先 SNTP 校时；`recordedAt`=envelope.timestamp，`receivedAt`=后端接收时刻。后端拒绝 `timestamp` 缺失/非正数/超前服务器 > 5 分钟/早于 2000-01-01 的遥测/状态；设备时间未同步时先不发送带时间的遥测并重试 SNTP。
- **ID 与幂等**：`deviceId` 唯一（`^[a-z0-9][a-z0-9-]{2,31}$`，本机 `esp32-main`）；`commandId` = 命令信封 `correlationId`；`messageId` 校验 `^[A-Za-z0-9._:-]{8,64}$`。后端入站用 `iot_mqtt_message.message_id` 主键去重；设备对已处理 messageId 重发缓存 ACK/Result 不重复执行；重复 ACK/Result 不改终态、不重复记日志。
- **错误**：REST 与 MQTT ACK/Result、事件错误共用 `ERROR_CODES.md` 的稳定 code；`reason/message` 只做人读，不用于判断。成功、失败、超时必须区分。
- **安全**：JWT HS256 及以上（密钥仅环境变量，长度/算法 Phase 2 验证）；BCrypt；所有设备控制 API 先鉴权、再资源校验；不向匿名暴露控制接口。MQTT 用 TLS、用户名/密码或证书、ACL 最小化。日志/错误不回显密码/token/完整 Broker 凭据。
- **日志**：后端应用日志 + `iot_operation_log`（谁在何时经何路径对何资源做了什么，成功/失败）；`iot_device_event` 保存设备事件；`iot_automation_log` 保存自动化执行；`iot_command/result` 保存命令追踪。关联 `requestId`/`messageId`/`commandId` 用于排查。
- **健壮性**：对外部 I/O 限定超时；队列有界；无界循环禁止；定时任务幂等/防重入；对异常输入丢弃并记录，不崩溃不落脏数据。

## 10. 部署拓扑（Phase 2 目标）

```mermaid
flowchart LR
    subgraph Docker["开发机 / 服务器（Docker Compose）"]
        PG["timescaledb/timescaledb（明确 tag，待验证）<br/>127.0.0.1:5432<br/>卷: pgdata"]
        EMQX["emqx（明确 tag，待验证）<br/>1883 仅本地绑定 / 8883 TLS（视验证）<br/>卷: emqx-data"]
    end
    BE["Spring Boot 后端<br/>8080 / HTTPS 反代（正式）"] --> PG
    BE --> EMQX
    FW["ESP32（Wi-Fi）"] -->|MQTT TLS| CLOUD["EMQX Cloud（正式）"]
    BE -->|MQTT TLS| CLOUD
    DEV["Flutter / Tauri"] -->|HTTPS REST + WSS STOMP| BE
```

- 开发期：Compose 启 PostgreSQL/TimescaleDB 和 EMQX 开发实例；正式环境 EMQX Cloud 端点由环境变量注入（Q-07）。镜像 tag 在 Phase 2 拉取时固定，不用 `latest`；数据卷持久化；`down -v` 等破坏性动作未经授权不执行。
- API 在正式环境必须有 HTTPS/WSS（反代证书）；开发期本机 HTTP 可将桌面/Tauri 与 Flutter 指向 `http://127.0.0.1:8080`，但不作为生产模式。
- 后端单实例；如果未来横向扩展，需要共享会话/事件、WS 广播、调度防重等方案，**不在 v1.0 承诺**。
