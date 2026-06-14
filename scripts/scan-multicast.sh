#!/bin/sh
# 扫描 239.3.1.1-254 的 8001/8000,找所有在播组播流 (UDP4-RECV, 并行)
OUT=/tmp/scan_results.txt
: > "$OUT"
IP=$(ip -4 -o addr show eth0 | awk '{print $4}' | cut -d/ -f1)
echo "# iface IP=$IP start=$(date +%s)" >> "$OUT"

probe() {
  grp=$1; p=$2; f=/tmp/sc_${grp}_${p}.bin
  socat -u UDP4-RECV:$p,ip-add-membership=$grp:$IP,reuseaddr,bind=$grp OPEN:$f,creat,trunc >/dev/null 2>&1 &
  SC=$!
  sleep 2
  kill $SC 2>/dev/null
  sz=$(ls -l "$f" 2>/dev/null | awk '{print $5}')
  [ -n "$sz" ] && [ "$sz" -gt 30000 ] && echo "$grp:$p $sz" >> "$OUT"
  rm -f "$f"
}

n=0
for x in $(seq 1 254); do
  for p in 8001 8000; do
    probe 239.3.1.$x $p &
    n=$((n+1))
    [ $((n % 5)) -eq 0 ] && wait
  done
done
wait
echo "DONE $(date +%s)" >> "$OUT"
