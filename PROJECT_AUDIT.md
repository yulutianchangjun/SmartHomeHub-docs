# Phase 0 项目审计报告

> 审计日期：2026-12-21 ｜ 版本：v1.0（Phase 0 / Phase 1 交付）｜ 时点快照
>
> **时点说明**：本报告中的“代码仓为空”“Docker daemon 未运行”“Phase 2 等待确认”等是 2026-12-21 Phase 0 审计时的事实。随后用户已确认开始 Phase 2；实际实现、验证证据与未验边界统一见 [PHASE2_VERIFICATION.md](development/PHASE2_VERIFICATION.md)，不要把本页的历史环境描述当作当前状态。

## 1. 审计范围与依据

- 范围：`E:\Demo\school_demo\graduation_thesis` 下五个目录（`docs`、`backend_code`、`hardware_code`、`mobile_code`、`desktop_code`）、其中的 Git 状态、全部文档与原理图/3D 图、本机工具链。
- 依据：[init_project_doc.md](init_project_doc.md)、[下载环境约束.md](下载环境约束.md)、[元器件清单列表.md](元器件清单列表.md)、[SCH_Schematic1_1-P1_2026-12-21.png](SCH_Schematic1_1-P1_2026-12-21.png)、[3D_PCB1_2026-12-21.png](3D_PCB1_2026-12-21.png)。
- 方法：目录/Git 实查、文档逐条提炼、原理图局部放大读图（以网络标号为准）、本机命令探测。**原理图读图不等于电气验证，最终以实物万用表/I²C 扫描为准。**

## 2. 结论摘要

1. 四个代码仓库全部为空（仅有 `.git`，无提交、无任何源码/构建文件/测试）。**没有任何既有实现可复用，也没有需要兼容的旧接口**。文档中“在现有 Spring Boot 项目基础上扩展”的表述与实际不符，Phase 2 需从零搭建骨架（见 C-06）。
2. 业务需求、非功能约束、硬件清单、原理图和 3D 图齐全，足以开展架构与协议设计；但存在 **若干硬件连接冲突和产品语义空白**（第 5 节），其中 `KEY_DOWN` 引脚冲突、LD2410C UART 接线方向需优先确认，且不应擅自改线。
3. 本机 JDK 17、Maven、Node、pnpm、Rust、Flutter、PlatformIO 已存在；**Docker daemon 当前未运行**，EMQX Cloud 端点与凭据、数据库实例均不存在。Phase 1 只做文档，未安装/升级/移动任何环境。
4. 已完成 Phase 1 的架构、协议、API、数据库、硬件约束、开发与测试等设计文档，见 [docs/README.md](README.md)。**Phase 2 等待用户确认后开始，本次未编写业务代码。**

## 3. 工作区现状

| 目录 | 现状 | 可复用内容 | 缺口 |
|---|---|---|---|
| `docs/` | Git 仓库 main、无提交；5 个原始文件未跟踪，本次新增设计文档 | 需求、约束、BOM、原理图、3D 图 | 原始文档存在冲突/歧义；无既有架构/协议 |
| `backend_code/` | 仅 `.git`，无提交 | 无 | Spring Boot 工程、构建、配置、迁移、测试全部缺失 |
| `hardware_code/` | 仅 `.git`，无提交 | 无 | PlatformIO 工程、固件、引脚定义、协议实现全部缺失 |
| `mobile_code/` | 仅 `.git`，无提交 | 无 | Flutter 工程全部缺失 |
| `desktop_code/` | 仅 `.git`，无提交 | 无 | Tauri + Vue 工程全部缺失 |

其他事实：

- 未发现 `AGENTS.md` 或额外规范文件；五个仓库均为 `main` 分支、无 remote、无 stash。
- 工作区根目录不是一个 Git 仓库；各子目录是独立仓库。本次未做任何 `git commit`。
- 原始文档未修改；新增文档全部在 `docs/` 下，未触碰四个代码目录。

## 4. 原始资料盘点

