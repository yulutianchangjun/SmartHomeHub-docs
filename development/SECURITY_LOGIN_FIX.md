# 登录认证修复记录 — Spring Security UserDetailsService 映射 `public.sys_user`

> 记录：2026-12-22（Asia/Shanghai）。用户反馈后端仍出现 Spring Security 默认安全密码，
> 且不知道登录系统的账号密码。本次修复后完成自动化测试、打包、真实启动和 REST 登录验证。
> **本机账号密码见 `docs/LOCAL_ACCOUNTS.md`（含明文、已被 docs/.gitignore 排除，不入 Git）。**

## 1. 现象与根因

- 旧后端启动日志出现
  `Using generated security password: <UUID>` 以及 `inMemoryUserDetailsManager`。
- 根因：`SecurityConfig` 定义了 BCrypt `PasswordEncoder` 与无状态 JWT 过滤链，但**没有定义
  `UserDetailsService`**。Spring Boot 的 `UserDetailsServiceAutoConfiguration` 因此自动创建
  内存用户 `user` 并把一个随机临时密码打进日志；它并未映射数据库 `public.sys_user`。
- 实际业务登录接口 `POST /api/v1/auth/login` 一直是自定义 `AuthService` 流程
  （`JdbcUserAccountRepository` → BCrypt 校验 → JWT），从不接受该内存用户：
  修复前用 `user` + 启动日志临时密码登录返回 `401 AUTH_INVALID_CREDENTIALS`，
  HTTP Basic 也返回 `401`。因此这个自动用户是配置缺陷和登录干扰，不是可用的 UI 登录账号。
- 用户无法从 UI 登录的直接原因是：**初始管理员 `admin` 的口令只存在于本机未入库的
  `application-local.yml`，此前没有一份给人看的账号说明。**

## 2. 修复内容

- 新增 `backend_code/iot-app-framework/.../security/DatabaseUserDetailsService.java`，
  实现 `UserDetailsService.loadUserByUsername(String)`：
  - 通过既有 `UserAccountPort.findByUsername` 查 `public.sys_user`（`username` 去掉首尾空白）；
  - `username → username`、`password_hash → password`、`role → ROLE_<role>`、
    `enabled → disabled(!enabled)`；未知用户抛 `UsernameNotFoundException("User not found")`；
  - Spring 的 `User.withUsername(...).password(...).roles(...).disabled(...).build()` 生成 `UserDetails`。
- `SecurityConfig` 新增 Bean
  `@Bean public UserDetailsService userDetailsService(UserAccountPort users)`，
  返回 `new DatabaseUserDetailsService(users)`。Spring Boot 检测到该 Bean 后
  `UserDetailsServiceAutoConfiguration` 自动退让，不再生成 `user` 和启动密码。
- 没有改业务登录、JWT 签发与校验、REST 权限规则或数据库结构；`AuthService` 的
  BCrypt 校验、`ADMIN`/`USER` 角色、`enabled` 禁用判断和失败审计行为保持不变。
- 新增单测 `DatabaseUserDetailsServiceTest`（3 个）：字段映射与 `ROLE_ADMIN`、禁用状态与
  用户名 trim、未知/空用户名抛异常。

## 3. 验证证据（2026-12-22 约 21:24–21:27，Asia/Shanghai）

| 检查 | 结果 |
| --- | --- |
| `mvn -q test`（backend_code） | exit 0；**5 suites / 22 tests / 0 failures / 0 errors**（新增 3 个） |
| `mvn -q -DskipTests package` | exit 0；`iot-app-boot-0.1.0-SNAPSHOT.jar` 39,401,381 B |
| 重启后启动日志 | `Global AuthenticationManager configured with UserDetailsService bean with name userDetailsService`；`Using generated security password` 0 行，`inMemoryUserDetailsManager` 0 行 |
| `GET /api/v1/health` | 200，`status=UP`，`database=UP`，`mqtt=CONNECTED`，`outboxPending=0` |
| `POST /api/v1/auth/login`（本机 admin 口令） | 200，`success=true`，`role=ADMIN`，JWT 长度 171 |
| `GET /api/v1/auth/me` / `/devices` / `/automation/rules` / `/operation-logs`（Bearer） | 分别为 200；设备列表 1 台 |
| 错误密码登录 | 401，`AUTH_INVALID_CREDENTIALS` |
| 无 Token 访问 `/api/v1/devices`、HTTP Basic | 均 401 |
| 旧 `user` + 启动日志临时密码登录 | 401，`AUTH_INVALID_CREDENTIALS` |

证据摘要：[security_login_fix_evidence.txt](evidence/security_login_fix_evidence.txt)。
本轮验证为后端自动化测试 + 真实启动 + REST 探测；没有重新做桌面/移动 UI 的人工点击端到端。
**本机已启动的新后端提供上述账号登录，`docs/LOCAL_ACCOUNTS.md` 同时列出 EMQX Dashboard 与
MQTT 客户端账号；不要把该本地文件提交到 Git。**

## 4. 后续安全注意

- `application-local.yml`、EMQX 开发密码与本机账号说明均不得入库；生产使用环境变量/密钥管理。
- 管理员口令第一次建立后存于 `sys_user.password_hash`（BCrypt）；仅修改环境变量不会更新已有账号。
- 修改生产口令前应离线生成 BCrypt 哈希并审计；本地演示口令仅用于 `127.0.0.1` 联调。
