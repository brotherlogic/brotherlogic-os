#!/usr/bin/env bash
# Automatically select a default CUPS printer from auto-discovered queues
# if no valid system default destination is currently configured.

set -euo pipefail

if [ "$(id -u)" -eq 0 ]; then
    LOCK_FILE="/run/setup-default-printer.lock"
else
    LOCK_FILE="${XDG_RUNTIME_DIR:-/tmp}/setup-default-printer.lock"
fi

exec 9>"$LOCK_FILE"
if ! flock -n 9; then
    exit 0
fi

get_printers() {
    lpstat -a 2>/dev/null | awk '{print $1}'
}

has_valid_default() {
    local current_default
    current_default=$(lpstat -d 2>/dev/null | sed -n 's/^system default destination: //p')
    if [ -z "$current_default" ]; then
        return 1
    fi
    get_printers | grep -Fxq "$current_default"
}

if has_valid_default; then
    exit 0
fi

# Wait briefly for cupsd and cups-browsed to discover LAN printers
printers=""
for _ in $(seq 1 15); do
    if has_valid_default; then
        exit 0
    fi
    printers=$(get_printers)
    if [ -n "$printers" ]; then
        # Give cups-browsed a short window to finish registering all discovered
        # printers so we can prefer a direct AirPrint/IPP queue over a remote share.
        sleep 3
        if has_valid_default; then
            exit 0
        fi
        printers=$(get_printers)
        break
    fi
    sleep 2
done

if [ -z "$printers" ]; then
    echo "No CUPS printers discovered yet; skipping default printer selection."
    exit 0
fi

direct_regular=""
any_regular=""
first_any=""

while IFS= read -r queue; do
    [ -z "$queue" ] && continue
    [ -z "$first_any" ] && first_any="$queue"

    info=$(lpoptions -p "$queue" 2>/dev/null || true)
    combined="$queue $info"

    is_specialty=0
    if echo "$combined" | grep -qiE '(receipt|tsp[0-9]|star_tsp|dymo|zebra|rollo|label|ptouch|ql-[0-9]|thermal)'; then
        is_specialty=1
    fi

    is_remote_share=0
    if echo "$info" | grep -qE "printer-info='[^']* @ |/cups"; then
        is_remote_share=1
    fi

    if [ "$is_specialty" -eq 0 ] && [ "$is_remote_share" -eq 0 ] && [ -z "$direct_regular" ]; then
        direct_regular="$queue"
    fi
    if [ "$is_specialty" -eq 0 ] && [ -z "$any_regular" ]; then
        any_regular="$queue"
    fi
done <<< "$printers"

selected="${direct_regular:-${any_regular:-$first_any}}"

if [ -n "$selected" ]; then
    echo "Setting default CUPS printer to: $selected"
    lpadmin -d "$selected"
fi
