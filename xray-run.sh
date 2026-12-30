#!/bin/sh
doas podman run -d --replace \
	--user root \
	--restart=always \
	--name xray \
	--network=host \
	-v /etc/xray:/etc/xray:ro \
	-v /usr/local/share/xray/geosite.dat:/usr/local/share/xray/geosite.dat \
	-v /usr/local/share/xray/geoip.dat:/usr/local/share/xray/geoip.dat \
	ghcr.io/xtls/xray-core:26.12.22 "-confdir=/etc/xray"
