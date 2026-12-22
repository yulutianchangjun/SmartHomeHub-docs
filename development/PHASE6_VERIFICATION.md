# Phase 6 验证记录 — Tauri 桌面端（SmartHomeHub）

> 记录：2026-12-22（Asia/Shanghai），用户确认「进行 Phase 6」后推进桌面端。
> 依据 [DEVELOPMENT_PLAN.md](DEVELOPMENT_PLAN.md) §8、[MODULE_DESIGN.md](../architecture/MODULE_DESIGN.md) §5、
> [REST_API.md](../api/REST_API.md)、[WEBSOCKET_PROTOCOL.md](../api/WEBSOCKET_PROTOCOL.md)。
> **边界声明**：本轮通过 TypeScript 类型检查、50 个 Vitest 单元测试、2 个 Rust 单元测试、
> Vite 生产构建和 Tauri release（`--no-bundle`）构建，并观察到 `.exe` 能创建窗口。
> **没有启动真实后端/EMQX 做桌面 UI 端到端，没有人工点击或真机外设证据；安装包未产出。**

## 1. 结论摘要

| 项目 | 状态 | 实际证据 |
|---|---|---|
| Vue 3 + TypeScript + Vite + Pinia + Naive UI + ECharts 工程 | ✅ 已建立 | `desktop_code`；Vue 3.5.48、Vite 8.4.5、TypeScript 6.0.3、Pinia 4.1.1、Naive UI 2.45.3、ECharts 6.1.0 |
| Tauri 2 + Rust 壳、会话加密存储 | ✅ 已建立并测 | `src-tauri/src/session_vault.rs`；Windows DPAPI 加解密/篡改拒绝 2 个 Rust 单测；Tauri command 注册于 `lib.rs` |
| 登录、会话恢复/过期、路由守卫 | ✅ 已实现 | `stores/auth.ts`、`services/sessionVault.ts`、`router.ts`；未做真实后端登录 UI 验收 |
| 运行总览、环境监测、设备控制、历史数据 | ✅ 已实现 | `views/DashboardView.vue`、`EnvironmentView.vue`、`ControlView.vue`、`HistoryView.vue`；空态/错误态由 API 驱动 |
| 自动化规则列表、新建/编辑、日志 | ✅ 已实现 | `AutomationView.vue`、`AutomationEditorView.vue`、`stores/automation.ts`；六动作白名单、服务端最终校验 |
| 设置、设备配置、ADMIN 操作日志 | ✅ 已实现 | `SettingsView.vue`、`OperationLogsView.vue`；USER 不显示管理入口且路由守卫拦截 |
| `pnpm typecheck` | ✅ 通过 | `vue-tsc -b` exit 0；[typecheck.log](evidence/phase6/typecheck.log) |
| `pnpm test` | ✅ 通过 | **7 files / 50 tests**；[vitest.log](evidence/phase6/vitest.log) |
| `pnpm build` | ✅ 通过（有 chunk 体积警告） | 5543 modules，1.13s；[frontend_build.log](evidence/phase6/frontend_build.log) |
| `cargo test` | ✅ 通过 | **2 passed**；[cargo_test.log](evidence/phase6/cargo_test.log) |
| `pnpm exec tauri build --no-bundle` | ✅ 通过 | exit 0；release `app.exe` 21,866,461 B；[tauri_build_no_bundle.log](evidence/phase6/tauri_build_no_bundle.log) |
| 可执行文件启动烟测 | ✅ 仅进程级 | 启动 8 秒仍存活、主窗口标题正确、随后结束；[smoke_start.txt](evidence/phase6/smoke_start.txt) |
| MSI / NSIS 安装包 | ⛔ 未产出 | 打包阶段停在从 GitHub 下载 WiX，日志 >10 分钟无进展后终止；不是编译失败 |
| 真实后端/EMQX 的 UI 端到端、视觉/无障碍实屏、安装/升级 | ⛔ 未验证 | 只有上述静态、单测、构建与进程启动证据 |

**可以说**：桌面端软件范围已落到 `desktop_code`，前端静态检查、单测、生产构建、
Rust 单测和 Tauri release 可执行文件构建通过，`.exe` 能启动窗口。
**不能说**：桌面端已在真实后端登录/控制成功、真实 WS 断线已恢复、安装包可用、
所有 T-UI/T-DESK/T-WS 用例通过或真机已验证。

