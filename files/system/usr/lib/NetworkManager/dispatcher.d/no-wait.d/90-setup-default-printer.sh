#!/usr/bin/env bash
# Trigger default CUPS printer selection when a physical/LAN network interface comes up.

IFACE="${1:-}"
ACTION="${2:-}"

if [ "$ACTION" != "up" ]; then
    exit 0
fi

case "$IFACE" in
    lo|docker*|virbr*|veth*|br-*|tailscale*|wg*)
        exit 0
        ;;
esac

if [ -x /usr/bin/setup-default-printer.sh ]; then
    /usr/bin/setup-default-printer.sh
fi
