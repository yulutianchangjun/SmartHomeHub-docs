# 待确认问题清单（Phase 1 出口）

> 说明：以下问题来自原始文档与原理图的冲突/信息缺口。每项给出**建议默认方案**；如果用户没有特别说明，Phase 2 按“建议”执行，但涉及硬件接线的 Q-01 必须实物确认后才能写对应驱动/按键逻辑，不得凭猜测接电或驱动。

| 编号 | 影响 | 问题与依据 | 选项 / 建议默认 |
|---|---|---|---|
| Q-01 | 按键固件（不阻塞风扇闭环） | **KEY_DOWN 到底接哪个 GPIO？** BOM 写 GPIO14；原理图 B3 接 D12（GPIO12），D14 标 X 未连接。且 GPIO12 是 ESP32 strapping 引脚（MTDI），启动时被拉低/高会影响 flash 电压 | A) 以原理图为准用 GPIO12，并实测上电时不按 B3 能否正常启动、按 B3 是否影响 boot；B) 实际板子改过线/以 BOM GPIO14 为准（需核实 D14 是否已连通）。**建议：先以原理图 GPIO12 记录为暂定值，不写 B3 业务；用万用表确认后定稿**。在确认前不实现按键 B3、不在上电时采样/驱动 GPIO12 |
| Q-02 | display/buzzer 是否提供远程命令 | 任务书要求“Display、Buzzer 等业务能力是否允许远程控制需结合实际硬件确定”。OLED VCC 硬连 3.3V（只可 SSD1306 显示开/关，不是断电）；蜂鸣器为有源 2.4kHz 固定音调（只可通断） | A) **建议**：两者均允许远程“逻辑开/关”，`display.setPower` 只切 SSD1306 显示，`buzzer.setPower` 控蜂鸣器通断；不提供调频/音量/屏幕内容/模拟供电。B) 仅本地反馈，不提供远程命令。请在 A/B 中选择；如果选 B，本套文档中对应两条命令与 capability 行从 v1.1 移除 |
| Q-03 | 是否扩展风扇命令 | BOM 写“GPIO + PWM”，任务书只说风扇开关控制；原理图仅 AO3400A 低边开关由 GPIO26 驱动，未验证 PWM 调速可行性 | A) **建议 v1.0 仅 `fan.setPower`（开/关）**；待实物确认 AO3400A 栅极驱动与风扇 PWM 可行性后，再评审批次添加 `setSpeed`。B) 现在就要 PWM 调速，需补充频率/占空比/最低转速定义与验证计划 |
| Q-04 | 状态 `mode` 语义与本地自动化边界 | 任务书状态示例有 `"mode": "automatic"`，但未定义 automatic/manual；BOM 有 B1 MODE。若不定义，规则与手动命令关系不确定 | **建议**：`automatic` = 设备本地自动化规则参与控制；`manual` = 本地规则不执行，仅手动命令/按键；远程手动命令在两种模式下都可执行；本地规则为**边沿触发**（条件成立进入 activated、离开成立条件进入 deactivated），进入 automatic 时按当前有效测量重新评估。提供 `device.setMode` 远程命令。请确认是否接受；或给出你期望的优先级（例如“手动命令后自动退出 automatic”） |
| Q-05 | 按键交互 / OLED 菜单 | BOM 功能名 B1 MODE / B2 UP / B3 DOWN，但未说明短按/长按、调什么参数、OLED 菜单层级 | **建议默认（不阻塞 Phase 2）**：B1 短按切换 automatic ↔ manual；B2/B3 在 manual 下把氛围灯亮度 ±10（0–100 截断）并在必要时保持/设置灯光开关，OLED 显示当前值；具体菜单/长按行为在 Phase 3 前再定。按键去抖 50ms、非阻塞采样。请确认或给交互稿 |
| Q-06 | 用户/角色/初始管理员 | 选型有 Spring Security + `sys_user`，但未说明是否开放注册、角色粒度、初始账号怎么来 | **建议**：v1.0 不开放自助注册；内置一个管理员账号由 Phase 2 的启动初始化从环境变量（`ADMIN_USERNAME`/`ADMIN_PASSWORD`）创建，`password_hash` 用 BCrypt；角色先分 `ADMIN`（全部 + 操作日志/用户管理）与 `USER`（监测/控制/自动化）。所有 REST 控制 API 必须带 JWT，登录不开放给匿名读接口（健康检查除外）。请确认 |
| Q-07 | EMQX Cloud / 本地 Broker 接入信息 | 任务书使用 EMQX Cloud；没有实例域名、端口、CA、用户名、密码、是否启用 TLS 8883、认证方式（username/password 还是 mTLS），也无实例 | Phase 2 先用 **Docker Compose 在本机起 EMQX 开发实例**对通闭环（需先让 Docker daemon 运行），正式联调前你提供 EMQX Cloud 的 `MQTT_BROKER_URI`（`ssl://…:8883`）、设备/后端各自的账号凭据、CA 证书位置；一律经环境变量，不进 Git。若 EMQX Cloud 仅支持 1883 或不能自定义 ACL，请说明；**不允许匿名**。请确认是否接受“先本地 EMQX、后云端” |
| Q-08 | 默认参数 | 采样周期、心跳、命令超时、设备离线判定没有任务书数值 | **建议默认**（可在设备配置/后端配置中调整）：telemetry 5 秒；heartbeat 30 秒；设备离线判定 = 收不到任何消息 `3×heartbeat`（90 秒）或 LWT；命令超时默认 30 秒（接口可传 1–120 秒）；保留期原始遥测 30 天；历史查询默认最近 24 小时。确认即可沿用 |
| Q-09 | LD2410C UART 详细数据 | 原理图 TX2→LD2410C TXD、RX2→RXD 与常规 UART 交叉接法/清单说明相反（C-02）；任务只要求“人体存在状态”，OUT 脚已可得到 binary presence | **建议 v1.0**：只使用 `OUT→GPIO27` 读取 presence 布尔，UART2 不启用、不解析距离/动静目标；这样不受 C-02 影响。若后期需要 UART 详细数据，先用示波器/模块手册实测确认接线与协议，再新增 telemetry 字段。请确认 |
| Q-10 | 数据保留与聚合 | 任务书只说“保留策略合理”，没有时长/聚合档 | **建议 v1.0**：`iot_telemetry` TimescaleDB hypertable，按 7 天 chunk，`recorded_at` 分区，**有效读数**保留 30 天（retention policy）；无效读数不写遥测表，原始信封只在 `iot_mqtt_message.raw_payload` 保留 30 天（见 DATABASE_DESIGN）；聚合查询用 `time_bucket` 即时计算 1m/1h 平均/最小/最大/样本数（不预建 continuous aggregate，后续有需要再加）；压缩策略在 Phase 4 实测后再开。请确认 30 天是否合适 |
| Q-11 | 多设备范围 | 任务书只给一个设备 `esp32-main`，但数据表有 `device_id` 外键 | **建议**：v1.0 只接入 `esp32-main` 一台，但全部表/协议/接口按多设备设计（deviceId 参数化、能力表按设备）。不做设备配网/批量注册 UI。如需多设备或用户数据隔离（每人只看自己的设备），请说明 |
| Q-12 | 后端从零搭建的包名/工程名 | 没有既有后端代码；任务书模块命名已给定 | **建议**：Maven 父工程 `smart-home-hub-backend`，groupId `com.smartenvhub`，按任务书 10 个 `iot-app-*` 模块创建；不创建“为了占位”的空模块，随 Phase 2 需要逐个落地（先 common/framework/boot）。若无异议即按此执行 |
| Q-13 | 告警/通知是否需要独立功能 | 原任务书没有独立“告警中心/推送渠道”章节，但有“蜂鸣器声音提示、报警、操作反馈”和自动化执行记录。当前设计只做：设备事件 + 自动化日志 + UI 实时推送；不虚构短信/邮件/APP 推送 | **建议**：v1.0 不引入独立告警引擎/外推；如需要阈值告警，可作为 BACKEND 自动化规则 + WS 实时事件 + 日志表现。请确认是否接受 |
| Q-14 | 重启后输出与 mode 是否保持 | 任务书未定义输出状态的掉电记忆；早期模块设计提过“WS2812B 载入 NVS 状态”，但命令队列/去重环明确不持久化。若持久化风扇/灯/蜂鸣器，重启会绕过安全默认且需额外定义恢复时机 | **建议**：不持久化任何输出状态和 mode，不写 NVS 输出快照；每次启动按 [DEVICE_STATE.md](../protocol/DEVICE_STATE.md) §3 安全默认（fan/buzzer/氛围灯灭、display 逻辑开、brightness=100/白色、mode=automatic），NVS 只存 config/规则/必要元数据；重启后自动规则可按新测量正常触发。若需要断电记忆，请说明哪些组件及 manual 是否保留 |

