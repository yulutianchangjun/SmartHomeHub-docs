# Smart Environment Hub

# 智能环境感知与设备联动控制系统

## 全新项目架构与开发实施任务书 v2.0

# 一、项目总体说明

你现在需要协助我开发一个完整的智能家居物联网系统，项目名称暂定为：

**Smart Environment Hub（智能环境感知与设备联动控制终端）**

这是一个以 ESP32 为核心控制器，通过多种传感器感知室内环境，并通过执行器实现环境调节、设备控制、状态反馈和自动化联动的轻量级 IoT 系统。

系统采用端云协同架构，包含四个独立项目：

1. hardware_code：ESP32 硬件程序。
2. backend_code：Spring Boot 业务后端。
3. mobile_code：Flutter 移动端。
4. desktop_code：Rust + Tauri 桌面端。

系统使用 EMQX Cloud 作为 MQTT Broker，由 Spring Boot 统一承担业务协调、设备管理、消息处理、数据持久化和自动化管理职责。

移动端与桌面端不直接连接 ESP32，而是通过 Spring Boot 提供的 HTTP API 和 WebSocket 与系统交互。

整体通信关系：

```
Flutter Mobile
       |
       | HTTP REST / WebSocket
       |
Rust + Tauri Desktop
       |
       | HTTP REST / WebSocket
       |
Spring Boot Backend
       |
       | MQTT 5.0
       |
EMQX Cloud
       |
       | MQTT 5.0
       |
ESP32-WROOM-32
       |
       +-- 环境传感器
       +-- 人体存在传感器
       +-- OLED
       +-- WS2812B
       +-- 风扇
       +-- 蜂鸣器
       +-- 物理按键
```

注意：上图表示客户端都通过后端访问业务服务，并非移动端与桌面端直接通信。

# 二、不可擅自修改的技术选型

## 2.1 Hardware Code

- 开发板：ESP32-WROOM-32。
- 开发环境：PlatformIO。
- Framework：Arduino。
- 编程语言：C++。
- 优先采用 C++17，具体以实际工具链支持为准。
- 网络：ESP32 自带 Wi-Fi。
- 通信：MQTT 5.0。
- MQTT Broker：EMQX Cloud。
- 不使用 ESP32 蓝牙模块。
- 硬件程序采用模块化、面向对象设计。
- 使用 Command Pattern 实现命令封装与分发。

不得擅自修改已经完成的 PCB 引脚定义和硬件连接。

不得因为软件架构调整而要求重新设计 PCB。

如果发现硬件资料缺失，必须先检查现有硬件配置文件、原理图和项目文档。

## 2.2 Backend Code

- Java 17。
- Spring Boot 3.x。
- Spring Security。
- MyBatis-Plus。
- PostgreSQL。
- TimescaleDB（作为 PostgreSQL 时序扩展）。
- Eclipse Paho Java Client。
- Spring WebSocket。
- Springdoc OpenAPI。
- Docker Compose。

Redis 暂时不作为强制依赖。

优先通过 PostgreSQL、应用内存和 Spring Boot 自身能力完成第一阶段业务。

## 2.3 Mobile Code

- Flutter。
- Dart。
- Riverpod。
- MQTT 不由移动端直接处理。
- 使用 HTTP REST 与 WebSocket。
- Material 3。
- fl_chart。
- Lottie。

移动端不走原生 Android 独立开发路线。

## 2.4 Desktop Code

- Rust。
- Tauri。
- Vue 3。
- TypeScript。
- Pinia。
- Naive UI。
- Apache ECharts。
- Lucide Icons。

桌面端不直接承担 MQTT 消息归档职责。

桌面端通过后端查询历史数据，并进行数据展示、管理和分析。

# 三、产品业务定位

本系统定位为：

**智能环境感知与设备联动控制终端。**

核心业务分为五个领域。

## 3.1 环境感知 Environment

负责采集环境数据：

- 温度。
- 湿度。
- 大气压力。
- 光照强度。
- 人体存在状态。

## 3.2 环境调节 Environment Control

负责通过执行器调节环境：

- 风扇控制。
- RGB 氛围灯控制。
- 灯光亮度调整。
- 灯光颜色调整。

## 3.3 设备反馈 Device Feedback

负责向用户提供设备运行反馈：

