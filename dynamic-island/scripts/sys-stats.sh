#!/usr/bin/env bash
# One JSON line: cpu, ram, disk, optional watts. Never fails hard.
cpu="0.0"
ram_used="0"
ram_total="0"
ram_pct="0"
disk_pct="0"
disk_label="—"
watts="-1"

# CPU (short sample)
if [ -r /proc/stat ]; then
  read -r _ u1 n1 s1 i1 _ < /proc/stat || true
  sleep 0.12
  read -r _ u2 n2 s2 i2 _ < /proc/stat || true
  du=$(( (u2 - u1) + (s2 - s1) ))
  dt=$(( (u2 - u1) + (n2 - n1) + (s2 - s1) + (i2 - i1) ))
  if [ "${dt:-0}" -gt 0 ] 2>/dev/null; then
    cpu=$(awk -v du="$du" -v dt="$dt" 'BEGIN { printf "%.1f", 100.0 * du / dt }')
  fi
fi

# RAM
if [ -r /proc/meminfo ]; then
  mem=$(awk '
    /MemTotal:/ { t=$2 }
    /MemAvailable:/ { a=$2 }
    END {
      if (t+0 > 0) {
        printf "%.2f %.2f %.1f", (t-a)/1024/1024, t/1024/1024, 100*(t-a)/t
      } else print "0 0 0"
    }' /proc/meminfo)
  read -r ram_used ram_total ram_pct <<< "$mem" || true
fi

# Disk /
if disk_line=$(df -kP / 2>/dev/null | awk 'NR==2{print}'); then
  :
elif disk_line=$(df -k / 2>/dev/null | awk 'NR==2{print}'); then
  :
else
  disk_line=""
fi
if [ -n "$disk_line" ]; then
  disk_pct=$(awk '{gsub(/%/,"",$5); print $5+0}' <<< "$disk_line")
  disk_used_k=$(awk '{print $3+0}' <<< "$disk_line")
  disk_total_k=$(awk '{print $2+0}' <<< "$disk_line")
  disk_used=$(awk -v k="$disk_used_k" 'BEGIN{printf "%.0f", k/1024/1024}')
  disk_total=$(awk -v k="$disk_total_k" 'BEGIN{printf "%.0f", k/1024/1024}')
  if [ "${disk_total:-0}" != "0" ]; then
    disk_label="${disk_used}G/${disk_total}G"
  fi
fi
[ -z "$disk_pct" ] && disk_pct=0

# Power (optional)
for f in /sys/class/power_supply/*/power_now; do
  [ -r "$f" ] || continue
  v=$(cat "$f" 2>/dev/null || echo 0)
  if [ "${v:-0}" -gt 0 ] 2>/dev/null; then
    watts=$(awk -v v="$v" 'BEGIN{printf "%.1f", v/1000000}')
    break
  fi
done

printf '{"cpu":%s,"ram_used":%s,"ram_total":%s,"ram_pct":%s,"disk_pct":%s,"disk_label":"%s","watts":%s}\n' \
  "${cpu:-0}" "${ram_used:-0}" "${ram_total:-0}" "${ram_pct:-0}" "${disk_pct:-0}" "${disk_label:-—}" "${watts:--1}"
