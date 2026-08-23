# dsh-remote — 远程可访问、带密码鉴权的 DeepSeek Harness (dsh) 容器

用 Docker 启动一个**远程可访问**的 DeepSeek Harness Web UI（`dsh web`），并在入口加
**密码登录门禁**（[dsh-web-auth](https://github.com/ZhoufangErqiangu/dsh-web-auth) fork）。

## 文件

| 文件 | 作用 |
| --- | --- |
| `Dockerfile` | 安装 `@deepseek-ai/dsh`，构建时初始化 profile、安装鉴权插件（fork 的 GitHub release 预构建 tarball）、复制配置 |
| `cordis.patch.yml` | web profile 的用户 patch 层：换 gated webserver（绑 0.0.0.0）+ 挂载登录门禁 |
| `entrypoint.sh` | 只做一件事：按环境变量组装 `dsh web` 参数并启动 |
| `.dockerignore` | 只把上面三个文件放进构建上下文 |

所有 profile / 插件 / 配置准备工作都在**构建时**完成，启动时不做任何文件写入。

## 鉴权方式：dsh-web-auth 插件

`dsh web` 本身**没有认证机制**（只有 `/api` 的 Host 信任围栏，用于防 DNS rebinding，
不是登录）。远程暴露端口后任何人都能操作 agent——因此容器集成了
[dsh-web-auth](https://github.com/ZhoufangErqiangu/dsh-web-auth)：

- 它是官方 webserver 的 drop-in fork，新增 `webServer.registerGate()` 请求门座；
- 门开启时：未登录访问 → 302 跳转 `/login` 登录页；`/api` 与 WebSocket 升级直接
  **401**（不会误导 JSON 客户端和握手）；登录成功后签发
  `HttpOnly; SameSite=Strict` 的 HMAC 签名会话 cookie；
- 密码通过环境变量 `DSH_WEB_PASSWORD` 注入（不落盘、不进配置文件）；
- **未设置密码时插件保持 idle**——界面完全开放（entrypoint 会打印 WARNING）。

用的是维护中的 fork（`ZhoufangErqiangu/dsh-web-auth`），它补上了 webserver 0.1.1
新增的 `renderIndex()` API——npm 上的 0.1.0 缺少该方法，frontend-static 渲染 SPA 时
会 400。fork 在 GitHub release 发布预构建 tarball（v0.1.1），Dockerfile 构建时直接从
release 下载解压进 profile，无需编译。

## 为什么 0.0.0.0 写在配置里

`dsh web` 出于安全考虑**拒绝 `--host 0.0.0.0`**：

```
error: --host 0.0.0.0 is intentionally not supported yet for safety:
it would expose remote code execution to the network; use 127.0.0.1 instead
```

所以容器在 `cordis.patch.yml` 里通过配置层绑定所有网卡（webserver fork 的 schema
接受 `0.0.0.0`），同时用 dsh-web-auth 的门禁补上认证这一层。

`/api` 的 browser-trust 围栏仍然生效：任何**非回环**的访问地址（宿主机 IP、域名）
必须通过 `DSH_TRUSTED_HOSTS` 声明，否则登录后 `/api` 仍会 403；`localhost` /
`127.0.0.1` 自动放行。

## 构建

```bash
docker build -t dsh-remote .
```

## 运行

```bash
# 局域网远程访问（强烈建议设置密码）
docker run -d --name dsh \
  -p 8080:3080 \
  -e DSH_WEB_PASSWORD='换成强密码' \
  -e DSH_TRUSTED_HOSTS="192.168.1.5" \
  -v dsh-home:/dsh \
  -v dsh-workspace:/workspace \
  dsh-remote
```

打开 `http://<宿主机IP>:8080` → 输入 `DSH_WEB_PASSWORD` 对应的密码 → 进入 dsh GUI。

- 只在本机访问（`http://localhost:8080`）：无需 `DSH_TRUSTED_HOSTS`（回环自动放行），
  但**建议仍设置密码**。
- 通过域名访问：`-e DSH_TRUSTED_HOSTS="dsh.example.com"`（`host` 形式匹配任意端口，
  `host:port` 精确匹配，多个用空格或逗号分隔）。
- 公网部署：请在前面加 TLS（如 Caddy/Cloudflare Tunnel 反代），避免密码与 cookie
  明文传输；此时可让 dsh 只绑 `127.0.0.1`（改 `cordis.patch.yml` 后重建）。

### 环境变量

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| `DSH_WEB_PASSWORD` | 空 | 登录密码；空 = 无门禁（打印 WARNING，不推荐远程使用） |
| `DSH_PORT` | `3080` | 容器内 `dsh web` 监听端口（配合 `-p <宿主机端口>:3080` 映射） |
| `DSH_TRUSTED_HOSTS` | 空 | `/api` 信任围栏额外放行的 authority（`host` 或 `host:port`，空格/逗号分隔） |
| `DSH_HOME` | `/dsh` | Harness 数据目录（profile、会话、设置、存储） |
| `DSH_WORKSPACE` | `/workspace` | 会话的工作目录 |

### 卷

- `/dsh`：会话与设置持久化。**命名卷**（`-v dsh-home:/dsh`）首次挂载会自动复制镜像内
  的 profile/插件；**bind mount**（`-v /host/path:/dsh`）不会复制，先用一个临时容器
  把镜像里的 profile 拷出来：
  ```bash
  docker create --name dsh-bootstrap dsh-remote
  docker cp dsh-bootstrap:/dsh/profiles /path/to/dsh-home/
  docker rm dsh-bootstrap
  ```
  注意：会话 cookie 的签名密钥每次启动随机生成，重启后所有已登录会话失效（重新登录即可）。
- `/workspace`：agent 的工作文件。

## 调试注意

本机调试时请**避开 3080 端口**（例如本仓库环境里 3080 已被当前 GUI 占用），改用
`-p 18080:3080` 之类的映射，再访问 `http://127.0.0.1:18080` 验证。

## 常见问题

- **登录后 /api 报 403**：你访问的地址没有加入 `DSH_TRUSTED_HOSTS`。把对应的
  `host`（或 `host:port`）加进环境变量后重启容器。
- **想换 / 停用密码**：设置/清空 `DSH_WEB_PASSWORD` 后重启。
- **想安装更多工具**：在 `Dockerfile` 的 `apt-get install` 列表里追加（如
  `build-essential`、`openssh-client`、`ripgrep`）后重新构建。
- **想自定义更多 dsh web 参数**：`docker run ... dsh-remote --trusted-host xyz`
  追加的参数会原样传给 `dsh web`。
