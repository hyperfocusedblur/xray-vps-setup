#!/bin/sh
set -eu

log() { printf '[%s]: %s\n' "${0##*/}" "$*" >&2; }
die() { log "$*" >&2; exit 1; }

usage() {
  cat >&2 <<EOF
Usage: $0 [-n|--dry-run] <INBOUND_CONFIG_PATH> <NUM_CLIENTS> [client uuid seed (deterministic)]
  -n, --dry-run   Print the VLESS links without modifying the config or restarting xray.
  -h, --help      Show this help.
EOF
	exit "${1:-2}"
}

parse_args() {
		# Enhandec getopt (GNU/BusyBox) with long options returns 4
		if getopt -T >/dev/null 2>&1; [ $? = 4 ];then
			opts=$(getopt -o nh -l dry-run,help -n "${0##*/}" -- "$@") || usage $?
    	eval set -- "$opts"
		else
			# BSD compat
			opts=$(getopt nh $*) || usage $?
			set -- $opts
		fi

    while [ $# -gt 0 ]; do
        case $1 in
            -n|--dry-run) DRY_RUN=y ;;
            -h|--help)    usage 0;;
            --)           shift; break ;;
        esac
        shift
    done

    INBOUND_CONFIG_PATH="${1:-}"
    NUM_CLIENTS="${2:-1}"
    UUID_ARG="${3:-}"

    [ -n "$INBOUND_CONFIG_PATH" ] || usage

    case $NUM_CLIENTS in
        ''|*[!0-9]*) die "NUM_CLIENTS must be a positive integer, got: $NUM_CLIENTS" ;;
    esac

    if [ "$NUM_CLIENTS" -gt 1 ] && [ -n "$UUID_ARG" ]; then
        die "UUID seed is only supported for a single client — omit it or set NUM_CLIENTS=1"
    fi
}

gen_client_uuid() {
  _n=${1:-1} _t=${_tmp:-$(mktemp)}
  trap '[ "$_own" = 1 ] && rm -f "$_t"' EXIT
  [ -n "${_tmp:-}" ] || _own=1

	while [ "$_n" -gt 0 ]; do
	    _u=$("$XRAY_BIN" uuid $UUID_CMD | tr -d '\r') || die 'uuid failed'
	    [ -n "$_u" ] || die 'uuid empty'

	    XRAY_UUID="${XRAY_UUID:+$XRAY_UUID }$_u"

	    if [ "$DRY_RUN" = n ]; then
        jq --arg u "$_u" '
            .inbounds[0].settings.clients += [{id:$u, flow:"xtls-rprx-vision"}]
            | .inbounds[1].settings.clients += [{id:$u}]
        ' "$INBOUND_CONFIG_PATH" > "$_t" ||
            die "jq failed for $_u"

        install -m 600 "$_t" "$INBOUND_CONFIG_PATH" ||
            die "install failed for $_u"
	    fi

	    _n=$((_n - 1))
	done
}

print_vless_urls() {
    echo
    echo "VLESS XTLS Vision:"
    for _u in $XRAY_UUID; do
        echo " vless://$_u@$VLESS_DOMAIN:443?security=reality&sni=$VLESS_DOMAIN&pbk=$XRAY_PBK&fp=chrome&sid=&spx=%2F&type=tcp&flow=xtls-rprx-vision&encryption=none#vless-vision"
    done
    echo
    echo "VLESS XHTTP:"
    for _u in $XRAY_UUID; do
        echo " vless://$_u@$VLESS_DOMAIN:443?encryption=none&fp=chrome&host=$VLESS_DOMAIN&mode=auto&path=$XRAY_XHTTP_PATH&pbk=$XRAY_PBK&security=reality&sni=$VLESS_DOMAIN&spx=%2F&type=xhttp#vless-xhttp"
    done
    echo
}

information(){
	if [ $DRY_RUN = n ]; then
		echo "To apply changes - restart Xray core."
		if [ $DOCKER = n ];then
			echo "# you can run this if you are on Alpine"
			echo "$ rc-service xray restart " 
		fi
	else
		echo "Warning - dry-run: Xray config unchanged"
	fi
}

DRY_RUN=n
parse_args "$@"

DOCKER=n
XRAY_BIN=$(command -v xray || true)
if [ ! -x "$XRAY_BIN" ]; then 
	c=$(command -v podman || command -v docker || { echo "xray not found."; exit 1; })
	DOCKER=y
	XRAY_BIN="$c run --rm -it ghcr.io/xtls/xray-core:latest"
fi

VLESS_DOMAIN=${VLESS_DOMAIN:-$(hostname)}
XRAY_PBK=${XRAY_PBK:-$(jq -r '.inbounds[0].streamSettings.realitySettings.publicKey' "$INBOUND_CONFIG_PATH")}
XRAY_XHTTP_PATH=${XRAY_XHTTP_PATH:-$(jq -r '.inbounds[1].streamSettings.xhttpSettings.path|@uri' "$INBOUND_CONFIG_PATH")}

UUID_CMD=""
[ -n "$UUID_ARG" ] && UUID_CMD="-i $UUID_ARG"

gen_client_uuid $NUM_CLIENTS
print_vless_urls
information