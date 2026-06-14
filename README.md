# 北京联通 IPTV 旁路观看方案（甩开机顶盒，多设备直播）

> 用一台树莓派（OpenWrt/iStoreOS）把北京联通 IPTV 的组播流转成 HTTP 单播，
> 让家里的 Mac / 电视盒子(TVBox) / 手机 都能独立观看任意频道，无需各自接机顶盒。

---

## 目录

- [一、最终效果](#一最终效果)
- [二、环境与拓扑](#二环境与拓扑)
- [三、核心原理](#三核心原理)
- [四、完整复现步骤](#四完整复现步骤)
- [五、频道清单](#五频道清单)
- [六、使用方法](#六使用方法)
- [七、开机自启与持久化](#七开机自启与持久化)
- [八、踩坑记录（重要）](#八踩坑记录重要)
- [九、维护与排错](#九维护与排错)
- [十、安全与免责声明](#十安全与免责声明)

---

## 一、最终效果

- **130 个频道**可用（央视高清全套、4K、地方卫视、北京台、影视剧场、CGTN 多语言、教育台等）。
- Mac 用 **VLC** 打开播放列表即可；电视盒子用 **TVBox** 填一个 HTTP 地址即可。
- 各设备**互不影响**，可同时看不同频道。
- 机顶盒只需**通电保持在播放状态**，当作"授权/许可证"，无需接电视。
- 使用固定域名 `HomeStreamingServer.local`，树莓派 IP 变化或重启都不受影响（mDNS）。

---

## 二、环境与拓扑

| 角色 | 说明 |
|------|------|
| 光猫 | 烽火 SG659HZ，北京联通定制；IPTV 为**路由+NAT 模式**，连接名 `3_IPTV_R_VID_3964`（IPTV VLAN = **3964**） |
| 机顶盒 | 安卓机顶盒，MAC 形如 `AA:BB:CC:DD:EE:FF`（替换成你自己的）；负责认证、维持组播会话 |
| 树莓派 | Raspberry Pi 4 + iStoreOS 24.10；`eth0` 接 IPTV 侧(192.168.1.x)，家庭网侧(192.168.100.x)接主路由 |
| 傻瓜交换机 | **不带 IGMP Snooping 的普通交换机**（关键），把组播泛洪给所有口 |
| 家庭主路由 | 192.168.100.1，正常上网用 |

### 接线拓扑

```
                 光猫 IPTV 口 (LAN, VID3964 路由+NAT)
                        |
                 [傻瓜交换机]   <- 不做 IGMP snooping，会把组播泛洪给所有口
                 ┌──────┼───────┐
              机顶盒   树莓派eth0   (其它)
            (开机/在播) (收组播)
                        |
                 树莓派 (udpxy 组播->HTTP)
                        |  家庭网侧 192.168.100.x
                 ┌──────┼───────┐
                Mac    TVBox    手机   <- 通过 HTTP 看任意台
```

---

## 三、核心原理

1. **北京联通 IPTV 走组播（RTP over UDP）**，频道地址形如 `rtp://239.3.1.x:port`，每个直播频道一个组播组。
2. 光猫是**路由+NAT 模式**：它在内部终结 IPTV VLAN(3964)、做 IGMP 代理，把组播转发到 LAN 侧。
3. **关键限制**：上游 BNG 只在**已认证的机顶盒会话存在且活跃**时，才向这条线下发组播。
   - 机顶盒**离线/待机** → 整条线没有任何组播。
   - 机顶盒**在线播放** → 不仅它在看的台在流，树莓派**主动 join 的其它台也能拿到**（实测可同时多路）。
4. 因此方案是：**让机顶盒保持开机在播**（维持会话），树莓派用 `udpxy` 主动 join 任意频道并转成 HTTP 单播分发给所有设备。
5. **傻瓜交换机**保证机顶盒的组播能泛洪到树莓派的网口（普通非网管交换机不做 IGMP snooping）。

> 注：彻底不要机顶盒（纯软件冒充）需要逆向联通中间件鉴权，难度极高且联通封了多拨，故本方案保留机顶盒作"许可证"。

---

## 四、完整复现步骤

### 4.1 硬件接线

1. 准备一个**普通傻瓜交换机**（千万别用带 IGMP Snooping 的网管交换机）。
2. 光猫 IPTV 口 → 交换机；机顶盒 → 交换机；树莓派 `eth0` → 交换机。
3. 机顶盒开机，随便停在一个台（保持在播放状态，**关闭机顶盒的自动休眠/息屏**）。

### 4.2 树莓派(OpenWrt/iStoreOS)上安装 udpxy

```sh
# 临时让 Pi 能上网装包（如默认路由在 IPTV 侧无法上网，临时切到家庭网网关）
ip route replace default via 192.168.100.1 dev <家庭网接口>
opkg update && opkg install udpxy socat
# 装完按需还原默认路由
```

### 4.3 配置 udpxy（组播口绑 eth0，监听所有接口）

```sh
uci set udpxy.@udpxy[0].disabled='0'
uci set udpxy.@udpxy[0].bind='0.0.0.0'
uci set udpxy.@udpxy[0].source='eth0'     # 组播来源接口 = IPTV 侧
uci set udpxy.@udpxy[0].port='4022'
uci set udpxy.@udpxy[0].max_clients='50'  # 多设备/批量验证必须调大
uci commit udpxy
/etc/init.d/udpxy enable
/etc/init.d/udpxy restart
# 进程: /usr/bin/udpxy -T -S -a 0.0.0.0 -p 4022 -m eth0 -c 50
```

播放地址格式：`http://<树莓派>:4022/rtp/<组播地址>:<端口>`
例如 CCTV5 高清：`http://<树莓派>:4022/rtp/239.3.1.173:8001`

### 4.4 防火墙放行（家庭网侧若在 wan 区）

```sh
for port in 4022 8899 8088 5353; do
  uci add firewall rule
  uci set firewall.@rule[-1].name="allow-$port"
  uci set firewall.@rule[-1].src='wan'
  uci set firewall.@rule[-1].proto='tcp'   # 5353 用 udp
  uci set firewall.@rule[-1].dest_port="$port"
  uci set firewall.@rule[-1].target='ACCEPT'
done
uci commit firewall && /etc/init.d/firewall reload
```

### 4.5 固定域名（mDNS，免受 IP 变化影响）

```sh
uci set system.@system[0].hostname='HomeStreamingServer'
uci commit system && /etc/init.d/system reload
/etc/init.d/umdns restart
# 之后所有设备用 http://HomeStreamingServer.local:4022/... 访问
# 注意：放行 udp 5353，否则家庭网侧解析不到 .local
```

### 4.6 "跟随机顶盒"单一地址（可选）

见 `scripts/follow.sh`：探测机顶盒当前在播的组播，302 跳转到对应 udpxy 地址。
用 socat 暴露成一个固定入口：

```sh
socat TCP4-LISTEN:8899,reuseaddr,fork EXEC:/root/follow.sh &
# 访问 http://HomeStreamingServer.local:8899/ 永远播放机顶盒当前频道
```

### 4.7 托管 m3u 给 TVBox

```sh
mkdir -p /root/www
# 把 playlists/iptv-ip.m3u 传到 /root/www/iptv.m3u
uhttpd -h /root/www -p 0.0.0.0:8088 &
# TVBox 填: http://<树莓派IP>:8088/iptv.m3u
```

---

## 五、频道清单

- `playlists/iptv-ip.m3u` —— **IP 版**（频道地址用 IP），给 **TVBox / 不支持 mDNS 的设备**。
- `playlists/iptv-hostname.m3u` —— **域名版**（用 `HomeStreamingServer.local`），给 **VLC / 支持 mDNS 的设备**，IP 变化不受影响。

> ⚠️ **使用前请替换占位符**：`iptv-ip.m3u` 里的 `YOUR_PI_IP` 需改成你自己树莓派在家庭网的实际 IP（例如 `192.168.100.50`）；`iptv-hostname.m3u` 里的 `HomeStreamingServer.local` 需与你设置的主机名一致。组播地址 `239.3.1.x:port` 视运营商/地区可能不同，失效时用 `scripts/probe-channels.sh` 重新验证。

清单已分组（VLC 左侧分组栏）：

| 分组 | 数量 | 内容 |
|------|------|------|
| 央视/4K | 28 | CCTV1-17 高清、CCTV-4K、4K超清、爱上4K、CCTV4 欧洲/美洲、CGTN 多语言、CETV 教育台 |
| 地方卫视 | 34 | 各省卫视高清 |
| 北京 | 10 | BRTV 北京卫视/新闻/影视/文艺/财经/生活/科教/体育/卡酷/国际 |
| 影视剧场 | 13 | 淘电影、经典电影、各类剧场/影院 |
| 体育休闲 | 5 | 睛彩系列、快乐垂钓等 |
| 专题其它 | 16 | CGTN 外语、少儿动画、教育/文化专题等 |

> 清单已带 EPG：`x-tvg-url="http://epg.51zmt.top:8000/e.xml.gz"`，支持的播放器会显示节目单。
> 组播地址会随运营商调整，若某台失效用 `scripts/probe-channels.sh` 重新验证。

---

## 六、使用方法

### Mac (VLC / IINA)

文件 → 打开 → `iptv-hostname.m3u`，左侧分组浏览，点台即播。

### 电视盒子 (TVBox)

在 TVBox 的「直播源 / 直播接口配置」里填：

```
http://<树莓派IP>:8088/iptv.m3u
```

### 任意播放器直连单个频道

```
http://HomeStreamingServer.local:4022/rtp/239.3.1.173:8001   # CCTV5高清
```

**前提：机顶盒保持开机在播放状态。** 切台后若黑屏/转圈,等 1-2 秒(udpxy 冷启动 join 需要时间)。

---

## 七、开机自启与持久化

`/etc/rc.local`（在 `exit 0` 之前）：

```sh
/etc/init.d/udpxy start
/usr/bin/socat TCP4-LISTEN:8899,reuseaddr,fork EXEC:/root/follow.sh &
uhttpd -h /root/www -p 0.0.0.0:8088 &
```

- udpxy：init 自启 + rc.local 兜底
- 防火墙规则、主机名：已 `uci commit`，重启保留
- **强烈建议**给树莓派家庭网侧设**固定 IP**（路由器 DHCP 绑定 MAC，或静态 IP），否则 TVBox 的 IP 地址会失效。

---

## 八、踩坑记录（重要）

1. **机顶盒必须在线且在播放**：待机/息屏会导致整条线组播停止，所有设备黑屏。关闭机顶盒自动休眠。
2. **必须用傻瓜交换机**：网管交换机的 IGMP Snooping 会把组播限制在机顶盒端口，树莓派收不到。
3. **udpxy 冷启动有延迟**：验证频道时 `curl --max-time` 要给到 ≥3 秒，2 秒会误判为不可用。
4. **udpxy `max_clients` 要调大**：默认 3，多设备或批量探测会被顶住，调到 50。
5. **socat 探测组播要用 `UDP4-RECV` 而非 `UDP4-RECVFROM`**：后者只收一个包就退出。
6. **并行探测同端口要 `bind=<组播地址>`**：否则绑定 0.0.0.0:port 的多个 socket 会**串台**（一个真频道的流被所有同端口 socket 收到，造成大量假阳性）。
7. **临时文件名要带大括号** `${grp}_${p}`：写成 `$grp_$p` 会被解析成未定义变量，导致同端口频道共用文件、并行覆盖、误杀（本项目曾因此漏掉 CCTV5）。
8. **busybox 限制**：`sleep` 不支持小数；`seq`/`timeout`/`base64`/`pkill` 可能缺失，用 `kill $!`、整数 sleep 等替代。
9. **macOS mDNS 负缓存**：改主机名后 `.local` 暂时解析不到，重启设备或 `sudo dscacheutil -flushcache; sudo killall -HUP mDNSResponder` 刷新。
10. **TVBox/安卓盒子多不支持 .local**：给它们用 IP 版 m3u。
11. **双默认路由**：Pi/Mac 接 IPTV 口后会多一条默认路由抢走上网流量，按需 `route delete default <IPTV网关>` 或调低优先级。
12. **真正"甩开机顶盒"不可行**：联通锁定机顶盒会话、封多拨，桥接也拿不到独立组播，故保留机顶盒作许可证。

---

## 九、维护与排错

```sh
# 看当前有哪些组播在流（确认机顶盒在线）
tcpdump -ni eth0 'net 239.0.0.0/8' -c 20

# 重新验证整份清单（机顶盒需在播）
sh scripts/probe-channels.sh        # 读 /root/refaddr.txt，输出能播的到 /tmp/refscan.txt

# 扫描发现新频道（8001/8000 端口）
sh scripts/scan-multicast.sh        # 结果在 /tmp/scan_results.txt

# 某台不行：直接测
curl -s --max-time 4 "http://HomeStreamingServer.local:4022/rtp/239.3.1.x:port" -o /tmp/t.ts; ls -l /tmp/t.ts
```

---

## 十、安全与免责声明

- 本文档仅记录**家庭内、个人合法 IPTV 订阅**的技术折腾，供学习交流。
- **不要把任何密码/密钥提交到公开仓库**：SSH 密码、光猫账号密码等请自行妥善保管。
- 机顶盒 MAC、设备 MAC 等属于个人信息，公开前请酌情打码。
- 组播地址、频道编排随运营商调整，本清单为某一时刻的实测结果，仅供参考。

---

*记录于 2026-06-14。整套方案由人机协作完成：定位原理、抓包验证、脚本编写、清单生成与校验。*
