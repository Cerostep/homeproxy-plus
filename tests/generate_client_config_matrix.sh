#!/bin/sh
# Copyright (C) 2026 Cerostep
#
# Representative client and server configuration generation tests using
# isolated UCI data and a temporary copy of the generators. Missing OpenWrt
# modules are replaced with limited stand-ins on development hosts.

set -eu

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname "$0")" && pwd)"
SOURCE_DIR="$SCRIPT_DIR/../root/etc/homeproxy_plus"
if [ ! -r "$SOURCE_DIR/scripts/generate_client.uc" ]; then
	SOURCE_DIR=/etc/homeproxy_plus
fi

TEST_DIR="$(mktemp -d /tmp/homeproxy-plus-matrix.XXXXXX)"
HP_DIR="$TEST_DIR/homeproxy_plus"
RUN_DIR="$TEST_DIR/run"
UCI_DIR="$TEST_DIR/config"
UCI_CONFIG="$UCI_DIR/homeproxy_plus"
GENERATOR="$HP_DIR/scripts/generate_client.uc"
SERVER_GENERATOR="$HP_DIR/scripts/generate_server.uc"
RULESET_FILE="$RUN_DIR/test-matrix-ruleset.json"
FAKE_MOD_DIR="$TEST_DIR/fake-modules"
FAILED=0
MODULE_ARGS=""
SING_BOX_BIN="${SING_BOX_BIN:-/usr/bin/sing-box}"

cleanup() {
	rm -rf "$TEST_DIR"
}

trap cleanup EXIT
trap 'exit 1' HUP INT TERM

for command in ucode jq openssl; do
	if ! command -v "$command" >/dev/null 2>&1; then
		echo "Required command not found: $command" >&2
		exit 1
	fi
done

if [ ! -x "$SING_BOX_BIN" ]; then
	echo "sing-box binary is not executable: $SING_BOX_BIN" >&2
	exit 1
fi

if [ ! -r "$SOURCE_DIR/scripts/generate_client.uc" ]; then
	echo "Client configuration generator not found in $SOURCE_DIR" >&2
	exit 1
fi

mkdir -p "$HP_DIR" "$RUN_DIR" "$UCI_DIR"
cp -R "$SOURCE_DIR/scripts" "$SOURCE_DIR/lib" "$SOURCE_DIR/resources" "$HP_DIR/"
sed -i \
	-e "s|'/etc/homeproxy_plus'|'$HP_DIR'|g" \
	-e "s|'/var/run/homeproxy_plus'|'$RUN_DIR'|g" \
	"$HP_DIR/scripts/homeproxy_plus.uc"
sed -i "s|/etc/homeproxy_plus/lib/singbox-versions.json|$HP_DIR/lib/singbox-versions.json|g" \
	"$HP_DIR/lib/singbox_compat.uc"
sed -i "s|/usr/bin/sing-box|$SING_BOX_BIN|g" \
	"$HP_DIR/lib/singbox_compat.uc" \
	"$HP_DIR/lib/config_validate.uc"
sed -i "s|const uci = cursor();|const uci = cursor('$UCI_DIR');|" \
	"$HP_DIR/lib/config_client.uc"
sed -i "s|const uci = cursor();|const uci = cursor('$UCI_DIR');|" \
	"$HP_DIR/lib/config_server.uc"

# Only the two synthetic IPv4 addresses in the bypass case are needed when
# the OpenWrt validate_data utility is not installed.
if [ ! -x /sbin/validate_data ]; then
	cat > "$TEST_DIR/validate_data" <<'EOF'
#!/bin/sh
case "$1:$2" in
	ip4addr:8.8.8.8|ip4addr:223.5.5.5) exit 0 ;;
	*) exit 1 ;;
esac
EOF
	chmod 700 "$TEST_DIR/validate_data"
	sed -i "s|/sbin/validate_data|$TEST_DIR/validate_data|g" \
		"$HP_DIR/scripts/homeproxy_plus.uc"
	echo "Using a limited validate_data stand-in for the test addresses."
fi

