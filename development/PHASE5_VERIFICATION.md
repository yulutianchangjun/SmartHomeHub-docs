# Phase 5 验证记录 — Flutter 移动端（SmartHomeHub）

> 记录：2026-12-22（Asia/Shanghai），用户确认「进行 Phase 5」后完成软件范围。
> 对应 [DEVELOPMENT_PLAN.md](DEVELOPMENT_PLAN.md) §7、[REST_API.md](../api/REST_API.md)、
> [WEBSOCKET_PROTOCOL.md](../api/WEBSOCKET_PROTOCOL.md)。
> **边界声明**：本轮没有 Android 真机或模拟器，也没有运行真实后端与真实 Broker。
> 已验证范围是 Flutter 静态分析、26 个单元/widget 测试、Android debug APK 的交叉
> 构建与 manifest 检查；不能写成“移动端全链路通过”或“T-WS-09…12 已全部通过”。

## 1. 结论摘要

| 项目 | 状态 | 实际证据 |
|---|---|---|
| Flutter 工程、依赖、Android 工程骨架 | ✅ 已建立 | `mobile_code`，Flutter 3.47.6 / Dart 3.13.5，Android applicationId `com.smartenvhub.smart_env_hub_mobile` |
| 登录、会话安全存储、会话恢复/过期处理 | ✅ 已实现并测 | `test/session_controller_test.dart` 7 例（内存存储 + 本地 stub HTTP server）；`test/widget_test.dart` 4 例 |
| REST API 封装、服务器地址规范化、DTO | ✅ 已实现 | `lib/data/smart_api.dart`、`lib/data/models.dart`、`lib/core/network/`；独立 URL 规范化单测 |
| STOMP 1.2 over WebSocket 编解码、事件模型 | ✅ 已实现并测 | `test/stomp_codec_test.dart` 6 例；`test/protocol_test.dart` 8 例 |
| 7 个功能页面与 5 个主导航 | ✅ 已实现；空态渲染通过 | 五个页签 AppShell smoke test（空设备）1 例；无 Android 实机视觉验收 |
| `dart format --set-exit-if-changed` | ✅ 通过 | 32 files, 0 changed，exit 0；[flutter_format.log](evidence/phase5/flutter_format.log) |
| `flutter analyze --no-pub` | ✅ 通过 | `No issues found!`，exit 0；[flutter_analyze.log](evidence/phase5/flutter_analyze.log) |
| `flutter test --no-pub --reporter expanded` | ✅ 通过 | **26/26**，exit 0；[flutter_test.log](evidence/phase5/flutter_test.log) |
| Android debug APK 构建 | ✅ 通过 | exit 0，`Built build\app\outputs\flutter-apk\app-debug.apk`；[flutter_build_apk.log](evidence/phase5/flutter_build_apk.log)、[apk_info.txt](evidence/phase5/apk_info.txt) |
| 真机/模拟器安装运行、真实后端 UI E2E、无障碍/暗色实屏 | ⛔ 未验证 | 无 Android 设备/模拟器；本轮没有启动真实后端或 Broker 做 UI 端到端；见 §5 |

**可以说**：移动端实现完整度已达到可做的软件范围，能通过静态分析、
26 个自动化测试，并产出可安装的 debug APK。
**不能说**：已在手机运行、已在真实后端登录并远程控制设备、WS 真实断线已恢复
通过、所有 TEST_PLAN 移动端用例通过、桌面端已完成。

## 2. 本轮实现

### 2.1 分层与文件

- `lib/core/`：统一错误 `ApiException`/`NetworkException`；Dio 客户端同时接受
  REST 响应信封并按 code 抛出业务错误；服务器地址规范化（去 `/api/v1`，默认
  `http://10.0.2.2:8080`，生成 `ws://…/ws/v1`）；`flutter_secure_storage` 会话持久化
  与测试用内存实现；STOMP 帧解析/编码和 WS 事件模型。
- `lib/data/`：`models.dart` 定义用户、设备、状态、配置、遥测（最新/历史点）、
  设备事件、命令、自动化规则/动作/条件/日志、操作日志、分页结果；`smart_api.dart`
  覆盖登录/当前用户、设备列表/详情/状态/可用性/能力/配置、遥测最新与历史、
  事件、命令创建/查询、自动化规则 CRUD+启停+日志、操作日志查询。
- `lib/state/`：`session_controller.dart`（恢复/登录/退出/过期）、
  `device_controller.dart`（快照加载、WS 增量、轮询回退、命令 pending→终态）、
  `realtime_controller.dart`（STOMP 连接、订阅、seq/epoch 去重、重连指数退避）、
  `automation_controller.dart`（规则分页/编辑/启停/删除、乐观锁 version、
  自动化日志）、`operation_log_controller.dart`（ADMIN 分页/过滤）。
