# Says how busy a machine is this moment, in about two seconds. It changes nothing.
# One fact a line: the word, a tab, and its values with tabs between them.
say() { printf '%s' "$1"; shift; printf '\t%s' "$@"; printf '\n'; }
PATH="/opt/homebrew/bin:/usr/local/bin:$PATH:/usr/sbin:/sbin"

if [ "$(uname)" = Darwin ]; then
  traffic() { netstat -ibn | awk '$3 ~ /^<Link/ && $1 !~ /^(lo|utun|bridge|awdl|llw|ap|gif|stf|anpi)/ && NF >= 11 {r += $7; s += $10} END {printf "%.0f\t%.0f\n", r, s}'; }
  before=$(traffic)
  top -l 2 -s 1 -n 0 | awk '/^CPU usage/ {idle = $7} END {sub("%", "", idle); printf "processor\t%.3f\n", 1 - idle / 100}'
  after=$(traffic)
  size=$(sysctl -n hw.memsize)
  free=$(vm_stat | awk -v p="$(sysctl -n hw.pagesize)" '/Pages (free|inactive|speculative|purgeable)/ {n += $NF} END {printf "%.0f", n * p}')
  say memory "$((size - free))" "$size"
  sysctl -n vm.swapusage | awk '{sub("M", "", $6); printf "swap\t%.0f\n", $6 * 1048576}'
  say disk $(df -k /System/Volumes/Data | awk 'NR == 2 {print ($2 - $4) * 1024, $2 * 1024}' | tr ' ' '\t')
  # Plugged in and not charging is how macOS keeps a battery below the limit that its owner set.
  pmset -g batt | awk 'match($0, /[0-9]+%/) {
    share = substr($0, RSTART, RLENGTH - 1)
    print "battery\t" share "\t" (/discharging/ ? "used" : /not charging/ ? "held" : /charged/ ? "full" : /charging|finishing/ ? "charging" : ""); exit }'
  ps -Aceo pcpu=,rss=,comm= -r | head -8 | awk '{c = $1; m = $2; $1 = $2 = ""; sub(/^ +/, ""); printf "process\t%s\t%s\t%.0f\n", $0, c, m * 1024}'
else
  traffic() { awk -F'[: ]+' 'NR > 2 && $2 !~ /^(lo|docker|br-|veth|tailscale)/ {r += $3; s += $11} END {printf "%.0f\t%.0f\n", r, s}' /proc/net/dev; }
  ticks() { awk '/^cpu / {t = 0; for (i = 2; i <= 9; i++) t += $i; print $5 + $6, t}' /proc/stat; }
  before=$(traffic); first=$(ticks); sleep 1; after=$(traffic)
  echo "$first $(ticks)" | awk '{printf "processor\t%.3f\n", ($4 > $2) ? 1 - ($3 - $1) / ($4 - $2) : 0}'
  say memory $(free -b | awk '/^Mem/ {print $2 - $7, $2}' | tr ' ' '\t')
  say swap "$(free -b | awk '/^Swap/ {print $3}')"
  say disk $(df -B1 --output=used,size / | tail -1 | awk '{print $1, $2}' | tr ' ' '\t')
  command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi --query-gpu=utilization.gpu,temperature.gpu,power.draw --format=csv,noheader,nounits | head -1 | sed 's/, /	/g;s/^/graphics	/'
  for each in /sys/class/hwmon/hwmon*; do
    case "$(cat "$each/name" 2>/dev/null)" in
      coretemp | k10temp | zenpower) say celsius "$(awk '{print $1 / 1000}' "$each/temp1_input")"; break ;;
    esac
  done
  ps -eo pcpu=,rss=,comm= --sort=-pcpu | head -8 | awk '{c = $1; m = $2; $1 = $2 = ""; sub(/^ +/, ""); printf "process\t%s\t%s\t%.0f\n", $0, c, m * 1024}'
fi
printf '%s\n%s\n' "$before" "$after" | awk -F'\t' 'NR == 1 {r = $1; s = $2} NR == 2 {printf "traffic\t%.0f\t%.0f\n", ($1 > r) ? $1 - r : 0, ($2 > s) ? $2 - s : 0}'
say end
