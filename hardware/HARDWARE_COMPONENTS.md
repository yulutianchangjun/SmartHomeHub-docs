# 硬件元器件、原理图判读与能力边界（V1.0）

> 依据：[原理图原图](../SCH_Schematic1_1-P1_2026-12-21.png)、[3D PCB 图](../3D_PCB1_2026-12-21.png)、[元器件清单列表.md](../元器件清单列表.md)、任务书 [init_project_doc.md](../init_project_doc.md)。
> **事实等级**：本文的引脚/连接来自原理图 PNG 的判读，3D 图只用于拓扑佐证；没有实物实测。标为“待实测”的项目在 Phase 2 用万用表/上电探针确认前，不得写成固件硬编码事实。冲突与来源见 [PROJECT_AUDIT.md](../PROJECT_AUDIT.md) 的 C-01…C-12。

## 1. 板级总览

- 主控：一块 **ESP32-WROOM-32 DevKit**（原理图标号 U2，DOIT ESP32 DEVKIT 风格：USB Type-C、EN、BOOT、3V3/GND/VIN）。
- 供电：USB Type-C 或 **KF301-2P 接线端子**（原理图网络 `+5V`）。外部 12V→5V 降压模块是板外器件，**不在 PCB 上**；KF301 只可接稳压后的 5V，严禁把 12V 直接接到 KF301 或 ESP32 的 VIN。
- DevKit 的 3V3 引脚在原理图中标为 `VCC`，给 SSD1306、GY-302、AHT20+BMP280 等 3.3V 器件供电；`+5V` 给 ESP32 VIN、LD2410C、WS2812B、有源蜂鸣器、风扇座供电。所有地共地。板载 LDO 具体型号与电流余量未核实（待实测）。
- 原理图里 USB +5V 与 KF301 +5V 在同一网络，**未见隔离/防反灌**；实际接线时不要同时用两个来源给板供电，是否可同时接需实测确认。
- 板载 1 颗 WS2812B（“氛围灯”），无显示屏以外的显示器件；无 RTC、无风扇转速/电流回读、无灯电流采样、无继电器。

## 2. 元器件与功能清单

