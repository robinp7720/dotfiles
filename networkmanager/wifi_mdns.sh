#!/usr/bin/env bash
# NetworkManager dispatcher hook. Use the existing public-mdns zone on ordinary
# Wi-Fi clients, preserving explicitly selected custom zones and Wi-Fi Direct.
set -euo pipefail

[[ "${2:-}" == up && -n "${CONNECTION_UUID:-}" ]] || exit 0
[[ -f /etc/firewalld/zones/public-mdns.xml || -f /usr/lib/firewalld/zones/public-mdns.xml ]] || exit 0

profile="$(nmcli -g connection.type,connection.zone connection show uuid "$CONNECTION_UUID")"
case "$profile" in
  802-11-wireless|$'802-11-wireless\npublic') ;;
  *) exit 0 ;;
esac
mode="$(nmcli -g 802-11-wireless.mode connection show uuid "$CONNECTION_UUID")"
[[ -z "$mode" || "$mode" == infrastructure ]] || exit 0
nmcli connection modify uuid "$CONNECTION_UUID" connection.zone public-mdns