## 2. 本轮实现

### 2.1 工程与分层

- `src-tauri/`：Tauri 2 壳（`productName=SmartHomeHub`，identifier `com.smartenvhub.desktop`），
  仅暴露 `save_session` / `load_session` / `clear_session` 三个命令；`session_vault.rs`
  使用当前 Windows 用户的 DPAPI 加密 token 存储，前端不在 WebView localStorage
  持久化 access token。CARGO 依赖见 `Cargo.lock` 与 `Cargo.toml`。
- `src/types/contracts.ts`：REST/WS DTO 与解析辅助（用户、设备、状态、遥测、命令、
  自动化规则/日志、操作日志、分页等）；运行时不依赖后端 Java 类。
- `src/services/`：`http.ts` 统一 REST 信封/错误；`api.ts` 覆登录、设备、
  遥测/历史、命令、自动化、设备配置、操作日志；`stomp.ts` STOMP 1.2 over
  WebSocket 编解码；`wsEvents.ts` 事件投影；`realtimeTracker.ts` epoch/seq 去重；
  `serverUrl.ts` 服务器地址规范化与 HTTP/WS 派生；`sessionVault.ts` 调用 Tauri
  command 并提供浏览器 fallback 判定；`runtime.ts` 判断 Tauri 环境。
- `src/stores/`：Pinia `auth`（恢复/登录/过期/登出、本地会话）、`devices`（设备快照、
  WS 增量、轮询兜底、命令 pending→终态）、`realtime`（STOMP 连接、重连退避、
  snapshot 重新拉取）、`automation`（规则/日志、乐观 version、启停删除）、
  `operations`（ADMIN 分页/筛选）、`appearance`（浅色/深色/跟随系统）。
- `src/utils/`：指标元信息与格式化、自动化动作/条件文案与校验、ECharts
  历史序列降采样/单位（0–100 亮度按 command schema）、时间/状态/审计标签格式化。
- 页面与路由：`LoginView`；`AppShell` 主导航为运行总览、环境监测、设备控制、
  历史数据、自动化、设置，另有 ADMIN 才出现的操作日志。路由为
  `/dashboard`、`/environment`、`/control`、`/history`、`/automation`、
  `/automation/new`、`/automation/:ruleId/edit`、`/settings`、`/operations`。

### 2.2 关键行为

- 登录后从 realtime store 连接 `/ws/v1`（STOMP CONNECT 带 Bearer token，订阅
  `/topic/events`）；`RealtimeBadge` 显示未连接/连接中/在线/重连中/认证失败。
  重连使用有界指数退避，重连成功重新拉取设备/状态/规则快照，按事件
  epoch/sequence 去重，并按已知缺口补 REST 快照；无真实 WS 服务端集成验证。
- 命令创建只把 HTTP 202 当作“已接受”，随后通过命令状态轮询/WS 更新显示
  pending 与终态；不把 MQTT PUBACK 或 HTTP 202 当硬件成功，不直连 MQTT/GPIO。
- 控制页按设备 capability 显示控制：风扇、氛围灯（电源、亮度、颜色）、蜂鸣器、
  OLED、模式；`device.setMode` 仅手动控制，不出现在自动化动作选项。
- 自动化表单覆盖指标（temperature/humidity/pressure/light 或同 backend schema）、
  比较符、阈值、迟滞、冷却、优先级、最多 16 条规则说明；提交时带 `version`
  乐观锁。自动化日志与规则分页；写操作入口只对 ADMIN 显示并由后端 403 约束。
- 设置页可查看/更新后端地址（地址规范化）、设备配置（telemetry interval 与
  heartbeat 范围）、设备能力展示、当前用户/角色、主题切换、管理员审计入口。
- 历史页 ECharts 支持 raw/1m/1h 与指标/时间范围切换，客户端按宽度降采样；
  **没有**对真实大数据量做帧率/内存测量。

## 3. 实际验证

环境：Windows 11 家庭版 10.0.26300；Node v25.7.0、pnpm 11.10.0；
rustc/cargo 1.99.1，rustup 默认 toolchain `stable-x86_64-pc-windows-gnu`；
WebView2 Runtime 159.0.4402.72；详见 [environment.txt](evidence/phase6/environment.txt)。
使用已有环境，没有全局安装新工具。

