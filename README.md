# 单位深信服外网多设备用网冻结规避脚本（电脑热点 / 路由器透明代理）

当多台手机、电脑、游戏机或智能家居设备共用一个上网出口时，网络侧可能根据 TTL、TCP 选项、IPID、DNS 行为等协议栈指纹识别出“下面有多台设备”，进而限速、断网或冻结账号。

本仓库的目标是：**让所有下游设备的流量经过同一台设备重新发起，网络侧只看到一个出口身份和一套协议栈。**

仓库提供两种实现，**任选其一，不要同时启用两套**：

| | 方法一：Windows 电脑 + Clash Verge TUN（HotspotGuard） | 方法二：OpenWrt 路由器 + gost 透明代理（推荐） |
|---|---|---|
| 依赖 | 电脑必须常开，Clash 和热点都要运行 | 一台 OpenWrt 路由器常开 |
| 下游设备 | 连接 Windows 移动热点的设备 | 连接路由器 Wi‑Fi 或 LAN 口的全部设备 |
| 出站方式 | Clash TUN 虚拟网卡接管后重新发起 | nftables 把 TCP REDIRECT、UDP TPROXY 给 gost，由 gost 重新发起 |
| 优点 | 不需要额外路由器，部署快 | 不依赖电脑，重启自动恢复，路由器 Wi‑Fi 直接覆盖所有设备 |
| 局限 | 电脑休眠、更新或 Clash 退出后失效；多网卡时默认路由容易冲突 | 需要支持 OpenWrt 的路由器；gost 占用约 45 MB 闪存、30 MB 内存 |

方法二的完整部署步骤和可直接使用的配置见 **[router-proxy/README.md](router-proxy/README.md)**。

---

## 方法一：Windows 电脑 + Clash Verge TUN（HotspotGuard）

```
手机 / 平板 ──▶ 电脑移动热点 ──▶ Clash TUN 接管并重新发起 ──▶ 上游网关 ──▶ 外网
```

- 电脑打开 Windows 移动热点后，热点流量进入 Clash Verge 的 TUN 虚拟网卡，由电脑重新发起连接。
- 上游网关看到的所有连接都来自电脑这一套协议栈（TTL、TCP 指纹、IPID、DNS 等统一），而不是多台不同设备。
- 脚本负责关闭 IPv6（防止下游设备拿到独立 IPv6 地址绕过代理），并注册计划任务持续检查 TUN、默认路由和出口状态。
- 这里 Clash 只作为本地的 TUN 透明代理引擎，工作在**直连（DIRECT）模式**；流量不经过任何机场节点，也不需要订阅、节点或账号。

### 前置条件

- Windows 10 / 11，管理员账户
- 已安装 Clash Verge 2.x，且 TUN 模式可用
- 电脑通过有线网接入需要共享的网络
- 一个本地配置文件即可（可用本仓库的 `clash-direct.yaml`）；**不需要购买订阅或准备节点**

### 安装

1. 将本仓库文件复制到目标电脑。
2. 双击 **`Setup-HotspotGuard.bat`**；如果同目录放了 Clash 安装包，也可双击 `Deploy-All.bat` 先安装 Clash。
   - 设置注册表 `DisabledComponents = 0xFF`，全局关闭 IPv6（**重启后生效**）
   - 写入 `C:\ProgramData\HotspotGuard\hotspot-guard.ps1`
   - 注册计划任务 `HotspotGuard`（登录时 + 每 2 分钟运行）
   - 立即运行一次守护检查
3. **立即重启 Windows。** 重启前全局 IPv6 设置尚未生效，此时不要启用热点。
4. 重启后打开 Clash Verge：
   - 将 `clash-direct.yaml` 导入为本地配置；如果已有自己维护的本地直连配置也可以使用
   - **不要导入机场订阅**；本方案不连接任何代理节点
   - 代理模式选择**直连 / DIRECT**
   - 在设置中开启 **TUN 模式**、**开机自启**、**静默启动**
5. 打开 Windows 移动热点，让需要联网的设备连接。
6. 验证：
   - `C:\ProgramData\HotspotGuard\last-run.txt` 每 2 分钟更新
   - `C:\ProgramData\HotspotGuard\guard.log` 没有新增的 `WARN`
   - 下游设备访问 `https://api.ip.sb/ip` 显示的出口与电脑一致，且不是 IPv6

### IPv6 恢复问题与修复

较早提交中的安装脚本除了修改注册表，还会在每块物理网卡上单独禁用 `ms_tcpip6` 绑定。如果之后只把注册表 `DisabledComponents` 改回 `0`，这些网卡的 IPv6 绑定仍然是关闭状态，会出现：

