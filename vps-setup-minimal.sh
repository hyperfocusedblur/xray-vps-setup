#!/usr/bin/env ash
# shellcheck shell=dash
## Minimal Alpine Xray server configuration 
## Configures Xray Core VLESS-Reality+[XHTTP/Vision] inbounds
## with Angie as reverse-proxy (Self-steal) and optional WARP-WG outbound for RU websites
## 

set -eu
set -o pipefail

GIT_BRANCH='alpine'
GIT_REPO='hyperfocusedblur/xray-vps-setup'
VPSSETUP_TEST_MODE="${VPSSETUP_TEST_MODE:-n}"
WRKDIR='/opt/xray-vps-setup-minimal' 

HTML="${1:+$(realpath -- "$1")}" # user provided file can be used in Angie as index.html
ANGIE_HTTP_CONFDIR='/etc/angie/http.d'
VLESS_DOMAIN=
XRAY_CONFDIR=
XRAY_PBK=
XRAY_PIK=
XRAY_XHTTP_PATH=

USE_WARP='y'
WARP_WG_PBK=
WARP_WG_PIK=

trap 'printf "cwd: %s\n" "$(pwd)" >&2' EXIT
log() { printf '[%s]: %s\n' "${0##*/}" "$*" >&2; }
die() { log "$*" >&2; exit 1; }

install_prereq(){
	apk add --no-cache \
		wireguard-tools \
		cmd:idn \
		cmd:dig \
		cmd:openssl \
		jq \
		curl \
		gettext-envsubst \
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

	curl -fsSL -o /usr/local/bin/wgcf "https://github.com/ViRb3/wgcf/releases/download/v2.3.1/wgcf_2.3.1_linux_$ARCH" || { echo "failed to download warp utility"; return 1; }
	chmod +x /usr/local/bin/wgcf
#	{ wgcf register && wgcf generate; } \
	wgcf register \
	 || { echo "unable to register WARP account. continuing without WARP..."; return 1; }

	WARP_WG_PIK=$(awk -F"'" '/^private_key[[:space:]]*=/ {print $2; exit}' "$WGCF_PROFILE") \
	 || { echo "$WGCF_PROFILE not found"; return 1; }

	 return 0
}

ask_configure_warp() {
	test -d "$WRKDIR"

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

	WGCF_PROFILE="$WRKDIR"/wgcf-account.toml
	
	if [ -r "$WGCF_PROFILE" ]; then
      printf '%s\n' "Found existing account at $WGCF_PROFILE"
      printf '%s\n' 'Do you want to use it? (y/n)'
      read -r prompt_response
      case "$prompt_response" in
          y|Y)
  						WARP_WG_PIK=$(awk -F"'" '/^private_key[[:space:]]*=/ {print $2; exit}' "$WGCF_PROFILE")
      				[ -n "$WARP_WG_PIK" ] || printf '%s\n' "WARN: empty private_key from $WGCF_PROFILE!"
              ;;
          *) ;;
      esac
	fi
	
	# Only do a fresh install when we don't already have a usable key
	if [ -z "$WARP_WG_PIK" ]; then
		echo "Trying to register a new WARP account..."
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

get_server_ips() {
    if command -v ip >/dev/null 2>&1; then
        _ips=$(ip -4 -o addr show 2>/dev/null \
            | awk '$2 != "lo" {print $4}' \
            | cut -d/ -f1)
        [ -n "$_ips" ] && { printf '%s\n' "$_ips"; return 0; }
    fi

		#fallback 1
    _ips=$(hostname -I 2>/dev/null) || _ips=
    [ -n "$_ips" ] && { printf '%s\n' "$_ips"; return 0; }

		#fallback 2
    _ips=$(hostname -i 2>/dev/null) || _ips=
    [ -n "$_ips" ] && { printf '%s\n' "$_ips"; return 0; }

    return 1
}

