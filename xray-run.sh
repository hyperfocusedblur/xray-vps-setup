#!/bin/sh
doas podman run -d --replace \
	--user root \
	--restart=always \
	--name xray \
	--network=host \
	-v /etc/xray:/etc/xray:ro \
	-v /opt/xray/geosite.dat:/usr/local/share/geosite.dat \
	-v /opt/xray/geoip.dat:/usr/local/share/geoip.dat \
	ghcr.io/xtls/xray-core:latest "-confdir=/etc/xray"