- OLED 显示。
- 蜂鸣器声音提示。
- WS2812B 视觉反馈。
- 设备状态反馈。

## 3.4 自动化 Automation

根据传感器数据、时间和用户配置执行自动化规则。

例如：

```
温度 > 30℃
    |
    v
启动风扇

人体存在 = true
    |
    v
开启氛围灯

无人持续一段时间
    |
    v
关闭氛围灯
```

## 3.5 设备管理 Device Management

包括：

- 设备信息。
- 设备在线状态。
- 设备运行状态。
- 设备能力。
- 设备配置。
- 设备命令。
- 设备事件。
- 自动化规则。

# 四、硬件元件与业务能力映射

必须使用业务名称抽象硬件，不能让上层业务直接依赖 GPIO。

| 硬件元件           | 业务能力            | 职责           |
| ------------------ | ------------------- | -------------- |
| ESP32-WROOM-32     | DeviceController    | 设备核心控制   |
| AHT20              | TemperatureHumidity | 温湿度监测     |
| BMP280             | AtmosphericPressure | 气压监测       |
| GY-302 / BH1750    | AmbientLightSensor  | 光照强度监测   |
| HLK-LD2410C        | PresenceDetection   | 人体存在检测   |
| SSD1306 OLED       | Display             | 环境信息显示   |
| WS2812B            | AmbientLight        | RGB 氛围灯控制 |
| S8050 + 有源蜂鸣器 | Buzzer              | 声音提示       |
| AO3400A + 5V 风扇  | Fan                 | 风扇开关控制   |
| 物理按键           | PhysicalButtons     | 本地操作       |

要求：

1. 业务层不得直接操作 GPIO。
2. 传感器驱动层负责具体硬件通信。
3. Manager 层负责管理硬件元件。
4. Command 层负责封装业务操作。
5. 自动化引擎通过统一业务接口执行操作。
6. MQTT 层不得直接调用底层 GPIO。

注意：Display、Buzzer 等业务能力是否允许远程控制，需要结合实际硬件能力确定，不得凭空增加不存在的硬件功能。

# 五、统一架构原则

所有项目必须遵循以下原则。

## 5.1 分层架构

系统至少区分：

- Infrastructure：基础设施。
- Communication：通信层。
- Application：应用层。
- Domain：业务领域。
- Persistence：持久化层。
- Presentation：表现层。

不得将 MQTT、HTTP、数据库和 GPIO 操作全部写在一个类中。

## 5.2 统一业务模型

三个项目必须遵守同一份业务协议。

禁止出现：

- ESP32 使用一套命令名称。
- Spring Boot 使用另一套命令名称。
- Flutter 自己猜测消息字段。
- Desktop 自行定义设备状态。

必须统一：

- 设备 ID。
- 组件 ID。
- 命令 ID。
- 命令名称。
- 参数结构。
- 状态模型。
- 消息结构。
- 时间戳格式。
- 错误码。

## 5.3 统一协议文档

在项目根目录建立：

```
docs/
├── architecture/
│   ├── SYSTEM_ARCHITECTURE.md
│   ├── MODULE_DESIGN.md
│   └── DATA_FLOW.md
│
├── protocol/
│   ├── MQTT_PROTOCOL.md
│   ├── MQTT_TOPIC.md
│   ├── MESSAGE_SCHEMA.md
│   ├── COMMAND_SPECIFICATION.md
│   ├── DEVICE_STATE.md
│   └── ERROR_CODES.md
│
├── database/
│   ├── DATABASE_DESIGN.md
│   └── ER_DIAGRAM.md
│
├── hardware/
│   ├── HARDWARE_COMPONENTS.md
│   └── GPIO_MAPPING.md
│
└── development/
    ├── DEVELOPMENT_PLAN.md
    └── TEST_PLAN.md
```

这些文档是后续代码开发的依据。

# 六、MQTT 协议设计

采用：

- MQTT 5.0。
- JSON。
- 统一消息信封 Envelope。
- 统一 Topic 命名规范。
- QoS 1 为重要控制消息的默认级别。
- 根据消息类型设置 Retain。
- 使用 correlationId 关联请求与响应。
- 使用 messageId 实现消息去重。

## 6.1 Topic 规范

统一格式：

```
smarthome/v1/devices/{deviceId}/{domain}/{resource}
```

设备 ID：

```
esp32-main
```

