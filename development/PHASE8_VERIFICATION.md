# Phase 8 验证记录 — 本地面板、离线 OLED/氛围灯与配网预填（2026-12-26）

> **范围声明**：本轮响应用户《当前问题.md》，同时记录 EMQX 局域网端口映射与设备 `deviceId` 排障结论。本轮只改固件与相关文档；**没有新增或改变线上 MQTT/REST/WS 契约、schema、后端或客户端**。证据仅覆盖 host 单测、ESP32 交叉编译、协议样例校验；**没有烧录、串口或真板验证**，不能把它当作 `DEVELOPMENT_PLAN.md` §9 的完整系统验收。

## 1. 用户问题与排障结论

### 1.1 Docker 中 EMQX 的端口必须对局域网可达

用户已把本地 Docker EMQX 端口从仅本机回环改为 `1883:1883`。这里记录通用要求，避免文档示例误导：

- **应为** `-p 1883:1883`（或 compose 的 `ports: ["1883:1883"]`）；监听在宿主机的所有接口，Wi‑Fi/LAN 上的 ESP32 才能连到 EMQX。
- **不要**写成 `-p 127.0.0.1:1883:1883`（或 `127.0.0.1:1883:1883`）：容器里的 1883 只映射到宿主机回环，局域网设备会出现连接被拒/超时。Windows 防火墙还需允许 TCP 1883 入站。
- 设备通过 EMQX 的 MQTT 主题与后端通信，**不直接访问 Spring Boot HTTP 服务**；改 1883 映射后不需要改 Spring `server.port`，也不要在配网页填后端地址。
- 本轮实际 Docker 状态由用户确认已修复；仓库没有保存用户本机的 Docker 配置或真实密码。

### 1.2 设备 `deviceId` 与 MQTT clientId 的双前缀问题

用户提到固件能 CONNECT 但 SUBSCRIBE 返回 `rc=-19`，查看 EMQX 日志看到 clientId `device-device-esp32-main`。用 Paho MQTT5（同一账号）复现：

- 使用 `clientId=device-device-esp32-main`、订阅 `smarthome/v1/devices/device-esp32-main/command` → **SUBACK 135**（无权限）。
- 同一账号、订阅规范主题 `smarthome/v1/devices/esp32-main/command` → **SUBACK 1（QoS 1，成功）**。

原因：固件把 `deviceId` 再拼上 `device-` 前缀作为 clientId，并把它放进 `.../devices/{deviceId}/...` 主题；配网页里把 Device ID 填成了 `device-esp32-main`，于是变成双前缀，EMQX 按 `esp32-main` 的 ACL 拒绝。**正确做法：配网页的 Device ID 填 `esp32-main`**（与文档快速约定一致，规则 `^[a-z0-9][a-z0-9-]{2,31}$`）；生成的 clientId 才是 `device-esp32-main`。若确实要使用其他 deviceId，必须同步调整 EMQX 的认证/ACL 与后端设备 ID。`docs/LOCAL_ACCOUNTS.md`（本机忽略文件）记录本地 MQTT 账号，本文不写明文凭据。本次未改固件的 deviceId 前缀逻辑。

**复核（用户反馈仍显示"授权不匹配"后）**：EMQX 日志最新一次连接仍是 `clientid: device-device-esp32-main`，订阅 `smarthome/v1/devices/device-esp32-main/command`，结果 `source: authorization.no_match config`；`iot_device` 表里的设备 ID 只有 `esp32-main`。同一账号直接探测：错误双前缀 clientId/主题 → SUBACK **135**，`device-esp32-main` + `.../devices/esp32-main/command` → SUBACK **1**。因此不是认证或 EMQX 规则失效，而是板上 **NVS 里保存的旧 Device ID 还没改**；仅重新烧录通常不会覆盖 NVS 配网区。处理：串口 115200 输入 `provision`（或 B3 进入重置确认、B1 确认清除配网配置并进入配网模式），连 `SmartHomeHub-Setup-XXXXXX` 打开 `http://192.168.4.1/`，把 Device ID 从 `device-esp32-main` 改为 **`esp32-main`**（Broker 用户名仍是 `device-esp32-main`），保存并等自动重启。不要通过在 EMQX 里放行 `device-esp32-main` 主题来绕过：后端设备表、发布和订阅仍全部使用 `esp32-main`。重启后串口应打印 `clientId=device-esp32-main`，EMQX 日志不再出现 `authorization.no_match`，客户端列表也能看到设备在线。