> **2026-12-23 Phase 7 更新**：用户在《Phase 7启动前工作》中确认了设备 SN 与用户-设备绑定的方向并已实现（`iot_device.sn`、`iot_user_device`、`/devices/bind`）。因此 Q-11 原“只做单设备 / 不做每用户数据隔离”的建议已被覆盖：本轮起普通 USER 只能访问自己已绑定的设备（ADMIN 保持全量可见），新用户默认没有设备；实现见 [REST_API.md](../api/REST_API.md) §4.4.1、[PHASE7_VERIFICATION.md](PHASE7_VERIFICATION.md)。Q-01…Q-10/Q-12…Q-14 仍沿用原记录，不因 Phase 7 自动关闭。

> **2026-12-26 Phase 8 更新**：按用户《当前问题.md》，B3 采用原理图 GPIO12，B1/B2/B3 的本地菜单交互按该文件实现（B1 确认、B2 取消/下一值、B3 下一项），不再采用 Q-05 原先的亮度 ±10 建议；这只覆盖本地按键面板，**不代表真机电气验证通过**。灯光本地修改在线时只发 state 快照，不新增命令/能力。详见 [PHASE8_VERIFICATION.md](PHASE8_VERIFICATION.md)。

## 确认方式（Phase 2 开始前）

只需回复例如：`Q-01 选 A 并已实测；Q-02 A；Q-03 A；Q-04 接受；Q-06 接受；Q-07 先本地；Q-08/Q-10 接受；其余按建议`。未回复项按“建议默认”推进；**Q-01 的实测结果和 Q-07 的实际连法未确认前，对应功能保持待定，不会用猜测值上线。**