### 3.1 前端检查、测试与生产构建

```powershell
cd E:\Demo\school_demo\graduation_thesis\desktop_code
pnpm typecheck    # vue-tsc -b -> exit 0
pnpm test         # vitest run -> 7 files, 50 tests passed
pnpm build        # vue-tsc -b && vite build -> exit 0
```

| 文件 | 例数 | 覆盖 |
|---|---:|---|
| `src/test/stomp.test.ts` | 6 | STOMP 帧编码/转义/分片解析 |
| `src/test/realtimeTracker.test.ts` | 6 | epoch/seq 去重、gap、重连退避 |
| `src/test/serverUrl.test.ts` | 4 | 地址规范化、REST/WS 派生 |
| `src/test/wsEvents.test.ts` | 9 | WS 事件投影与未知事件处理 |
| `src/test/contracts.test.ts` | 4 | 契约 DTO 解析与缺省字段 |
| `src/test/chart.test.ts` | 10 | 历史序列降采样、单位、边界 |
| `src/test/automation.test.ts` | 11 | 六动作白名单、条件比较、摘要、表单转换 |

结果：全部 **50/50 通过**，exit 0。`pnpm build` 输出 5543 modules、约 1.13s，
产物 `desktop_code/dist` 为 36 files / 2,850,749 bytes。构建有 chunk 超过 500 kB
的警告（HistoryView 约 1,124.91 kB、index 1,536.08 kB，gzip 后约 374/426 kB），
不影响退出码，但作为后续拆包项保留。证据：
[typecheck.log](evidence/phase6/typecheck.log)、[vitest.log](evidence/phase6/vitest.log)、
[frontend_build.log](evidence/phase6/frontend_build.log)。

### 3.2 Rust 单元测试与 Tauri release 构建

```powershell
cargo test --manifest-path src-tauri/Cargo.toml --color never
# session_vault 2 passed; main/doc 0; exit 0
pnpm exec tauri build --no-bundle
# Finished release profile [optimized] target(s) in 2m 12s -> src-tauri/target/release/app.exe
```

| 项 | 实际值 |
|---|---|
| Rust 单测 | `dpapi_round_trip_and_ciphertext_does_not_leak_plaintext`、`tampered_ciphertext_is_rejected`，2/2 通过 |
| release 可执行文件 | `desktop_code/src-tauri/target/release/app.exe`（忽略构建目录，未入库） |
| 大小 / 构建时间 | 21,866,461 bytes / 2026-12-22 20:07:52 |
| SHA-256 | `A3DADD97190867CF297DD2585C118446AD7EF5646F9FBA871644193EE12A7B1C` |
| 启动烟测 | `Start-Process app.exe` 后 8 秒进程存活，主窗口标题 `SmartHomeHub · 智能环境中枢`，其同期启动 6 个 WebView2 子进程；结束后 app 进程计数 0 |

证据：[cargo_test.log](evidence/phase6/cargo_test.log)、
[tauri_build_no_bundle.log](evidence/phase6/tauri_build_no_bundle.log)、
[artifact_info.txt](evidence/phase6/artifact_info.txt)、
[smoke_start.txt](evidence/phase6/smoke_start.txt)。启动烟测只是进程/窗口级，
没有做点击、登录或与任何服务交互；没有声称 UI 内容验证通过。

### 3.3 安装包打包阻塞（如实记录）

尝试完整 `pnpm exec tauri build` 生成 MSI 时：前端 beforeBuild 与 app release
编译成功（Finished release in 26.34s），随后停在
`Info Patching ... app.exe with bundle type information: msi` →
`Info Verifying wix package` →
`Downloading https://github.com/wixtoolset/wix3/releases/download/wix3141rtm/wix314-binaries.zip`。
日志自 20:07:52 起超过 10 分钟无进展，已终止后台命令；确认无残留构建进程且
`src-tauri/target/release/bundle` 不存在。**因此没有 MSI/NSIS 安装包、没有签名或
安装升级验证。** 该阻塞是外部 WiX 下载网络/环境问题，release exe 构建成功；
不把它算作打包验证通过。记录见
[tauri_bundle_blocked.log](evidence/phase6/tauri_bundle_blocked.log)。

### 3.4 构建问题与修复

1. TypeScript 6 的 `tsconfig.app.json` 不兼容 `baseUrl`（TS5101）；移除该选项，
   改用 Vite alias `@`，`vue-tsc -b` 通过。