setup_dev_environment() {
	mkdir -p "$FAKE_MOD_DIR/luci"
	need_fakes=0

	if ! ucode -e 'import { connect } from "ubus";' 2>/dev/null; then
		need_fakes=1
		cat > "$FAKE_MOD_DIR/ubus.uc" <<'EOF'
/* Stand-in for hosts without ubusd: no WAN DNS, the generator falls back
 * to its built-in defaults. */
export function connect() {
	return { call: (...args) => null };
};
EOF
	fi

	if ! ucode -e 'import { cursor } from "uci";' 2>/dev/null; then
		need_fakes=1
		cat > "$FAKE_MOD_DIR/uci.uc" <<'EOF'
/* Minimal read-only UCI backend for development hosts without
 * ucode-mod-uci. Parses <config_dir>/<name> files; supports
 * config/option/list with single or double quotes. */
import { readfile } from 'fs';

let config_dir = '/etc/config';

function split_words(line) {
	let words = [], cur = null, quote = null;

	for (let i = 0; i < length(line); i++) {
		const c = substr(line, i, 1);

		if (quote) {
			if (c === quote)
				quote = null;
			else if (c === '\\' && quote === '"')
				cur += substr(line, ++i, 1);
			else
				cur += c;
		} else if (c === "'" || c === '"') {
			quote = c;
			if (cur === null)
				cur = '';
		} else if (c === ' ' || c === '\t' || c === '\r') {
			if (cur !== null) {
				push(words, cur);
				cur = null;
			}
		} else {
			cur = (cur ?? '') + c;
		}
	}

	if (cur !== null)
		push(words, cur);

	return words;
}

function load_config(name) {
	let sections = [], cur = null, index = 0;
	const content = readfile(config_dir + '/' + name);

	if (!content)
		return sections;

	for (let raw in split(content, '\n')) {
		const words = split_words(trim(raw));

		if (!length(words) || substr(words[0], 0, 1) === '#')
			continue;

		if (words[0] === 'config') {
			cur = {
				'.type': words[1],
				'.name': words[2] ?? sprintf('cfg%02d', index++),
				'.anonymous': words[2] === null
			};
			push(sections, cur);
		} else if (words[0] === 'option' && cur) {
			cur[words[1]] = words[2] ?? '';
		} else if (words[0] === 'list' && cur) {
			if (type(cur[words[1]]) !== 'array')
				cur[words[1]] = [];
			push(cur[words[1]], words[2] ?? '');
		}
	}

	return sections;
}

export function cursor(dir) {
	if (dir)
		config_dir = dir;

	let cache = {};

	function sections_of(cfg) {
		if (!cache[cfg])
			cache[cfg] = load_config(cfg);
		return cache[cfg];
	}

	function find_section(cfg, name) {
		for (let s in sections_of(cfg)) {
			if (s['.name'] === name)
				return s;
		}
		return null;
	}

	return {
		load: function(cfg) {
			cache[cfg] = load_config(cfg);
			return true;
		},
		get: function(cfg, section, option) {
			const s = find_section(cfg, section);
			if (!s)
				return null;
			if (option === null)
				return s['.type'];
			return s[option] ?? null;
		},
		get_all: function(cfg, section) {
			return find_section(cfg, section);
		},
		foreach: function(cfg, stype, cb) {
			for (let s in sections_of(cfg)) {
				if (s['.type'] === stype)
					cb(s);
			}
		}
	};
};
EOF
	fi

	if ! ucode -e 'import { urldecode_params } from "luci.http";' 2>/dev/null; then
		need_fakes=1
		cat > "$FAKE_MOD_DIR/luci/http.uc" <<'EOF'
/* Stand-in for hosts without LuCI: unused on the generation path. */
export function urldecode_params(str) {
	return {};
};
EOF
	fi

	if [ "$need_fakes" -eq 1 ]; then
		MODULE_ARGS="-L $FAKE_MOD_DIR"
		echo "Development mode: injected stand-in ucode modules from $FAKE_MOD_DIR"
	fi
}

setup_dev_environment

echo "== Case: command output with high file descriptors =="
ucode -L "$HP_DIR/scripts" $MODULE_ARGS -e '
	import { open } from "fs";
	import { executeCommand, shellQuote } from "homeproxy_plus";
	let files = [];
	for (let i = 0; i < 16; i++)
		push(files, open("/dev/null", "r"));
	let result = executeCommand("sh", "-c", shellQuote("printf out; printf err >&2; exit 7"));
	if (result.stdout !== "out" || result.stderr !== "err" || result.exitcode !== 7 || result.binary)
		die("Command output or exit status was not captured correctly\n");
'

