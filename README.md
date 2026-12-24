# 单位深信服外网多设备用网冻结规避脚本

Windows 10/11 下配合 Clash Verge TUN 模式使用的一键部署脚本，用于避免用电脑开热点时被网络侧的“多设备/私接检测”判定为多设备。

## 工作原理

```
手机 / 平板 ──▶ 电脑热点 ──▶ Clash TUN 接管并重新发起 ──▶ 单位网关 ──▶ 外网
```

- 电脑开热点（Windows 移动热点 / 360免费WiFi）后，所有热点流量进入 Clash 的 TUN 虚拟网卡，由电脑重新发起连接。
- 单位网关看到的所有连接都来自电脑这一套协议栈（TTL、TCP 指纹、IPID、DNS 等统一），而不是多台不同的设备。
- 脚本负责禁用 IPv6（防止每台设备拿到独立 IPv6 地址而暴露多设备），并注册守护任务持续检查 TUN、默认路由和出口状态。

## 前置条件

- Windows 10 / 11，管理员账户
- 已安装 Clash Verge 2.x，且 TUN 模式可用
- 电脑通过有线网接入需要共享的网络
- 自己的 Clash 配置文件或订阅（不要使用他人提供的配置）

## 文件说明

| 文件 | 作用 |
|---|---|
| `Setup-HotspotGuard.bat` | 双击入口，自动请求管理员权限 |
| `Setup-HotspotGuard.ps1` | 实际安装脚本：禁用 IPv6、写入守护脚本、注册计划任务 |
| `Deploy-All.bat` | 若同目录存在 `Clash.Verge_*_x64-setup.exe`，先静默安装 Clash 再执行安装脚本 |

## 使用步骤

1. 将本仓库文件拷到目标电脑。
2. 双击 `Setup-HotspotGuard.bat`（或在已安装 Clash 后双击它）。
   - 写入注册表禁用 IPv6（`DisabledComponents = 0xFF`）
   - 立即关闭除 `Meta`、`Tailscale` 外所有网卡的 IPv6 绑定
   - 写入 `C:\ProgramData\HotspotGuard\hotspot-guard.ps1`
   - 注册计划任务 `HotspotGuard`（登录时 + 每 2 分钟运行）
   - 立即运行一次守护检查
3. 打开 Clash Verge：
   - 导入自己的配置或订阅
   - 代理模式选择**直连**（不经过第三方节点；规则模式可能把流量交给订阅节点）
   - 设置里开启 **TUN 模式**、**开机自启**、**静默启动**
4. 开热点（Windows 移动热点或 360免费WiFi），手机连上。
5. 验证：
   - `C:\ProgramData\HotspotGuard\last-run.txt` 每 2 分钟更新
   - `C:\ProgramData\HotspotGuard\guard.log` 没有新的 WARN
   - 手机访问 `https://api.ip.sb/ip` 显示的出口和电脑一致，且不是 IPv6

## 验证与排错

| 日志 | 含义 |
|---|---|
| `Meta TUN not up` | Clash 未运行或 TUN 未开启 |
| `default route is X, not Meta` | 默认路由未指向 TUN，检查 Clash 的 TUN / 系统路由 |
| `egress is IPv6 (...)` | 出口为 IPv6，检查是否选错 Clash 模式或代理节点 |
| `disabled IPv6 on ...` | 热点适配器 IPv6 被关闭 |

## 能力边界

- 能防：同一出口 IP 下因多设备协议栈指纹差异触发的检测/冻结。
- 不隐藏：访问的目标 IP、域名（SNI）、DNS 查询和流量大小仍对网络侧可见；HTTPS 正文由 TLS 保护（除非网络侧有根证书做解密）。
- 必须保持 Clash TUN 运行；Clash 退出或关闭 TUN 后，热点流量会退回裸 NAT 转发，防护失效。
- 360免费WiFi 若绕过 Windows 路由表自行做 NAT，TUN 无法接管，建议改用 Windows 自带的“移动热点”。
- 本仓库不包含任何代理节点、订阅、账号或第三方隧道配置。

## 卸载

管理员 PowerShell：

```powershell
schtasks /Delete /TN HotspotGuard /F
Remove-Item C:\ProgramData\HotspotGuard -Recurse -Force
# 可选：恢复 IPv6（重启后生效）
Remove-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters" -Name DisabledComponents
```

## 许可

MIT