建议 Topic：

```
smarthome/v1/devices/esp32-main/command

smarthome/v1/devices/esp32-main/command/ack

smarthome/v1/devices/esp32-main/command/result

smarthome/v1/devices/esp32-main/state

smarthome/v1/devices/esp32-main/state/fan

smarthome/v1/devices/esp32-main/state/ambient_light

smarthome/v1/devices/esp32-main/telemetry/environment

smarthome/v1/devices/esp32-main/event

smarthome/v1/devices/esp32-main/availability

smarthome/v1/devices/esp32-main/config

smarthome/v1/devices/esp32-main/automation
```

可以根据实际业务进一步细化，但必须先更新协议文档。

## 6.2 统一消息信封

消息基本结构：

```
{
  "schemaVersion": "1.0",
  "messageId": "unique-message-id",
  "correlationId": "request-id",
  "timestamp": 1797840000000,
  "source": "backend",
  "type": "command",
  "data": {}
}
```

字段：

| 字段          | 职责            |
| ------------- | --------------- |
| schemaVersion | 消息结构版本    |
| messageId     | 消息唯一标识    |
| correlationId | 请求关联 ID     |
| timestamp     | Unix 毫秒时间戳 |
| source        | 消息来源        |
| type          | 消息类型        |
| data          | 业务数据        |

根据实际需要，部分字段可以为空，但必须在协议文档中明确。

## 6.3 命令报文

例如开启风扇：

```
{
  "schemaVersion": "1.0",
  "messageId": "msg-001",
  "correlationId": "cmd-001",
  "timestamp": 1797840000000,
  "source": "backend",
  "type": "command",
  "data": {
    "component": "fan",
    "action": "setPower",
    "params": {
      "value": true
    }
  }
}
```

## 6.4 ACK

ACK 只表示设备已经接收并处理了命令接收阶段，不代表硬件已经执行成功。

```
{
  "schemaVersion": "1.0",
  "messageId": "ack-001",
  "correlationId": "cmd-001",
  "timestamp": 1797840000100,
  "source": "esp32",
  "type": "command_ack",
  "data": {
    "accepted": true,
    "reason": null
  }
}
```

## 6.5 执行结果

```
{
  "schemaVersion": "1.0",
  "messageId": "result-001",
  "correlationId": "cmd-001",
  "timestamp": 1797840000200,
  "source": "esp32",
  "type": "command_result",
  "data": {
    "component": "fan",
    "action": "setPower",
    "success": true,
    "state": {
      "power": true
    }
  }
}
```

## 6.6 传感器数据

```
{
  "schemaVersion": "1.0",
  "messageId": "telemetry-001",
  "timestamp": 1797840000000,
  "source": "esp32",
  "type": "telemetry",
  "data": {
    "temperature": {
      "value": 26.5,
      "unit": "celsius",
      "valid": true
    },
    "humidity": {
      "value": 63.2,
      "unit": "percent",
      "valid": true
    },
    "pressure": {
      "value": 1013.25,
      "unit": "hPa",
      "valid": true
    },
    "illuminance": {
      "value": 320,
      "unit": "lux",
      "valid": true
    },
    "presence": {
      "value": true,
      "valid": true
    }
  }
}
```

必须考虑传感器读取失败、数据无效和部分字段缺失的情况。

不得使用数字 0 代替未知数据。

## 6.7 设备状态

设备状态与传感器数据分开。

State 表示设备当前实际运行状态。

Telemetry 表示环境测量数据。

例如：

```
{
  "schemaVersion": "1.0",
  "timestamp": 1797840000000,
  "source": "esp32",
  "type": "state",
  "data": {
    "fan": {
      "power": true
    },
    "ambientLight": {
      "power": true,
      "brightness": 80,
      "color": {
        "r": 255,
        "g": 100,
        "b": 50
      }
    },
    "buzzer": {
      "power": false
    },
    "display": {
      "power": true
    },
    "mode": "automatic"
  }
}
```

设备状态必须以 ESP32 实际反馈为准，不能仅依据用户发送的命令更新。

# 七、MQTT 消息可靠性

初步配置：

| 消息类型       | QoS  | Retain |
| -------------- | ---- | ------ |
| command        | 1    | false  |
| command/ack    | 1    | false  |
| command/result | 1    | false  |
| state          | 1    | true   |
| telemetry      | 1    | false  |
| event          | 1    | false  |
| availability   | 1    | true   |
| config         | 1    | true   |
| automation     | 1    | true   |

