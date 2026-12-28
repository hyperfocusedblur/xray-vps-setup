#!/bin/sh
set -euo pipefail

DRY_RUN=0
XRAY_CONFIG=""
UUID_ARG=""

usage() {
  cat >&2 <<EOF
Usage: $0 [-n|--dry-run] <xray-config> [uuid]
  -n, --dry-run   Print the VLESS links without modifying the config or restarting xray.
  -h, --help      Show this help.
EOF
  exit 1
}

while [ $# -gt 0 ]; do
  case "$1" in
    -n|--dry-run) DRY_RUN=1; shift ;;
    -h|--help)    usage ;;
    --)           shift; break ;;
    -*)
      echo "Unknown option: $1" >&2
      usage
      ;;
    *)
      if [ -z "$XRAY_CONFIG" ]; then
        XRAY_CONFIG="$1"
      elif [ -z "$UUID_ARG" ]; then
        UUID_ARG="$1"
      else
        echo "Too many arguments" >&2
        usage
      fi
      shift
      ;;
  esac
done

test -n "$XRAY_CONFIG" || usage

UUID_CMD=""
[ -n "$UUID_ARG" ] && UUID_CMD="-i $UUID_ARG"

VLESS_DOMAIN="$(hostname)"
XRAY_UUID="$(docker run --rm -it ghcr.io/xtls/xray-core:latest uuid $UUID_CMD | tr -d '\r')"
if [ -n "$XRAY_UUID" ]; then
  echo 'uuid generated success' >&2
else
  echo 'uuid generation failed' >&2
  exit 1
fi

XRAY_PBK="$(sudo jq --raw-output '.inbounds[0].streamSettings.realitySettings.publicKey' "$XRAY_CONFIG")"
XRAY_XHTTP_PATH="$(sudo jq --raw-output '.inbounds[1].streamSettings.xhttpSettings.path | @uri' "$XRAY_CONFIG")"

if [ "$DRY_RUN" -eq 1 ]; then
  echo '[dry-run] skipping config edit and docker restart' >&2
else
  tmp="$(mktemp)"
  sudo jq --arg uuid "$XRAY_UUID" '
    .inbounds[0].settings.clients += [{id: $uuid, flow: "xtls-rprx-vision"}]
    | .inbounds[1].settings.clients += [{id: $uuid}]
  ' "$XRAY_CONFIG" > "$tmp" &&
  sudo install -m 600 "$tmp" "$XRAY_CONFIG" &&
  sudo docker restart xray

  rm -f "$tmp"
fi

echo "Vision: vless://$XRAY_UUID@$VLESS_DOMAIN:443?security=reality&sni=$VLESS_DOMAIN&pbk=$XRAY_PBK&fp=chrome&sid=&spx=%2F&type=tcp&flow=xtls-rprx-vision&encryption=none#ff-vless-vision"
echo "XHTTP: vless://$XRAY_UUID@$VLESS_DOMAIN:443?encryption=none&fp=chrome&host=$VLESS_DOMAIN&mode=auto&path=$XRAY_XHTTP_PATH&pbk=$XRAY_PBK&security=reality&sni=$VLESS_DOMAIN&spx=%2F&type=xhttp#ff-xhttp"
