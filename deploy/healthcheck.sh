#!/bin/sh
# Probe the port Shelf actually bound (SHELF_LISTEN), not a hardcoded 8080.
# Host-network deploys often use :8090; curling :8080 marks the container
# unhealthy while the API is fine (and may hit an unrelated host service).
set -eu
listen="${SHELF_LISTEN:-0.0.0.0:8080}"
# host:port or :port — take the segment after the last colon.
port="${listen##*:}"
case "$port" in
  ''|*[!0-9]*) port=8080 ;;
esac
exec curl --fail --silent --max-time 8 "http://127.0.0.1:${port}/api/v1/health"
