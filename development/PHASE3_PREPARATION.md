# Phase 3 启动前准备 — 执行记录（2026-12-22）

> 用户输入：`C:\Users\23678\Desktop\Phase 3启动前准备工作.md`。本页记录“Phase 3 启动前”的代码管理、环境迁移、后端配置与硬件结构重构；它**不是** [DEVELOPMENT_PLAN.md](DEVELOPMENT_PLAN.md) 中 Phase 3 环境监测业务的完成记录。
> 边界：按用户要求“暂不进行真机测试，默认能用”，本轮硬件只做结构重构和既有主机侧编译/测试，没有烧录、串口或真板验收。
> **时点说明（2026-12-22 午后）**：用户随后确认开始 Phase 3；环境监测的实现、验证与未验边界见 [PHASE3_VERIFICATION.md](PHASE3_VERIFICATION.md)。另有一条实测运维教训：用逻辑 dump `pg_restore` 恢复 TimescaleDB 后，须执行 `SELECT timescaledb_pre_restore(); SELECT timescaledb_post_restore();`，否则 retention job 1000 的 `next_start` 为 NULL、另一个 job 会记 “job crash detected”。本轮已执行并确认恢复调度。

## 1. 结果摘要

| 项目 | 结果 | 实测证据 |
|---|---|---|
| 开始前代码基线 | 已提交 | `backend_code@75759f5`、`docs@6a4642d`、`hardware_code@0b7b583`；本轮变更另以新提交收口 |
| 共享 PostgreSQL | 通过 | `postgresql` 容器改为 `timescale/timescaledb:2.17.2-pg16`；已恢复 `graduation_thesis`，17 表、TimescaleDB 2.17.2、hypertable 与业务数据行均在 |
| 共享 EMQX | 通过 | `emqx` 容器 `emqx/emqx:5.8.6`，数据从旧 named volume 复制到 `E:\DevTools\Docker\emqx\voloumn`；重启后健康、Dashboard 登录、认证用户和 ACL 仍在 |
| 后端 `local` profile | 通过，保持运行 | 默认 8080；`/api/v1/health` UP/DB UP/MQTT CONNECTED；`/swagger-ui.html` 与 `/druid/index.html` 可访问，Druid 实际记录 SQL 统计 |
| 后端 `prod` profile | 通过（临时实例验证后停止） | 18081 临时实例用 Hikari；登录/设备 API 200；Swagger UI、`/v3/api-docs`、Druid 对匿名 401、带 ADMIN token 仍 404（不注册） |
| 硬件代码结构 | 通过 | 拆分为 `xxx.h`/`xxx.cpp`，`main.cpp` 仅 `begin()/loop()` 入口；`pio run -e esp32dev` 与 15/15 host 测试通过，见 §5 |

## 2. 代码管理

- 开始操作前的三个有内容仓库均为干净基线：`backend_code` `75759f5 feat: implement phase 2 backend fan command vertical slice`，`docs` `6a4642d docs: complete phase 0-2 design and verification records`，`hardware_code` `0b7b583 feat: add ESP32 fan control firmware with protocol tests`。
- `desktop_code`、`mobile_code` 仍为空仓库（无提交），本轮不动。
- 本轮只提交非本地凭据的变更。`backend_code/iot-app-boot/src/main/resources/application-local.yml` 含本机配置，已明确列入 `.gitignore`，**不提交**；入库的是去密的 `application-local.example.yml` 模板。根目录部署 Compose/`.env.example` 不在任一 Git 仓库中，保持原样。
- 本轮未修改协议/数据库 DDL/业务 API 语义。

## 3. 基础设施迁移（E:\DevTools\Docker）

### 3.1 PostgreSQL → 共享 PostgreSQL + TimescaleDB

- 共享编排：`E:\DevTools\Docker\postgresql\docker-compose.yml`（项目外，不在 Git），服务/容器名 `postgresql`，镜像由 `postgres:16` 改为 `timescale/timescaledb:2.17.2-pg16`，仍只映射 `127.0.0.1:5432`，保留原数据目录 `./voloumn` 和原有 `POSTGRES_USER/DB`。修改前备份在临时目录。
- 已停止/移除 Phase 2 的 `smart-home-hub-dev-postgres-1`，后续本地只连共享 `postgresql`。旧 named volume `smart-home-hub-dev_postgres_data` 保留作取证备份，**未删除**。
- 在共享实例新建 `thesis_app` 角色与 `graduation_thesis` 数据库（`template0` + `C` collation，避开旧 `template1` collation 版本告警）；设置 `shared_preload_libraries='timescaledb'` 并重启容器，用 Phase 2 dump `pg_restore --exit-on-error` 恢复。
- 恢复验证：`timescaledb 2.17.2`；`public` 17 张表；`iot_telemetry` hypertable 1 个、retention job 1 个；`iot_command=10`、`iot_command_result=8`、`iot_mqtt_message=43`、`iot_telemetry=16`、`iot_device_event=2`、`sys_user=1`，表及序列属主为 `thesis_app`。共享实例中原有的其它数据库未改动。