| 标号 / 器件 | 数量 | 连接与关键外围 | 设计用途 / 边界 |
| --- | --- | --- | --- |
| ESP32-WROOM-32 DevKit | 1 | USB Type-C；`+5V→VIN`；3V3 网络标 `VCC` | MCU、WiFi/MQTT、采样、执行器、本地规则/显示；2.4GHz WiFi；无蓝牙配网设计 |
| GY-302（BH1750FVI 光感模块） | 1 | I²C：`SDA=GPIO21`、`SCL=GPIO22`；模块 ADDR 脚接 GND | 环境照度 `illuminance`（lux）。ADDR 接 GND ⇒ 7-bit 地址 **0x23**（由原理图可确定） |
| AHT20 + BMP280 模块 | 1 | 同一 I²C 总线 GPIO21/22；3.3V `VCC` | `temperature`（°C）与 `humidity`（%）由 AHT20 提供；`pressure`（hPa）由 BMP280 提供。AHT20 典型 0x38，BMP280 典型 0x76/0x77，**必须 I²C 扫描后确认**。BMP280 自带温度仅为内部补偿，不作为 `temperature` 读数 |
| HLK-LD2410C 人体存在雷达 | 1 | `+5V`；`OUT→GPIO27`；另接 D16/D17（见下） | v1.0 只用 OUT 的二元存在状态 `presence`（boolean）。TXD/RXD 虽接到 ESP32 串口脚，但接线与常规交叉不符（C-02）；**v1.0 不初始化 UART2，不解析距离/速度/动静目标**（Q-09） |
| 0.96 英寸 SSD1306 OLED | 1 | 3.3V `VCC`；I²C `SDA=GPIO21`、`SCL=GPIO22` | 128×64 单色本地显示。`display.setPower` 只切 SSD1306 display on/off（0xAE/0xAF）；**VCC 恒供，无法断电**。不提供远程画面/文字 API；典型地址 0x3C/0x3D，待扫描 |
| WS2812B-B（单颗 RGB 智能灯） | 1 | 5V VDD；数据：`GPIO23 → SN74AHCT125D → R4 330Ω → DIN`；C1 100nF 去耦；DOUT 未用 | 1 像素氛围灯，逻辑状态三段 `power/brightness/color`。亮度是软件 RGB 缩放，不是独立 PWM 白光通道；无灯效/多区/动画 |
| 有源蜂鸣器（2.4kHz） | 1 | `+5V → 蜂鸣器+`；蜂鸣器−→ S8050 集电极；S8050 发射极 GND；基极← R1 1kΩ ← `GPIO25` | **有源**蜂鸣器，固定 2.4kHz，只可通断；`buzzer.setPower(true)` 持续响直到 false/模式动作/重启。无音调、音量、旋律能力（不是 PWM 无源蜂鸣器） |
| S8050 NPN + R1 1kΩ | 1+1 | 见蜂鸣器；高电平导通 | 蜂鸣器低边开关；GPIO 高 ⇒ 导通鸣响 |
| AO3400A N 沟道 MOSFET + R3 100Ω + R2 10kΩ | 1+1+1 | 栅极← R3 100Ω ← `GPIO26`；栅源 R2 10kΩ 下拉；源极 GND；漏极接 J2 2 脚 | 风扇低边通断开关；R2 保证复位/高阻时默认关；无栅极上拉 ⇒ 高有效。无外置续流二极管出现在原理图中（见 §3.1 风险） |
| J2T / KF2510-2P 风扇座 | 1 | 1 脚 `+5V`，2 脚接 MOSFET 漏极 | 外接 5V 两线风扇（负载在板外）；v1.0 只 `fan.setPower` 开关，无测速/电流回读、无调速 PWM（Q-03） |
| SN74AHCT125D（SOIC-14，单通道使用） | 1 | 5V 供电；输入来自 GPIO23，输出→R4 330Ω→WS2812B DIN；OE 低使能 | 3.3V 逻辑到 5V WS2812B 数据的单向电平缓冲/整形。不可省，亦不能反接方向 |
| R4 330Ω、C1 100nF | 1+1 | WS2812B 数据串联电阻、VDD-GND 去耦 | 数据限流/振铃抑制、电源去耦 |
| B1 / B2 / B3 轻触按键 | 3 | 各自一端接 GPIO，另一端共地；无外部上拉 | 固件须 `INPUT_PULLUP`，按下 LOW。B1=GPIO32（MODE）、B2=GPIO33（BOM：UP）。**B3 原理图接 GPIO12，BOM 表写 GPIO14，冲突 C-01**；原理图 B2/B3 文字均印 “MODE” 与 BOM 功能名不符（C-07）。B3/GPIO12 在确认前不实现（Q-01） |
| KF301-2P 电源输入端子 | 1 | `+5V` 与 GND | 外部稳压 5V 输入（与 USB 二选一，勿同时接） |
| 其他无源件 | — | R2 10kΩ、R3 100Ω、R4 330Ω、R1 1kΩ、C1 100nF | 见各行；全板无外部晶振/无独立 RTC |

> 说明：R1、R2、R3、R4 的编号/阻值来自原理图符号；BOM 同时给出可选料号（例如 MOSFET 一栏列过 SI2302、2N7002，但原理图实际标注 **AO3400A**）。以原理图为准，替补料须实测栅极阈值后再确认。

## 3. 分模块电气路径与能力

### 3.1 风扇（`fan`，GPIO26）

```
+5V ── J2 脚1 ──[风扇]── J2 脚2 ── D(MOSFET) 
                                    AO3400A  S ── GND
GPIO26 ── R3 100Ω ── G(AO3400A)
                  │
                 R2 10kΩ
                  │
                 GND
```

- `GPIO26 = HIGH` ⇒ Vgs 高 ⇒ AO3400A 导通 ⇒ 风扇通电；`LOW/高阻` ⇒ R2 下拉 ⇒ 关。**软件上电初始化先把 GPIO26 置低再输出**，禁止上电毛刺。
- 原任务书建议“GPIO + PWM”，但硬件只见低边开关；**v1.0 只定义 `fan.setPower`**，不实现 `setSpeed`。不得把“没验证的 PWM”写进 API/UI（Q-03）。
- **待实测量/审查**：原理图未画跨接风扇两端的续流二极管（只 MOSFET 体二极管在回路中不能替代跨负载续流）；电机断开的感性反峰可能超过 AO3400A 应力。Phase 2 先分析板子/外接风扇驱动是否自带保护，并低速通断实测后再长期运行；如需补焊飞线由用户确认。相关：Q-01? 否，见 Q-03/审计 C。
- 无转速、电流、故障回读；`command_result` 成功只表示命令成功执行（GPIO 已按要求置电平），不等于实测风速。

