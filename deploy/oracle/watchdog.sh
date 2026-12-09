#!/usr/bin/env bash
# Restart the API container if Docker reports it unhealthy, and bring the
# stack back up if it is not running (e.g. after a host reboot or OOM).
set -u
cd /opt/veribridge || exit 0
cid=$(docker compose ps -q api 2>/dev/null)
if [ -z "$cid" ]; then
  logger -t veribridge-watchdog "api container missing; starting stack"
  docker compose up -d
  exit 0
fi
status=$(docker inspect -f '{{.State.Health.Status}}' "$cid" 2>/dev/null || echo unknown)
if [ "$status" = "unhealthy" ]; then
  logger -t veribridge-watchdog "api unhealthy; restarting"
  docker compose restart api
fi
