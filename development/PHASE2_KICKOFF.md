# Phase 2 开工记录（范围、基线、采用的默认决定）

> 日期：2026-12-22。用户已确认「开始 Phase 2，根据 Phase 0 和 Phase 1 的产物」；**没有逐条回答 Q-01..Q-14**。本文件按 [DEVELOPMENT_PLAN.md](DEVELOPMENT_PLAN.md) §2 的规则，记录实际采用的建议默认、范围与尚不可宣称的验收项。它是开工快照，不是“已验证”声明。

## 1. 本阶段范围与顺序

- 第一个垂直切片仅 `esp32-main` 的 `fan.setPower`：环境编排与真实数据库 → Spring Boot 最小后端（JWT、健康检查）→ MQTT 入站模型/去重 → availability、state 投影与 WS → PlatformIO 固件 → 命令状态机与超时 → 测试证据。
- P2-01 先真实导入 `docs/database/schema.sql`、`docs/database/seed.sql` 到 Compose 的 TimescaleDB；PGlite 结果仅作前期检查，不代替真实实例。
- 其余 `ambient_light.*`、`buzzer.setPower`、`display.setPower`、`device.setMode` 只在风扇切片通过后按 [DEVELOPMENT_PLAN.md](DEVELOPMENT_PLAN.md) §4.3 逐个接入；不在本切片假装完成。无线连接/真板动作未实测前不得标为已验。
- 不修改既有非本项目的容器、镜像、卷；用后端的 Compose project name 隔离；没有明确授权不执行 `docker compose down -v`。

## 2. 采用的建议默认（未收到逐项确认，保持可回退）

| Q | 采用的建议 | 对 Phase 2 的含义 |
|---|---|---|
| Q-01 | **保留为阻塞**：原理图 B3 接 D12/GPIO12，BOM 写 GPIO14，未万用表实测 | 不实现 B3，不上电采样/驱动 GPIO12 或 GPIO14；风扇只使用 GPIO26 |
| Q-02 | A（按建议） | display、buzzer 的 v1.0 能力仅为逻辑开/关，不发明调频/内容/掉电控制；在风扇闭环后接入 |
| Q-03 | A（按建议） | 只做 `fan.setPower`，不提供 setSpeed/PWM |
| Q-04 | 接受建议 | automatic = 设备本地规则参与；manual = 忽略本地规则；远程命令两种模式都允许 |
| Q-05 | 接受建议但未做 B1/B2/B3 | 按键交互不在第一个切片；B3 仍受 Q-01 阻塞 |
| Q-06 | 接受建议 | 不开放注册；启动时从 `ADMIN_USERNAME`/`ADMIN_PASSWORD` 引导 ADMIN，BCrypt 存储；ADMIN/USER 两类角色；除健康检查外控制 API 均需 JWT |
| Q-07 | 先本地 EMQX + 后云端 | 使用 `emqx/emqx:5.8.6`、`127.0.0.1:1883`；本机验证非匿名账号；没有 Cloud 凭据，不宣称公网/TLS 已完成 |
| Q-08 | 接受建议值 | telemetry 5s、heartbeat 30s、offline 阈值 max(90s, 3×heartbeat)、命令超时默认 30s（1–120s）、保留 30 天 |
| Q-09 | 只做 OUT→GPIO27 boolean presence | 不启用 UART2，不解析 LD2410 距离 |
| Q-10 | 接受建议 | `iot_telemetry` 按 7 天 chunk、有效遥测 30 天；聚合即时 `time_bucket`；真实 retention 作业属于 Phase 3 |
| Q-11 | 单台 `esp32-main`，表/API 按多设备建模 | 不做配网/批量注册 |
| Q-12 | Maven 父工程名 `smart-home-hub-backend`，groupId `com.smartenvhub` | 只落地 Phase 2 实际需要的模块，不铺空模块 |
| Q-13 | 不引入独立告警引擎/外部推送 | Phase 2 只使用已有设备事件、自动化日志边界与 WS |
| Q-14 | 不持久化输出状态与 mode | 启动安全默认：fan/buzzer/light 关、display 逻辑开、brightness=100/白色、mode=automatic |

硬件 / 真板 / Cloud TLS / 完整 Phase 2B 全部命令尚未验证的事项继续保留在 [PROJECT_AUDIT.md](../PROJECT_AUDIT.md) 的未验边界，不因采用默认而变成事实。

## 3. 交付与证据落点

- 基础设施：项目根 [docker-compose.yml](https://github.com/yulutianchangjun/SmartHomeHub-backend/blob/main/docker-compose.yml)、[.env.example](https://github.com/yulutianchangjun/SmartHomeHub-backend/blob/main/.env.example)、被忽略的本地 `.env`；真实实例导入与健康证据写入 [PHASE2_VERIFICATION.md](PHASE2_VERIFICATION.md)。
- 后端：`backend_code/`（Spring Boot 3 + Java 17）；固件：`hardware_code/`（PlatformIO）；只新增第一个垂直切片所需文件。
- 退出条件与测试编号引用 [DEVELOPMENT_PLAN.md](DEVELOPMENT_PLAN.md) §4.2、[TEST_PLAN.md](TEST_PLAN.md) 的 T-CMD / T-MQTT / T-GPIO / T-AUTH；未执行的真实硬件项写“阻塞/未验”，不能以 Mock 或编译通过替代。

## 4. 当前基线（开工时）

- Phase 0/1：见 [PROJECT_AUDIT.md](../PROJECT_AUDIT.md)；文档校验记录已存在。
- 代码四仓：空仓库、无提交；工作区根不是 git 仓库（只读查看即可）。
- 本地环境：Docker Desktop daemon 已启动；`timescale/timescaledb:2.17.2-pg16`、`emqx/emqx:5.8.6` 镜像已拉取成功。Java 17.0.12、Maven 3.9.16 可用；PlatformIO 真实编译/串口/真板尚未验证。
- `.env` 只在本机生成并被 `.gitignore` 排除；示例不带真实凭据。本轮不提交任何密钥。

