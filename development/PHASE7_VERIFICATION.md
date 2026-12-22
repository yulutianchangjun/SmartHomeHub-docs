# Phase 7 启动前工作验证记录 — 设备绑定、ORM 迁移、配网与 SmartHomeHub 品牌统一

> 记录：2026-12-23（Asia/Shanghai）
> 依据：用户 2026-12-22 提供的《Phase 7启动前工作》（后端 MyBatis-Plus/yudao 结构、设备 SN 与用户绑定、固件配网、前端适配、四个 GitHub 公开仓库与 v1.0.0 release）。
> **范围声明**：本记录覆盖的是用户追加的「Phase 7 启动前工作」这一轮改造，**不是**
> [DEVELOPMENT_PLAN.md](DEVELOPMENT_PLAN.md) §9 的完整系统级验收报告；该计划中的完整
> SYS-01…12 真机故障矩阵仍未全部执行。
> **证据边界**：本轮验证到后端真实本地 PostgreSQL/TimescaleDB + EMQX 的模拟设备 E2E，
> 以及四端各自的单元/构建验证。**没有 ESP32 烧录、手机实测配网、真实 Wi-Fi/MQTT/NVS
> 掉电恢复或本轮 UI 人工点击验证**；用户此前反馈的真机结果不作为本轮新增硬件的实测证据。

## 1. 结论摘要

| 项目 | 状态 | 实际证据 |
|---|---|---|
| 后端持久层改用 MyBatis-Plus | ✅ 通过 | `iot-app-*` 业务模块持久层改为 Mapper/DO，MyBatis-Plus 3.5.15；无业务 `JdbcTemplate`/`JdbcClient` 调用；`mvn -q test` **26/26** |
| 后端目录按 yudao 风格重整 | ✅ 已完成 | 各域 `module/<domain>/controller`、`service`、`dal/dataobject`、`dal/postgres`，Mapper XML 归入 `src/main/resources/mapper/`；主类 `com.smartenvhub.SmartHomeHubApplication` |
| 设备 SN + 用户-设备关联 | ✅ 通过 | `iot_device.sn`（INSERT 默认 `SHH-`+12 位随机串，唯一 + 格式约束）与 `iot_user_device`；增量迁移 [phase7_device_binding.sql](../database/migrations/phase7_device_binding.sql) 已在本地库执行；binding E2E **35/35** |
| 绑定接口与访问可见性 | ✅ 通过 | `POST /api/v1/devices/bind`、`DELETE /api/v1/devices/{deviceId}/binding`；普通 USER 仅能访问已绑定设备，ADMIN 保留全部设备可见；无设备内细分权限 |
| 固件本地配网 + NVS 持久化 + 接口抽象 | ✅ 仅 host/编译 | SoftAP 门户 + 串口命令；`IClock`/`INvsStore`/`IWifiLink`/`IMqttTransport`/`IWifiProvisioning` 接口；host **66/66**、esp32dev SUCCESS、payload schema 校验通过 |
| 前端适配 | ✅ 已完成 | 桌面/移动端新增 SN 绑定/解绑入口、设备列表显示 SN；品牌统一为 **SmartHomeHub**；`pnpm typecheck`、50 Vitest；`flutter analyze`、26 tests、debug APK 均通过 |
| 回归 | ✅ 通过 | Phase4 自动化 59/59、操作日志 26/26、Phase3 遥测 30/30（模拟设备真实 DB/EMQX） |
| GitHub 公开仓库 + v1.0.0 release | ✅ 已发布 | `SmartHomeHub-backend`、`SmartHomeHub-desktop`、`SmartHomeHub-mobile`、`SmartHomeHub-hardware` 均为 public、带 v1.0.0 tag/release 和资产；另公开 `SmartHomeHub-docs` 独立文档仓（详见 §7） |
| ESP32 烧录/串口/手机浏览器配网/真实 NVS 掉电 | ⛔ 未验证 | 硬件受元件条件限制；只做 host fake 与交叉编译，不把编译通过说成真机通过 |

## 2. 后端：MyBatis-Plus 与目录结构

- 根 `pom.xml` 加入 MyBatis-Plus 3.5.15 的 Spring Boot 3 starter 与 jsqlparser；`iot-app-boot` 的
  `MybatisPlusConfig`/分页拦截器与类型处理完成，`application.yml` 配置 mapper 扫描与 XML 位置。
