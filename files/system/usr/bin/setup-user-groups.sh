#!/usr/bin/env bash
# Ensure user group memberships declared in /usr/lib/sysusers.d/docker-simon.conf
# are applied on OSTree/Silverblue systems, where systemd-sysusers.service is
# skipped after image updates (due to epoch-0 /usr timestamps) and base groups
# like dialout and kvm live in read-only /usr/lib/group rather than /etc/group.

set -euo pipefail

CONFIG_FILE="${SYSUSERS_CONFIG_FILE:-/usr/lib/sysusers.d/docker-simon.conf}"
ETC_PASSWD="${ETC_PASSWD_FILE:-/etc/passwd}"
ETC_GROUP="${ETC_GROUP_FILE:-/etc/group}"
ETC_GSHADOW="${ETC_GSHADOW_FILE:-/etc/gshadow}"
USR_GROUP="${USR_GROUP_FILE:-/usr/lib/group}"

if [ ! -f "$CONFIG_FILE" ]; then
    exit 0
fi

has_entry() {
    local name="$1"
    local file="$2"
    [ -f "$file" ] && awk -F: -v n="$name" '$1 == n { found=1; exit } END { exit !found }' "$file"
}

ensure_group_in_etc() {
    local group="$1"

    if has_entry "$group" "$ETC_GROUP"; then
        return 0
    fi

    local entry=""
    if [ -f "$USR_GROUP" ]; then
        entry=$(awk -F: -v n="$group" '$1 == n { print; exit }' "$USR_GROUP")
    fi

    if [ -z "$entry" ]; then
        entry=$(getent group "$group" 2>/dev/null || true)
    fi

    if [ -n "$entry" ]; then
        echo "Materializing group '${group}' into ${ETC_GROUP}"
        printf '%s\n' "$entry" >> "$ETC_GROUP"
        if [ -f "$ETC_GSHADOW" ] && ! has_entry "$group" "$ETC_GSHADOW"; then
            local members="${entry##*:}"
            printf '%s:!::%s\n' "$group" "$members" >> "$ETC_GSHADOW"
        fi
    else
        echo "Creating missing system group '${group}'"
        groupadd --system "$group"
    fi
}

status=0

while IFS= read -r line || [ -n "$line" ]; do
    line="${line#"${line%%[![:space:]]*}"}"
    if [ -z "$line" ] || [[ "$line" == \#* ]]; then
        continue
    fi

    read -r type user group _rest <<< "$line" || true
    if [ "$type" != "m" ] || [ -z "${user:-}" ] || [ -z "${group:-}" ]; then
        continue
    fi

    # Skip if the local user does not exist yet (e.g. before initial user setup)
    if ! has_entry "$user" "$ETC_PASSWD"; then
        echo "User '${user}' does not exist in ${ETC_PASSWD}; skipping group '${group}'"
        continue
    fi

    # Skip if the user is already in the group
    if id -nG "$user" 2>/dev/null | tr ' ' '\n' | grep -Fxq "$group"; then
        continue
    fi

    if ! ensure_group_in_etc "$group"; then
        echo "Warning: failed to ensure group '${group}' exists" >&2
        status=1
        continue
    fi

    echo "Adding user '${user}' to group '${group}'"
    if ! usermod -aG "$group" "$user"; then
        echo "Warning: failed to add '${user}' to group '${group}'" >&2
        status=1
    fi
done < "$CONFIG_FILE"

exit "$status"