check_domain_record() {
	if [ "$VPSSETUP_TEST_MODE" = y ]; then
		export VLESS_DOMAIN="yourdomain.example.org"
		return
	fi

  # Read domain input
  printf '%s\n' 'Enter your domain:'
  read -r input_domain

  VLESS_DOMAIN=$(printf '%s' "$input_domain" | idn)

  SERVER_IPS=$(get_server_ips)
  if [ -z "$SERVER_IPS" ]; then
  	echo "No ip address. Continuing in test mode.."
  	VPSSETUP_TEST_MODE=y
  fi

  RESOLVED_IP=$(dig +short "$VLESS_DOMAIN" | tail -n1)

  if [ -z "$RESOLVED_IP" ]; then
    printf '%s\n' 'Are you sure? That domain has no DNS record.[y/N]'
    read -r prompt_response
    case "$prompt_response" in
    	y|Y) 
    		 echo 'Ok, proceeding...' ;;
      *) {
      	  echo 'Continue in test mode? [y/N]'
    		  read -r prompt_response
		      case "$prompt_response" in
				  y|Y) 
				  	echo 'Ok, proceeding in test mode...'
				 		printf '%s\n' 'WARN: you will have to re-configure Xray and Angie by yourself later'
				 		VPSSETUP_TEST_MODE='y' ;;
				 	*)	 
				 		die "Exiting.." ;;
	        esac
	    	 } ;;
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
      printf '%s\n' 'WARN: DNS record exists but points to different IP'
      printf '  Domain resolves to: %s\n' "$RESOLVED_IP"
      printf '  This server'\''s IPs: %s\n' "$SERVER_IPS"
      printf '%s\n' 'Continue in test mode? [y/N]'
      read -r prompt_response
      case "$prompt_response" in
      	y|Y) 
      		 printf '%s\n' 'WARN: you will have to re-configure Xray and Angie by yourself later'
      		 VPSSETUP_TEST_MODE='y' ;;
        *) die 'Exiting...';;
      esac
    fi
  fi

  export VLESS_DOMAIN
}