### 3.2 EMQX → 共享 EMQX

- 新建 `E:\DevTools\Docker\emqx\docker-compose.yml`：镜像 `emqx/emqx:5.8.6`，容器 `emqx`，只映射 `127.0.0.1:1883` 与 `127.0.0.1:18083`，数据目录 `./voloumn:/opt/emqx/data`，Dashboard 默认密码通过本机 compose 环境变量设置（值不入库/文档），带 `emqx ctl status` healthcheck。
- 用临时容器把旧 `smart-home-hub-dev_emqx_data` 整卷 `cp -a` 到 `E:\DevTools\Docker\emqx\voloumn`；未删除旧 named volume `smart-home-hub-dev_emqx_data`（回滚备份）。已移除旧 `smart-home-hub-dev-emqx-1`。
- 迁移验证：Dashboard 用原管理员账号登录 200；认证仍为内置 `password_based:built_in_database`（sha256 加盐）两用户；授权仍为内置数据库、`no_match=deny` 的 9 条/用户 ACL；Paho MQTT 5 使用 backend/device 两套账号连接成功，正确主题（含 `smarthome/v1/devices/esp32-main/...` 前缀）QoS1 发布/订阅收到。**重启 emqx 后**健康转 healthy，Dashboard 登录 200 且认证用户/ACL 仍可查，后端健康恢复 `mqtt=CONNECTED`。
- 仓库根的 `docker-compose.yml`、`.env.example`、`.gitignore` 是部署资产，**不是本轮本地开发入口**；本地开发使用 `E:\DevTools\Docker\postgresql` 与 `...\emqx` 两个共享编排（可分别起停）。根部署 Compose 未被用于本轮本地启动。

## 4. 后端配置与本地工具（backend_code）

### 4.1 Profile 设计

- `application.yml`：只留公共无密钥项；`spring.profiles.default: local`，`server.port: ${BACKEND_PORT:8080}`，公共 Jackson/日志/MQTT 参数等。
- `application-local.yml`（本机文件，Git 忽略）：Druid 数据源（`DruidDataSource`）、Druid Stat/SLF4J 过滤器（`slow-sql-millis=500`）、`stat-view-servlet`（仅 127.0.0.1、登录保护、reset 关闭）与 `web-stat-filter`、`app.tooling.enabled=true`、Springdoc 开启；写入本机数据库/JWT/MQTT/ADMIN/Druid 凭据。模板 `application-local.example.yml` 同步结构、所有秘密为 `CHANGE_ME_*` 占位符。
- `application-prod.yml`：显式部署 profile——数据源 `HikariDataSource`（无任何本地缺失回退凭据）、`spring.autoconfigure.exclude` 排除 Druid 自动配置、`app.tooling.enabled=false`、Springdoc API docs/UI 关闭、凭据全部 `${DB_URL}`/`${DB_PASSWORD}`/`${JWT_SECRET}`/`${MQTT_*}`/`${ADMIN_*}` 环境变量、graceful shutdown。
- `SecurityConfig`：仅当 `app.tooling.enabled=true` 时放行 `/swagger-ui.html`、`/swagger-ui/**`、`/v3/api-docs/**`、`/druid/**`；其余 API 认证与 ADMIN 权限不变。
- `iot-app-boot/pom.xml` 增：`springdoc-openapi-starter-webmvc-ui 2.8.17`、`druid-spring-boot-3-starter 1.2.28`。`OpenApiConfig`（`@ConditionalOnProperty(app.tooling.enabled=true)`）为本地文档提供 `SmartHomeHub API` 元数据与 `bearerAuth`（HTTP Bearer JWT）Authorize scheme；`/api-docs` 15 条路径。
- 本轮新增 `backend_code/README.md` 描述 profile、本地启动与 prod 环境变量；`mvn -q test` 2 个既有 Schema 单测通过，`mvn -q -DskipTests package` 成功。

### 4.2 本地验证（当前保持运行）