- 全局 IPv6 看似已恢复，但有线与 Wi‑Fi 网卡仍未真正启用 IPv6，表现为 IPv6 不通、解析异常或网络连接不稳定；
- 未被旧脚本处理过的新网卡反而是正常的 IPv6 出口，导致故障看起来只集中在旧网卡上，容易被误判为单个网卡或驱动问题。

**当前版本的做法：**

- 安装脚本只设置全局 `DisabledComponents=0xFF`，**不再逐块网卡修改 IPv6 绑定**；因此安装后必须重启一次才能完全关闭 IPv6。
- 新增 **`Restore-Network.bat` / `Restore-Network.ps1`**，用于修复旧脚本留下的状态或彻底停用方法一：
  - 注销 `HotspotGuard` 计划任务；
  - 把 `DisabledComponents` 恢复为 `0`；
  - 对系统中存在 `ms_tcpip6` 的所有网卡重新启用 IPv6 绑定；
  - 将守护脚本固定为 1 的 Clash TUN `Meta` 接口跃点数恢复为自动；
  - 清空 DNS 缓存，并提示重启。

**如果运行过早期版本的脚本，或准备恢复 IPv6：先双击 `Restore-Network.bat`，再重启 Windows。** 不要只修改注册表。

### 验证与排错

| 日志内容 | 含义 / 处理 |
|---|---|
| `Meta TUN not up` | Clash 未运行或 TUN 未开启 |
| `default route is X, not Meta` | 默认路由没有指向 TUN，检查 Clash 的 TUN 设置和系统路由 |
| `egress is IPv6 (...)` | 出口为 IPv6，检查是否误用了规则模式或导入了带代理节点的配置 |
| `disabled IPv6 on ...` | 某个虚拟热点适配器的 IPv6 再次被关闭，属于正常现象 |

### 停用 / 卸载方法一

1. 双击 **`Restore-Network.bat`**，按提示重启 Windows；
2. 打开 Clash Verge，关闭 **TUN 模式**、**开机自启**、**静默启动**；
3. 如不再使用 Clash，可在 Windows“服务”中停止 `clash_verge_service`，并把启动类型改为“手动”；
4. 可选：以管理员身份运行 PowerShell 清理运行目录：

```powershell
Remove-Item C:\ProgramData\HotspotGuard -Recurse -Force
```

### 能力边界（方法一）

- 能防：同一出口 IP 下因多设备协议栈指纹差异触发的检测或冻结。
- 不隐藏：访问的目标 IP、域名（SNI）、DNS 查询和流量大小仍对网络侧可见；HTTPS 正文由 TLS 保护（除非网络侧有根证书做解密）。
- 必须保持 Clash TUN 运行；Clash 退出或关闭 TUN 后，热点流量会退回普通 NAT 转发，防护失效。
- 360 免费 WiFi 等绕过 Windows 路由表自行 NAT 的热点工具无法被 TUN 接管，建议使用 Windows 自带的“移动热点”。
- 本方案只需要 Clash 的本地 TUN 接管能力，全部连接均为 DIRECT；不需要代理节点、订阅、账号或第三方隧道配置。
- 如果误用规则/全局模式或导入含远程节点的订阅，出口可能变成第三方节点，本方案“出口与电脑一致”的前提就不再成立。

---

## 方法二：OpenWrt 路由器 + gost 透明代理（推荐）

```
手机 / 电脑 / 游戏机 / 智能家居设备
              │  路由器 Wi‑Fi 或 LAN 口
              ▼
       OpenWrt 路由器（br-lan）
              │  nftables：TCP REDIRECT + UDP TPROXY
              ▼
       gost（路由器本地进程，重新发起连接）
              │  路由器自己的 WAN 协议栈（MAC 克隆为原已放行电脑）
              ▼
        上游网关 / 外网
```

- 所有连接路由器（Wi‑Fi 或 LAN 口）的设备，其公网 IPv4 **TCP 和 UDP** 流量都会进入路由器本地的 gost。
- **TCP** 使用 REDIRECT、**UDP** 使用 TPROXY（需要内核支持 `nft_tproxy`），由 gost 用路由器的 Linux 协议栈重新发起连接，统一 TCP 指纹、TTL、IPID 和 UDP 源端口等特征。
- 路由器 WAN 口 MAC 可克隆为原先已放行/已认证电脑的 MAC，上游只看到一个 WAN 身份、一个出口 IP。
- 路由器开启自己的 2.4G / 5G Wi‑Fi 即可覆盖全部下游设备，不需要电脑长期开机或开热点。
- 仍被直接转发的 IPv4 流量（主要是 ICMP）在 `postrouting` 阶段把 TTL 统一设为 64，避免暴露不同客户端的初始 TTL。
- 私有地址、回环、组播等本地流量不进入 gost，局域网访问、mDNS、DHCP 等功能不受影响。

