# 实用工具 · utilities

常用服务器脚本集合，每个脚本独立使用，按需一键下载运行。

- **[nodectl.sh](#nodectlsh)**：管理 Hysteria2、VLESS-REALITY、Cloudflare CDN 和 SS-2022 落地机。支持直连双协议共用 443、可选的远端落地出口、中英文菜单和原 `hy2.sh` 平滑升级。

  ```bash
  curl -fsSL https://raw.githubusercontent.com/Kaolennoodle/utilities/main/scripts/nodectl.sh | sudo bash -s -- --lang zh
  ```

- **[ssh-manager.sh](#ssh-managersh)**：交互式管理 SSH 公钥和 sshd 登录配置，支持 Linux/macOS。

  ```bash
  curl -fsSL https://raw.githubusercontent.com/Kaolennoodle/utilities/main/scripts/ssh-manager.sh | sudo bash
  ```

- **[swap-manager.sh](#swap-managersh)**：查看 Linux 本机 swap 状态，管理 swap 文件的容量、启停和开机自动启用。

  ```bash
  curl -fsSL https://raw.githubusercontent.com/Kaolennoodle/utilities/main/scripts/swap-manager.sh | sudo bash
  ```

---

## nodectl.sh

[scripts/nodectl.sh](scripts/nodectl.sh) 由原 `hy2.sh` 演进升级而来（当前 v2.3.2），面向 Ubuntu 26.04 LTS，以 root 运行。支持部署 **Hysteria2**、**VLESS + XTLS-Vision + REALITY**、**Cloudflare CDN（VLESS + XHTTP）** 和 **Shadowsocks-2022 落地机**，提供交互菜单、节点分享链接、内核 TCP BBR、服务更新、配置回滚及卸载。

- **运行方式与快捷指令**：管道运行时菜单从当前终端读取输入，参数放在 `bash -s --` 之后。安装后自动写入 `/usr/local/bin/nodectl` 快捷指令，之后直接输入 `nodectl` 即可打开管理菜单。
- **直连节点与落地机部署（无需 Nginx）**：
  1. **Hysteria2 + VLESS 同时部署（推荐）**：Hysteria2 监听公网 `UDP 443`（承载 QUIC 代理与 HTTP/3 伪装）并在 `TCP 80` 自动申请/续期 Let's Encrypt 证书，同时将其 HTTPS 伪装监听自动绑定至本机回环 `127.0.0.1:18443`；VLESS (`sing-box`) 前置监听公网 `TCP 443`，合法客户端进入 `VLESS + XTLS-Vision` 隧道，普通浏览器访问或主动探测流量则通过 REALITY 原样透传给 `127.0.0.1:18443`（返回本机域名的真实证书与反代网页，即使反代源位于 Cloudflare 后方也不会产生 CDN 指纹冲突）。
  2. **仅部署 Hysteria2**：监听常见 HTTPS 端口（默认 `443`，UDP 代理 + 公网 TCP 伪装站同步监听）。
  3. **仅部署 VLESS (REALITY)**：免域名、免 80 端口、免证书，自动探测本机公网 IPv4/IPv6，握手回落至外部合规 TLS 1.3 站点（自动校验 TLS 1.3 并对 Cloudflare 等 CDN 目标给出风险提示）。
  4. **将本机设置为落地机（Shadowsocks-2022）**：使用 `sing-box` 部署 `2022-blake3-aes-128-gcm`（16 字节 Base64 密钥，默认随机空闲高位端口 TCP+UDP 监听，自动检测 NTP 时间同步），输出标准 `ss://` 链接供线路机一键接入。
- **线路机统一出站转发（连接远端落地机）**：
  - 在已部署 Hysteria2 和/或 VLESS 的线路机上，可通过菜单「落地机 / 出站设置」或命令 `nodectl outbound set --ss-link 'ss://...'` 直接粘贴落地机生成的 `ss://` 链接（也支持手动填写）。
  - **双协议共享同一落地出口**：VLESS 在 `sing-box` 内部直接通过 `Shadowsocks-2022` 出站转发；Hysteria2 通过本机回环 `127.0.0.1:18080` SOCKS5 桥接接入本机 `sing-box` 出站（仅装 Hysteria2 时也会自动按需拉起本地回环桥接，不占用任何公网端口）。
  - **防 DNS 泄漏**：转发流量保持域名状态直达落地机，由落地机本地完成最终 DNS 解析；客户端仍只需导入原有的单条节点链接，无需配置链式代理。
- **客户端兼容性**：VLESS 服务端采用官方 `sing-box` 内核，避免新版 Xray 强制 `minClientVer` 与后量子 `X25519MLKEM768` 校验导致 Mihomo 系客户端（Clash Verge Rev、FlClash、OpenClash 等）导入 `vless://` 链接静默断流的问题；支持选择客户端 uTLS 指纹（默认 `chrome`）。
- **安装与卸载**：首次菜单可分别安装 Hysteria2 和 VLESS。节点子菜单只移除所选节点，卸载最后一个节点也会保留管理入口。要移除管理脚本及全部节点，请在主菜单选择「卸载 nodectl 和全部节点」，或运行 `sudo nodectl uninstall all`。
- **监听端口**：支持常见 HTTPS 端口（`443` 默认，`8443`、`2053`、`2083`、`2087`、`2096`）。双协议单独卸载任意一方时，另一方的监听与伪装会自动平滑恢复或引导切换。
- **防火墙（ufw）**：脚本不主动修改 ufw 规则；检测到 ufw 已启用时提示需手动放行的端口与命令（同时提醒在云安全组放行）。
- **Hysteria2 带宽 / 拥塞控制**：

  | 模式 | 服务端配置 | 效果 |
  | --- | --- | --- |
  | 由客户端决定（默认，推荐） | 不写带宽相关项 | 客户端填写了带宽的方向使用 Brutal，未填写的方向使用 BBR |
  | 服务器限速 | `bandwidth.up` / `bandwidth.down` | 为**每个客户端**设置上限，只限制使用 Brutal 的客户端，实际取客户端与服务器中较小的值；BBR 客户端不受限 |
  | 强制 BBR | `ignoreClientBandwidth: true` | 忽略客户端带宽设置，全部使用 BBR |

  **服务器与客户端的上传/下载方向相反**：服务器上传 = 客户端下载，服务器下载 = 客户端上传。命令行：`install hy2 ... --bw-mode limit --up 500 --down 50`（单位 Mbps，也可写 `500m`、`1g`；0 表示该方向不限制）。
- **内核 TCP BBR**：菜单「内核 TCP BBR」或 `nodectl bbr on|off|status`。写入 `/etc/sysctl.d/99-nodectl-bbr.conf` 并记录原设置，关闭时恢复。**直接加速 VLESS 节点的 TCP 代理隧道**（强烈建议开启），同时也作用于服务器出站与伪装站 TCP 连接；Hysteria2 走 UDP/QUIC，使用自身的拥塞控制。
- **节点分享链接**：支持 `hysteria2://`、`vless://` 与 `ss://`。
- **命令行与无人值守安装**：加 `--help` 查看全部子命令与参数（如 `nodectl install both --domain hy.example.com --masq https://www.example.com --yes`、`nodectl link`、`nodectl status`、`nodectl changelog`）。

### Cloudflare CDN 节点

两种安装方式都使用独立 Xray，支持 amd64 和 arm64。客户端通过 Cloudflare 的 `TCP 443` 访问 **VLESS + XHTTP `packet-up` + HTTP/2**。

#### 仅输入域名

新安装默认使用此模式。把子域名的 A 或 AAAA 记录指向 VPS、开启橙云，并确保 Cloudflare 能访问源站 TCP `80` 和 `443`，然后运行：

```bash
curl -fsSL https://raw.githubusercontent.com/Kaolennoodle/utilities/main/scripts/nodectl.sh |
  sudo bash -s -- --lang zh install cdn --cdn-domain cdn.example.com --yes
```

脚本用 Certbot 在 `80` 上完成 Let's Encrypt HTTP-01 验证，自动申请、安装和续期证书。Cloudflare 按默认端口用 HTTPS 回源到 `443`，无需填写 PEM 路径、提供 Cloudflare Token 或添加端口改写规则。[Let's Encrypt HTTP-01](https://letsencrypt.org/docs/challenge-types/#http-01-challenge)

交互安装时，若确认 TCP 443 的监听进程、入站配置和 UUID 属于本脚本管理的独立 VLESS，脚本会建议迁到空闲端口。确认后需放行新端口并更新客户端链接；后续 CDN 申请证书失败也会保留此次端口调整。使用 `--yes` 遇到该冲突会退出并提示交互处理。

若现有 Hysteria2、REALITY 或 SS-2022 服务占用这些端口，脚本会给出停用命令。例如 Hysteria2 占用 `80` 时，执行 `sudo systemctl disable --now hysteria-server.service` 后重试。这个操作保留节点配置。移除此 CDN 节点后，可用对应的 `sudo systemctl enable --now <服务名>` 恢复之前手动停用的服务。

如果 Cloudflare 已有自定义规则，确保 `/.well-known/acme-challenge/` 能通过 HTTP 到达源站 `80`，并确保 CDN 流量通过 HTTPS 到达源站 `443`。旧版 CDN 的 `8443` 回源规则需要在切换时移除。已有部署可用 `--cdn-cert-mode auto` 显式切换，连通性检查失败会恢复原配置。首次安装时，如果本地源站已就绪而 Cloudflare 回源尚未通过，脚本会保留安装，修正回源后可运行 `sudo nodectl cdn check` 复查。

#### 手动导入证书并使用独立回源端口

手动模式默认使用源站 `TCP 8443`，因此可与使用 `443` 的直连节点共存。

1. 在 Cloudflare 新建独立的 CDN 子域名，添加指向 VPS 的 A 记录并开启代理（橙云）。仅当 VPS 也能通过 IPv6 回源时添加 AAAA 记录。Hysteria2 和 REALITY 的直连域名应使用仅 DNS（灰云）。
2. 在 Cloudflare 为 CDN 子域名启用 `Full (strict)` 和 HTTP/2 回源，添加按该域名匹配的 Origin Rule，将目标端口改为 `8443`。端口改写支持免费套餐。若已对全站启用缓存规则，为 CDN 子域名设置绕过缓存。[回源规则](https://developers.cloudflare.com/rules/origin-rules/) · [HTTP/2 回源](https://developers.cloudflare.com/speed/optimization/protocol/http2-to-origin/)
3. 准备覆盖 CDN 域名的 [Cloudflare Origin CA 证书](https://developers.cloudflare.com/ssl/origin-configuration/origin-ca/)或公网 CA 证书及对应的未加密 PEM 私钥，放到 VPS 上。确认云安全组和防火墙允许 Cloudflare 访问回源端口。脚本会校验证书并保存副本。

   ```bash
   curl -fsSL https://raw.githubusercontent.com/Kaolennoodle/utilities/main/scripts/nodectl.sh |
     sudo bash -s -- --lang zh install cdn --cdn-domain cdn.example.com \
       --cdn-cert /root/origin.pem --cdn-key /root/origin.key --yes
   ```

4. 运行 `sudo nodectl cdn check`，脚本会通过 Cloudflare 和实际 XHTTP 节点发起请求并显示出口 IP。用 `sudo nodectl link cdn` 复制链接，在支持 XHTTP 的客户端导入。

回源端口被占用时，脚本列出占用者并提示可用端口。可用 `--cdn-origin-port 9443` 重新安装，同时修改 Cloudflare Origin Rule。脚本会保留原有监听服务。使用「管理 Cloudflare CDN → 重新配置」或重新运行 `install cdn` 可更新域名、回源端口和证书，现有 UUID 和路径会保留。

CDN 默认使用本机出口。需要复用现有远端 SS-2022 时可以运行下列命令。已经配置远端落地时，直接执行第二条即可。

```bash
sudo nodectl outbound set --ss-link 'ss://...'
sudo nodectl cdn egress shared
```

`sudo nodectl cdn egress direct` 可切回本机出口。显式清除共享落地时，使用该落地的 CDN 节点也会切回本机出口。远端落地暂时不可达时，共享模式保持所选出口。本机作为 SS-2022 落地服务器时，可以同时运行使用本机出口的 CDN。

`sudo nodectl cdn status` 查看源站服务，`sudo nodectl cdn renew` 手动触发自动模式的续期检查，`sudo nodectl update cdn` 更新 Xray，`sudo nodectl uninstall cdn` 移除 CDN 节点。卸载后可在 Cloudflare 控制台移除对应 DNS 记录和回源规则。

### 状态检查与故障恢复

- `sudo nodectl status` 核对服务主进程和所需的 TCP、UDP 监听。服务停止、配置缺失或监听异常时返回非零退出码。本机监听正常仍需从客户端验证实际连接。
- `sudo nodectl outbound status` 在配置远端落地时测试 TCP 建连，失败时返回非零退出码。此检查不验证认证、数据转发或 UDP。
- 安装和修改直连节点时，脚本备份受影响的配置。启动验证或状态写入失败时尝试恢复配置和原有服务启停状态。重新配置已有节点会复用已安装的核心，升级核心请使用 `sudo nodectl update`。
- 更新 HY2 或 sing-box 前会备份可执行文件和配置。若 APT 无法回退软件包，脚本仍会尝试恢复原可执行文件并提示备份路径。此时请核对软件包版本与实际运行版本。证书重签失败时会尝试恢复旧证书。
- HY2 安装时将 UDP 收发缓冲区上限至少设为 16 MiB，原有更大的值会保留。复用 HY2 的 VLESS 节点固定使用 HY2 域名，不能同时指定 `--addr`。

### 版本与从 `hy2.sh` 平滑升级

- **旧版 `hy2.sh` 自动迁移**：已由 `hy2.sh` **v1.3.1 及以后版本**部署的存量服务器，无论运行上方新的 `nodectl.sh` 一键命令、继续运行旧的 [scripts/hy2.sh](scripts/hy2.sh) 一键命令，还是在现有 `hy2` 菜单中触发自更新，都会**自动平滑升级为 `nodectl`**：
  - 自动迁移节点状态至 `/etc/nodectl/state.env` 并接管原内核 BBR 配置，**不重写现有 Hysteria2 配置、不重启服务，原有节点链接零中断保持不变**；
  - 安装新指令 `nodectl`，自动移除旧的 `/usr/local/bin/hy2` 指令，并展示版本升级日志；
  - 升级后可直接在 `nodectl` 菜单中一键加装 VLESS 节点并与现有 Hysteria2 共用 443 端口及伪装站。
- **自更新与版本保护**：菜单「更新管理脚本」或 `nodectl self-update`。打开菜单时检查一次新版本（超时 3 秒；设置 `NODECTL_NO_UPDATE_CHECK=1` 可关闭）。过旧版本（`< v1.3.1`）仅允许查看链接与卸载；若服务器由更高版本脚本管理，旧脚本拒绝修改以防配置损坏。

在仓库根目录用 Bash 5 运行 [回归测试](tests/nodectl.sh) `bash tests/nodectl.sh`。测试使用临时目录和模拟服务，无需 root 权限。公网签发、真实服务重启和 Cloudflare 回源需在 VPS 上验证。

## ssh-manager.sh

[scripts/ssh-manager.sh](scripts/ssh-manager.sh) 是一个菜单式 SSH 管理工具，支持 Linux 和 macOS，兼容 bash 3.2+，不依赖额外组件（需要 OpenSSH 的 `ssh-keygen`；从 GitHub 导入公钥时需要 `curl`）。当前 v1.1.0。

**运行权限**

- `curl ... | sudo bash`：可管理所有用户的公钥并修改 sshd 配置，默认目标用户为执行 sudo 的用户。已是 root（或系统未安装 sudo）时去掉 `sudo`。
- `curl ... | bash`（普通用户）：只能管理自己的 `~/.ssh/authorized_keys`。
- 管道运行时菜单从当前终端读取输入，因此需要在交互式终端中执行；没有终端时脚本会报错退出。
- 也可以先下载再运行：`curl -fsSL <URL> -o ssh-manager.sh && sudo bash ssh-manager.sh`。
- 菜单按权限和状态显示：普通用户不显示 sshd 配置和切换用户；没有公钥时不显示查看/删除；没有备份时不显示恢复。删除公钥、恢复备份红色显示并放在最后。

**公钥管理**

- 查看公钥（显示指纹）、粘贴添加（多行）、从文件添加、从 GitHub 导入（`https://github.com/<用户名>.keys`）。
- 添加时校验公钥格式并按密钥内容去重；删除前确认，删除全部公钥时会额外警告。
- 用编辑器手动编辑；切换目标用户（管理其他用户需 root）。
- 自动修正 `.ssh` 目录 700、`authorized_keys` 600 权限及属主。删除或编辑前备份为 `authorized_keys.bak`。

**sshd 配置（需 root）**

- Root 登录（`prohibit-password` / `no` / `yes`）、密码登录（同时设置 `KbdInteractiveAuthentication`）、公钥登录、CA 证书登录（`TrustedUserCAKeys`）、SSH 端口。
- 查看实际生效配置（`sshd -T`）、手动编辑 `sshd_config`、恢复最近一次备份。

**修改方式与保护措施**

- 在 `sshd_config` 顶部维护受管区块 `# >>> ssh-manager >>>` … `# <<< ssh-manager <<<`。sshd 对同一选项取第一次出现的值，因此该区块会覆盖其后的设置及 `sshd_config.d/*.conf`；主文件中（`Match` 块之前）的同名旧配置会被注释为 `# [ssh-manager 已停用]`。
- 每次写入前先用 `sshd -t` 校验，失败不写入；通过后备份为 `sshd_config.bak.<时间戳>`，再写入并重载 SSH 服务（兼容 `ssh`/`sshd` 服务和 `ssh.socket` 套接字激活）。macOS 由 launchd 按连接启动 sshd，新配置对新连接自动生效。
- 关闭密码登录时若目标用户没有公钥、或在密码登录已关闭时关闭公钥登录，会给出警告并要求确认。
- 修改端口前提醒放行防火墙/安全组；使用 `ssh.socket` 时会自动重启套接字以监听新端口。

**注意**

- 脚本**没有自动回滚计时**。修改登录方式或端口后，请保留当前会话，另开终端确认能正常登录后再断开；失败时用菜单中的“恢复 sshd_config 备份”。
- `Match` 块内的同名设置不会被改写，仍可能对匹配的连接生效。
- `AllowUsers`/`DenyUsers`、云防火墙等其他限制不在脚本管理范围内。

已通过 Bash 语法检查和 ShellCheck；未在服务器上实际运行验证。

## swap-manager.sh

[scripts/swap-manager.sh](scripts/swap-manager.sh) 支持 Linux，依赖 Bash、GNU coreutils 和 util-linux。脚本显示本机所有活动 swap 的容量、用量及优先级，受管文件固定为 `/var/lib/swap-manager/swapfile`。普通用户可查看状态，管理操作需要 root。创建文件支持 ext2/ext3/ext4、XFS 和 Btrfs。Btrfs 需要 Linux 5.0 或更新内核、`btrfs-progs` 6.1 或更新版本，以及满足 swap 文件要求的卷。参见 [Btrfs swap 文件文档](https://btrfs.readthedocs.io/en/stable/Swapfile.html)。

直接运行 `sudo bash swap-manager.sh` 可打开交互菜单，`bash swap-manager.sh --help` 可查看命令帮助。管道运行时，菜单从当前终端读取输入。无终端环境可直接用子命令，例如：

```bash
curl -fsSL https://raw.githubusercontent.com/Kaolennoodle/utilities/main/scripts/swap-manager.sh | bash -s -- status
```

以下示例从已下载的脚本运行，文件容量以 MiB 为单位。

| 命令 | 用途 |
| --- | --- |
| `bash swap-manager.sh status` | 查看资源用量、本机活动 swap、受管文件状态和开机设置 |
| `sudo bash swap-manager.sh create 2048` | 创建 2048 MiB 的文件并立即启用 |
| `sudo bash swap-manager.sh resize 4096` | 调整到 4096 MiB，保留原来的启用状态与开机设置 |
| `sudo bash swap-manager.sh enable` | 立即启用受管文件 |
| `sudo bash swap-manager.sh disable` | 立即停用受管文件 |
| `sudo bash swap-manager.sh autostart on` | 写入开机启用配置 |
| `sudo bash swap-manager.sh autostart off` | 移除开机启用配置 |
| `sudo bash swap-manager.sh delete` | 停用并删除受管文件，移除相应的开机配置 |

- 主菜单每次重绘时刷新用量条，直接按回车也可刷新。`status` 显示同样的用量条，包含内存已用量、本机 swap 总用量，以及受管 swap 文件所在文件系统的磁盘用量和可用空间。脚本尚未创建管理目录时，磁盘条对应 `/var/lib` 所在的文件系统。
- 首次创建后可通过菜单或 `autostart on` 配置开机启用。开机设置通过 `/etc/fstab` 管理，与 `enable`、`disable` 控制的本次运行状态相互独立。修改前会将原文件备份为 `/etc/fstab.swap-manager.bak.*`。如果同一路径在 `fstab` 中存在手动配置或重复条目，需先处理冲突才能由脚本修改开机配置或删除文件。
- 调整容量时，会先用可用磁盘空间准备完整的新文件，因此需要同时容纳新旧两个文件。停用活动 swap 需要将其中的数据迁回内存或其他 swap。调整、停用和删除默认要求确认，非交互运行时可显式追加 `--yes`（如 `sudo bash swap-manager.sh resize 4096 --yes`）。

---

## 说明

- 仓库公开，服务器无需登录 GitHub 即可下载；不包含私钥、访问令牌或服务器地址。
- 上述命令使用 `main` 分支，内容会随仓库更新而变化。长期使用时，建议把 URL 中的 `main` 换成你审查过的完整提交 SHA 以固定版本。
- 新增脚本放在 `scripts/` 目录，并在开头列表添加单行介绍和一键命令，在正文添加详细介绍。
- 交互菜单遵循 [菜单设计标准](docs/menu-standard.md)。
- 交互式脚本需支持 `curl ... | bash`：全部代码写在函数中、最后一行调用 `main`；脚本来自标准输入时（`BASH_SOURCE[0]` 为空）用 `main "$@" </dev/tty` 从终端读取输入；不要依赖 `$0` 定位脚本自身。
