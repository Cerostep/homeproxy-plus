#!/bin/sh
# Copyright (C) 2026 Cerostep
# SPDX-License-Identifier: GPL-3.0-only

set -eu

OPENWRT_ARCH="${1:?OpenWrt package architecture is required}"
OUTPUT="${2:?output path is required}"

case "$OPENWRT_ARCH" in
	aarch64_generic)
		SHA256="990f1ef93c921d78ca954851d264cd676194953c09a418ac32c18c686ea83a9a"
		;;
	i386_pentium4)
		SHA256="9f6c93cae42dd1ae18b867a2b6d6d9b94118b69848f179236d8d683d074c6c73"
		;;
	x86_64)
		SHA256="9268ec99d25a02add457115f5e8817a8337d0217cca3d866a77170d07d3bfefb"
		;;
	*)
		echo "Unsupported OpenWrt package architecture: $OPENWRT_ARCH (supported: aarch64_generic, i386_pentium4, x86_64)" >&2
		exit 1
		;;
esac

VERSION="1.14.9"
ARCHIVE_NAME="sing-box_${VERSION}_openwrt_${OPENWRT_ARCH}.ipk"
ARCHIVE_URL="https://github.com/SagerNet/sing-box/releases/download/v${VERSION}/${ARCHIVE_NAME}"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT

curl -fL --retry 3 "$ARCHIVE_URL" -o "$TEMP_DIR/$ARCHIVE_NAME"
printf '%s  %s\n' "$SHA256" "$TEMP_DIR/$ARCHIVE_NAME" | sha256sum --check

mkdir -p "$(dirname "$OUTPUT")"
tar -xOzf "$TEMP_DIR/$ARCHIVE_NAME" data.tar.gz |
	tar -xzOf - ./usr/bin/sing-box > "$TEMP_DIR/sing-box"
test -s "$TEMP_DIR/sing-box"
chmod 0755 "$TEMP_DIR/sing-box"
mv "$TEMP_DIR/sing-box" "$OUTPUT"