- `lib/pages/`：`login_page.dart`；`app_shell.dart` 提供 **总览/环境/控制/自动化/设置**
  五个页签；`dashboard_page.dart`、`environment_page.dart`、
  `control_page.dart`、`automation_page.dart` + `rule_editor_page.dart`、
  `settings_page.dart`、`operation_log_page.dart`。
- `lib/theme/`、`lib/utils/`、`lib/widgets/`：Material 3 明暗主题、指标/时间/状态
  格式化、共用空态/错误/离线控件、实时连接状态面板。

### 2.2 关键行为

- 密码仅用于登录请求，不存储、不写日志；持久化内容为 access token、用户信息、
  过期时间、服务器地址。收到 401 或会话过期会清会话回到登录页并显示提示。
- 命令按钮提交后显示进行中状态，只有收到后端命令状态/重新查询到终态才显示
  结果；不会把 HTTP 202 当成功，也不会直接操作 GPIO 或连接 MQTT。
- WS 连接 `/ws/v1`，STOMP `CONNECT` 携带 Bearer token，订阅 `/topic/events`；
  解析事件中的 `epoch` / `sequence` 做快照与增量去重，重连后重新拉取设备与状态快照。
  连接状态可见（未连接/连接中/在线/重连中/认证失败）；无 WS 时设备列表有 REST
  轮询回退。STOMP 编解码与回避算法的纯逻辑已有单测；**没有真实 WS 服务端集成测试**。
- 自动化：仅展示 ADMIN 的写操作入口；规则编辑带触发指标/比较符/阈值/迟滞/冷却/
  动作（六种动作白名单）并由服务端最终校验；日志只读展示 `activated/deactivated`、
  `automation_executed` 等记录。`device.setMode` 不进入自动化动作白名单。
- 管理员操作日志只对 ADMIN 开放；USER 角色不显示入口且仍受后端 403 约束。
- 设备控制根据 capability 映射 UI：风扇、氛围灯（电源/亮度 0–100/颜色）、
  蜂鸣器、OLED、模式；能力未上报时不显示不存在的控制。

## 3. 实际验证

环境：Windows 10 工作区 `E:\Demo\school_demo\graduation_thesis`；
Flutter 3.47.6 stable（framework revision `5fc346839b`），Dart 3.13.5（见
[flutter_version.txt](evidence/phase5/flutter_version.txt)）；Android SDK 36、JDK 17。

### 3.1 静态分析与格式

```powershell
cd E:\Demo\school_demo\graduation_thesis\mobile_code
E:\DevTools\Dart_JDK\flutter\bin\dart.bat format --output=none --set-exit-if-changed lib test
# exit 0；Formatted 32 files (0 changed) in 0.22 seconds

E:\DevTools\Dart_JDK\flutter\bin\flutter.bat analyze --no-pub
# exit 0；No issues found! (ran in 7.4s)
```

证据：[flutter_format.log](evidence/phase5/flutter_format.log)、
[flutter_analyze.log](evidence/phase5/flutter_analyze.log)。
过程中出现过的未使用 import、空 catch 等 analyzer 提示已在提交前清理；
首次 widget 测试有两例按钮在 800×600 视口外，已用 `ensureVisible` 修正测试交互，
不是产品行为缺陷。

### 3.2 单元 / widget 测试 — 26/26

```powershell
E:\DevTools\Dart_JDK\flutter\bin\flutter.bat test --no-pub --reporter expanded
# 00:02 +26: All tests passed!  (exit 0)
```

| 文件 | 例数 | 覆盖内容 |
|---|---:|---|
| `test/stomp_codec_test.dart` | 6 | STOMP 帧编码/解码、转义、NULL 文本、分片解析 |
| `test/protocol_test.dart` | 8 | 服务器地址规范化与 API/WS 派生、重连退避边界、四类 WS 事件解析与未知事件忽略 |
| `test/session_controller_test.dart` | 7 | 无会话/过期缓存/缓存恢复后校验、401 清理、登录并持久化、错误凭据、非法地址 |
| `test/widget_test.dart` | 4 | 无会话启动登录页、非法方案本地提示、空凭据提示、过期会话重新登录提示 |
| `test/app_shell_smoke_test.dart` | 1 | 登录态 AppShell 五导航均渲染、无异常（空数据 fake API） |
| **合计** | **26** | 全部为 Dart 纯逻辑或 Flutter widget 测试 |

证据：[flutter_test.log](evidence/phase5/flutter_test.log)。`session_controller_test`
使用本地 loopback 的 stub HTTP server；`app_shell_smoke_test` 使用 fake API/
controller，**不是实际 Spring Boot 后端或真实 EMQX**。

### 3.3 Android debug APK 构建

```powershell
E:\DevTools\Dart_JDK\flutter\bin\flutter.bat build apk --debug --no-pub
# exit 0；√ Built build\app\outputs\flutter-apk\app-debug.apk  (Gradle assembleDebug 15.4s)
```

