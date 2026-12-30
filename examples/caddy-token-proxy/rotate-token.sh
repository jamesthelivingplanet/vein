#!/usr/bin/env bash
# Reload the proxy's Vein token from ~/vein-proxy/token (edit or copy that file first),
# then restart the proxy. Prints nothing secret.
set -e
F=$HOME/vein-proxy/token
[ -s "$F" ] || { echo "empty/missing $F"; exit 1; }
chmod 600 "$F"
podman secret rm vein-token 2>/dev/null || true
podman secret create vein-token "$F" >/dev/null
systemctl --user restart vein-proxy.service
sleep 2; systemctl --user is-active vein-proxy.service