write_common_sections() {
	cat > "$UCI_CONFIG" <<'EOF'
config homeproxy_plus 'infra'
	option common_port '22,53,80,443'
	option mixed_port '5430'
	option redirect_port '5431'
	option tproxy_port '5432'
	option dns_port '5433'
	option ntp_server 'time.apple.com'
	option udp_timeout '300'
	option tun_name 'singtunp0'
	option tun_addr4 '172.20.0.1/30'
	option tun_addr6 'fdfe:dcba:9876:1::1/126'
	option tun_mtu '9000'
	option table_mark '103'
	option self_mark '103'
	option tproxy_mark '104'
	option tun_mark '105'

config homeproxy_plus 'migration'
	option crontab '1'

config homeproxy_plus 'control'
	option lan_proxy_mode 'disabled'

config homeproxy_plus 'server'
	option log_level 'warn'

config node 'testnode'
	option label 'Matrix Test Node'
	option type 'shadowsocks'
	option address '192.0.2.1'
	option port '8388'
	option shadowsocks_encrypt_method 'aes-128-gcm'
	option password 'homeproxy-plus-matrix-test'
EOF

	if [ ! -s "$UCI_CONFIG" ]; then
		echo "Failed to write seed configuration to $UCI_CONFIG" >&2
		exit 1
	fi
}

write_bypass_case() {
	write_common_sections
	cat >> "$UCI_CONFIG" <<'EOF'

config homeproxy_plus 'config'
	option main_node 'testnode'
	option main_udp_node 'same'
	option dns_server '8.8.8.8'
	option china_dns_server '223.5.5.5'
	option routing_mode 'bypass_mainland_china'
	option routing_port 'common'
	option proxy_mode 'redirect_tproxy'
	option ipv6_support '1'
	option log_level 'warn'
EOF
}

write_custom_base() {
	write_common_sections
	cat >> "$UCI_CONFIG" <<'EOF'

config homeproxy_plus 'config'
	option main_node 'nil'
	option dns_redirect '1'
	option custom_dns_port '53'
	option routing_mode 'custom'
	option proxy_mode 'redirect_tproxy'
	option ipv6_support '1'
	option log_level 'warn'

config homeproxy_plus 'dns'
	option default_strategy 'prefer_ipv4'
	option default_server 'default-dns'
	option disable_cache '0'
	option disable_cache_expire '0'
	option client_subnet '1.2.3.0/24'
	option cache_file_store_rdrc '1'
	option cache_file_rdrc_timeout '604800'

config dns_server 'remoteudp'
	option label 'Remote UDP'
	option enabled '1'
	option type 'udp'
	option server '8.8.8.8'
	option server_port '53'
	option address_resolver 'default-dns'
	option address_strategy 'ipv4_only'

config dns_server 'doh'
	option label 'Remote DoH'
	option enabled '1'
	option type 'https'
	option server 'dns.google'
	option path '/dns-query'
	option tls_sni 'dns.google'
	option address_resolver 'default-dns'
EOF
}