## 2. 固件实现

### 2.1 按键（原理图确认 B3 为 GPIO12）

按原理图的 B1–B3 低电平有效输入（内部上拉），host 可测的 40 ms 去抖与状态机：

| 按键 | GPIO | 主界面（Dashboard）按一次 | 菜单内 |
| --- | --- | --- | --- |
| B1 | GPIO32 | —（确认键） | 确认/确定、关灯等（见流程） |
| B2 | GPIO33 | —（下一切换） | 取消、亮灯、下一颜色/亮度 |
| B3 | GPIO12 | 进入“重置 Wi‑Fi”确认页 | 下一项/下一菜单；亮度页的 B3 返回主界面 |

B3 的循环流程（按用户要求）：

1. Dashboard 按 B3 → `RESET WIFI CONFIG?`；**B1 确认**清除配网/身份并进入配网模式；**B2 取消**回 Dashboard；**B3** 进入下一项。
2. `AMBIENT LIGHT POWER`：**B2 亮**、**B1 灭**（设置 `ambientPower` 后回 Dashboard）；**B3** 到颜色页。
3. `COLOR SELECT`：B2 在 8 个预置色间切换并有预览（RED/ORANGE/YELLOW/GREEN/CYAN/BLUE/PURPLE/WHITE）；**B1 确认**；**B3** 到亮度页（不确认色选择）。
4. `BRIGHTNESS`：B2 在 5 档（10/25/50/75/100%）循环预览；**B1 确认**；**B3** 返回 Dashboard（亮度保持先前确认值）。
5. 任一菜单 15 s 无操作自动回 Dashboard。确认后的灯功率/颜色/亮度会更新内存 `DeviceState` 并立即应用；在线时发布完整 state 快照，离线仅本地生效（不缓存待发消息）。

按键内部使用统一的 `ButtonDebouncer`（40 ms）——只认稳定后的释放→按下沿；`LocalPanel` 是纯 C++ 状态机，不依赖 Arduino。`App::serviceLocalPanel()` 在主循环中**位于联网/配网分支之前**，因此断网时仍采样按键。清除配网时若 NVS 清除/回读失败则不动当前配置并结束操作；清除成功后进入配网门户。

### 2.2 OLED 与 WS2812B 氛围灯

- OLED：SSD1306 128×64 I²C，与传感器共享 21/22 引脚，探测 0x3C 再 0x3D；未找到时禁用显示但不阻塞主循环（核心仍可运行）。无按键时显示 Dashboard：温湿度/气压/光照/人体存在、风扇/氛围灯状态与亮度/RGB、`B3: MENU`；未拿到有效读数的指标显示 `--`。最多每 200 ms 刷新（内容相同不重绘）。
- WS2812B：单像素，`dataGpio=23`；`ambientPower=false` 时熄灭；开时按 `ambientBrightness` 缩放 RGB（默认亮度 100、白 255,255,255）。`App` 在每个主循环调用 `ambientLight_.apply(state_)` 且驱动内部去重；不依赖 WiFi/MQTT，离线变化立即可见。
- 启动时先把风扇/蜂鸣器拉到安全电平，再初始化面板；主循环在**配网模式**也继续刷新 OLED 和氛围灯。OLED/灯没有新增远程协议能力；原 `display.setPower`/灯命令语义未改。
- 相关文件：`include/app/Esp32Buttons.h`、`src/app/Esp32Buttons.cpp`、`include/app/Esp32OledDisplay.h`、`src/app/Esp32OledDisplay.cpp`、`include/app/Ws2812AmbientLight.h`、`src/app/Ws2812AmbientLight.cpp`、`lib/app_core/src/app/LocalControl.{hpp,cpp}`；`include/app/AppConfig.h` 增加 `PanelConfig` 常量（B1=32、B2=33、B3=12、WS2812=23、OLED=0x3C、I²C 地址）；`platformio.ini` 增加 `Adafruit SSD1306`、`Adafruit NeoPixel`（Adafruit GFX 随 SSD1306 拉取）。