### 3.2 WS2812B 氛围灯（`ambient_light`，GPIO23）

- 数据链：`GPIO23（3.3V CMOS）→ SN74AHCT125D 输入→ 输出 → R4 330Ω → WS2812B DIN`。缓冲器 VDD=5V、OE 固定使能，所以 GPIO23 不直接接 WS2812B DIN；固件写 GPIO23 的 RMT 数据即可。
- **单颗** WS2812B-B；发送一帧 GRB 24bit 数据。板上有 C1 100nF 5V 去耦。LED VDD=5V。
- 业务逻辑见 [COMMAND_SPECIFICATION.md](../protocol/COMMAND_SPECIFICATION.md) §2.1：逻辑 `power/brightness/color`；实际输出：
  - `power=false` ⇒ 实际 RGB=(0,0,0)；
  - 否则 `actual_c = round(color_c × brightness / 100)`，`c∈{r,g,b}`，8 位整数（实现建议 `(c*brightness+50)/100`）。
- `brightness 0…100`、`color rgb 0…255` 是业务缩放，不是独立色温/PWM 通道；不做彩虹/灯效/多像素/多段。
- 状态只发布逻辑字段；无实际亮度/电流回读。不要用 `setPower(true)` 假设灯一定亮：brightness 可能为 0。

### 3.3 有源蜂鸣器（`buzzer`，GPIO25）

- `GPIO25→R1 1kΩ→S8050 基极`；发射极 GND，集电极接蜂鸣器负端，蜂鸣器正端 `+5V`。GPIO 高 ⇒ S8050 饱和导通 ⇒ 响；GPIO 低 ⇒ 停。
- 器件是**有源**蜂鸣器，标称 2.4kHz；只有 `buzzer.setPower`（boolean）。`true` 连续响，直到 false、模式动作/状态安全复位或重启。**无 `setTone`/`setVolume`/`setMelody`**；没有音频反馈输入。
- `buzzer.setPower` 是否开放远程属于 Q-02 建议方案 A；按默认设计可远程逻辑开/关，用户若选 B 则在 v1.1 移除。模式切换时是否提示音见 DEVICE_STATE 模式动作；提示音时长与占空由固件实现，不伪造硬件可调频。

### 3.4 OLED（`display`，I²C）

- 0.96 英寸 SSD1306 128×64，I²C 4-pin 模块；`VCC` 来自 3.3V 网络，SCL=GPIO22，SDA=GPIO21。OLED VCC **硬连**，没有电源开关/晶体管，不能真正断电。
- `display.setPower(false)` 仅调用 SSD1306 控制器显示关（display off，如命令 `0xAE`）；`true` 开显示（`0xAF`）。关闭时模块仍耗电。
- 没有远程显示内容命令：屏幕只在设备本地显示（环境值/网络/模式等，Phase 3 定稿）。没有 `display.setContent`/`setText`/亮度硬件控制。
- I²C 与 GY-302、AHT20、BMP280 共享总线；固件要串行化/互斥（见 MODULE_DESIGN）。是否上拉电阻（板载模块常自带上拉）待实物确认。

### 3.5 光感 GY-302 / BH1750（I²C 0x23）

- 原理图 GY-302 的 ADDR 接 GND ⇒ 7-bit 地址 **0x23**。VCC 来自 3.3V；SDA=GPIO21、SCL=GPIO22。
- 业务输出 `illuminance`，unit=`lux`，合法范围 0–65535（16 位量程，见 telemetry schema）；不在范围/读数失败时报告 `valid=false`（无 value）。
- 不加外部采样保证，精度/量程需实板对照；不是光照开关/颜色传感器。

### 3.6 温湿度气压 AHT20+BMP280（I²C）