- 原 `iot-app-*/src/main/java/com/smartenvhub/<domain>` 下的 service/controller/DTO 迁入：
  ```
  com.smartenvhub.module.<domain>
    controller / controller/dto / service / dal/dataobject / dal/postgres
  ```
  Mapper XML 在对应模块的 `src/main/resources/mapper/`，业务 SQL 迁为 XML/注解 Mapper。
  `JdbcUserAccountRepository` 删除，改由 `UserAccountMapper` 提供登录查询；`DeviceActivityService`、
  遥测、自动化、outbox、操作日志等的 JDBC 实现均改为 Mapper/DO。仅框架 DataAccessException
  转换的注释仍提及 `JdbcTemplate`（非调用）。
- 兼容性：根 Maven `groupId`、Java 包前缀仍为 `com.smartenvhub`，目录/类命名按 yudao 风格但不改
  既有坐标，以避免前端契约和已发布路径失效；应用主类已改名 `SmartHomeHubApplication`。
- 新增 `DeviceAccessService`：`ADMIN` 可看全部设备；其他角色只能访问 `iot_user_device` 中自己
  绑定的设备。`DeviceController` 的设备详情/状态/可用性/能力/配置/事件/遥测/命令，以及命令列表/
  详情、自动化规则读改删和自动化日志按设备查询，均调用 `requireAccess`；未绑定返回
  `403 ACCESS_DENIED`。绑定后可使用该设备的全部功能，没有 device 级细粒度权限位。
- 绑定接口（详见 [REST_API.md](../api/REST_API.md) 的 Phase 7 增量）：
  - `POST /api/v1/devices/bind`，JSON 仅允许 `{ "sn": "..." }`；SN 去空格转大写，格式要求为
    `^[A-Z0-9][A-Z0-9-]{5,31}$`，长度 6–32 且以字母/数字开头。未知 SN → `404 DEVICE_NOT_FOUND`；
    空/非字符串/超长 → `400 VALIDATION_ERROR`；重复绑定幂等（`INSERT ... ON CONFLICT DO NOTHING`）。
    成功返回 `data: { deviceId, sn, boundAt }`，并写 `BIND_DEVICE` 操作日志。
  - `DELETE /api/v1/devices/{deviceId}/binding` 只删当前登录用户自己的绑定；返回
    `data: { deviceId, unbound: true, removed: boolean }`（重复解绑 `removed=false`，不泄漏他人是否绑定）；
    写 `UNBIND_DEVICE` 操作日志。
  - 新用户/新设备默认没有绑定；`docs/database/migrations/phase7_device_binding.sql` 仅为旧版体验
    自动把现有 `admin` 与 seed `esp32-main` 绑定（`ON CONFLICT DO NOTHING`）。

### 2.1 数据迁移

- [schema.sql](../database/schema.sql) 同步了 `iot_device.sn`（`VARCHAR(32) NOT NULL DEFAULT` 随机
  `SHH-` + 12 位十六进制大写；`uq_iot_device_sn` 唯一、`ck_iot_device_sn_format` 格式约束）和
  `iot_user_device(id,user_id,device_id,bound_at)`（PK、`(user_id,device_id)` 唯一、
  `device_id` 索引、两侧 FK `ON DELETE CASCADE`）。
- 增量迁移 `docs/database/migrations/phase7_device_binding.sql` 可重复执行（`ADD COLUMN IF NOT EXISTS`、
  `CREATE TABLE IF NOT EXISTS`、约束 `DO $$` 检查、`ON CONFLICT DO NOTHING`）；本地库已执行并检查：
  `iot_device` 的 `esp32-main` 有 SN，`admin` 与它有一条绑定。**未做自动数据库备份/回滚演练**，
  迁移前请按 DATABASE_DESIGN 备份；本文件不声称生产已迁移。

### 2.2 本轮发现的回归与修复

- 完成 MyBatis-Plus/OffsetDateTime 映射后，Phase4 自动化 E2E 首次失败于
  `BackendAutomationEvaluator` 日志中的 `java.time.DateTimeException: Unable to obtain OffsetDateTime
  from TemporalAccessor: ... of type java.time.Instant`，根因是
  `CommandService.createInternal` 内 `Duration.between(availability.lastSeenAt, now)` 混用了
  `OffsetDateTime` 与 `Instant`。已改为 `Times.instant(...)` 统一；`mvn -q test` 26/26 通过，
  重打包并以新 jar 重启后自动化 59/59 全部通过。
