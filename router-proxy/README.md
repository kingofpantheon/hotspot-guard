# 方法二：OpenWrt 路由器 + gost 透明代理（推荐）

目标：让所有连到这台路由器的设备都经过同一个透明代理，由路由器自己的 Linux 网络栈重新发起 TCP/UDP 连接。上游网络只看到路由器的 WAN 口（MAC 克隆为原先已放行的电脑），看不到下游有多少台手机、电脑、游戏机或 IoT 设备。

```
手机 / 电脑 / 游戏机 / 智能家居设备
              │  路由器自带 Wi-Fi 或 LAN 口
              ▼
       OpenWrt 路由器（br-lan）
              │  nftables：TCP REDIRECT + UDP TPROXY
              ▼
       gost（路由器本地进程，重新发起连接）
              │  路由器自己的 WAN 栈
              ▼
        单位网 / 上游网关
```

不需要电脑长期开机，也不需要额外的热点设备；所有下游设备直接连接这台 OpenWrt 路由器的 Wi‑Fi 或 LAN 口即可。

> 参考验证环境：**Xiaomi AX3000T RD03v2（OpenWrt 移植版，Linux 6.18，arm64，apk 包管理）+ gost 3.3.3**。其他路由器请先确认：有足够闪存/内存安装 gost，且系统提供 `kmod-nft-tproxy` 或内核已内置 nf_tproxy。

## 为什么不直接用普通路由模式

普通路由模式下，路由器只做 NAT 转发：客户端原始的 TCP 选项、初始 TTL、IPID 等特征会继续传到上游，多台设备仍然各有各的协议栈指纹。gost 把 TCP/UDP 流量接管后重新拨出，所有下游设备共享路由器这一套协议栈。

## 1. 路由器 WAN 使用原先已放行的身份

先备份，再编辑 UCI。把 `AA:BB:CC:DD:EE:FF` 换成原先在单位网已放行/已认证的那台电脑的 **有线 WAN MAC**；不要使用别人的 MAC。

```sh
cp /etc/config/network /root/network.bak
cp /etc/config/dhcp /root/dhcp.bak

uci -q delete network.wan_mac
uci set network.wan_mac=device
uci set network.wan_mac.name='wan'
uci set network.wan_mac.macaddr='AA:BB:CC:DD:EE:FF'

# 下游统一走 IPv4 透明代理：关掉 WAN/LAN IPv6，避免设备通过 IPv6 绕过 gost
uci -q delete network.wan6
uci -q delete network.lan.ip6assign
uci set dhcp.lan.ra='disabled'
uci set dhcp.lan.dhcpv6='disabled'
uci commit network
uci commit dhcp
```

WAN 口仍为 `proto dhcp`，LAN 默认 `192.168.1.1/24`。如果上游使用 Portal 认证，按第 7 节处理。

## 2. 确认内核支持 nftables TPROXY

UDP 透明代理需要内核的 `nft_tproxy`。先安装并加载：

```sh
# OpenWrt apk 系统
apk update
apk add kmod-nft-tproxy
modprobe nft_tproxy

# 如果是 opkg 系统：
# opkg update && opkg install kmod-nft-tproxy
```

确认模块存在且能建规则：

```sh
lsmod | grep -i tproxy
nft add table ip testproxy
nft 'add chain ip testproxy c { type filter hook prerouting priority mangle; }'
nft add rule ip testproxy c meta l4proto udp tproxy to :12346
echo rc=$?
nft delete table ip testproxy
```

如果报 `No such file or directory` 或没有 `nft_tproxy`，先解决内核模块，再继续。

## 3. 安装 gost

从 <https://github.com/go-gost/gost/releases> 下载对应架构的 gost v3 二进制。以 `linux_arm64` 为例，解压后把 `gost` 放到路由器：

```sh
mkdir -p /usr/bin /etc/gost
# 通过 scp / 路由器文件管理上传解压出的 gost 到 /usr/bin/gost
chmod 755 /usr/bin/gost
/usr/bin/gost -V
```

注意：gost 是 Go 静态二进制，本示例约 45 MB，运行常驻内存约 30 MB。安装前用 `df -h /overlay` 确认空间足够；内存紧张的路由器请先看第 8 节。

## 4. 放入配置

将本目录的三个文件放到路由器对应位置：

```sh
mkdir -p /etc/gost
# gost.yaml            -> /etc/gost/gost.yaml
# gost.init            -> /etc/init.d/gost
# 10-gost.nft          -> /etc/nftables.d/10-gost.nft

chmod 600 /etc/gost/gost.yaml
chmod 755 /etc/init.d/gost
chmod 644 /etc/nftables.d/10-gost.nft
```

说明：