- 同一模块的 AHT20（温湿度）与 BMP280（气压）挂 I²C GPIO21/22。**AHT20 提供 `temperature` 与 `humidity`；BMP280 提供 `pressure`**；BMP280 的内部温度仅作气压补偿，不产生第二条 `temperature`。
- 量程/合法值（与 telemetry schema 一致）：temperature −40…85 °C，humidity 0…100 %，pressure 300…1100 hPa。`unit` 固定为 `"celsius"`、`"percent"`、`"hPa"`。
- 某传感器读取失败/越界时只让该指标 `valid=false`（对象只有 `valid/unit`，不带 value/旧值），不得把旧读数伪装成当前有效值。
- I²C 地址通常 AHT20=0x38、BMP280=0x76/0x77（SDO 接法决定），原理图未给出地址焊盘信息；**Phase 2 先扫描确认**，不要硬编码多个地址并发访问。

### 3.7 LD2410C 人体存在（`presence`，GPIO27）

- 模块 5V 供电；OUT 接 GPIO27，固件将 GPIO27 配为输入读取。v1.0 的 `presence` 是布尔“有人/无人”（OUT 电平判定极性以模块手册与实测为准，Phase 2 先读空闲基线）。雷达可能受风扇、振动、金属遮挡影响，安装注意；标称探测距离/角度以货品手册为准（BOM 未给出可写死的数值）。
- UART 接线问题：原理图 `TX2→TXD`、`RX2→RXD`，正常 UART 需要 TX/RX 交叉；且 GPIO17/16 与常规 ESP32 UART2 命名不一致（C-02）。**v1.0 不启用 UART2、不读距离/能量/动静目标、不向雷达写配置**（Q-09）。若未来启用需先在实板确认引脚复用与协议，另立协议版本。
- 不要把 presence 当安全/安防级传感器；只是环境存在状态。

## 4. 明确的“没有/不做”能力（防虚构）

| 假想能力 | 结论 | 原因 |
| --- | --- | --- |
| `fan.setSpeed` / PWM 调速 | v1.0 不提供 | 原理图只有 AO3400A 低边开关；PWM 可行性未测（Q-03） |
| 风扇转速/电流回读、故障检测 | 无 | 没有 tach/采样电路 |
| `buzzer.setTone` / 音量 / 音乐 | 无 | 有源固定 2.4kHz 蜂鸣器，仅通断 |
| `display.setContent` / setText / 硬件调亮度 | v1.0 无 | 屏幕仅本地显示；SSD1306 软件调光不作为命令开放 |
| 灯效/动效/多区/灯带长度变化 | 无 | PCB 只有单颗 WS2812B |
| `device.reboot` / OTA / 配网 | v1.0 无 | 任务书未要求，协议未定义；不能凭空加 |
| 光照/温湿度校准参数、传感器量程设置 | 无 | 未定义配置命令；只有采样间隔等 config |
| 外接继电器/GPIO 扩展 | 无 | 未在原理图/清单中存在 |

## 5. 硬件相关待确认项（引用 OPEN_QUESTIONS）

- **Q-01**：B3 的 GPIO 冲突（原理图 GPIO12 vs BOM GPIO14）；GPIO12 是 strapping（MTDI，参与 flash 电压选择），开机时被按下/上拉可能导致 boot 失败。确认前不初始化 B3/GPIO12。
- **Q-02**：display/buzzer 是否允许远程逻辑开/关（建议 A：允许，但只有 on/off）。
- **Q-03**：是否只保留风扇 on/off（建议 A）；PWM 不假设。
- **Q-09**：LD2410C 仅 OUT 使用（建议）。
- **Q-14**：重启后输出/模式不保持，使用安全默认（详见 DEVICE_STATE）。
- 其他：I²C 地址扫描、风扇续流保护、板载电源电流余量/纹波、按键 B3、LD2410 OUT 空闲电平，均为 Phase 2 硬件探针前置。

## 6. 参考与维护

- 引脚级细节（复用、启动电平、禁止事项）见 [GPIO_MAPPING.md](GPIO_MAPPING.md)。
- 元器件的来源冲突/审计证据见 [PROJECT_AUDIT.md](../PROJECT_AUDIT.md)；命令与状态的权威语义见 [COMMAND_SPECIFICATION.md](../protocol/COMMAND_SPECIFICATION.md)、[DEVICE_STATE.md](../protocol/DEVICE_STATE.md)。
- 修改硬件文档时同步更新 [README.md](../README.md) 的硬件入口与 [TEST_PLAN.md](../development/TEST_PLAN.md) 的探针项；**未经实测不得把“典型地址/典型电平”写成已验证事实**。