- 操作日志 E2E 的 TIMEOUT 断言曾因脚本 1.5s 等待与 1s 定时超时扫描竞争得到 `PUBLISHED`；DB 中
  实际 `finished_at` 是正确的 `TIMEOUT`，重跑 26/26 通过。属测试脚本时序抖动，不是后端状态机回归。
- 绑定 E2E 首次 34/35 是设备被前一个遥测 E2E 留在 ONLINE（还要等 90s 离线阈值）；待可用性变为
  OFFLINE 后重跑 35/35。说明测试需在开始前确认设备离线。

## 3. 固件：本地配网、NVS 与接口声明

- 新增纯接口（头文件）：`lib/app_core/src/app/IClock.h`、`INvsStore.h`、`IWifiLink.h`、
  `IMqttTransport.h`、`IWifiProvisioning.h`；`App` 通过接口注入，ESP32 适配实现位于
  `include/app/Esp32Clock.h`、`Esp32NvsStore.h`、`Esp32WifiProvisioning.h` 与 `src/app/Esp32*.cpp`。
- **本地配网**：首次启动没有有效 NVS 网络配置且编译期默认值也不可用时，自动进入非阻塞的
  SoftAP + 内置 WebServer 配网门户（`GET /`、`POST /save`、`POST /clear`）；串口 115200
  支持 `provision`/`clear`/`status`/`help`/`reboot`。Wi-Fi SSID/密码、brokerHost/Port、
  MQTT 账号密码、SNTP、deviceId 等由本地网页/串口输入，不再要求改代码或只写死域名。
- **NVS**：独立 `net_cfg` 键（暂存 `net_cfg_new`）保存配网字段；有 staging → 擦旧 → 写新 →
  回读 CRC32 校验 → 失败回滚；与 Phase3/4 的 `config`、`automation` 键分离，`clear` 不碰
  规则/配置。实际 NVS 掉电/恢复未真机验证。
- **MQTT 对象**：固件是 EMQX 的 MQTT 客户端，配网字段填写 EMSX broker 的主机/端口/凭据；
  不调用后端 HTTP API。默认编译配置不含真实局域网 IP 或真实凭据。固件不会主动对后端做
  HTTP 配网；后端只通过 MQTT 消息/数据库看到设备。协议 schema 没有新增线上消息类型。
- 验证（本机，2026-12-23 01:05 重跑，品牌改名后）：`pio test -e host` **66/66 PASSED**
  （新增 `test_phase7` 21 项）；`pio run -e esp32dev` SUCCESS（37.7s，RAM 15.9% = 52196/327680 B，
  Flash 88.6% = 1161154/1312710 B）；`python scripts/validate_outputs.py` OK（26 payload /
  7 schema）。日志见 [evidence/phase7](../development/evidence/phase7/) 的 `hardware_pio_host_test.log`、
  `hardware_pio_esp32dev_build.log`、`hardware_validate_outputs.log`。