对于高频传感器数据，允许丢失时可改用 QoS 0，但必须明确历史数据完整性要求。

要求：

1. 命令不使用 Retain。
2. 重要命令设置过期时间。
3. 使用 QoS 1 时必须进行消息去重。
4. 命令必须支持超时。
5. 命令结果必须与 correlationId 对应。
6. 设备重连后恢复必要的配置和状态。
7. 不能将 Retained Message 当作完整历史数据库。
8. MQTT 消息处理不能阻塞硬件主循环。

具体 Clean Start、Session Expiry、Message Expiry 必须依据 MQTT 5.0 实际客户端能力配置，不得假设现有 MQTT 库已经支持全部功能。

# 八、Spring Boot 后端设计

后端是整个系统的业务中心。

## 8.1 模块划分

建议在现有 Spring Boot 项目基础上扩展：

```
backend_code/
├── iot-app-boot/
├── iot-app-common/
├── iot-app-framework/
├── iot-app-system/
├── iot-app-device/
├── iot-app-mqtt/
├── iot-app-command/
├── iot-app-telemetry/
├── iot-app-automation/
└── iot-app-websocket/
```

如果现有项目结构不同，先检查实际情况，再制定兼容方案，不得直接创建重复模块。

### device

负责：

- 设备注册。
- 设备信息。
- 设备在线状态。
- 设备能力。
- 设备配置。
- 设备状态。

### mqtt

负责：

- MQTT 连接。
- MQTT 订阅。
- MQTT 发布。
- 消息解析。
- 消息校验。
- 消息分发。
- 重连。
- QoS 配置。

### command

负责：

- 创建控制命令。
- 命令参数校验。
- 命令下发。
- ACK 接收。
- 执行结果接收。
- 命令状态管理。
- 超时管理。
- 消息幂等处理。

### telemetry

负责：

- 传感器数据接收。
- 数据有效性验证。
- 数据持久化。
- 历史查询。
- 时间范围查询。
- 聚合统计。

### automation

负责：

- 自动化规则创建。
- 自动化规则编辑。
- 自动化规则启用和停用。
- 规则版本管理。
- 规则下发。
- 定时任务。
- 自动化执行日志。

### websocket

负责：

- 实时设备状态。
- 实时传感器数据。
- 命令状态变化。
- 设备事件推送。
- 自动化执行结果推送。

## 8.2 命令处理流程

```
Mobile / Desktop
       |
       v
REST Controller
       |
       v
Command Service
       |
       v
参数验证
       |
       v
创建命令记录
       |
       v
MQTT Publisher
       |
       v
EMQX Cloud
       |
       v
ESP32 Command Dispatcher
       |
       v
Hardware Command
       |
       v
ESP32 返回 ACK / Result
       |
       v
Spring Boot MQTT Consumer
       |
       v
更新命令状态
       |
       v
WebSocket 推送客户端
```

命令状态：

```
CREATED
PUBLISHED
RECEIVED
EXECUTING
SUCCEEDED
FAILED
TIMEOUT
```

必须处理重复 ACK、重复 Result、设备离线和命令超时。

MQTT 发布成功不代表设备执行成功。

## 8.3 REST API 初步设计

建议统一使用 `/api/v1`。

设备：

```
GET    /api/v1/devices
GET    /api/v1/devices/{deviceId}
GET    /api/v1/devices/{deviceId}/state
GET    /api/v1/devices/{deviceId}/capabilities
```

命令：

```
POST   /api/v1/devices/{deviceId}/commands
GET    /api/v1/commands/{commandId}
GET    /api/v1/commands
```

传感器：

```
GET    /api/v1/devices/{deviceId}/telemetry/latest
GET    /api/v1/devices/{deviceId}/telemetry/history
```

自动化：

```
GET    /api/v1/automation/rules
POST   /api/v1/automation/rules
PUT    /api/v1/automation/rules/{ruleId}
DELETE /api/v1/automation/rules/{ruleId}
PATCH  /api/v1/automation/rules/{ruleId}/enabled
```

设备配置：

```
GET    /api/v1/devices/{deviceId}/config
PUT    /api/v1/devices/{deviceId}/config
```