write_custom_full_case() {
	write_custom_base
	cat >> "$UCI_CONFIG" <<'EOF'

config homeproxy_plus 'routing'
	option default_outbound 'testnode_route_one'
	option default_outbound_dns 'default-dns'
	option domain_strategy 'prefer_ipv4'
	option udp_timeout '300'

config routing_node 'testnode_route_one'
	option label 'Matrix Test Node Route'
	option enabled '1'
	option node 'testnode'
	option domain_resolver 'default-dns'
	option domain_strategy 'prefer_ipv4'

config routing_node 'testnode_route_two'
	option label 'Second Node Route'
	option enabled '1'
	option node 'testnode'
	option outbound 'testnode_route_one'

config dns_server 'route_dns'
	option enabled '1'
	option type 'udp'
	option server '8.8.8.8'
	option outbound 'testnode_route_two'

config dns_server 'tcpdns'
	option enabled '1'
	option type 'tcp'
	option server '8.8.8.8'
	option server_port '53'
	option outbound 'direct-out'

config dns_server 'tlsdns'
	option enabled '1'
	option type 'tls'
	option server 'dns.google'
	option tls_sni 'dns.google'
	option address_resolver 'default-dns'
	option outbound 'direct-out'

config dns_server 'h3dns'
	option enabled '1'
	option type 'h3'
	option server 'dns.google'
	option path '/dns-query'
	option tls_sni 'dns.google'
	option address_resolver 'default-dns'
	option outbound 'direct-out'

config dns_server 'quicdns'
	option enabled '1'
	option type 'quic'
	option server 'dns.adguard-dns.com'
	option tls_sni 'dns.adguard-dns.com'
	option address_resolver 'default-dns'
	option outbound 'direct-out'

config routing_node 'testurltest'
	option label 'Matrix Test URLTest'
	option enabled '1'
	option node 'urltest'
	list urltest_nodes 'testnode'
	list urltest_nodes 'missing-node'
	list urltest_node_labels 'missing-node:Removed Matrix Node'
	option urltest_url 'https://www.gstatic.com/generate_204'
	option urltest_interval '600'
	option urltest_tolerance '50'

config routing_rule 'rr-override'
	option label 'Override route'
	option enabled '1'
	list domain_suffix 'example.com'
	option action 'route'
	option outbound 'testnode_route_two'
	option override_address '1.1.1.1'
	option udp_disable_domain_unmapping '1'
	option tls_fragment '1'
	option tls_fragment_fallback_delay '500'
	option tls_record_fragment '1'

config routing_rule 'rr-options'
	option label 'Route options'
	option enabled '1'
	list ip_cidr '8.8.8.8/32'
	option action 'route-options'
	option udp_connect '1'
	option udp_timeout '300'

config routing_rule 'rr-reject'
	option label 'Reject route'
	option enabled '1'
	list domain_suffix 'reject.example'
	option action 'reject'
	option reject_method 'default'
	option reject_no_drop '1'

config routing_rule 'rr-resolve'
	option label 'Resolve route'
	option enabled '1'
	list domain_suffix 'resolve.example'
	option action 'resolve'
	option resolve_server 'tcpdns'
	option resolve_strategy 'prefer_ipv4'
	option resolve_disable_cache '1'
	option resolve_rewrite_ttl '60'
	option resolve_client_subnet '198.51.100.0/24'

config routing_rule 'rr-disabled'
	option label 'Disabled route'
	option enabled '0'
	list domain_suffix 'disabled.example'
	option action 'route'
	option outbound 'direct-out'

config ruleset 'testset'
	option label 'Matrix Test IP Set'
	option enabled '1'
	option type 'local'
	option format 'source'
	option path '@RULESET_FILE@'

config dns_rule 'dr-strategy'
	option label 'Legacy strategy conversion'
	option enabled '1'
	list domain_suffix '.cn'
	option action 'route'
	option server 'default-dns'
	option domain_strategy 'prefer_ipv4'

config dns_rule 'dr-qtype'
	option label 'Explicit query types'
	option enabled '1'
	list domain_keyword 'example'
	list query_type 'A'
	list query_type 'AAAA'
	option action 'route'
	option server 'doh'
	option dns_disable_cache '1'
	option rewrite_ttl '300'
	option client_subnet '5.6.7.0/24'

config dns_rule 'dr-response'
	option label 'Response matching'
	option enabled '1'
	list domain_regex '^stun\..+'
	list rule_set 'testset'
	option rule_set_ip_cidr_match_response '1'
	option action 'route'
	option server 'default-dns'

config dns_rule 'dr-reject'
	option label 'Reject SVCB'
	option enabled '1'
	list query_type '64'
	list query_type '65'
	option action 'reject'
	option reject_method 'default'

config dns_rule 'dr-predefined'
	option label 'NXDOMAIN ads'
	option enabled '1'
	list domain_keyword 'ads'
	option action 'predefined'
	option predefined_rcode 'NXDOMAIN'

config dns_rule 'dr-disabled'
	option label 'Disabled DNS rule'
	option enabled '0'
	list domain_suffix '.disabled'
	option action 'route'
	option server 'default-dns'
EOF

	sed -i "s|@RULESET_FILE@|$RULESET_FILE|" "$UCI_CONFIG"
	cat > "$RULESET_FILE" <<'EOF'
{ "version": 3, "rules": [ { "ip_cidr": ["203.0.113.0/24"] } ] }
EOF
}

write_standard_mode_case() {
	routing_mode="$1"
	proxy_mode="$2"
	write_common_sections
	cat >> "$UCI_CONFIG" <<EOF

config homeproxy_plus 'config'
	option main_node 'testnode'
	option main_udp_node 'same'
	option dns_server '8.8.8.8'
	option china_dns_server '223.5.5.5'
	option routing_mode '$routing_mode'
	option routing_port 'common'
	option proxy_mode '$proxy_mode'
	option ipv6_support '1'
	option log_level 'warn'
EOF
}

write_node_protocol_case() {
	node_type="$1"
	write_standard_mode_case 'global' 'redirect_tproxy'
	cat >> "$UCI_CONFIG" <<'EOF'

config node 'matrixnode'
	option label 'Matrix Protocol Node'
EOF
	if [ "$node_type" != 'direct' ]; then
		cat >> "$UCI_CONFIG" <<'EOF'
	option address '192.0.2.2'
	option port '443'
EOF
	fi
	case "$node_type" in
	anytls|http|hysteria2|naive|shadowsocks|shadowtls|socks|ssh|trojan|tuic)
		cat >> "$UCI_CONFIG" <<'EOF'
	option password 'matrix-password'
EOF
		;;
	esac
	case "$node_type" in
	http|naive|socks|ssh)
		cat >> "$UCI_CONFIG" <<'EOF'
	option username 'matrix-user'