install_angie() {
	test -n "$VLESS_DOMAIN" || die "no vless domain for frontpage found"

	if ! command -v angie >/dev/null 2>&1;then 
		{ # add official Angie repo
			curl -fsSL -o /etc/apk/keys/angie-signing.rsa \
			            https://angie.software/keys/angie-signing.rsa && \
			echo "https://download.angie.software/angie/alpine/v$(grep -E -o \
			       '[0-9]+\.[0-9]+' /etc/alpine-release)/main" \
			       | tee -a /etc/apk/repositories > /dev/null && \
			apk update && apk add angie
		} || die "failed to install angie"
	fi

	for f in "$ANGIE_HTTP_CONFDIR"/*.conf; do
		mv -v "$f" "$f.bak"
	done

	for f in 10-default.conf 20-vless.conf; do
		_p="templates/angie/$f"
		if [ $VPSSETUP_TEST_MODE = n ]; then
			curl -fsSL "https://raw.githubusercontent.com/$GIT_REPO/refs/heads/$GIT_BRANCH/$_p" | envsubst '${VLESS_DOMAIN}' > "$ANGIE_HTTP_CONFDIR/$f" 
		else
			## Comment out acme request for testing
			## can brake easily; TODO fix
			if [ $f = 20-vless.conf ]; then
				cat "$_p" | sed '1,2 s/^/#/' | sed '20,23 s/^/#/' | envsubst '${VLESS_DOMAIN}' > "$ANGIE_HTTP_CONFDIR/$f"
			else
				cat "$_p" | envsubst '${VLESS_DOMAIN}' > "$ANGIE_HTTP_CONFDIR/$f"
			fi
		fi
	done


	mkdir -p /var/www/html
	if [ -f "$HTML" ] && [ -r "$HTML" ];then
		cp "$HTML" /var/www/html/index.html
	else 
		_p="templates/front"
		if [ $VPSSETUP_TEST_MODE = n ]; then
			curl -fsSL "https://raw.githubusercontent.com/$GIT_REPO/refs/heads/$GIT_BRANCH/$_p" > /var/www/html/index.html 
		else 
			cp "$_p" /var/www/html/index.html	
		fi
	fi
}

install_xray(){
  test -d "$WRKDIR"
  if ! command -v xray >/dev/null 2>&1; then
		curl -fsSL -o "$WRKDIR/install-release.sh" https://github.com/XTLS/Xray-install/raw/f93961e31f713f507a0b7d1fa46714a624b3e081/alpinelinux/install-release.sh || die "xray-install download failed"

		sh $WRKDIR/install-release.sh --logrotate
		sh $WRKDIR/install-release.sh update-geodata
	fi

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

  XRAY_PIK="$("${_xray_bin}" x25519 | head -n1 | cut -d' ' -f 2)"
  XRAY_PBK="$("${_xray_bin}" x25519 -i "${XRAY_PIK}" | tail -2 | head -1 | cut -d' ' -f 3)"
  XRAY_XHTTP_PATH="$(openssl rand -hex 6)"

	for v in XRAY_PBK XRAY_PIK XRAY_XHTTP_PATH; do
	    eval "val=\$$v"
	    [ -n "$val" ] || die "$v is empty"
	done
	export XRAY_PIK
	export XRAY_PBK
	export XRAY_XHTTP_PATH

	_files="00-log.jsonc 10-dns.jsonc 20-inbounds.jsonc 30-outbounds.jsonc 31-warp-outbound_tail.jsonc 40-routing.jsonc"

  for f in $_files; do
		_p="templates/xray-configs/$f"
		if [ $VPSSETUP_TEST_MODE = n ]; then
			curl -fsSL "https://raw.githubusercontent.com/$GIT_REPO/refs/heads/$GIT_BRANCH/$_p" | envsubst > "$XRAY_CONFDIR/$f" || die "fetching templates failed"
		else
			cat "$_p" | envsubst > "$XRAY_CONFDIR/$f" || die "fetching templates failed"
		fi
	done

	if [ "$USE_WARP" = y ]; then
		cfg="$XRAY_CONFDIR/40-routing.jsonc"
		tmp=$(mktemp)

		# Enable ru hosts through warp
		jq '.routing.rules |= map(
		      if (.ruleTag == "ru-domains" or .ruleTag == "ru-ips")
		      then .outboundTag = "warp" else . end
		    )' "$cfg" > "$tmp" && mv "$tmp" "$cfg"
	else
		f=31-warp-outbound_tail.jsonc
		mv -v "$XRAY_CONFDIR/$f" "$XRAY_CONFDIR/$f.bak"
	fi

	mkdir -p /etc/conf.d
	cat >/etc/conf.d/xray <<EOF
# /etc/conf.d/xray
confdir="$XRAY_CONFDIR"
EOF

	_f="generate-client.sh"
	if [ $VPSSETUP_TEST_MODE = n ]; then
		curl -fsSL -o "$WRKDIR/$_f" "https://raw.githubusercontent.com/$GIT_REPO/refs/heads/$GIT_BRANCH/$_f" || die "config-gen script download failed"
	else
		cp -v "./$_f" "$WRKDIR/$_f" || die "config-gen script not found"
	fi
	chmod +x "$WRKDIR/$_f"
}

generate_client_links() {
    local n=${1:-}

    if [ -z "$n" ]; then
        printf '%s\n' 'How many clients to generate?'
        read -r n
    fi

    ./"$WRKDIR/generate-config.sh" "$XRAY_CONFDIR/20-inbounds.jsonc" "$n"
}

finish_setup(){
	echo "Congratulations: server configured! To generate new client you can run $WRKDIR/generate-client.sh as root"

	if [ $VPSSETUP_TEST_MODE = y ];then
		printf "\nWARN: configuration in test mode."
		printf "\nPlease manually edit your xray config in %s/ before starting.\n" "$XRAY_CONFDIR" 
		printf "\nTo enable automatic request of SSL certs in Angie - uncomment lines related to it in %s/\n" "$ANGIE_HTTP_CONFDIR"  
	else
		printf "\nGenerate VLESS links for clients now? (y/n)\n"
		read prompt_response

	  case "$prompt_response" in
	      y|Y) generate_client_links ;;
	      *) printf "You can generate more clients later with $WRKDIR/generate-client.sh.\n G00dBye\n" ;;
	  esac

		printf "\nTo start the server please run this command as root:\n$ "
		for c in angie xray; do
			printf "rc-update add %s && rc-service %s start" $c
		done
	fi
}

main(){
	if [ -d $WRKDIR ]; then
		echo "Found $WRKDIR. Setup new install from scratch? (y/n)"
		read prompt_response
	  case "$prompt_response" in
	      y|Y) mv -v $WRKDIR $WRKDIR.bak ;;
	      *) echo "Using existing installation..";;
	  esac
	fi
	mkdir -p $WRKDIR
	install_prereq
	check_domain_record
	ask_configure_warp
	install_angie
	install_xray
	configure_xray
	finish_setup

	sleep 1
	printf '\n%s\n' 'Performing configuration test...'
	if ! _out=$(xray run -confdir "$XRAY_CONFDIR" -test 2>&1); then
	  printf '%s\n' "$_out" | tail -n 20 >&2
	  die 'configuration test: fail'
	else 
		echo 'configuration test: ok'
	fi
}

main
