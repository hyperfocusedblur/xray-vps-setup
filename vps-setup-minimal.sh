#!/usr/bin/env ash
# shellcheck shell=dash
## Minimal Alpine Xray server configuration 
## Configures Xray Core VLESS-Reality+[XHTTP/Vision] inbounds
## with Angie as reverse-proxy (Self-steal) and optional WARP-WG outbound for RU websites

set -eu
set -o pipefail

GIT_BRANCH='alpine'
GIT_REPO='hyperfocusedblur/xray-vps-setup'
TEST_MODE='n'
WRKDIR='/opt/xray-vps-setup-minimal' 

HTML="${1:+$(realpath -- "$1")}" # user provided file can be used in Angie as index.html
VLESS_DOMAIN=
XRAY_CONFDIR=
XRAY_PBK=
XRAY_PIK=
XRAY_UUID=
XRAY_XHTTP_PATH=

USE_WARP='y'
WARP_WG_PBK=
WARP_WG_PIK=

log() { printf '[%s]: %s\n' "${0##*/}" "$*" >&2; }
die() { log "$*" >&2; exit 1; }

mkdir $WRKDIR || { echo "Making backup..."; mv -v $WRKDIR $WRKDIR.bak; }
install_prereq(){
	apk add --no-cache \
		wireguard-tools \
		cmd:idn \
		cmd:dig \
		cmd:ed \
		cmd:openssl \
		curl \
		ca-certificates \
	|| die "installing prerequisites failed"
}

install_warp(){
	# TODO: implement other architectures
		  case "$(uname -m)" in
		  'amd64' | 'x86_64')
		      ARCH='amd64'
		      ;;
		  *)
		   		echo "warp installation not implemented for your architecture yet. continuing without it"
		   		return 1
		   		;;
		  esac
	wcurl -O ./wgcf "https://github.com/ViRb3/wgcf/releases/download/v2.3.1/wgcf_2.3.1_linux_$ARCH" || { echo "failed to download warp utility"; return 1; }
	chmod +x wgcf
	{ ./wgcf register && ./wgcf generate; } \
	 || { echo "unable to configure WARP account. continuing without WARP..."; return 1; }

	WARP_WG_PIK=$(awk -F"'" '/^private_key[[:space:]]*=/ {print $2; exit}' "$WGCF_PROFILE") \
	 || { echo "wgcf-profile.toml not found"; return 1; }

	 return 0
}

ask_configure_warp() {
	test -d "$WRKDIR" && cd $WRKDIR

  echo 'Setup WARP-WG outbound in Xray for RU domains? (y/n)'
  read -r prompt_response
  case "$prompt_response" in
      y|Y) ;;
      *)
          echo 'Proceeding without WARP...'
          USE_WARP='n'
          return
          ;;
  esac

	WGCF_PROFILE="$WRKDIR"/wgcf-profile.toml
	
	if [ -r "$WGCF_PROFILE" ]; then
	    WARP_WG_PIK=$(awk -F"'" '/^private_key[[:space:]]*=/ {print $2; exit}' "$WGCF_PROFILE")
	    if [ -n "$WARP_WG_PIK" ]; then
	        printf '%s\n' "Found existing profile at $WGCF_PROFILE"
	        printf '%s\n' 'Do you want to use it? (y/n)'
	        read -r prompt_response
	        case "$prompt_response" in
	            y|Y)
	                printf '%s\n' "Using existing WARP account: $WGCF_PROFILE"
	                ;;
	            *) ;;
	        esac
	    else
	        printf '%s\n' "Found $WGCF_PROFILE but could not parse private_key — ignoring it."
	    fi
	fi
	
	# Only do a fresh install when we don't already have a usable key
	if [ -z "$WARP_WG_PIK" ]; then
		if ! install_warp; then
			USE_WARP='n'
			return
		fi
	fi

	test -n "$WARP_WG_PIK"
	WARP_WG_IPV4="172.16.0.2/32"
	WARP_WG_PBK="$(printf '%s\n' "$WARP_WG_PIK" | wg pubkey)" \
	 || { echo "wg pubkey failed (is wireguard-tools installed?)"; USE_WARP='n'; return; }

	export WARP_WG_IPV4
	export WARP_WG_PIK
	export WARP_WG_PBK
	USE_WARP='y'
}

check_domain_record() {
  # Read domain input
  printf '%s\n' 'Enter your domain:'
  read -r input_domain

  VLESS_DOMAIN=$(printf '%s' "$input_domain" | idn)

  SERVER_IPS=$(hostname -I)

  RESOLVED_IP=$(dig +short "$VLESS_DOMAIN" | tail -n1)

  if [ -z "$RESOLVED_IP" ]; then
    printf '%s\n' 'Are you sure? That domain has no DNS record.[y/N]'
    read -r prompt_response
    case "$prompt_response" in
    	y|Y) echo 'Ok, proceeding...' ;;
      *) 	 die "Exiting.." ;;
    esac
  else
    match_found=false
    for server_ip in $SERVER_IPS; do
      if [ "$RESOLVED_IP" = "$server_ip" ]; then
        match_found=true
        break
      fi
    done

    if [ "$match_found" = true ]; then
      printf '✓ DNS record points to this server (%s)\n' "$RESOLVED_IP"
    else
      printf '%s\n' 'Warning: DNS record exists but points to different IP'
      printf '  Domain resolves to: %s\n' "$RESOLVED_IP"
      printf '  This server'\''s IPs: %s\n' "$SERVER_IPS"
      printf '%s\n' 'Continue in test mode? [y/N]'
      read -r prompt_response
      case "$prompt_response" in
      	y|Y) 
      		 printf '%s\n' 'Warning: you will have to re-configure Xray and Angie by yourself later'
      		 TEST_MODE='y' ;;
        *) die 'Exiting...';;
      esac
    fi
  fi

  export VLESS_DOMAIN
}