EOF
		;;
	esac
	uci_suffix=
	case "$node_type" in
	direct)
		uci_suffix="
	option type 'direct'"
		;;
	anytls)
		uci_suffix="
	option type 'anytls'"
		;;
	http)
		uci_suffix="
	option type 'http'"
		;;
	hysteria)
		uci_suffix="
	option type 'hysteria'
	option hysteria_auth_type 'string'
	option hysteria_auth_payload 'matrix-auth'
	option hysteria_obfs_password 'matrix-obfs'
	option hysteria_up_mbps '100'
	option hysteria_down_mbps '100'"
		;;
	hysteria2)
		uci_suffix="
	option type 'hysteria2'
	option hysteria_obfs_type 'salamander'
	option hysteria_obfs_password 'matrix-obfs'
	option hysteria_up_mbps '100'
	option hysteria_down_mbps '100'"
		;;
	naive)
		uci_suffix="
	option type 'naive'
	option naive_insecure_concurrency '2'
	list naive_extra_headers 'X-Device: Matrix'
	list naive_extra_headers 'X-Feature: Naive'
	option naive_stream_receive_window '8 MB'
	option naive_quic '1'
	option naive_quic_congestion_control 'bbr'
	option naive_quic_session_receive_window '16 MB'
	option udp_over_tcp '1'
	option udp_over_tcp_version '2'"
		;;
	shadowsocks)
		uci_suffix="
	option type 'shadowsocks'
	option shadowsocks_encrypt_method 'aes-128-gcm'"
		;;
	shadowtls)
		uci_suffix="
	option type 'shadowtls'
	option shadowtls_version '3'"
		;;
	socks)
		uci_suffix="
	option type 'socks'
	option socks_version '5'"
		;;
	ssh)
		uci_suffix="
	option type 'ssh'"
		;;
	trojan)
		uci_suffix="
	option type 'trojan'"
		;;
	tuic)
		uci_suffix="
	option type 'tuic'
	option uuid '11111111-1111-4111-8111-111111111111'
	option tuic_congestion_control 'cubic'
	option tuic_udp_relay_mode 'native'"
		;;
	wireguard)
		uci_suffix="
	option type 'wireguard'
	list wireguard_local_address '10.0.0.2/32'
	option wireguard_private_key 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA='
	option wireguard_peer_public_key 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA='
	option wireguard_reserved '0,0,0'"
		;;
	vless)
		uci_suffix="
	option type 'vless'
	option uuid '11111111-1111-4111-8111-111111111111'
	option vless_flow 'xtls-rprx-vision'
	option packet_encoding 'xudp'"
		;;
	vmess)
		uci_suffix="
	option type 'vmess'
	option uuid '11111111-1111-4111-8111-111111111111'
	option vmess_encrypt 'auto'
	option packet_encoding 'xudp'"
		;;
	*)
		echo "Unknown node protocol: $node_type" >&2
		exit 1
		;;
	esac
	printf '%s\n' "$uci_suffix" >> "$UCI_CONFIG"
	case "$node_type" in
	anytls|http|hysteria|hysteria2|shadowtls|trojan|tuic|vless|vmess)
		cat >> "$UCI_CONFIG" <<'EOF'
	option tls '1'
	option tls_sni 'example.com'
	option tls_insecure '1'
EOF
		;;
	esac
	sed -i "s/option main_node 'testnode'/option main_node 'matrixnode'/" "$UCI_CONFIG"
}

write_custom_mode_case() {
	proxy_mode="$1"
	write_custom_base
	sed -i "s/option proxy_mode 'redirect_tproxy'/option proxy_mode '$proxy_mode'/" \
		"$UCI_CONFIG"
	cat >> "$UCI_CONFIG" <<'EOF'

config homeproxy_plus 'routing'
	option default_outbound 'direct-out'
	option default_outbound_dns 'default-dns'
EOF
}

