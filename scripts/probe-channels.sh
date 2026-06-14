#!/bin/sh
# 验证 /root/refaddr.txt 里的 group:port,输出能播的到 /tmp/refscan.txt
OUT=/tmp/refscan.txt
: > "$OUT"
IP=$(ip -4 -o addr show eth0 | awk '{print $4}' | cut -d/ -f1)
probe() {
  gp=$1; grp=${gp%:*}; p=${gp#*:}; f=/tmp/rs_${grp}_${p}.bin
  socat -u UDP4-RECV:$p,ip-add-membership=$grp:$IP,reuseaddr,bind=$grp OPEN:$f,creat,trunc >/dev/null 2>&1 &
  SC=$!; sleep 2; kill $SC 2>/dev/null
  sz=$(ls -l "$f" 2>/dev/null | awk '{print $5}')
  [ -n "$sz" ] && [ "$sz" -gt 60000 ] && echo "$gp" >> "$OUT"
  rm -f "$f"
}
n=0
while read gp; do
  [ -z "$gp" ] && continue
  probe "$gp" &
  n=$((n+1))
  [ $((n % 6)) -eq 0 ] && wait
done < /root/refaddr.txt
wait
echo DONE >> "$OUT"
