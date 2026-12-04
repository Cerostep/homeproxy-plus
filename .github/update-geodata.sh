#!/bin/bash
# Copyright (C) 2026 Cerostep

set -o errexit
set -o nounset
set -o pipefail

BASE_DIR="$(cd "$(dirname "$0")"; pwd)"
RESOURCES_DIR="$BASE_DIR/../root/etc/homeproxy_plus/resources"

TEMP_DIR="$(mktemp -d -p "$BASE_DIR")"
trap 'rm -rf "$TEMP_DIR"' EXIT

check_list_update() {
	local listtype="$1"
	local listrepo="$2"
	local listref="$3"
	local listname="$4"
	local list_info list_sha list_ver local_list_ver
	local -a auth_args=()

	if [ -n "${GH_TOKEN:-${GITHUB_TOKEN:-}}" ]; then
		auth_args=(-H "Authorization: Bearer ${GH_TOKEN:-$GITHUB_TOKEN}")
	fi

	if ! list_info="$(curl -fsSL "${auth_args[@]}" \
		"https://api.github.com/repos/$listrepo/commits?sha=$listref&path=$listname&per_page=1")" ||
		! list_sha="$(printf '%s\n' "$list_info" | jq -er '.[0].sha')" ||
		! list_ver="$(printf '%s\n' "$list_info" | jq -r '.[0].commit.message' | grep -Eo "[0-9-]+" | tr -d '-')"; then
		echo "[${listtype^^}] Failed to get the latest version, please retry later."
		return 1
	fi
	if [ -z "$list_sha" ] || [ -z "$list_ver" ]; then
		echo -e "[${listtype^^}] Failed to get the latest version, please retry later."
		return 1
	fi

	local_list_ver="$(cat "$RESOURCES_DIR/$listtype.ver" 2>"/dev/null" || echo "NOT FOUND")"
	if [ "$local_list_ver" = "$list_ver" ]; then
		echo -e "[${listtype^^}] Current version: $list_ver."
		echo -e "[${listtype^^}] You're already at the latest version."
		return 3
	else
		echo -e "[${listtype^^}] Local version: $local_list_ver, latest version: $list_ver."
	fi

	if ! curl -fsSL "https://raw.githubusercontent.com/$listrepo/$list_sha/$listname" -o "$TEMP_DIR/$listname" || [ ! -s "$TEMP_DIR/$listname" ]; then
		rm -f "$TEMP_DIR/$listname"
		echo -e "[${listtype^^}] Update failed."
		return 1
	fi

	mv -f "$TEMP_DIR/$listname" "$RESOURCES_DIR/$listtype.${listname##*.}"
	echo -e "$list_ver" > "$RESOURCES_DIR/$listtype.ver"
	echo -e "[${listtype^^}] Successfully updated."

	return 0
}

update_list() {
	local status=0

	check_list_update "$@" || status=$?
	[ "$status" -ne 3 ] || status=0
	return "$status"
}

update_list "china_ip4" "1715173329/IPCIDR-CHINA" "master" "ipv4.txt"
update_list "china_ip6" "1715173329/IPCIDR-CHINA" "master" "ipv6.txt"
update_list "gfw_list" "Loyalsoldier/v2ray-rules-dat" "release" "gfw.txt"
update_list "china_list" "Loyalsoldier/v2ray-rules-dat" "release" "direct-list.txt"
sed -i -e "s/full://g" -e "/:/d" "$RESOURCES_DIR/china_list.txt"