write_server_protocol_case() {
	write_common_sections
	cat >> "$UCI_CONFIG" <<EOF

config server 'anytls-server'
	option enabled '1'
	option type 'anytls'
	option port '7001'
	option password 'matrix-password'
	option tls '1'
	option tls_cert_path '$TEST_DIR/server.crt'
	option tls_key_path '$TEST_DIR/server.key'

config server 'http-server'
	option enabled '1'
	option type 'http'
	option port '7002'
	option username 'matrix-user'
	option password 'matrix-password'
	option tls '1'
	option tls_cert_path '$TEST_DIR/server.crt'
	option tls_key_path '$TEST_DIR/server.key'

config server 'hysteria-server'
	option enabled '1'
	option type 'hysteria'
	option port '7003'
	option hysteria_auth_type 'string'
	option hysteria_auth_payload 'matrix-auth'
	option hysteria_obfs_password 'matrix-obfs'
	option hysteria_up_mbps '100'
	option hysteria_down_mbps '100'
	option tls '1'
	option tls_cert_path '$TEST_DIR/server.crt'
	option tls_key_path '$TEST_DIR/server.key'

config server 'hysteria2-server'
	option enabled '1'
	option type 'hysteria2'
	option port '7004'
	option password 'matrix-password'
	option hysteria_obfs_type 'salamander'
	option hysteria_obfs_password 'matrix-obfs'
	option hysteria_up_mbps '100'
	option hysteria_down_mbps '100'
	option tls '1'
	option tls_cert_path '$TEST_DIR/server.crt'
	option tls_key_path '$TEST_DIR/server.key'

config server 'naive-server'
	option enabled '1'
	option type 'naive'
	option port '7005'
	option username 'matrix-user'
	option password 'matrix-password'
	option network 'tcp'
	option tls '1'
	option tls_cert_path '$TEST_DIR/server.crt'
	option tls_key_path '$TEST_DIR/server.key'

config server 'mixed-server'
	option enabled '1'
	option type 'mixed'
	option port '7006'
	option username 'matrix-user'
	option password 'matrix-password'

config server 'shadowsocks-server'
	option enabled '1'
	option type 'shadowsocks'
	option port '7007'
	option shadowsocks_encrypt_method 'aes-128-gcm'
	option password 'matrix-password'

config server 'socks-server'
	option enabled '1'
	option type 'socks'
	option port '7008'
	option username 'matrix-user'
	option password 'matrix-password'

config server 'trojan-server'
	option enabled '1'
	option type 'trojan'
	option port '7009'
	option password 'matrix-password'
	option tls '1'
	option tls_cert_path '$TEST_DIR/server.crt'
	option tls_key_path '$TEST_DIR/server.key'

config server 'tuic-server'
	option enabled '1'
	option type 'tuic'
	option port '7010'
	option uuid '11111111-1111-4111-8111-111111111111'
	option password 'matrix-password'
	option tuic_congestion_control 'cubic'
	option tls '1'
	option tls_cert_path '$TEST_DIR/server.crt'
	option tls_key_path '$TEST_DIR/server.key'

config server 'vless-server'
	option enabled '1'
	option type 'vless'
	option port '7011'
	option uuid '11111111-1111-4111-8111-111111111111'
	option vless_flow 'xtls-rprx-vision'
	option tls '1'
	option tls_cert_path '$TEST_DIR/server.crt'
	option tls_key_path '$TEST_DIR/server.key'

config server 'vmess-server'
	option enabled '1'
	option type 'vmess'
	option port '7012'
	option uuid '11111111-1111-4111-8111-111111111111'
	option vmess_alterid '0'
	option tls '1'
	option tls_cert_path '$TEST_DIR/server.crt'
	option tls_key_path '$TEST_DIR/server.key'
EOF
}

run_generator() {
	HP_CLIENT_CONFIG_OUTPUT="$TEST_DIR/$1.json" \
		ucode -L "$HP_DIR/scripts" $MODULE_ARGS -S "$GENERATOR" 2>&1
}

run_server_generator() {
	HP_SERVER_CONFIG_OUTPUT="$TEST_DIR/$1.json" \
		ucode -L "$HP_DIR/scripts" $MODULE_ARGS -S "$SERVER_GENERATOR" 2>&1
}

pass() {
	echo "PASS: $1"
}

fail() {
	FAILED=$((FAILED + 1))
	echo "FAIL: $1" >&2
}

expect_ok() {
	name="$1"
	shift
	echo "== Case: $name =="
	if output="$(run_generator "$name")"; then
		rc=0
	else
		rc=$?
	fi
	if [ -n "$output" ]; then
		echo "$output" | sed 's/^/    /'
	fi
	if [ $rc -ne 0 ]; then
		fail "$name: generator exited with $rc"
		return
	fi
	if [ ! -s "$TEST_DIR/$name.json" ]; then
		fail "$name: generator produced no JSON file"
		return
	fi
	if ! "$SING_BOX_BIN" check --config "$TEST_DIR/$name.json"; then
		fail "$name: sing-box rejected the generated configuration"
		return
	fi
	if [ "$name" = "custom-full" ] &&
	   ! grep -Eq '"tls_fragment_fallback_delay"[[:space:]]*:[[:space:]]*"500ms"' "$TEST_DIR/$name.json"; then
		fail "$name: expected a 500ms TLS fragment fallback delay"
		return
	fi
	for pattern in "$@"; do
		if ! printf '%s\n' "$output" | grep -q "$pattern"; then
			fail "$name: expected warning not found: $pattern"
			return
		fi
	done
	pass "$name"
}