具体 API 需要先制定请求和响应 DTO，再进行实现。

# 九、数据库设计

采用 PostgreSQL + TimescaleDB。

不要求每个 MQTT Topic 对应一张表。

建议初步设计：

## 9.1 业务表

```
sys_user
iot_device
iot_device_capability
iot_device_config
iot_device_state
iot_command
iot_command_result
iot_automation_rule
iot_automation_log
iot_device_event
iot_operation_log
```

## 9.2 时序数据表

```
iot_telemetry
```

初期可以采用统一时序表：

| 字段        | 类型             | 含义       |
| ----------- | ---------------- | ---------- |
| id          | BIGINT           | 主键       |
| device_id   | VARCHAR          | 设备 ID    |
| metric      | VARCHAR          | 指标名称   |
| value       | DOUBLE PRECISION | 数值       |
| unit        | VARCHAR          | 单位       |
| recorded_at | TIMESTAMPTZ      | 采集时间   |
| received_at | TIMESTAMPTZ      | 接收时间   |
| valid       | BOOLEAN          | 数据有效性 |

通过 metric 区分：

```
temperature
humidity
pressure
illuminance
```

人体存在状态可以作为事件或独立状态记录，具体根据采样频率和查询需求决定。

传感器数据表需要考虑 TimescaleDB hypertable、时间分区、索引和数据保留策略。

## 9.3 数据库约束

1. 设备 ID 必须唯一。
2. 命令 ID 必须唯一。
3. MQTT messageId 必须支持幂等去重。
4. correlationId 必须能关联命令和执行结果。
5. 传感器数据必须区分采集时间与接收时间。
6. 不能将无效传感器数据当作真实数据。
7. 自动化规则必须有版本号。
8. 命令和事件记录必须能够追踪来源。
9. 历史数据必须有合理的保留策略。
10. 数据库设计需要提供 ER 图和建表 SQL。

# 十、自动化架构

采用混合自动化。

## 10.1 ESP32 本地自动化

负责：

- 温度阈值控制风扇。
- 人体存在触发灯光。
- 无人状态下关闭灯光。
- 断网情况下继续执行基础规则。

规则必须保存到 ESP32 NVS。

## 10.2 Spring Boot 远程自动化

负责：

- 定时任务。
- 用户自定义场景。
- 多条件组合。
- 规则管理。
- 规则版本管理。
- 规则执行记录。

规则由后端创建和管理，再通过 MQTT 下发 ESP32。

必须区分：

- device：设备本地执行。
- backend：后端执行。

不得让需要即时响应的基础自动化依赖云端网络。

# 十一、Hardware Code 目录与设计模式

建议：

```
hardware_code/
├── include/
│   ├── config/
│   └── interfaces/
│
├── src/
│   ├── core/
│   ├── network/
│   ├── mqtt/
│   ├── command/
│   ├── components/
│   │   ├── fan/
│   │   ├── ambient_light/
│   │   ├── buzzer/
│   │   ├── display/
│   │   ├── sensors/
│   │   └── buttons/
│   ├── automation/
│   ├── state/
│   └── storage/
│
└── platformio.ini
```

命令执行链：

```
MQTT Consumer
      |
      v
MessageParser
      |
      v
MqttDispatcher
      |
      v
CommandManager
      |
      v
CommandRegistry
      |
      v
FanCommand / AmbientLightCommand / BuzzerCommand
      |
      v
Component Manager
      |
      v
Hardware Driver
```

定义统一命令接口：

```
class ICommand {
public:
    virtual ~ICommand() = default;
    virtual bool execute() = 0;
};
```

要求：

- 不允许 MQTT 层直接操作 GPIO。
- 命令对象负责封装操作参数。
- CommandRegistry 负责命令注册与查找。
- CommandManager 负责执行与结果管理。
- Component Manager 负责具体硬件能力。
- 所有硬件操作都必须经过统一业务接口。
- 本地按键和自动化也应复用相同业务操作。

根据实际硬件情况补充异步执行和执行结果机制，不得把复杂任务全部塞入 Arduino 主循环。

# 十二、Mobile Code 架构

Flutter 采用功能模块划分：