| 原始资料 | 可提炼的关键约束 |
|---|---|
| `init_project_doc.md` | 总体目标、五大业务域、四端分工、技术栈硬约束、MQTT 思路、数据表建议、分阶段要求；当前阶段只执行 Phase 0 和 Phase 1，等待确认后才进入 Phase 2 |
| `下载环境约束.md` | Windows + PowerShell；本地工具安装在 `E:\DevTools\`；**不得替用户安装开发环境**；版本检查并以实际兼容为准；优先 Docker Compose |
| `元器件清单列表.md` | 14 类模块、引脚意图、供电与 I²C 地址线索；同时含与原理图不一致处 |
| 原理图 PNG | 各网络标号、驱动拓扑、上拉/下拉、地址脚、供电网络（本报告第 5 节） |
| 3D PCB 图 | 单颗 WS2812B、按键 B1–B3、SOIC14 缓冲器、KF 端子与排针布局的实物拓扑佐证 |

### 4.1 必须遵守的需求主线

- **业务域**：环境感知（温湿度/气压/光照/人体存在）、环境控制（风扇、RGB 氛围灯亮度/颜色、蜂鸣器、OLED）、设备联动与自动化、设备管理、日志与数据。执行动作必须经过 **Command 层**，状态以 ESP32 实际上报为准；**不得把用户命令等同于执行成功**；不得用 `0` 代替无效/未知传感器值。
- **技术栈（不得替换）**：ESP32 Arduino + PlatformIO + C++17 + MQTT 5.0；后端 Java 17 + Spring Boot 3 + Spring Security + MyBatis-Plus + PostgreSQL + TimescaleDB + MQTT + Spring WebSocket；移动端 Flutter + Riverpod + Material 3；桌面端 Tauri + Rust + Vue 3 + TypeScript + Pinia + Naive UI + ECharts；基础设施优先 Docker Compose + EMQX（EMQX Cloud 优先）。
- **通信**：设备只通过 MQTT 接入，后端是唯一业务入口；客户端只通过 HTTPS/WSS 或 WS 访问后端，**不允许直接连接 MQTT Broker**；MQTT 5.0、TLS、**禁止匿名**、无硬编码凭据。
- **通信可靠性**：QoS/Retain、消息去重（`messageId`）、命令 ACK/Result、超时、重复/迟到消息、设备离线、重连恢复（Retained 配置/自动化、状态快照）、时间同步、JSON Schema 与错误码统一。
- **四端**：桌面端（监测大屏/设备控制/自动化/历史/日志/设置）、移动端（仪表盘/环境/设备控制/自动化/设置）、硬件端（本地传感/显示/按键/本地自动化/断网继续执行基础规则）、后端（MQTT 收发、认证、命令管理、遥测、自动化、告警、WS 推送、日志）。
- **交付阶段**：Phase 0 审计 → Phase 1 架构、协议、数据库、硬件约束、计划文档 → **等待确认** → Phase 2 最小闭环（先风扇）→ … → 测试与优化。推进原则：先设计后编码、先接口后实现、先单模块后联调、先最小闭环后扩展。

### 4.2 非功能约束

- 统一命名、统一接口规范、统一数据类型、统一时间格式、统一错误码、统一 JSON 结构。
- 四端分层，UI /命令/硬件解耦；禁止 UI 直接处理原始 MQTT 报文。
- 关键步骤先写测试；每个阶段可验证；不一次性生成整个项目。
- 安全：JWT + Spring Security，密码 BCrypt（不存明文）；MQTT TLS、非匿名、最小权限 ACL、密钥只走环境变量/忽略文件；控制 API 必须鉴权。
- 页面/操作响应流畅；长时间运行不能泄漏内存或任务；所有写入有边界与时间限制。
- 历史数据、命令、自动化、操作日志必须可追溯，保留策略合理。

## 5. 原理图审阅与冲突清单

> 符号：C = 冲突/需裁决；G = 信息缺口；D = 本设计已作决定，仍需确认。

| ID | 级别 | 发现 | 证据 | 影响与建议 |
|---|---|---|---|---|
| C-01 | 阻塞固件按键 | **KEY_DOWN 引脚冲突**：清单写 GPIO14，原理图 B3→D12（GPIO12），D14 网络标 X 未连接 | [元器件清单列表.md] 按键表；原理图“功能按键模块”与 ESP32 右侧符号 | 以原理图实际网络 `GPIO12` 为暂定依据，但 **GPIO12 是 ESP32 strapping 引脚（MTDI，启动时影响 flash 电压），开机时按下可能影响启动**。Phase 2 必须实物确认；在确认前不实现 B3 按键初始化。详见 Q-01 |
| C-02 | 阻塞雷达 UART | 原理图把 ESP32 `TX2` 网络接到 LD2410C 符号的 `TXD` 脚、`RX2` 接 `RXD` 脚，而清单要求 TX↔RX 交叉 | 原理图“LD2410C 人体存在传感器模块”；BOM 接线说明 | 疑为符号命名/网标错误或实际错接。**v1.0 只依赖 LD2410C 的 `OUT`→GPIO27 读取 presence**，不依赖 UART 帧，所以不阻塞第一阶段；如需 UART 详细帧再实测修正/飞线确认（不改 PCB 文档） |
| C-03 | 需确认 | 清单写“风扇：GPIO + PWM”，任务要求只写“风扇开关控制”，原理图仅 AO3400A 低边开关从 GPIO26 驱动 | BOM；原理图“风扇MOSFET控电模块”；任务示例状态仅 `power` | v1.0 **只定义 `fan.setPower`**，不虚构调速；若后续要 PWM 需确认 AO3400A 栅极驱动/风扇额定、PWM 频率与占空比，再新增命令 |
| C-04 | 需确认 | 名称不一致：Topic 用 `ambient_light`，状态示例键用 `ambientLight` | 原任务书 MQTT/状态示例 | 本设计统一 **component ID、state key、参数名全部 snake_case：`ambient_light`**；保留其它示例中可对齐的字段 |
| C-05 | 需确认 | 屏幕“power”不是断电：OLED VCC 硬连 3.3V，没有 MOSFET；只能做 SSD1306 显示开/关（0xAE/0xAF） | 原理图 OLED 引脚 2→VCC=3.3V | 定义 `display.power` 为**逻辑显示开关**：`false` 黑屏/不发显示，`true` 恢复；不是供电通断。需确认是否允许远程控制 display 与 buzzer（Q-02） |
| C-06 | 需确认 | 原文档说“在现有 Spring Boot 项目基础上扩展”，但 `backend_code/` 为空仓库 | 目录实查 | Phase 2 新建按正式包名的 Maven 多模块工程（见架构文档），不伪造“已有代码” |
| C-07 | 不阻塞 | 原理图 B2、B3 文字都标 “MODE”，清单功能名是 B2=UP、B3=DOWN | 原理图“功能按键模块” vs BOM | 按 BOM 业务名（UP/DOWN）和电气网络（D33/D12）处理；不按丝印文字理解功能 |
| C-08 | 已决定 | 蜂鸣器为有源 2.4 kHz，固定音调；只能通断，无音量/调频；无源 PWM 驱动不成立 | 原理图“有源蜂鸣器模块” S8050；BOM 有源蜂鸣器 | v1.0 仅 `buzzer.setPower`（布尔），不做 tone/frequency/volume；需确认是否允许远程控制（Q-02） |
| C-09 | 已决定 | WS2812B 只有 1 颗；无白色独立通道，`setColor` 的 RGB 三通道 0–255 即全部能力；无读回，状态是固件实际驱动值 | 原理图 WS2812B-B；3D 图；BOM 数量 1 | 不做灯带分段/灯效/白光通道；“状态”指固件确认已施加的输出锁存值（硬件无回读传感器） |
| C-10 | 已决定 | 无光敏以外的回读，风扇无转速/电流反馈，灯无颜色回读，蜂鸣器无反馈 | 原理图；BOM | 设备状态是 **ESP32 固件上报的执行后实际输出锁存值**，不是物理量测量值；UI/协议文档必须说明该边界，不得宣称“测到” |
| C-11 | 环境 | Node v25.7.0 位于 `D:\NodeJS`，不在约束中建议的 `E:\DevTools`；其余工具已在 `E:\DevTools` | 工具链探测 | 不移动/重装用户已有 Node；按实际安装记录到环境文档；若 Phase 2 出现 Node 25 与 Tauri 工具链兼容问题再按实测处理（不擅自升级） |
| C-12 | 环境 | Docker CLI 存在但 daemon 未运行；无数据库/EMQX 实例 | `docker info` 失败 | Phase 2 首先验证 Docker Desktop/daemon；不得把“Docker 可用”当作已证实。详见环境文档与 Q-07 |

### 5.1 已确认的硬件事实（后续编码必须据此）

- I²C：`SDA=GPIO21`，`SCL=GPIO22`；BH1750 `ADDR→GND → 0x23`（已由原理图确认）；AHT20（典型 0x38）、BMP280（典型 0x76，SDO 可配 0x77）、SSD1306（典型 0x3C/0x3D）**地址仍须 Phase 2 I²C 扫描确认**，不得把典型值当已验证。
- 执行器：`fan GPIO26`（高=开，R2 10k 下拉默认关）、`buzzer GPIO25`（高=响，R1 1k 基极电阻，NPN）、`WS2812B DIN ← SN74AHCT125D ← GPIO23`（经 R4 330Ω、电平转换到 5V 逻辑）、`OLED I²C`（SSD1306，3.3V）。
- 输入：`LD2410C OUT=GPIO27`；`B1=GPIO32`、`B2=GPIO33`、`B3=GPIO12`（依据原理图，见 C-01）；按键另一端共地，**无外部上拉，固件须 INPUT_PULLUP，按下为低电平**。
- 串口：`TX2=GPIO17`、`RX2=GPIO16`（LD2410C UART 存在 C-02 疑问，不作为 v1.0 依赖）。
- 供电：外部 12V→5V 降压模块在 PCB 外，经 KF301 端子引入 5V；5V 供雷达/WS2812B/蜂鸣器/风扇，3.3V 来自 ESP32 DevKit 并供全部 I²C 设备。5V/3.3V 最大电流与同时点亮风扇+全白灯+蜂鸣器的压降需 Phase 2 实测。
- **不能声称存在的硬件功能**：无 RTC（时间靠 SNTP/NTP）、无电流/转速/颜色回读、无独立蜂鸣器调频、无风扇 PWM 调速（待定）、无更多 LED、无音频采集、无光照以外环境执行器。

## 6. 信息缺口与待确认事项

这些不阻塞 Phase 1 的文档设计，但阻塞或影响后续实现，完整条目、选项与推荐默认值见 [OPEN_QUESTIONS.md](development/OPEN_QUESTIONS.md)。
最关键的是：Q-01 KEY_DOWN 引脚/GPIO12 strapping；Q-02 display/buzzer 远程控制边界；Q-03 风扇是否需要 PWM；Q-04 `mode` 与本地自动化的语义；Q-05 按键菜单交互；Q-06 用户/角色与初始管理员；Q-07 EMQX Cloud 接入信息；Q-08 数据保留/采样默认值等。

## 7. 审计后确定的工程基线（本套文档统一口径）

- 设备 ID：`esp32-main`；Topic 根：`smarthome/v1/devices/esp32-main/...`；协议 `schemaVersion = "1.0"`。
- 四层解耦：硬件驱动／组件管理（Component） → Command → MQTT/协议 → 业务服务；本地按键与本地自动化也走 Command 层，不绕过。
- 后端为模块化单体（Maven 多模块 + Spring 事件总线），单实例 v1.0；跨模块只通过应用服务或事件通信，禁止循环依赖。
- **单一事实来源**：后端设备最新状态只采信 ESP32 的 `state` 完整快照（`command_result.state` 是命令反馈，不直接覆盖设备快照）；遥测只信有效测量值；控制结果以设备 `command_result` 为准。
- 通信协议、状态模型、错误码、数据库、REST/WebSocket 的完整定义以 Phase 1 文档为准；改动必须先改协议文档并升版本，代码后动。

## 8. 工具链实查（仅检查，未安装/修改）

| 工具 | 实测 | 备注 |
|---|---|---|
| JDK | 17.0.12，`E:\DevTools\JDK_Version\jdk-17.0.12` | `JAVA_HOME` 已设置 |
| Maven | 3.9.16 | `E:\DevTools\Maven_Version\apache-maven-3.9.16` |
| Node / pnpm | Node v25.7.0（`D:\NodeJS\node.exe`）；pnpm 存在 | Node 不在 `E:\DevTools`；pnpm 版本待 Phase 2 记录 |
| Rust | rustc/cargo 1.99.1 | Tauri 依赖的系统 WebView2 等未验证 |
| Flutter / Dart | 3.47.6 / 3.13.5 | `flutter doctor` 未在审计阶段执行 |
| PlatformIO | Core 6.2.0，`E:\DevTools\platformIO\Home\penv\Scripts\pio.exe` | 不在 PATH，调用用绝对路径 |
| Docker | CLI 29.0.1，Compose v2.40.3 | **daemon 未运行**，无法启动容器 |
| psql / gradle | 不在 PATH | 无需 Gradle；数据库走 Docker/Phase 2 |

详细的环境变量计划、启动与版本固定策略见 [DEVELOPMENT_ENVIRONMENT.md](development/DEVELOPMENT_ENVIRONMENT.md)。

## 9. 审计结论

- **Phase 0 完成**：现状、可复用资料、冲突与缺口、工具链已记录。
- **Phase 1 完成（待确认）**：设计文档已生成并通过文档一致性/JSON 语法检查；`database/schema.sql` 已通过 sqlglot 解析，并在 PGlite（嵌入式 PostgreSQL，跳过 TimescaleDB 扩展专用语句）中执行标准 DDL 与两次幂等种子。**未在真实 PostgreSQL 16 + TimescaleDB 实例验证**（Docker daemon 未运行、psql 不在 PATH）、未做硬件实测、未编写业务代码；临时校验依赖不在项目目录中。
- 下一步：用户确认本报告第 5 节需裁决项和 [OPEN_QUESTIONS.md](development/OPEN_QUESTIONS.md)；确认后才进入 Phase 2 的最小可运行闭环（先风扇）。