expect_server_ok() {
	name="$1"
	echo "== Server case: $name =="
	if output="$(run_server_generator "$name")"; then
		rc=0
	else
		rc=$?
	fi
	if [ -n "$output" ]; then
		echo "$output" | sed 's/^/    /'
	fi
	if [ $rc -ne 0 ]; then
		fail "$name: server generator exited with $rc"
		return
	fi
	if [ ! -s "$TEST_DIR/$name.json" ]; then
		fail "$name: server generator produced no JSON file"
		return
	fi
	if ! "$SING_BOX_BIN" check --config "$TEST_DIR/$name.json"; then
		fail "$name: sing-box rejected the generated server configuration"
		return
	fi
	pass "$name"
}

expect_fail() {
	name="$1"
	pattern="$2"
	echo "== Case: $name =="
	if output="$(run_generator "$name")"; then
		rc=0
	else
		rc=$?
	fi
	if [ -n "$output" ]; then
		echo "$output" | sed 's/^/    /'
	fi
	if [ $rc -eq 0 ]; then
		fail "$name: generator unexpectedly succeeded"
		return
	fi
	if ! printf '%s\n' "$output" | grep -q "$pattern"; then
		fail "$name: expected error not found: $pattern"
		return
	fi
	pass "$name"
}

write_bypass_case
expect_ok "bypass-full"

for routing_mode in gfwlist bypass_mainland_china proxy_mainland_china global; do
	for proxy_mode in redirect redirect_tproxy redirect_tun tun; do
		write_standard_mode_case "$routing_mode" "$proxy_mode"
		expect_ok "routing-$routing_mode-proxy-$proxy_mode"
	done
done

for proxy_mode in redirect redirect_tproxy redirect_tun tun; do
	write_custom_mode_case "$proxy_mode"
	expect_ok "routing-custom-proxy-$proxy_mode"
done

for node_type in \
	direct anytls http hysteria hysteria2 shadowsocks shadowtls socks ssh \
	naive trojan tuic wireguard vless vmess; do
	write_node_protocol_case "$node_type"
	expect_ok "node-$node_type"
done
if [ -s "$TEST_DIR/node-naive.json" ] &&
   ! jq -e '
	any(.outbounds[];
		.type == "naive" and
		.insecure_concurrency == 2 and
		.extra_headers == {"X-Device": "Matrix", "X-Feature": "Naive"} and
		.stream_receive_window == "8 MB" and
		.quic == true and
		.quic_congestion_control == "bbr" and
		.quic_session_receive_window == "16 MB" and
		.udp_over_tcp == {"enabled": true, "version": 2} and
		.tls.enabled == true and
		.tls.server_name == null and
		(.tls | has("insecure") | not) and
		(.tls | has("alpn") | not))
   ' "$TEST_DIR/node-naive.json" >/dev/null; then
	fail "node-naive: NaiveProxy fields were not mapped to the sing-box outbound schema"
fi

write_node_protocol_case "naive"
sed -i "/option tls_sni /d; /option tls_insecure /d" "$UCI_CONFIG"
cat >> "$UCI_CONFIG" <<'EOF'
	option tls_insecure '1'
EOF
expect_fail "negative-naive-insecure" "allow insecure is not supported"

write_node_protocol_case "naive"
sed -i "s/list naive_extra_headers 'X-Device: Matrix'/list naive_extra_headers 'invalid-header'/" \
	"$UCI_CONFIG"
expect_fail "negative-naive-header" 'extra headers must use the "Name: value" format'

write_custom_full_case
expect_ok "custom-full" \
	"was converted to a query_type match" \
	"store_rdrc was migrated to store_dns"
if ! jq -e '
	([.outbounds[].tag] | length == (unique | length)) and
	(.route.final == "cfg-testnode_route_one-out") and
	(any(.route.rules[]; .override_address == "1.1.1.1" and .outbound == "cfg-testnode_route_two-out")) and
	(any(.dns.servers[]; .tag == "cfg-route_dns-dns" and .detour == "cfg-testnode_route_two-out")) and
	(any(.outbounds[]; .tag == "cfg-testnode_route_two-out" and .detour == "cfg-testnode_route_one-out")) and
	(any(.outbounds[]; .tag == "cfg-testurltest-out" and .outbounds == ["cfg-testnode-out"])) and
	([.dns.servers[].type] | sort ==
		(["h3", "https", "local", "quic", "tcp", "tls", "udp", "udp", "udp"] | sort)) and
	(any(.route.rules[]; .action == "reject" and .method == "default" and .no_drop == true)) and
	(any(.route.rules[]; .action == "resolve" and .server == "cfg-tcpdns-dns" and
		.strategy == "prefer_ipv4" and .disable_cache == true and .rewrite_ttl == 60 and
		.client_subnet == "198.51.100.0/24")) and
	([.outbounds[] | select(.tag == "cfg-testnode_route_one-out" or .tag == "cfg-testnode-out") |
		del(.tag)] | length == 2 and .[0] == .[1])