```
mobile_code/
└── lib/
    ├── core/
    │   ├── network/
    │   ├── websocket/
    │   ├── config/
    │   └── error/
    │
    ├── features/
    │   ├── dashboard/
    │   ├── environment/
    │   ├── device_control/
    │   ├── automation/
    │   └── settings/
    │
    ├── data/
    │   ├── models/
    │   ├── repositories/
    │   └── services/
    │
    └── main.dart
```

页面规划：

1. Dashboard：设备概览、环境状态。
2. Environment：温湿度、气压、光照历史。
3. Device Control：风扇、氛围灯等控制。
4. Automation：规则管理。
5. Settings：设备连接、用户设置。

移动端不得直接拼接 MQTT JSON。

所有设备操作通过 Repository 调用后端 API。

WebSocket 用于接收实时数据。

必须处理网络异常、断线、加载状态和命令执行状态。

# 十三、Desktop Code 架构

采用 Tauri + Rust + Vue 3。

```
desktop_code/
├── src/
│   ├── components/
│   ├── features/
│   │   ├── dashboard/
│   │   ├── devices/
│   │   ├── environment/
│   │   ├── automation/
│   │   ├── history/
│   │   └── settings/
│   ├── stores/
│   ├── services/
│   └── main.ts
│
└── src-tauri/
    └── src/
        ├── main.rs
        ├── lib.rs
        └── commands/
```

桌面端主要负责：

- 设备管理。
- 环境监控。
- 历史数据分析。
- 自动化管理。
- 系统配置。
- 操作日志。

Rust 负责桌面系统能力和 Tauri Command。

Vue 负责 UI。

Pinia 负责前端状态。

所有业务数据由 Spring Boot 提供。

桌面端不应重复实现 MQTT Broker 客户端和完整的后端业务逻辑。

# 十四、UI 设计规范与 Agent Skills

建立跨端设计规范。

建议：

```
design_system/
├── DESIGN_TOKENS.md
├── COLOR_SYSTEM.md
├── TYPOGRAPHY.md
├── COMPONENT_RULES.md
├── INTERACTION_RULES.md
└── RESPONSIVE_RULES.md
```

为 Agent 建立：

```
.agents/
└── skills/
    ├── smart-home-domain/
    │   └── SKILL.md
    ├── mqtt-protocol/
    │   └── SKILL.md
    ├── smart-home-ui/
    │   └── SKILL.md
    └── project-architecture/
        └── SKILL.md
```

UI 必须遵守：

1. 使用统一设计 Token。
2. 避免随意使用颜色。
3. 统一卡片、按钮、开关、滑块风格。
4. 设备离线时必须显示离线状态。
5. 命令必须有发送中、成功、失败、超时状态。
6. 设备真实状态与用户点击状态分离。
7. 环境图表支持时间范围选择。
8. 移动端优先保证操作效率。
9. 桌面端优先保证信息密度和可视化。
10. 禁止直接在 UI 组件中处理原始 MQTT 报文。

推荐参考：

- Flutter Material 3
- Riverpod
- Naive UI
- Apache ECharts
- Lucide
- Lottie

# 十五、EMQX Cloud 安全设计

采用独立客户端身份：

```
device-esp32-main
backend-iot-server
```

正式环境中：

- ESP32 只允许订阅自己的命令、配置和自动化 Topic。
- ESP32 只允许发布自己的状态、事件和传感器 Topic。
- Spring Boot 根据业务需求获得相应发布和订阅权限。
- Mobile 和 Desktop 不直接访问 Broker。
- MQTT 使用 TLS。
- 禁止匿名连接。
- 不允许将 Broker 管理员凭证写入客户端。
- 认证信息必须使用环境变量或安全配置管理。

用户通过 Spring Security 进行身份认证。

所有设备控制 API 必须经过授权检查。

# 十六、开发实施阶段

不要一次性生成整个项目。

必须按照以下阶段增量开发。

## Phase 0：现有项目审计

检查：

- 现有目录结构。
- 已有硬件程序。
- GPIO 配置。
- 已有 MQTT 实现。
- Spring Boot 项目。
- Flutter 项目。
- Tauri 项目。
- 已有文档。
- 已有依赖。

输出：

```
PROJECT_AUDIT.md
```

明确：

- 已完成的内容。
- 可复用的内容。
- 缺失的内容。
- 冲突的内容。
- 需要修改的内容。

未经允许，不得删除或重建已有工程。

## Phase 1：架构与协议设计

先完成：