### 快速步骤

1. 路由器刷好 OpenWrt，WAN 口接需要共享的上游网络，LAN/Wi‑Fi 接下游设备；
2. 配置 WAN MAC 克隆，并关闭 LAN/WAN 的 IPv6 分配；
3. 安装 `kmod-nft-tproxy`；
4. 安装 gost v3 到 `/usr/bin/gost`；
5. 将 `router-proxy/gost.yaml`、`router-proxy/gost.init`、`router-proxy/10-gost.nft` 放到路由器对应位置；
6. 启用 gost 服务并重载防火墙；
7. 启用路由器自己的 Wi‑Fi 或 LAN，让设备连接；
8. 回读 nft 计数器并测试上网；若上游使用 Portal 认证，在任意一台已连接设备上登录一次即可。

完整命令、配置说明、验证方法、Portal 重新认证和排错见 **[router-proxy/README.md](router-proxy/README.md)**。

### 参考验证环境

以下特性在 Xiaomi AX3000T RD03v2（OpenWrt 移植版，Linux 6.18，arm64，apk）+ gost 3.3.3 上验证：

- 2.4G 与 5G Wi‑Fi 可同时启用，客户端直连路由器；
- 客户端浏览器 HTTPS、HTTP 和 UDP DNS 正常；`nft` 的 TCP REDIRECT、UDP TPROXY 计数器随客户端流量增长；
- gost 日志显示新的出站连接使用路由器自身 WAN 地址和随机源端口；
- 路由器整机重启后，gost 服务、策略路由表、nft 规则和 Wi‑Fi 自动恢复；
- 关闭 LAN/WAN IPv6 后，下游设备只能通过 IPv4 出站，不会绕过 gost。

### 注意事项（方法二）

- **上游看到的是 Linux 路由器指纹，而不是原 Windows 电脑的指纹。** MAC 可以克隆为原电脑的 MAC，但 TCP 选项、TTL 等由 OpenWrt 协议栈产生；本方案保证“上游只有一台设备”，不是逐比特复刻 Windows。
- **两套方法不要同时启用。** 如果从方法一切换到方法二，应先在原电脑运行 `Restore-Network.bat` 并在 Clash Verge 中关闭 TUN、开机自启，再重启电脑；否则电脑上可能同时存在 TUN、移动热点和多条默认路由，导致网络异常。
- **下游设备应直接连接 OpenWrt 路由器。** 不要让另一台家用路由器以路由/NAT 模式接在 OpenWrt 后面再让设备连它的 Wi‑Fi，否则会形成第二重 NAT 和独立的 Wi‑Fi 出口，部分流量不会经过 gost。若需要额外覆盖，只能把第二台设备设为纯 AP/桥接模式。
- **路由器 Wi‑Fi 名称应使用独立 SSID。** 如果新路由器与旧 Wi‑Fi 同名，客户端会在两个 AP 之间随机抢连；迁移完成后再关闭旧 Wi‑Fi。
- **IPv6 在方法二中是故意关闭的。** 如果保留 IPv6，客户端会优先走未经过 gost 的 IPv6 路径而绕过代理。
- 更详细的限制（内存/闪存、Portal 重新认证、UDP TPROXY 检查等）见 `router-proxy/README.md`。

---

## 文件说明

| 路径 | 作用 |
|---|---|
| `Setup-HotspotGuard.bat` / `.ps1` | 方法一安装入口：全局关闭 IPv6（当前版本不再逐块网卡禁用 IPv6 绑定）、写入守护脚本并注册计划任务 |
| `Restore-Network.bat` / `.ps1` | 恢复 IPv6 绑定、移除 HotspotGuard 计划任务、恢复 `Meta` 接口自动跃点；用于修复早期脚本留下的 IPv6 绑定问题或停用方法一 |
| `Deploy-All.bat` | 方法一安装辅助脚本：同目录存在 `Clash.Verge_*_x64-setup.exe` 时先静默安装 Clash，再执行安装脚本 |
| `clash-direct.yaml` | 方法一用的最小本地 Clash 配置样例：DIRECT 模式，不含订阅、节点或代理组 |
| `router-proxy/README.md` | 方法二完整教程 |
| `router-proxy/gost.yaml` | gost 服务配置（TCP 12345 / UDP 12346） |
| `router-proxy/gost.init` | OpenWrt procd 启动脚本（含 TPROXY 策略路由与自动重启） |
| `router-proxy/10-gost.nft` | fw4 nftables 片段（TCP REDIRECT、UDP TPROXY、转发 TTL 归一化） |
| `LICENSE` | MIT |

## 许可

MIT