| 项 | 实际值 |
|---|---|
| 产物 | `mobile_code/build/app/outputs/flutter-apk/app-debug.apk`（构建目录不入 git） |
| 大小 | 174,727,489 bytes |
| SHA-256 | `2A1F2E1851372BB0A1F0FB8E8E0083FC2405441B42488F0559066DEBD1AF8BF4` |
| SHA-1（Flutter 生成 .sha1） | `458a7db070ff7675435eed774d6e6e38bd338648` |
| applicationId | `com.smartenvhub.smart_env_hub_mobile` |
| versionName / versionCode | `1.0.0` / `1` |
| compileSdk / targetSdk / minSdk | 36 / 36 / 24 |
| label | SmartHomeHub |
| 权限 / ABI | INTERNET；arm64-v8a、armeabi-v7a、x86_64（debug 通用 APK） |
| 签名 | debug keystore（仅调试，不是发布签名） |

证据：[flutter_build_apk.log](evidence/phase5/flutter_build_apk.log)、
[apk_badging.txt](evidence/phase5/apk_badging.txt)（aapt2 dump badging，exit 0）、
[apk_info.txt](evidence/phase5/apk_info.txt)（生成时间
2026-12-22T19:11:31+08:00、字节数、哈希）。

### 3.4 构建问题与修复（已归档）

1. Gradle 全局代理指向已关闭的本机端口：`flutter build apk` 的依赖下载连接
   `127.0.0.1:7890` 被拒；该配置属于本机用户目录，不入仓库。本次构建只在
   命令内临时绕过后用 `try/finally` 恢复并校验哈希一致，凭据未写入工程。
2. pub cache 在 C:、工程在 E: 时 Kotlin 增量缓存报
   `this and base files have different roots`；在
   `mobile_code/android/gradle.properties` 增加 `kotlin.incremental=false`
   （带注释）后解决。它牺牲增量编译速度，换取当前环境可重复构建。
3. 用户目录 `C:\Users\23678\.android` 不可写，`validateSigningDebug` 无法创建
   `debug.keystore.lock`；构建时把 `ANDROID_USER_HOME` 指向工作区内可写的
   `.android-user-home` 后成功（已在 `.gitignore` 忽略，不入库）。
4. 以上仅说明本机如何完成交叉构建，不代表 Android 运行已验证；没有安装 APK，
   没有真机截图或真实设备 UI 联调。

## 4. 文档与契约一致性

- 实现按现有 v1.0 协议/REST/WS 文档与后端当前代码的 DTO 字段对齐；本轮**没有
  改后端、协议 schema、固件或数据库**。
- 文档现状：`TEST_PLAN.md` 摘要表引用了 `T-UI-01…12`，正文没有逐条定义；本轮
  不把它们写作“通过”，仅在 [TEST_PLAN.md](TEST_PLAN.md) 顶部加了 Phase 5 实测
  范围注记。`DESKTOP`/`Phase 6`、`Phase 7` 系统级回归仍未开始。

## 5. 未验证项 / 遗留

- 没有 Android 真机/模拟器连接：未执行 `flutter install`/`flutter run`、未验证
  冷启动、登录、屏幕适配、键盘、旋转、后台恢复、进程被杀后的会话恢复。
- 没有真实后端/EMQX/设备闭环：`flutter test` 未请求真实 `http://…:8080` REST，
  未对真实 `/ws/v1` 做 STOMP 连接、断线重连、token 过期、后端重启测试。
  T-WS-09…12、T-REST-11/12 及 T-TEL-05 的移动端 UI 场景仍未按 TEST_PLAN 逐条执行。
- 环境/历史曲线页未在真实遥测数据下做交互截图验收；图表大历史性能、暗色主题
  的实屏对比度、无障碍语义/大字体未测。仅验证空态下的 AppShell 可渲染。
- APK 是 debug 构建，未做 release 混淆、签名、商店/安装兼容性验证。
- 已知环境约束：无 VS Build Tools、无浏览器在 `flutter devices` 中列为可用目标；
  Android 是唯一配置的平台。若后续要在 Windows/Web 跑，需要单独补平台工程后再验。

## 6. 复现与相关入口

- 运行与命令说明：[mobile_code/README.md](https://github.com/yulutianchangjun/SmartHomeHub-mobile/blob/main/README.md)。
- 证据目录：[evidence/phase5](evidence/phase5/)。
- 对应契约：[REST_API.md](../api/REST_API.md)、
  [WEBSOCKET_PROTOCOL.md](../api/WEBSOCKET_PROTOCOL.md)、
  [COMMAND_SPECIFICATION.md](../protocol/COMMAND_SPECIFICATION.md)、
  [AUTOMATION_PROTOCOL.md](../protocol/AUTOMATION_PROTOCOL.md)。

**验收口径**：本轮可以确认“Flutter 移动端实现 + 静态分析 + 26 个自动化测试 +
Android debug APK 构建”通过；不能确认需要真机、真实后端、真实 WS/设备或完整
TEST_PLAN 逐项执行的系统验收。
