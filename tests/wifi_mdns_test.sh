#!/usr/bin/env bash
set -euo pipefail

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
export PATH="$work:$PATH" LOG="$work/log" CONNECTION_UUID=example
sed "s|/etc/firewalld/zones|$work|;s|/usr/lib/firewalld/zones|$work|" \
  "$root/networkmanager/wifi_mdns.sh" > "$work/hook"
cat > "$work/nmcli" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  '-g connection.type,connection.zone connection show uuid example')
    printf '%s\n%s\n' "${TYPE:-802-11-wireless}" "${ZONE:-}" ;;
  '-g 802-11-wireless.mode connection show uuid example') echo "${MODE:-infrastructure}" ;;
  *) echo "$*" >> "$LOG" ;;
esac
STUB
chmod +x "$work/nmcli"
bash "$work/hook" wlo1 up
touch "$work/public-mdns.xml"
bash "$work/hook" wlo1 down
TYPE=802-3-ethernet bash "$work/hook" eth0 up
TYPE=wifi-p2p bash "$work/hook" p2p0 up
MODE=ap bash "$work/hook" wlo1 up
ZONE=work bash "$work/hook" wlo1 up
ZONE=public-mdns bash "$work/hook" wlo1 up
[[ ! -e "$LOG" ]]
bash "$work/hook" wlo1 up
ZONE=public bash "$work/hook" wlan1 up
[[ "$(grep -Fxc 'connection modify uuid example connection.zone public-mdns' "$LOG")" == 2 ]]
echo "Wi-Fi mDNS profile selection passed."