- `gost.yaml`：TCP 12345（REDIRECT 处理器 `red`）和 UDP 12346（基于 TPROXY 的 `redu` 处理器）。
- `gost.init`：procd 服务；启动时创建策略路由表 100（`fwmark 0x1` -> `local default dev lo`），并 respawn 守护。
- `10-gost.nft`：由 fw4 加载，自动成为 `table inet fw4` 里的三个链。它让来自 `br-lan` 的公网 IPv4 TCP 重定向到 gost、公网 UDP 走 TPROXY，并把直接转发的 IPv4（如 ICMP）TTL 设为 64。
- 模板里的 `br-lan` 和 `wan` 是 OpenWrt 默认名；如果你改过接口名，同步修改 nft 和 init 里的名称。
- 私有地址（RFC1918）、回环、链路本地、组播等不会被送进 gost，所以访问 LuCI、局域网设备、mDNS、DHCP 等仍正常。

## 5. 启动并设为开机自启

```sh
/etc/init.d/gost enable
/etc/init.d/gost start
sleep 3
/etc/init.d/firewall restart
```

检查：

```sh
ps w | grep gost
netstat -lntup | grep -E '12345|12346'
nft list chain inet fw4 gost_lan_tcp_redirect
nft list chain inet fw4 gost_lan_udp_tproxy
nft list chain inet fw4 gost_lan_forward_ttl
ip rule
ip route show table 100
```

应该看到 gost 监听 `:12345`（TCP）和 `:12346`（UDP）、`fwmark 0x1 lookup 100`、`local default dev lo`，以及三个 nft 链。`gost.log` 不用保存到磁盘，默认 `warn` 级别输出到 stdout，由 procd 交给 syslog 环形缓冲，避免写满 `/tmp`。

## 6. 开启路由器 Wi-Fi，设备直连

在 LuCI（网络 → 无线）或 UCI 中启用路由器自己的 2.4G 和 5G 射频：

- 2.4G 给 IoT、智能家居等只支持 2.4G 的设备，建议 20 MHz（HE20）；
- 5G 给手机/电脑/游戏机，建议 80 MHz（HE80）；国家代码按实际地区设置（中国为 `CN`）；
- 2.4G 建议 WPA2-PSK/AES，5G 可用 WPA2/WPA3 混合，兼容性最好；
- SSID 建议使用与旧网络不同的**独立名称**，让设备逐个迁移，避免多个 AP 同名互相抢连。迁移完成后再关闭旧 Wi‑Fi 网络。

设备连上后应从路由器 DHCP 获得 `192.168.1.x` 地址，网关是 `192.168.1.1`。路由器桥接的 Wi‑Fi 也属于 `br-lan`，因此自动被同一套 nft 规则接管，不需要为无线单独配置。

## 7. 验证与 Portal 重新认证

从连在路由器 Wi-Fi 上的电脑或手机测试网页与 HTTPS；在路由器上回读计数器会增长：

```sh
nft list chain inet fw4 gost_lan_tcp_redirect | grep counter
nft list chain inet fw4 gost_lan_udp_tproxy | grep counter
logread -e gost | tail
```

如果上游 Portal 把会话踢下线，用**任意一台连接路由器 Wi-Fi 的设备**重新认证即可：

1. 浏览器访问纯 HTTP 地址（如 `http://neverssl.com`、`http://captive.apple.com` 或所在校园网的认证入口）；
2. 完成登录；
3. 其他设备刷新后即可上网。认证绑定的是路由器 WAN 的克隆 MAC/IP，所以只需登录一次。

## 8. 注意事项与排错

- **上游看到的是 Linux 路由器指纹，不是 Windows 电脑指纹。** MAC 是原电脑的 MAC，但 TCP/TTL/协议栈是 OpenWrt 的。它做到的是“上游只有一台设备”，不是逐比特复刻原 Windows。
- **不要同时开着两套方法。** 路由器方案生效后，关闭 Windows 上的 Clash/TUN、移动热点和 HotspotGuard（可运行仓库里的 `Restore-Network.bat` 恢复电脑网络并重启）。
- **IPv6 故意关闭。** 否则手机/浏览器会优先走 IPv6 绕过本方案的 IPv4 透明代理；确认 `dhcp.lan.ra=disabled`、`dhcp.lan.dhcpv6=disabled`，LAN 没有全局 IPv6 前缀。
- **内存。** gost 常驻约 30 MB。小内存机型（如 256 MB RAM）可能吃紧；init 脚本已设置 `GOMEMLIMIT=32MiB`、`GOGC=50` 和 procd 自动重启。若不稳定，换更大内存的路由器或只用方法一。
- **闪存。** gost 二进制较大，先确认 overlay 可用空间；sysupgrade 后需要重装 gost、`kmod-nft-tproxy` 和这些文件。
- **不转发入站。** 这是为下游设备统一出站指纹的透明代理，不提供公网入站端口映射，也不改变 UPnP/NAT 类型；主机联机对战需要入站的场景可能仍受 NAT 限制。
- 若 `gost` 日志报连接错误，先看目标是否在排除的私有网段之外，以及内核 `nft_tproxy` 是否加载成功。