2. `cargo test` 首次被 MinGW `ld.exe: error: export ordinal too large: 90418` 拦下：
   模板 `[lib] crate-type = ["staticlib","cdylib","rlib"]` 的 cdylib 导出表过大。
   桌面-only 后改为 `crate-type = ["rlib"]`（Cargo.toml 注释说明），重跑 2/2 通过。
3. Windows 上无 VS Build Tools/MSVC link；使用现有 `stable-x86_64-pc-windows-gnu`
   工具链完成 Rust 编译。未安装新工具或全局包。
4. 初版没有删除 Vite 模板的 `HelloWorld.vue` 与演示 SVG/PNG，现已删除未引用
   模板资产，重跑 typecheck/test/build 与 cargo test 仍通过。
5. `vitest` 的 chart 测试原期望 bucket 数为 625，实际为 715（5000/800 → bucket
   size 7），调整为 715 并保留 ≤800 断言；这是测试期望修正，不掩藏产品缺陷。
6. `tsconfig.app.json` 已补 naive-ui 类型声明；此前为临时编译通过的过渡状态，
   最终配置见仓库。

## 4. 文档与契约一致性

- 实现按现有 v1.0 协议/REST/WS 文档与后端 DTO 字段对齐；本轮没有改后端、
  协议 schema、固件、数据库，只改 `desktop_code` 与验证记录/索引。
- 控制参数 brightness 采用 command schema 的 `0..100`；`device.setMode` 不加入
  自动化动作。规则 payload 为 `condition: {metric, operator, value, hysteresis?}`、
  `action: {component, action, params}`、`priority/cooldownMs/enabled/name/deviceId/engine`。
- 更新了 `docs/README.md` 当前阶段与版本索引、`DEVELOPMENT_PLAN.md` 顶部执行状态、
  `TEST_PLAN.md` 顶部进展注记，并新增本文件与 evidence/phase6。
- 未修改 TEST_PLAN 中未定义的 T-UI/T-DESK 编号；不把本轮单测写成这些编号已通过。

## 5. 未验证项 / 遗留

- 没有启动后端、TimescaleDB、EMQX 做桌面端登录、权限、控制、遥测、自动化、
  WS 断线/重连、token 过期等真实 UI 端到端；`pnpm test` 都是纯逻辑/输入校验。
- 没有人工点击/截图验收、键盘导航、屏幕阅读器、高对比/大字体、多显示器、
  小窗口布局、Tauri 托盘/窗口生命周期测试；没有在 Windows 上实际登录看到 WebView
  页面内容的证据，仅验证启动烟测进程。
- 没有 MSI/NSIS 安装包（WiX 下载阻塞），没有 release 签名、版本升级、安装/卸载、
  WebView2 缺失时安装引导验证。
- 历史 ECharts 大历史的真实性能/内存未测；chunk 超过 500 kB 的警告仍在。
- Tauri 配置 `csp: null`（模板默认）是发布前安全加固项；DPAPI vault 只做 Rust
  单测，未实测 Tauri command IPC 与重启后恢复。没有 `cargo clippy`/`cargo fmt`
  的单独验证记录。
- Android 真机项仍是上一阶段未验证项，与本阶段无关。固件/设备真机缺失同样未变。
- 原 Phase 1 的 Q-01…Q-14 未决项仍未逐项由用户确认；本轮不将其当作已确认。

## 6. 复现与相关入口

- 运行、测试与构建说明：[desktop_code/README.md](https://github.com/yulutianchangjun/SmartHomeHub-desktop/blob/main/README.md)。
- 证据目录：[evidence/phase6](evidence/phase6/)。
- 对应契约：[REST_API.md](../api/REST_API.md)、
  [WEBSOCKET_PROTOCOL.md](../api/WEBSOCKET_PROTOCOL.md)、
  [COMMAND_SPECIFICATION.md](../protocol/COMMAND_SPECIFICATION.md)、
  [AUTOMATION_PROTOCOL.md](../protocol/AUTOMATION_PROTOCOL.md)。
- Flutter 移动端：[PHASE5_VERIFICATION.md](PHASE5_VERIFICATION.md)、
  [mobile_code/README.md](https://github.com/yulutianchangjun/SmartHomeHub-mobile/blob/main/README.md)。
