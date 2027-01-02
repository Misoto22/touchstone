# Says what a machine is, how it does and what could be brought up to date. It changes nothing.
# What takes a while to find out comes after the line `so far`.
# One fact a line: the word, a tab, and its values with tabs between them.
say() { printf '%s' "$1"; shift; printf '\t%s' "$@"; printf '\n'; }
have() { command -v "$1" >/dev/null 2>&1; }
version() { "$@" 2>/dev/null | grep -oE '[0-9]+(\.[0-9]+)+' | head -1; }
tool() { [ -n "$2" ] && say tool "$1" "$2"; }
PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$PATH:/usr/sbin:/sbin"

# Or the program of the Mac app opens its window instead, where no terminal is around it.
export TAILSCALE_BE_CLI=1
tailnet() {
  for each in /Applications/Tailscale.app/Contents/MacOS/Tailscale tailscale; do
    have "$each" && { say tailnet "$("$each" ip -4 2>/dev/null | head -1)"; break; }
  done
}
say zone "$(readlink /etc/localtime | sed 's|.*/zoneinfo/||')"

if [ "$(uname)" = Darwin ]; then
  say system macOS "$(sw_vers -productVersion)" "$(sw_vers -buildVersion)"
  say model "$(sysctl -n machdep.cpu.brand_string)"
  say cores "$(sysctl -n hw.ncpu)"
  size=$(sysctl -n hw.memsize)
  free=$(vm_stat | awk -v p="$(sysctl -n hw.pagesize)" '/Pages (free|inactive|speculative|purgeable)/ {n += $NF} END {printf "%.0f", n * p}')
  say memory "$((size - free))" "$size"
  say load "$(sysctl -n vm.loadavg | awk '{print $2}')"
  say disk $(df -k /System/Volumes/Data | awk 'NR == 2 {print ($2 - $4) * 1024, $2 * 1024}' | tr ' ' '\t')
  say booted "$(sysctl -n kern.boottime | sed 's/.* sec = \([0-9]*\).*/\1/')"
  card=$(route -n get default 2>/dev/null | awk '/interface:/ {print $2}')
  kind=$(networksetup -listallhardwareports 2>/dev/null | awk -v card="$card" '/^Hardware Port/ {port = $0} $0 == "Device: " card {print (port ~ /Wi-Fi/) ? "wifi" : "cable"}')
  [ -n "$card" ] && say network "$kind" "$(ipconfig getifaddr "$card")" ""
  pmset -g batt | grep -oE '[0-9]+%' | head -1 | sed 's/%//;s/^/battery	/'
  tailnet
  say "so far"
  tool Xcode "$(xcodebuild -version 2>/dev/null | awk 'NR == 1 {print $2}')"
  softwareupdate -l 2>/dev/null | awk -F': ' '/^\* Label/ {label = $2} /Title:/ {
    split($0, a, /, |: /); v = ""; for (i in a) if (a[i] == "Version") v = a[i + 1]
    printf "update\tsystem\t%s\t\t%s\t%d\n", label, v, /restart/ }'
  have mas && mas outdated 2>/dev/null | sed -nE 's/^ *[0-9]+ +(.*[^ ]) +\(([^ ]+) -> ([^)]+)\)$/update	store	\1	\2	\3	0/p'
else
  . /etc/os-release
  say system "$NAME" "$VERSION_ID" "$(uname -r)"
  say model "$(awk -F': ' '/model name/ {print $2; exit}' /proc/cpuinfo)"
  say cores "$(nproc)"
  say memory $(free -b | awk '/^Mem/ {print $2 - $7, $2}' | tr ' ' '\t')
  say load "$(cut -d' ' -f1 /proc/loadavg)"
  say disk $(df -B1 --output=used,size / | tail -1 | awk '{print $1, $2}' | tr ' ' '\t')
  say booted "$(awk '/btime/ {print $2}' /proc/stat)"
  card=$(ip -4 route show default 2>/dev/null | sed -n 's/.* dev \([^ ]*\).*/\1/p' | head -1)
  if [ -n "$card" ]; then
    [ -d "/sys/class/net/$card/wireless" ] && kind=wifi || kind=cable
    say network "$kind" "$(ip -4 -o addr show "$card" | awk '{print $4; exit}' | cut -d/ -f1)" "$(cat "/sys/class/net/$card/speed" 2>/dev/null)"
  fi
  [ -f /var/run/reboot-required ] && say restart needed
  if have nvidia-smi; then
    nvidia-smi --query-gpu=name,utilization.gpu,memory.used,memory.total,temperature.gpu --format=csv,noheader,nounits |
      head -1 | sed 's/, /	/g;s/^/gpu	/'
  fi
  tailnet
  say "so far"
  have nvidia-smi && tool "NVIDIA driver" "$(nvidia-smi --query-gpu=driver_version --format=csv,noheader | head -1)"
  have apt && apt list --upgradable 2>/dev/null | sed -nE 's|^([^/]+)/([^ ]+) ([^ ]+) [^ ]+ \[upgradable from: ([^]]+)\]$|\1	\4	\3	\2|p' |
    awk -F'\t' '{printf "update\tapt\t%s\t%s\t%s\t%d\n", $1, $2, $3, ($4 ~ /security/) ? 2 : 0}'
fi
for each in /Applications/Tailscale.app/Contents/MacOS/Tailscale tailscale; do
  have "$each" && { tool Tailscale "$(version "$each" version)"; break; }
done
have brew && {
  HOMEBREW_NO_AUTO_UPDATE=1 brew outdated --formula --verbose 2>/dev/null | sed -nE 's/^([^ ]+) \(([^)]+)\) < ([^ ]+).*/update	brew	\1	\2	\3	0/p'
  HOMEBREW_NO_AUTO_UPDATE=1 brew outdated --cask --verbose 2>/dev/null | sed -nE 's/^([^ ]+) \(([^)]+)\) != ([^ ]+).*/update	cask	\1	\2	\3	0/p'
}
tool Python "$(version python3 --version)"
tool Node "$(version node --version)"
tool Rust "$(version rustc --version)"
tool Swift "$(version swift --version)"
tool uv "$(version uv --version)"
tool Docker "$(version docker --version)"
tool Git "$(version git --version)"
tool "Claude Code" "$(version claude --version)"
if have docker; then
  tab=$(printf '\t')
  {
    docker ps -aq 2>/dev/null | head -80 | xargs docker inspect --format "{{slice .Name 1}}$tab{{.Config.Image}}$tab{{index .Config.Labels \"org.opencontainers.image.source\"}}$tab{{index .Config.Labels \"org.opencontainers.image.revision\"}}$tab{{index .Config.Labels \"com.docker.compose.project\"}}$tab{{if .State.Health}}{{.State.Health.Status}}{{end}}$tab{{.State.StartedAt}}" 2>/dev/null
    echo ---
    docker ps -a --format "{{.Names}}$tab{{.State}}$tab{{.Status}}" 2>/dev/null | head -80
  } | awk -F'\t' '$0 == "---" {told = 1; next}
    !told {name = $1; sub(/^[^\t]*\t/, ""); about[name] = $0; next}
    {print "container\t" $0 (($1 in about) ? "\t" about[$1] : "")}'
fi
say end