install_angie() {
	test -n "$VLESS_DOMAIN" || die "no vless domain for frontpage found"

  { # add official Angie repo
		curl -fsSL -o /etc/apk/keys/angie-signing.rsa \
		            https://angie.software/keys/angie-signing.rsa && \
		echo "https://download.angie.software/angie/alpine/v$(grep -E -o \
		       '[0-9]+\.[0-9]+' /etc/alpine-release)/main" \
		       | tee -a /etc/apk/repositories > /dev/null && \
		apk update && apk add angie
	} || die "failed to install angie"

	for f in /etc/angie/http.d/*; do
		mv -v "$f" "$f.bak"
	done

	for f in 10-default.conf 20-vless.conf; do
		curl -fsSL "https://raw.githubusercontent.com/$GIT_REPO/refs/heads/$GIT_BRANCH/templates/angie/$f" | envsubst > "/etc/angie/http.d/$f" 
	done

	if [ "$TEST_MODE" = y ]; then
	ed -s file <<'EOF'
/^##\*\*/,/^##\*\*/s/^\([^#]\)/#\1/
w
EOF
	fi

	mkdir -p /var/www/html
	if [ -f "$HTML" ] && [ -r "$HTML" ];then
		cp -v "$HTML" /var/www/html/index.html
	else 
		curl -fsSL "https://raw.githubusercontent.com/$GIT_REPO/refs/heads/$GIT_BRANCH/templates/front" > /var/www/html/index.html 
	fi
}

install_xray(){
  test -d "$WRKDIR"
	cd "$WRKDIR"
	curl -OL https://github.com/XTLS/Xray-install/raw/f93961e31f713f507a0b7d1fa46714a624b3e081/alpinelinux/install-release.sh || die "xray-install download failed"

	sh install-release.sh --logrotate
	sh install-release.sh update-geodata

#  XRAY_ASSETS_DIR=$WRKDIR/assets
#
#  mkdir -p $XRAY_ASSETS_DIR && cd $XRAY_ASSETS_DIR
#	curl -OL https://raw.githubusercontent.com/runetfreedom/russia-blocked-geoip/release/geoip.dat || echo "geoip download failed"
#
#	curl -OL https://raw.githubusercontent.com/runetfreedom/russia-blocked-geosite/release/geosite.dat || echo "geosite download failed"
}

configure_xray(){
	_xray_bin=$(command -v xray) || die "xray not found"

  XRAY_CONFDIR=$WRKDIR/conf.d
	mkdir -p $XRAY_CONFDIR
	test -d "$XRAY_CONFDIR"
	cd $XRAY_CONFDIR

  XRAY_PIK="$("${_xray_bin}" x25519 | head -n1 | cut -d' ' -f 2)"
  XRAY_PBK="$("${_xray_bin}" x25519 -i "${XRAY_PIK}" | tail -2 | head -1 | cut -d' ' -f 3)"
  XRAY_UUID="$("${_xray_bin}" uuid)"
  XRAY_XHTTP_PATH="$(openssl rand -hex 6)"

	for v in XRAY_PBK XRAY_PIK XRAY_UUID XRAY_XHTTP_PATH; do
	    eval "val=\$$v"
	    [ -n "$val" ] || die "$v is empty"
	done
	export XRAY_PIK
	export XRAY_PBK
	export XRAY_UUID
	export XRAY_XHTTP_PATH

	_files="00-log.jsonc 10-dns.jsonc 20-inbounds.jsonc 30-outbounds.jsonc 31-warp-outbound.jsonc 40-routing.jsonc 41-warp-routing.jsonc"

  for f in $_files; do
		curl -fsSL "https://raw.githubusercontent.com/$GIT_REPO/refs/heads/$GIT_BRANCH/templates/xray-configs/$f" | envsubst > "$f" || die "fetching templates failed"
	done

	if [ "$USE_WARP" = n ]; then
		for f in 31-warp-outbound.jsonc 41-warp-routing.jsonc; do
			mv -v "$XRAY_CONFDIR/$f" "$XRAY_CONFDIR/$f.bak"
		done
	fi

	mkdir -p /etc/conf.d
	cat >/etc/conf.d/xray <<EOF
# /etc/conf.d/xray
confdir="$XRAY_CONFDIR"
EOF

}

main(){
	install_prereq
	check_domain_record
	if [ "$TEST_MODE" = y ]; then
		VLESS_DOMAIN="yourdomain.example.org"
	fi
	ask_configure_warp
	install_angie
	install_xray
	configure_xray
}