- 启动方式：从 `backend_code` 工作目录，默认 profile 为 `local`，`java -Dfile.encoding=UTF-8 -Dlogging.file.name=<临时日志> -jar iot-app-boot/target/iot-app-boot-0.1.0-SNAPSHOT.jar`；当前本地进程监听 **http://127.0.0.1:8080** 并保持运行。
- `GET /api/v1/health` → `success=true, status=UP, database=UP, mqtt=CONNECTED, outboxPending=0`。
- **Swagger UI**：`http://127.0.0.1:8080/swagger-ui.html`（302 → `/swagger-ui/index.html` 200 HTML）；`GET /v3/api-docs` 200，OpenAPI 3.1.0，title `SmartHomeHub API`，15 paths，`components.securitySchemes.bearerAuth` = HTTP bearer JWT，global security 要求 `bearerAuth`。从 `/api/v1/auth/login` 取 `accessToken` 后在 Authorize 填入即可（页面允许匿名打开，仅因本地 tooling 开关；业务 API 仍需认证）。
- **Druid**：`http://127.0.0.1:8080/druid/index.html`（302 → `/druid/login.html`）；用本地 profile 的 `DRUID_USERNAME`/`DRUID_PASSWORD` POST `/druid/submitLogin` 返回 `success`；`/druid/basic.json` `ResultCode=1, Version=1.2.28`，`/druid/sql.json` 返回已记录的 SQL 统计（含 Druid StatFilter 的合并/慢 SQL 阈值配置）。`reset-enable=false`。
- 登录与受保护 API：ADMIN 凭据来自本地 profile，`POST /api/v1/auth/login` 200 且 `accessToken` 可用；`GET /api/v1/devices` 200。

### 4.3 生产 profile 门禁验证（临时实例后已停止）

- 以 `SPRING_PROFILES_ACTIVE=prod` 与完整环境变量在 18081 临时启动同一 jar：health 正常、登录 200、设备列表 200；日志显示 **HikariPool-1**，无 Druid 连接池。
- 匿名访问 `/swagger-ui.html`、`/swagger-ui/index.html`、`/v3/api-docs`、`/druid/index.html`、`/druid/login.html` 均被认证层 401 `AUTH_TOKEN_MISSING`；带 ADMIN token 访问前三个文档/监控路径均 **404**（路由未注册）。即生产不是仅仅隐藏链接，而是实际未启用。临时 prod 实例已停止，本地 8080 实例仍运行。
- 未做：TLS/反向代理/容器化 prod 部署、负载/长稳测试；这些不属于“启动前准备”的已验范围。

## 5. 硬件代码结构重构（hardware_code）

### 5.1 结构与职责

- `src/main.cpp` 从 888 行收为 17 行：只保留 `#include "app/App.h"`、`setup()` 调 `app::App::instance().begin()`、`loop()` 调 `loop()`。原状态机/协议/网络实现移到 `include/app/`（`.h`）+ `src/app/`（`.cpp`）；协议纯逻辑仍在 `lib/app_core`，未改其测试与接口。
- 新模块：`App`（生命周期、上线顺序、入站命令处理、心跳/退避/重连）、`AppConfig`（类型化配置与校验）、`WifiTime`（WiFi 与 SNTP 门禁）、`MqttTransport`（wolfMQTT 2.2.0 的 MQTT 5/QoS1 收发）、`FanControl`（GPIO26 风扇与 GPIO25 蜂鸣器安全低电平）。旧 `include/app/app_config.h` 删除，避免与头文件同名冲突。
- `AppConfig.h` 集中所有引脚与调优：`APP_FAN_GPIO=26`、`APP_BUZZER_GPIO=25`（编译期禁止 GPIO12），心跳 30000 ms 可配 5000–600000；不新增蜂鸣器/显示/GPIO12 功能。`FanControl::begin()` 先把两脚置 LOW 再设输出，业务只有 `fan.setPower`，仅经 `gpio_set_level(GPIO26)` 改风扇。
- 配置优先级：`APP_*` 环境变量 > 未入库的 `include/secrets.h`（由 `secrets.example.h` 复制）> `AppConfig.h` 默认占位。`APP_MQTT_URI` 已改为 `APP_MQTT_HOST`（仅裸主机/IPv4，默认占位 `192.168.1.10`；未来公网 `43.108.33.215` 只作注释示例，不默认连公网）+ `APP_MQTT_PORT`（1–65535）；`scripts/load_build_config.py` 校验 `APP_MQTT_PORT`、`APP_HEARTBEAT_INTERVAL_MS`。WiFi/MQTT 凭据、设备 ID、SNTP 等见 `include/secrets.example.h`，示例只有占位值，`include/secrets.h` 未创建、不入库。
- 配置为空/非法时不启动联网：串口报错、停留在安全循环（GPIO 保持 LOW），不把占位 host 误当成默认 broker。

### 5.2 行为保持与安全

