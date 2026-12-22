# 连接故障修复记录 — 桌面端 CORS 预检、移动端地址说明

> 记录：2026-12-22（Asia/Shanghai）。用户反馈「桌面端无法连接后端；移动端也无法连接后端，两者都试过 localhost 和 ipconfig 得到的 172.31.240.1」。
> 本次修复了后端的 CORS，加回测试并重新打包、重启本机 8080 验证。**桌面端此前被浏览器式预检拦截；移动端不是 CORS 问题。**

## 1. 现象与根因

- 2026-12-22 21:50 左右，8080 的监听进程是 IntelliJ 启动的后端（PID 43316），`0.0.0.0` / `::` 均在监听。
  在本机访问 `127.0.0.1`、`localhost`、`10.12.86.121`、`172.31.240.1` 的 `/api/v1/health` 都返回 200，
  Windows 防火墙也有 Java 的入站 Allow 规则。**不是后端没启动或只监听回环。**
- 但带着 `Origin` 的预检请求失败：

  ```text
  OPTIONS /api/v1/auth/login
  Origin: http://tauri.localhost
  Access-Control-Request-Method: POST
  Access-Control-Request-Headers: authorization,content-type
  -> HTTP 401, code AUTH_TOKEN_MISSING, 没有 Access-Control-Allow-Origin
  ```

  `SecurityConfig` 此前写的是 `.cors(AbstractHttpConfigurer::disable)`。浏览器的 CORS 预检不带 JWT，
  请求先到 Spring Security 的认证过滤器，被 401 拦下，WebView 中的 `fetch` 只看到网络错误。
  Tauri 桌面端的请求符合同源策略与预检规则；Dio / Android 原生 HTTP 不受 CORS 约束。
- 地址方面：两端的 `normalizeServerUrl` 都**不会自动补 `:8080`**。只写 `localhost` 会访问 80 端口。
  `172.31.240.1` 是 Windows 上 `vEthernet (WSL (Hyper-V firewall))` 的地址，手机上的 `localhost`
  是手机自己，这两个地址在手机上都不能用。移动端默认值 `http://10.0.2.2:8080` 只适用于 Android 模拟器访问宿主机。

## 2. 后端修改

| 文件 | 修改 |
| --- | --- |
| `backend_code/iot-app-framework/src/main/java/com/smartenvhub/framework/security/SecurityConfig.java` | 启用 Spring Security `.cors(...)`，新增 `CorsConfigurationSource` Bean：`/api/**`；允许方法 `GET,POST,PUT,PATCH,DELETE,OPTIONS`；允许头 `Authorization, Content-Type, Accept`；`allowCredentials=false`；`maxAge=3600` |
| `backend_code/iot-app-boot/src/main/resources/application.yml` | 新增 `app.cors.allowed-origin-patterns`，本地默认允许 `http://localhost:*`、`http://127.0.0.1:*`、`http://tauri.localhost`、`https://tauri.localhost`、`tauri://localhost` |
| `backend_code/iot-app-boot/src/main/resources/application-prod.yml` | 同一键，生产默认仅 Tauri origin；不含 localhost / 通配，需要时可显式设置 `CORS_ALLOWED_ORIGIN_PATTERNS` |
| `backend_code/iot-app-framework/src/test/java/com/smartenvhub/framework/security/RestCorsTest.java` | 新增 4 个 JUnit 测试：Tauri 预检、Vite origin、未知 origin 403、配置空白处理 |

WebSocket 的 `app.ws.allowed-origin-patterns` 未改。认证仍使用 Bearer JWT（不使用 Cookie），
因此 `allowCredentials=false`。

## 3. 验证结果（2026-12-22 22:01，Asia/Shanghai）

| 检查 | 结果 |
| --- | --- |
| `mvn -q test`（backend_code） | exit 0；**26 tests / 0 failures / 0 errors**（新增 `RestCorsTest` 4 个） |
| `mvn -q -DskipTests package` | exit 0；jar 39,402,733 B；SHA-256 `05B29A5886B2E8CB93AA16C83A8C613B86F4315F40955504F560377E71FBBD4B` |
| 重启后的 8080 | 由本机 `java -jar ... --spring.profiles.active=local --server.port=8080` 启动（PID 46220）；health 200，database UP，mqtt CONNECTED |
| 允许的 Origin 预检 | `http://tauri.localhost`、`https://tauri.localhost`、`tauri://localhost`、`http://localhost:5173`、`http://127.0.0.1:5173` 都返回 200，ACAO 回显，ACAM 含五种方法，ACAH 回显 authorization/content-type，Max-Age 3600 |
| 未知 Origin | `https://evil.example` 的预检为 403，无 ACAO |
| 实际跨源请求（Origin `http://tauri.localhost`） | 登录 200 / role ADMIN / ACAO 存在；Bearer `GET /api/v1/devices` 200 / deviceCount 1 / ACAO 存在 |
| health 连通性 | 127.0.0.1、localhost、10.12.86.121、172.31.240.1 四个地址均 200 |

证据：[cors_live_verification.txt](evidence/connectivity_fix/cors_live_verification.txt)、
[maven_test_summary.txt](evidence/connectivity_fix/maven_test_summary.txt)。
本轮验证是**后端单元测试 + 真实启动 + HTTP(CORS) 探测**；没有人工点击桌面/移动 UI 实屏，
也没有连接 Android 真机或模拟器（当时 `adb devices` 为空，SDK 缺 emulator 包）。
所以不把它写成 UI E2E 通过。

## 4. 现在应该填的服务器地址

- 桌面端（同上机后端）：默认 `http://127.0.0.1:8080`，或 `http://localhost:8080`。**端口 `:8080` 必须写全。**
  登录/设置页里的服务器地址可以改；之前的地址不需要换协议或换主机，重启后的 8080 已带 CORS 修复。
- Android 模拟器：`http://10.0.2.2:8080`（移动端登录页已有此默认值和提示）。
- 同一 Wi‑Fi 的真机：`http://10.12.86.121:8080`（这是本机 WLAN 2 在 2026-12-22 的 IPv4；
  重新用 `ipconfig` 查「无线局域网适配器 WLAN 2」的 IPv4，不要用 WSL 的 `172.31.240.1`）。
  需要手机与电脑在同一网络、路由器未开 AP 隔离，并保留 Windows 防火墙对 Java 的入站允许。
- Android 清单已含 `INTERNET` 与 `usesCleartextTraffic="true"`；移动端 `localhost` 永远不是 Windows 宿主机。

## 5. 运行状态与边界

- 修复前监听 8080 的是 IntelliJ 启动的后端 PID 43316；为加载新 jar，已停止该进程并启动修复后的 jar 为 PID 46220。
  因此当前能用 8080 的是新包；如果在 IDE 再次点 Run，可能要先停掉当前 java 进程（端口冲突）。
- 没有改 Java 的 `server.address`、防火墙、数据库凭据或 JWT 逻辑。
- 移动端代码不改（Dio 不走 CORS）；本轮没有移动端实机/模拟器证据。
  真机仍连不上时优先核对：地址带 `:8080`、用的是 WLAN IPv4 而非 WSL 地址、同一 Wi‑Fi、Windows 防火墙入站允许。