- 系统架构图。
- 业务领域模型。
- 元件能力映射。
- MQTT Topic。
- MQTT JSON Schema。
- 命令清单。
- 设备状态模型。
- 数据库 ER 图。
- API 设计。

输出文档，暂不进行大规模编码。

## Phase 2：ESP32 与 Spring Boot 通信闭环

优先实现：

1. ESP32 连接 Wi-Fi。
2. ESP32 连接 EMQX Cloud。
3. Spring Boot 连接 EMQX Cloud。
4. Spring Boot 下发命令。
5. ESP32 解析命令。
6. ESP32 执行硬件操作。
7. ESP32 返回 ACK。
8. ESP32 返回执行结果。
9. Spring Boot 更新命令记录。
10. Spring Boot 查询设备状态。

首先以风扇作为完整业务闭环的验证元件。

随后再逐个扩展其他元件。

## Phase 3：环境监测

实现：

- AHT20 数据采集。
- BMP280 数据采集。
- BH1750 数据采集。
- LD2410C 数据采集。
- Telemetry 消息上报。
- 后端数据持久化。
- 历史数据查询。

## Phase 4：数据库与自动化

实现：

- 设备信息。
- 设备能力。
- 命令记录。
- 设备事件。
- 环境历史数据。
- 自动化规则。
- 自动化执行记录。
- 本地规则下发。

## Phase 5：Flutter

逐步实现：

- 设备概览。
- 环境监测。
- 远程控制。
- WebSocket 实时更新。
- 自动化规则管理。

## Phase 6：Desktop

逐步实现：

- 设备管理。
- 历史数据。
- 环境可视化。
- 自动化管理。
- 系统配置。

## Phase 7：系统联调

测试：

- 正常通信。
- 设备离线。
- Broker 断线。
- 后端重启。
- 重复命令。
- 命令超时。
- 数据持久化。
- 客户端断线。
- 自动化执行。
- 权限隔离。

# 十七、Agent 工作约束

这是必须遵守的开发规则。

1. 在修改代码之前，先阅读项目现有文件。
2. 不允许根据文件名猜测项目实现。
3. 不允许擅自更改已确认的硬件引脚。
4. 不允许擅自替换技术栈。
5. 不允许为了方便而将所有业务写在一个类中。
6. 不允许使用大量硬编码字符串代替统一协议定义。
7. 不允许让 Flutter 或 Desktop 直接控制 GPIO。
8. 不允许将 MQTT Publish 成功视为硬件执行成功。
9. 不允许忽略 MQTT QoS 1 重复消息。
10. 不允许让本地基础自动化依赖云端在线。
11. 不允许在没有必要的情况下引入 Redis、Kafka、微服务集群等复杂基础设施。
12. 不允许一次性生成所有模块的空壳代码。
13. 每完成一个阶段，都必须进行构建、测试和问题修复。
14. 所有重要接口必须提供必要的注释。
15. 所有业务字段必须在统一协议文档中定义。
16. 发现硬件或协议信息不足时，先提出问题，不得编造。
17. 涉及依赖版本时，检查实际兼容性，不得随意指定未经验证的版本。
18. 不得将密码、Token、Broker 凭证提交到 Git。
19. 代码实现必须与文档保持同步。
20. 每次完成任务后输出变更清单、测试结果和遗留问题。

# 十八、当前执行要求

现在开始执行 Phase 0 和 Phase 1。

第一步：

全面审计当前工作区，确认四个项目是否已经存在，识别现有代码和文档。

第二步：

结合已有实现，制定最终系统架构和 MQTT 协议。

第三步：

生成统一协议文档和数据库设计文档。

第四步：

给出分阶段开发计划。

**当前阶段不允许直接大规模编写业务代码。**

在 Phase 0 和 Phase 1 完成后，先向我汇报：

- 现有项目审计结果。
- 最终架构图。
- MQTT Topic 设计。
- JSON 消息模型。
- 数据库模型。
- 模块依赖关系。
- 需要我确认的问题。

等待我确认后，再开始 Phase 2。

**最终目标：**

构建一个架构清晰、模块解耦、通信协议统一、可持续扩展的智能家居 IoT 系统。

优先保证完整业务闭环，再逐步增加功能。

不要为了追求复杂架构而过度设计，也不要为了快速实现而牺牲模块边界和协议一致性。