### 2.3 配网页默认填充

`IWifiProvisioning::setFormPrefill` 新增一个默认空实现，ESP32 门户实现用当前内存中有效配置/表单值预填 Wi‑Fi SSID、brokerHost、brokerPort、brokerUsername、deviceId、SNTP server；密码字段只显示是否已设置/placeholder，**不回显明文**。空密码框提交时沿用已存密码。首次无配置时只保留协议默认值（port 1883、pool.ntp.org 等，不伪造 SSID/凭据）。串口 `provision` 命令重新打开门户时传当前配置以供预填。

## 3. 验证与证据

| 项 | 命令/结果 | 证据 |
| --- | --- | --- |
| host 全量 | `pio test -e host`：**93/93 PASSED**（protocol 15、phase3 15、phase4 15、phase7 21、phase8 27），28.247 s | [host-test.log](evidence/phase8/host-test.log) |
| 新增 Phase 8 | `pio test -e host -f test_phase8`：27/27 PASSED；首次 2 个测试预期错误已修 | [host-test-phase8-only.log](evidence/phase8/host-test-phase8-only.log) |
| ESP32 交叉编译 | `pio run -e esp32dev`：**SUCCESS**，319.40 s；RAM 53,964 B（16.5%）、Flash 1,204,441 B（91.9%）；RAM/Flash 数字来自本轮最终 build2 日志 | [esp32-build.log](evidence/phase8/esp32-build.log)、[first attempt](evidence/phase8/esp32-build-first-attempt.log) |
| 协议样例 | `python scripts/validate_outputs.py`：**OK**，26 payload / 7 schema；未新增线上消息字段 | [schema-validation.log](evidence/phase8/schema-validation.log) |
| 构建产物 | `firmware.bin` 1,227,632 B，SHA256 `836ECB3E02341F829DE26376126B3B84D38D6A2CB3519CD1531F36DD00F8592B` | 本机 `.pio/build/esp32dev/firmware.bin`（不入库） |

**首次构建失败**：`Adafruit_SSD1306.h` 未找到（PlatformIO 依赖未声明）；在 `platformio.ini` 加库声明后重跑成功。`git diff --check` 退出 0（仅有 LF/CRLF 行尾提示）。

## 4. 未验证边界

- 没有 ESP32 真板烧录/串口启动验证；没有实际按下 B1/B2/B3、测量 GPIO12 strapping 上电影响或去抖、查看 SSD1306 实物显示、确认 WS2812B 颜色/亮度或供电/电平。
- 没有连接真实 Wi‑Fi 或 EMQX 做配网回填页面实测；门户 HTML 预填只在 host 逻辑/fake 层测试。无 NVS 断电恢复实测。
- 没有用手机/浏览器实际点击验证页面，无远程手动控制与本地面板并发竞争的真机证明。
- 离线 OLED/氛围灯的行为通过 `LocalControl` 与 `App::serviceLocalPanel` 的 host 测试覆盖；`App.cpp` 的 Arduino 适配层只保证交叉编译成功，未实机执行。

## 5. 未变更 / 后续

- 未改后端、移动端、桌面端或协议文档；未提交任何真实凭据。
- 若要完成真机验收，应在接入传感器与面板模块的实板上按 [硬件 README](https://github.com/yulutianchangjun/SmartHomeHub-hardware/blob/main/README.md) 的未验清单执行，并在此补证据；在此之前测试数字只代表 host/编译。