- 未验证：烧录、串口启动、手机浏览器实际打开门户、真实 Wi-Fi/DHCP/SNTP、真实 EMQX 连接、
  NVS 掉电恢复、SoftAP/DNS/WebServer 在板上的行为。详见 [hardware README](https://github.com/yulutianchangjun/SmartHomeHub-hardware/blob/main/README.md)
  的 Phase7 段与「未验证项与风险」。

## 4. 前端适配与品牌统一

- **共同品牌**：`SmartHomeHub`（智能家居）。固件/后端/桌面/移动端对外名称统一；旧
  `Smart Environment Hub`、`Smart Env Hub`、`栖境`、`SmartEnvHubApplication`/`SmartEnvHubApp`
  在实现代码中改为 `SmartHomeHub...`。原始任务书 `init_project_doc.md`、历史证据与用户提供的
  原始文件不改写；`com.smartenvhub` Java 包前缀保留。
- **桌面端**（Tauri + Vue）：
  - 类型 `DeviceSummary` 增 `sn`；新增 `DeviceBinding`、`UnbindResult` 解析；API 新增
    `bindDevice(sn)`、`unbindDevice(deviceId)`；设备 store 新增 `bindDevice/unbindDevice`、绑定弹窗状态。
  - 新组件 `DeviceBindingModal.vue`：输入 SN，trim 转大写，6–32 位校验，只对输入错误/后端错误显示
    文案，成功后选中新绑定设备；空态 Dashboard、AppShell 的设备选择器和设置页均有「绑定设备」入口；
    设置页展示设备 SN、支持二次确认解绑。
  - 品牌：`package.json`/Tauri `productName`/`identifier`（`com.smarthomehub.desktop`）、窗口标题、
    `index.html`、README、`session_vault` 的 DPAPI entropy、appearance/存储键、`VITE_SMARTHOMEHUB_SERVER_URL`
    （旧 `VITE_SMART_ENV_SERVER_URL` 兼容）等统一。
  - 验证（01:03–01:04 品牌收尾后重跑）：`pnpm typecheck` exit 0；`pnpm test` **50/50（7 files）**；
    `pnpm build` 成功；`pnpm exec tauri build --no-bundle` exit 0，`src-tauri/target/release/app.exe`
    **21,865,429 B**（2026-12-23 01:04:18），SHA256 `A6AE30D0D4D4F294C5C759453FB7042E649D69FF0E92D0727A1440F4BAE48E3D`。
    未重新做该 exe 的窗口烟测，未做真实后端/EMQX 的 UI 端到端；本阶段未重跑 MSI/NSIS 全量打包（Phase6 曾卡 WiX 下载）。
- **移动端**（Flutter）：
  - `DeviceSummary`/`DeviceBinding` 增 SN 字段；API 增 `bindDevice`/`unbindDevice`；`DeviceController`
    增绑定方法；新 `device_binding_dialog.dart`；Dashboard 空态、设备健康区/设备选择器显示 SN
    与绑定入口；设置页展示 SN、二次确认解绑。
  - 包名/Android applicationId/命名空间/源码包改为 `com.smarthomehub.smart_home_hub_mobile`，显示名
    为「SmartHomeHub」，`SmartEnvHubApp` → `SmartHomeHubApp`；测试同步更新。
  - 验证（01:04 品牌收尾后重跑）：`dart format` exit 0；`flutter analyze --no-pub` **No issues found**；
    `flutter test --no-pub` **26/26**；`flutter build apk --debug` 成功，
    `build/app/outputs/flutter-apk/app-debug.apk` **209,876,304 B**，SHA256
    `C9A0257A9FA710BA1AA7F41ADDAE0660791163207DE28CC8EFF9CEB4CD73C0D5`（2026-12-23 01:04:33）。
    未再加设备绑定相关的新 widget/单元测试；未做 Android 真机/模拟器 UI 端到端。
- 其它：设备绑定/解绑写操作日志的动作码为 `BIND_DEVICE`、`UNBIND_DEVICE`，资源类型为
  `DEVICE_BINDING`；现有 Phase4 操作日志页面能展示这些记录；未新增独立「我的绑定」页面。

## 5. 最终验证命令与证据

以下均为 2026-12-23 收尾重跑（在品牌改名为 SmartHomeHub 后）的实际结果，日志全部位于
[development/evidence/phase7](../development/evidence/phase7/)：

| 验证 | 结果 | 日志文件 |
|---|---|---|
| 后端 `mvn -q test` | exit 0；**26 tests, 0 failures/errors**（6 个 Test 类） | `backend_mvn_test.log` |
| 绑定 E2E `scripts/phase7_binding_e2e.py` | 35/35（修复时序后重跑） | `binding_e2e_result.json` |
| Phase4 自动化 E2E 回归 | 59/59 | `regression_phase4_automation_e2e.json` |
| Phase4 操作日志 E2E 回归 | 26/26（重试后） | `regression_phase4_operation_log_e2e.json` |
| Phase3 遥测 E2E 回归 | 30/30 | `regression_phase3_telemetry_e2e.json` |
| 桌面 `pnpm typecheck` / `vitest` / `build` | 0 / 50 passed / OK | `desktop_typecheck.log`、`desktop_vitest.log`、`desktop_vite_build.log` |
| 桌面 `tauri build --no-bundle` | exit 0，exe 21,865,429 B（SHA256 见 §4） | `desktop_tauri_release.log` |
| 移动 `dart format` / `analyze` / `test` / `build apk --debug` | 0 / no issues / 26 passed / OK（APK 209,876,304 B） | `mobile_*.log`、`mobile_apk_info.txt` |
| 固件 host / esp32dev / payload schema | 66/66 / SUCCESS / OK（26 payload, 7 schema） | `hardware_pio_host_test.log`、`hardware_pio_esp32dev_build.log`、`hardware_validate_outputs.log` |
| 本地数据库核对 | `iot_device` 1 行（`esp32-main` / SN `SHH-D543B5E57DA6`）、`iot_user_device` 1 行（admin 绑定） | 本文档 §2.1；绑定 E2E 报告 |

说明：后端的本地 8080 服务当时由开发进程（PID42876）承载，健康检查需 JWT；已通过登录
API 返回 200 验证。本轮没有把服务状态写入仓库，也没有把真实凭据写入任何文档/代码。

## 6. 未验边界与遗留项

1. **硬件真机**：缺少可烧录/可上电的 ESP32，不声称 Wi-Fi 配网、MQTT、NVS 掉电、传感器、
   自动化动作真机通过；用户也说明本轮硬件受元件限制无法测试。
2. **客户端 UI**：本轮只通过了编译/类型检查/单测/构建，没有桌面窗口或 Android 设备上的
   人工点击验收；此前用户反馈的真机全通属于 Phase6 及以前的成果，不能替代本轮 SN 绑定 UI 的验证。
3. **完整 Phase 7 系统矩阵**：DEVELOPMENT_PLAN §9 的 SYS-01…12（含 Broker 断线、后端 kill -9、
   电源重启等）并未因本记录自动视为完成。
4. **打包**：桌面 release 只验证了 `--no-bundle` 可执行文件，没有重新生成 MSI/NSIS；移动端仅 APK debug。
5. **数据迁移**：本地数据库已执行，未做生产备份/回滚演练；其它已有数据环境的迁移需要自行先备份。
6. **品牌范围**：原始任务书、原始用户输入和与历史阶段有关的证据保留旧名/原引用；GitHub 仓库
   名按 SmartHomeHub-* 命名，不保证所有外部链接自动改写。

## 7. GitHub 发布

四个代码仓与独立文档仓均已发布为 public（`yulutianchangjun`），每个仓库在 `main` 的同一提交上
带 annotated `v1.0.0` tag，并创建非 draft、非 prerelease 的 GitHub Release。资产附
`SHA256SUMS.txt`（sha256 小写）。

| 仓库 | 发布提交 | v1.0.0 Release 资产 |
|---|---|---|
| [SmartHomeHub-backend](https://github.com/yulutianchangjun/SmartHomeHub-backend) | `38a3876` | [Release](https://github.com/yulutianchangjun/SmartHomeHub-backend/releases/tag/v1.0.0)：`SmartHomeHub-backend-v1.0.0.jar` |
| [SmartHomeHub-desktop](https://github.com/yulutianchangjun/SmartHomeHub-desktop) | `fbedbe7` | [Release](https://github.com/yulutianchangjun/SmartHomeHub-desktop/releases/tag/v1.0.0)：`SmartHomeHub-desktop-v1.0.0-windows-x64.exe` |
| [SmartHomeHub-mobile](https://github.com/yulutianchangjun/SmartHomeHub-mobile) | `f245fcf` | [Release](https://github.com/yulutianchangjun/SmartHomeHub-mobile/releases/tag/v1.0.0)：`SmartHomeHub-mobile-v1.0.0-android-debug.apk` |
| [SmartHomeHub-hardware](https://github.com/yulutianchangjun/SmartHomeHub-hardware) | `410463e` | [Release](https://github.com/yulutianchangjun/SmartHomeHub-hardware/releases/tag/v1.0.0)：`SmartHomeHub-hardware-v1.0.0-esp32dev-firmware.bin` |
| [SmartHomeHub-docs](https://github.com/yulutianchangjun/SmartHomeHub-docs)（辅助文档仓） | `main`（含本记录） | [Release](https://github.com/yulutianchangjun/SmartHomeHub-docs/releases/tag/v1.0.0)（说明与证据索引；本地账号文件不入库） |

- 资产 SHA256 与 §4 的本地构建产物一致：backend `E0D0B136…E1817`；desktop `A6AE30D0…48E3D`；
  mobile `C9A0257A…3C0D5`；hardware `412E2EEA…4110`（完整值见 `SHA256SUMS.txt`）。
- 桌面资产为 `tauri build --no-bundle` 的可执行文件，不是 MSI/NSIS 安装包；移动端是 debug APK；
  固件是 `esp32dev` 应用镜像（不含 bootloader/分区表，建议用仓库的 `pio run -e esp32dev -t upload`）；
  后端 jar 需要外部 PostgreSQL/TimescaleDB 与 EMQX。未验范围仍以 §6 为准。