' "$TEST_DIR/custom-full.json" >/dev/null; then
	fail "custom-full: shared routing node tags, references or URLTest settings are incorrect"
fi

sed -i "s/Matrix Test Node Route/Renamed Test Route/" "$UCI_CONFIG"
expect_ok "custom-renamed" \
	"was converted to a query_type match" \
	"store_rdrc was migrated to store_dns"
if ! jq -e '.route.final == "cfg-testnode_route_one-out" and
	any(.outbounds[]; .tag == "cfg-testnode_route_one-out")' \
	"$TEST_DIR/custom-renamed.json" >/dev/null; then
	fail "custom-renamed: renaming changed the routing node ID"
fi

write_custom_base
cat >> "$UCI_CONFIG" <<'EOF'

config homeproxy_plus 'routing'
	option default_outbound 'wg_one'
	option default_outbound_dns 'default-dns'

config node 'wg_node'
	option type 'wireguard'
	option address '192.0.2.2'
	option port '51820'
	list wireguard_local_address '10.0.0.2/32'
	option wireguard_private_key 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA='
	option wireguard_peer_public_key 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA='

config routing_node 'wg_one'
	option enabled '1'
	option node 'wg_node'

config routing_node 'wg_two'
	option enabled '1'
	option node 'wg_node'
	option outbound 'wg_one'

config routing_node 'wg_test'
	option enabled '1'
	option node 'urltest'
	list urltest_nodes 'wg_node'
EOF
expect_ok "custom-shared-wireguard"
if ! jq -e '
	(.route.final == "cfg-wg_one-out") and
	([.endpoints[].tag] | sort == ["cfg-wg_node-out", "cfg-wg_one-out", "cfg-wg_two-out"]) and
	(any(.endpoints[]; .tag == "cfg-wg_two-out" and .detour == "cfg-wg_one-out")) and
	(any(.outbounds[]; .tag == "cfg-wg_test-out" and .outbounds == ["cfg-wg_node-out"]))
' "$TEST_DIR/custom-shared-wireguard.json" >/dev/null; then
	fail "custom-shared-wireguard: endpoint tags or references are incorrect"
fi

write_custom_base
cat >> "$UCI_CONFIG" <<'EOF'

config homeproxy_plus 'routing'
	option default_outbound 'direct-out'
	option default_outbound_dns 'default-dns'

config dns_rule 'dr-bad-outbound'
	option label 'Removed outbound item'
	option enabled '1'
	list domain_suffix '.bad'
	option action 'route'
	option server 'default-dns'
	option outbound 'direct-out'
EOF
expect_fail "negative-dns-outbound" "outbound rule item was removed in sing-box 1.14"

write_custom_base
cat >> "$UCI_CONFIG" <<'EOF'

config homeproxy_plus 'routing'
	option default_outbound 'direct-out'
	option default_outbound_dns 'default-dns'

config dns_rule 'dr-bad-combo'
	option label 'Strategy plus query_type'
	option enabled '1'
	list domain_suffix '.bad'
	option action 'route'
	option server 'default-dns'
	option domain_strategy 'prefer_ipv4'
	list query_type 'A'
EOF
expect_fail "negative-strategy-query-type" "cannot be combined with an explicit query_type"

openssl req -x509 -newkey rsa:2048 -nodes \
	-keyout "$TEST_DIR/server.key" \
	-out "$TEST_DIR/server.crt" \
	-subj '/CN=localhost' -days 1 >/dev/null 2>&1
write_server_protocol_case
expect_server_ok "server-protocols"
if [ -s "$TEST_DIR/server-protocols.json" ] &&
   ! jq -e '([.inbounds[].type] | sort) ==
	(["anytls", "http", "hysteria", "hysteria2", "mixed", "naive",
	  "shadowsocks", "socks", "trojan", "tuic", "vless", "vmess"] | sort)' \
		"$TEST_DIR/server-protocols.json" >/dev/null; then
	fail "server-protocols: not all page protocol types were generated"
fi

if [ $FAILED -gt 0 ]; then
	echo "$FAILED case(s) failed; test data was isolated from the real UCI configuration." >&2
	exit 1
fi

echo "All matrix cases passed; test data was isolated from the real UCI configuration."