- 行为与 Phase 2 固件一致：SNTP 有效后才 MQTT CONNECT；MQTT 5、Clean Start、Session Expiry 0、QoS1、每次 CONNECT 新 messageId 的 LWT；连接后订阅 command/config/automation，check SUBACK 后发布 retained availability online → retained state → device_boot event → 周期 30 s heartbeat。WiFi/SNTP/MQTT 断线后退避 1 s→60 s + jitter 重连，上线仍先 confirmation 再报 online。
- `command` 仍是唯一 `fan.setPower`，严格校验信封/参数/未知 component/action/过期；ACK → `gpio_set_level` → result（`data.state={power:bool}`）→ full state。同 `messageId` 最近 32 条缓存重放不二次写 GPIO，同 commandId 新 messageId 的成功命令可补 ACK/result 不重执行；GPIO 失败只回 `COMMAND_EXECUTION_FAILED`，不伪造 success/state。state 是协议要求的字段名（不是 `reportedState`）。
- 仅 RAM 去重（重启清空），重启默认关风扇；不实现 TLS、其它外设、config/automation 应用（收到仅记录/刷新入站时间）。`include/secrets.h` 不入库；README 不含真实凭据。

### 5.3 本轮实际验证（主代理已独立重跑）

| 检查 | 结果 |
|---|---|
| `pio run -e esp32dev`（默认占位配置） | SUCCESS，exit 0；收尾重建 11.06 s、重构后首次 47.75 s；RAM 66,492/327,680 B = 20.3%，Flash 1,012,674/1,310,720 B = 77.3%；`firmware.bin` 1,025,472 B、`factory.bin` 1,091,008 B |
| `pio test -e host` | PASSED 15/15（主代理重跑 1.826 s；子代理记录 7.34 s） |
| `python scripts/validate_outputs.py` | exit 0：16 条生成 payload 通过 5 个协议 schema（availability=2, command_ack=6, command_result=4, event=2, state=2） |
| 环境变量覆盖构建 | 用占位 SSID/host/port=1884/deviceId/ heartbeat=45000 构建 SUCCESS 39.17 s，产物确认含覆盖值；随后恢复默认重编 SUCCESS，产物不含 override 字符串 |
| `git diff --check` | exit 0（仅 LF→CRLF 提示）；无 `.pio`、日志或 `secrets.h` 进入提交 |

- 主代理用 `E:\DevTools\platformIO\Home\penv\Scripts\pio.exe` 在 `hardware_code` 目录独立执行 `pio test -e host` 和 `pio run -e esp32dev`，均 exit 0。子代理证据日志：`.pio/build-log.txt`、`.pio/final-default-build-log.txt`、`.pio/host-test-log.txt`、`.pio/validate-outputs-log.txt`、`.pio/env-override-build-log.txt`（构建产物/本机日志，不入 Git）。
- **Flash 数字解释**：旧 README 的 44.1%（578,266 B）是旧单文件实现 + 空 SSID 使编译器把联网路径常量折叠删掉后的值，不是可公平比较的基线。以改前 HEAD 在相同占位内容下编得 1,008,898 B（77.0%）/66,452 B（20.3%）；本轮重构后只 +3,776 B Flash / +40 B RAM，并修正了原先不合理的分母。README 已记录两套数字。

### 5.4 未验边界

- **未烧录、未连接串口/真板**：无 WiFi/SNTP/MQTT broker 实连、无真板 GPIO 动作证据；`pio device list` 为空。host 测试链接的是 `lib/app_core` 纯协议实现，不编译 `src/app` 适配层；适配层只有 ESP32 交叉编译通过。
- 未实现 TLS/mqtts；`AppConfig` 只接受裸 hostname/IPv4。默认 LAN host 只是占位，实机需改成当前局域网 IP（或未来有 TLS 网关后另行设计）并重新构建。Phase 3 的环境业务不在本轮范围。

## 6. 未验边界与遗留

- 按用户明确要求本轮不做真机测试；“默认能用”不等同于真板已验证。Q-01（B3 GPIO12 未确认）保持不启用。
- 旧 named volumes（`smart-home-hub-dev_postgres_data`、`smart-home-hub-dev_emqx_data`、`smart-home-hub-dev_emqx_log`）保留为迁移回滚备份，尚未删除；确认无需回滚并获用户同意后才可清理。
- 本地 profile 凭据仅保存在未跟踪的 `application-local.yml`，文档/示例绝不含真实值。部署前必须改为环境变量注入并轮换任何曾用于演示的本地密钥。
- `E:\DevTools\Docker` 下的两个共享编排不在任何 Git 仓库中，故只能留在本机；Runbook 见本页 §3 与后端 README。仓库根部署 Compose 仍是旧部署资产，不能当作本地共享编排使用。
- 本页是 Phase 3 启动前的准备记录；其后的 Phase 3 环境监测实现与未验边界以 [PHASE3_VERIFICATION.md](PHASE3_VERIFICATION.md) 为准（这里“尚未开始”的表述仅适用于启动前时点）。
