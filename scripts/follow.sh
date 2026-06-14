#!/bin/sh
# 探测机顶盒当前在播组播,302 跳到 udpxy(家庭IP动态获取)
HOMEIP=$(ip -4 -o addr show | awk '/192\.168\.100\./{print $4}' | cut -d/ -f1 | head -1)
UDPXY="http://HomeStreamingServer.local:4022/rtp"
tcpdump -ni eth0 -c 8 'net 239.0.0.0/8' >/tmp/follow_cap.txt 2>/dev/null &
TP=$!
sleep 2
kill $TP 2>/dev/null
GP=$(grep -oE '> 239\.[0-9.]+' /tmp/follow_cap.txt | sed 's/> //' | sort | uniq -c | sort -rn | head -1 | grep -oE '239\.[0-9.]+')
if [ -z "$GP" ]; then
  BODY='<html><head><meta charset="utf-8"></head><body><h2>机顶盒当前没有在播放</h2><p>请用遥控器选一个台再刷新。</p></body></html>'
  printf 'HTTP/1.1 503 Service Unavailable\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: %s\r\nConnection: close\r\n\r\n%s' "${#BODY}" "$BODY"
  exit 0
fi
GROUP=$(echo "$GP" | sed -E 's/\.([0-9]+)$/:\1/')
printf 'HTTP/1.1 302 Found\r\nLocation: %s/%s\r\nConnection: close\r\n\r\n' "$UDPXY" "$GROUP"
