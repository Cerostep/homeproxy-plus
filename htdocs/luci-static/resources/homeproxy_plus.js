/*
 * SPDX-License-Identifier: GPL-2.0-only
 *
 * Copyright (C) 2026 Cerostep
 * Copyright (C) 2022-2025 ImmortalWrt.org
 */

'use strict';
'require baseclass';
'require dom';
'require form';
'require fs';
'require poll';
'require rpc';
'require uci';
'require ui';

function sectionIdForName(name) {
	/* UCI section names cannot contain hyphens. */
	return name.includes('-')
		? 'hph_' + name.replace(/_/g, '_u').replace(/-/g, '_h')
		: name;
}

const callServiceList = rpc.declare({
	object: 'service',
	method: 'list',
	params: ['name'],
	expect: { '': {} }
});

const callServerListenerStatus = rpc.declare({
	object: 'luci.homeproxy_plus',
	method: 'server_listener_status',
	expect: { '': {} }
});

return baseclass.extend({
	getServiceStatus() {
		let service = callServiceList('homeproxy_plus').then(
			(res) => ({ result: res }),
			(err) => ({ error: err?.message || String(err) })
		);
		let listeners = callServerListenerStatus().then(
			(res) => ({ result: res }),
			(err) => ({ error: err?.message || String(err) })
		);

		return Promise.all([service, listeners]).then(([serviceStatus, listenerStatus]) => {
			let instances = serviceStatus.result?.homeproxy_plus?.instances;
			let listenerResult = listenerStatus.result;

			return {
				client_running: serviceStatus.error ? null : !!instances?.['sing-box-c']?.running,
				server_running: serviceStatus.error ? null : !!instances?.['sing-box-s']?.running,
				active_server_count: listenerResult && !listenerResult.error &&
					Number.isInteger(listenerResult.active_server_count)
					? listenerResult.active_server_count
					: null,
				enabled_server_count: listenerResult && !listenerResult.error &&
					Number.isInteger(listenerResult.enabled_server_count)
					? listenerResult.enabled_server_count
					: null,
				service_error: serviceStatus.error || null,
				server_error: listenerStatus.error || listenerResult?.error || null
			};
		});
	},

	updateTabStatus(tabmenu, role, text, state, title) {
		let link = tabmenu.querySelector(`a[href*="/homeproxy_plus/${role}"]`);
		if (!link)
			return;

		let badge = link.querySelector(`.homeproxy-plus-tab-status[data-role="${role}"]`);
		if (!badge) {
			badge = E('span', {
				'class': 'homeproxy-plus-tab-status',
				'data-role': role
			});
			link.appendChild(badge);
		}

		badge.textContent = text;
		badge.classList.toggle('running', state === 'running');
		badge.classList.toggle('disabled', state === 'disabled');
		badge.classList.toggle('unavailable', state === 'unavailable');
		badge.title = title || '';
	},

	renderPageIntro(tabmenu) {
		if (document.getElementById('homeproxy-plus-page-intro'))
			return;

		let intro = E('div', {
			'class': 'cbi-section',
			'id': 'homeproxy-plus-page-intro'
		}, [
			E('style', {}, `
				.homeproxy-plus-title { display: flex; align-items: center; gap: 12px; }
				.homeproxy-plus-title h2 { margin: 0; }
				.homeproxy-plus-tab-status { display: inline-block; margin-left: 5px; padding: 2px 6px; border-radius: 999px; font-size: 11px; font-weight: 600; line-height: 1.4; vertical-align: middle; white-space: nowrap; }
				.homeproxy-plus-tab-status.running { background: #22c55e; color: #fff; }
				.homeproxy-plus-tab-status.disabled, .homeproxy-plus-tab-status.unavailable { background: #e5e7eb; color: #4b5563; }
			`),
			E('div', { 'class': 'homeproxy-plus-title' }, [
				E('h2', {}, _('HomeProxy-Plus'))
			]),
			E('p', {}, _('A plus edition of HomeProxy for OpenWrt / ImmortalWrt, kept in step with verified stable sing-box releases.'))
		]);

		tabmenu.parentNode.insertBefore(intro, tabmenu);

		poll.add(() => this.getServiceStatus().then((status) => {
			if (status.client_running === null) {
				this.updateTabStatus(tabmenu, 'client', _('Status unavailable'),
					'unavailable', status.service_error);
			} else if (status.client_running) {
				this.updateTabStatus(tabmenu, 'client', _('Running'), 'running');
			} else {
				this.updateTabStatus(tabmenu, 'client', _('Disabled'), 'disabled');
			}

			if (status.server_running === null) {
				this.updateTabStatus(tabmenu, 'server', _('Status unavailable'),
					'unavailable', status.service_error);
			} else if (!status.server_running) {
				this.updateTabStatus(tabmenu, 'server', _('Disabled'), 'disabled');
			} else if (status.server_error || status.active_server_count === null) {
				this.updateTabStatus(tabmenu, 'server', _('Status unavailable'),
					'unavailable', status.server_error);
			} else {
				this.updateTabStatus(tabmenu, 'server',
					_('%d active').format(status.active_server_count),
					status.active_server_count > 0 ? 'running' : 'disabled');
			}
		}));
	},

	dns_strategy: {
		'': _('Default'),
		'prefer_ipv4': _('Prefer IPv4'),
		'prefer_ipv6': _('Prefer IPv6'),
		'ipv4_only': _('IPv4 only'),
		'ipv6_only': _('IPv6 only')
	},

	shadowsocks_encrypt_length: {
		/* AEAD */
		'aes-128-gcm': 0,
		'aes-192-gcm': 0,
		'aes-256-gcm': 0,
		'chacha20-ietf-poly1305': 0,
		'xchacha20-ietf-poly1305': 0,
		/* AEAD 2022 */
		'2022-blake3-aes-128-gcm': 16,
		'2022-blake3-aes-256-gcm': 32,
		'2022-blake3-chacha20-poly1305': 32
	},

	shadowsocks_encrypt_methods: [
		/* Stream */
		'none',
		/* AEAD */
		'aes-128-gcm',
		'aes-192-gcm',
		'aes-256-gcm',
		'chacha20-ietf-poly1305',
		'xchacha20-ietf-poly1305',
		/* AEAD 2022 */
		'2022-blake3-aes-128-gcm',
		'2022-blake3-aes-256-gcm',
		'2022-blake3-chacha20-poly1305'
	],

	tls_cipher_suites: [
		'TLS_RSA_WITH_AES_128_CBC_SHA',
		'TLS_RSA_WITH_AES_256_CBC_SHA',
		'TLS_RSA_WITH_AES_128_GCM_SHA256',
		'TLS_RSA_WITH_AES_256_GCM_SHA384',
		'TLS_AES_128_GCM_SHA256',
		'TLS_AES_256_GCM_SHA384',
		'TLS_CHACHA20_POLY1305_SHA256',
		'TLS_ECDHE_ECDSA_WITH_AES_128_CBC_SHA',
		'TLS_ECDHE_ECDSA_WITH_AES_256_CBC_SHA',
		'TLS_ECDHE_RSA_WITH_AES_128_CBC_SHA',
		'TLS_ECDHE_RSA_WITH_AES_256_CBC_SHA',
		'TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256',
		'TLS_ECDHE_ECDSA_WITH_AES_256_GCM_SHA384',
		'TLS_ECDHE_RSA_WITH_AES_128_GCM_SHA256',
		'TLS_ECDHE_RSA_WITH_AES_256_GCM_SHA384',
		'TLS_ECDHE_ECDSA_WITH_CHACHA20_POLY1305_SHA256',
		'TLS_ECDHE_RSA_WITH_CHACHA20_POLY1305_SHA256'
	],

	tls_versions: [
		'1.0',
		'1.1',
		'1.2',
		'1.3'
	],

	CBIStaticList: form.DynamicList.extend({
		__name__: 'CBI.StaticList',

		renderWidget: function(/* ... */) {
			let dl = form.DynamicList.prototype.renderWidget.apply(this, arguments);
			dl.querySelector('.add-item ul > li[data-value="-"]')?.remove();
			(this.missingValues || []).forEach((value) => {
				dl.querySelectorAll('.item').forEach((item) => {
					let stored = item.querySelector('input[type="hidden"]');
					if (stored?.value === value) {
						item.style.opacity = '0.55';
						item.title = _('Node is unavailable');
					}
				});
			});
			return dl;
		}
	}),

	calcStringMD5(e) {
		/* Thanks to https://stackoverflow.com/a/41602636 */
		let h = (a, b) => {
			let c, d, e, f, g;
			c = a & 2147483648;
			d = b & 2147483648;
			e = a & 1073741824;
			f = b & 1073741824;
			g = (a & 1073741823) + (b & 1073741823);
			return e & f ? g ^ 2147483648 ^ c ^ d : e | f ? g & 1073741824 ? g ^ 3221225472 ^ c ^ d : g ^ 1073741824 ^ c ^ d : g ^ c ^ d;
		}, k = (a, b, c, d, e, f, g) => h((a = h(a, h(h(b & c | ~b & d, e), g))) << f | a >>> 32 - f, b),
		l = (a, b, c, d, e, f, g) => h((a = h(a, h(h(b & d | c & ~d, e), g))) << f | a >>> 32 - f, b),
		m = (a, b, c, d, e, f, g) => h((a = h(a, h(h(b ^ c ^ d, e), g))) << f | a >>> 32 - f, b),
		n = (a, b, c, d, e, f, g) => h((a = h(a, h(h(c ^ (b | ~d), e), g))) << f | a >>> 32 - f, b),
		p = a => { let b = '', d = ''; for (let c = 0; c <= 3; c++) d = a >>> 8 * c & 255, d = '0' + d.toString(16), b += d.substr(d.length - 2, 2); return b; };

		let f = [], q, r, s, t, a, b, c, d;
		e = (() => {
			e = e.replace(/\r\n/g, '\n');
			let b = '';
			for (let d = 0; d < e.length; d++) {
				let c = e.charCodeAt(d);
				b += c < 128 ? String.fromCharCode(c) : c < 2048 ? String.fromCharCode(c >> 6 | 192) + String.fromCharCode(c & 63 | 128) :
					String.fromCharCode(c >> 12 | 224) + String.fromCharCode(c >> 6 & 63 | 128) + String.fromCharCode(c & 63 | 128);
			}
			return b;
		})();
		f = (() => {
			let c = e.length, a = c + 8, d = 16 * ((a - a % 64) / 64 + 1), b = Array(d - 1), f = 0, g = 0;
			for (; g < c;) a = (g - g % 4) / 4, f = g % 4 * 8, b[a] |= e.charCodeAt(g) << f, g++;
			a = (g - g % 4) / 4, b[a] |= 128 << g % 4 * 8, b[d - 2] = c << 3, b[d - 1] = c >>> 29;
			return b;
		})();

		a = 1732584193, b = 4023233417, c = 2562383102, d = 271733878;
		for (e = 0; e < f.length; e += 16) {
			q = a, r = b, s = c, t = d;
			a = k(a, b, c, d, f[e +  0],  7, 3614090360), d = k(d, a, b, c, f[e +  1], 12, 3905402710),
			c = k(c, d, a, b, f[e +  2], 17,  606105819), b = k(b, c, d, a, f[e +  3], 22, 3250441966),
			a = k(a, b, c, d, f[e +  4],  7, 4118548399), d = k(d, a, b, c, f[e +  5], 12, 1200080426),
			c = k(c, d, a, b, f[e +  6], 17, 2821735955), b = k(b, c, d, a, f[e +  7], 22, 4249261313),
			a = k(a, b, c, d, f[e +  8],  7, 1770035416), d = k(d, a, b, c, f[e +  9], 12, 2336552879),
			c = k(c, d, a, b, f[e + 10], 17, 4294925233), b = k(b, c, d, a, f[e + 11], 22, 2304563134),
			a = k(a, b, c, d, f[e + 12],  7, 1804603682), d = k(d, a, b, c, f[e + 13], 12, 4254626195),
			c = k(c, d, a, b, f[e + 14], 17, 2792965006), b = k(b, c, d, a, f[e + 15], 22, 1236535329),
			a = l(a, b, c, d, f[e +  1],  5, 4129170786), d = l(d, a, b, c, f[e +  6],  9, 3225465664),
			c = l(c, d, a, b, f[e + 11], 14,  643717713), b = l(b, c, d, a, f[e +  0], 20, 3921069994),
			a = l(a, b, c, d, f[e +  5],  5, 3593408605), d = l(d, a, b, c, f[e + 10],  9,   38016083),
			c = l(c, d, a, b, f[e + 15], 14, 3634488961), b = l(b, c, d, a, f[e +  4], 20, 3889429448),
			a = l(a, b, c, d, f[e +  9],  5,  568446438), d = l(d, a, b, c, f[e + 14],  9, 3275163606),
			c = l(c, d, a, b, f[e +  3], 14, 4107603335), b = l(b, c, d, a, f[e +  8], 20, 1163531501),
			a = l(a, b, c, d, f[e + 13],  5, 2850285829), d = l(d, a, b, c, f[e +  2],  9, 4243563512),
			c = l(c, d, a, b, f[e +  7], 14, 1735328473), b = l(b, c, d, a, f[e + 12], 20, 2368359562),
			a = m(a, b, c, d, f[e +  5],  4, 4294588738), d = m(d, a, b, c, f[e +  8], 11, 2272392833),
			c = m(c, d, a, b, f[e + 11], 16, 1839030562), b = m(b, c, d, a, f[e + 14], 23, 4259657740),
			a = m(a, b, c, d, f[e +  1],  4, 2763975236), d = m(d, a, b, c, f[e +  4], 11, 1272893353),
			c = m(c, d, a, b, f[e +  7], 16, 4139469664), b = m(b, c, d, a, f[e + 10], 23, 3200236656),
			a = m(a, b, c, d, f[e + 13],  4,  681279174), d = m(d, a, b, c, f[e +  0], 11, 3936430074),
			c = m(c, d, a, b, f[e +  3], 16, 3572445317), b = m(b, c, d, a, f[e +  6], 23,   76029189),
			a = m(a, b, c, d, f[e +  9],  4, 3654602809), d = m(d, a, b, c, f[e + 12], 11, 3873151461),
			c = m(c, d, a, b, f[e + 15], 16,  530742520), b = m(b, c, d, a, f[e +  2], 23, 3299628645),
			a = n(a, b, c, d, f[e +  0],  6, 4096336452), d = n(d, a, b, c, f[e +  7], 10, 1126891415),
			c = n(c, d, a, b, f[e + 14], 15, 2878612391), b = n(b, c, d, a, f[e +  5], 21, 4237533241),
			a = n(a, b, c, d, f[e + 12],  6, 1700485571), d = n(d, a, b, c, f[e +  3], 10, 2399980690),
			c = n(c, d, a, b, f[e + 10], 15, 4293915773), b = n(b, c, d, a, f[e +  1], 21, 2240044497),
			a = n(a, b, c, d, f[e +  8],  6, 1873313359), d = n(d, a, b, c, f[e + 15], 10, 4264355552),
			c = n(c, d, a, b, f[e +  6], 15, 2734768916), b = n(b, c, d, a, f[e + 13], 21, 1309151649),
			a = n(a, b, c, d, f[e +  4],  6, 4149444226), d = n(d, a, b, c, f[e + 11], 10, 3174756917),
			c = n(c, d, a, b, f[e +  2], 15,  718787259), b = n(b, c, d, a, f[e +  9], 21, 3951481745),
			a = h(a, q), b = h(b, r), c = h(c, s), d = h(d, t);
		}
		return (p(a) + p(b) + p(c) + p(d)).toLowerCase();
	},

	decodeBase64Str(str) {
		if (!str)
			return null;

		/* Thanks to luci-app-ssr-plus */
		str = str.replace(/-/g, '+').replace(/_/g, '/');
		let padding = (4 - str.length % 4) % 4;
		if (padding)
			str = str + Array(padding + 1).join('=');

		return decodeURIComponent(Array.prototype.map.call(atob(str), (c) =>
			'%' + ('00' + c.charCodeAt(0).toString(16)).slice(-2)
		).join(''));
	},

	getBuiltinFeatures() {
		const callGetSingBoxFeatures = rpc.declare({
			object: 'luci.homeproxy_plus',
			method: 'singbox_get_features',
			expect: { '': {} },
			reject: true
		});

		return callGetSingBoxFeatures().then((features) => {
			if (!features || typeof features !== 'object')
				throw new Error(_('Invalid sing-box capabilities response'));

			if (typeof features.with_utls !== 'boolean')
				throw new Error(features.error ||
					_('Sing-box capabilities response is missing uTLS support information (fields: %s)')
						.format(Object.keys(features).join(', ') || _('none')));

			return features;
		}).catch((err) => {
			ui.addNotification(null, E('p',
				_('Failed to query sing-box capabilities: %s').format(err)));
			return {};
		});
	},

	generateRand(type, length) {
		let byteArr;
		if (['base64', 'hex'].includes(type))
			byteArr = crypto.getRandomValues(new Uint8Array(length));
		switch (type) {
			case 'base64':
				/* Thanks to https://stackoverflow.com/questions/9267899 */
				return btoa(String.fromCharCode.apply(null, byteArr));
			case 'hex':
				return Array.from(byteArr, (byte) =>
					(byte & 255).toString(16).padStart(2, '0')
				).join('');
			case 'uuid':
				/* Thanks to https://stackoverflow.com/a/2117523 */
				return ([1e7]+-1e3+-4e3+-8e3+-1e11).replace(/[018]/g, (c) =>
					(c ^ crypto.getRandomValues(new Uint8Array(1))[0] & 15 >> c / 4).toString(16)
				);
			default:
				return null;
		};
	},

	loadDefaultLabel(uciconfig, ucisection) {
		let label = uci.get(uciconfig, ucisection, 'label');
		if (label) {
			return label;
		} else {
			uci.set(uciconfig, ucisection, 'label', ucisection);
			return ucisection;
		}
	},

	loadModalTitle(title, addtitle, uciconfig, ucisection) {
		let label = uci.get(uciconfig, ucisection, 'label');
		return label ? title + ' » ' + label : addtitle;
	},

	renderSectionAdd(section, extra_class) {
		if (!section.addremove)
			return E([]);

		let uciconfig = section.uciconfig || section.map.config;
		let title = section.titleFn('addbtntitle') || _('Add');
		let nameEl = E('input', {
			'type': 'text',
			'class': 'cbi-section-create-name',
			'disabled': section.map.readonly || null
		});
		let el = E('div', { 'class': 'cbi-section-create' }, [
			E('div', {}, nameEl),
			E('button', {
				'class': 'cbi-button cbi-button-add',
				'title': title,
				'click': ui.createHandlerFn(section, (ev) => {
					if (nameEl.classList.contains('cbi-input-invalid'))
						return;

					return section.handleAdd(ev, nameEl.value);
				}),
				'disabled': true
			}, [ title ])
		]);

		if (extra_class)
			el.classList.add(extra_class);

		section.handleAdd = function(ev, name) {
			if (typeof name !== 'string' || !/^[a-zA-Z0-9_-]+$/.test(name))
				throw new Error(_('Expecting: %s').format(_('valid UCI identifier')));

			let id = sectionIdForName(name);
			if (uci.get(uciconfig, id))
				throw new Error(_('Expecting: %s').format(_('unique UCI identifier')));

			let section_id = this.map.data.add(uciconfig, this.sectiontype, id);
			if (id !== name)
				this.map.data.set(uciconfig, section_id, 'label', name);

			let mapNode = this.getPreviousModalMap();
			let prevMap = mapNode ? dom.findClassInstance(mapNode) : this.map;
			prevMap.addedSection = section_id;
			return this.renderMoreOptionsModal(section_id);
		};

		if (section.map.readonly !== true)
			ui.addValidator(nameEl, 'string', true, (v) => {
				let button = el.querySelector('.cbi-section-create > .cbi-button-add');

				if (!v) {
					button.disabled = true;
					return true;
				} else if (!/^[a-zA-Z0-9_-]+$/.test(v)) {
					button.disabled = true;
					return _('Expecting: %s').format(_('valid UCI identifier'));
				} else if (uci.get(uciconfig, sectionIdForName(v))) {
					button.disabled = true;
					return _('Expecting: %s').format(_('unique UCI identifier'));
				} else {
					button.disabled = null;
					return true;
				}
			}, 'blur', 'keyup');

		return el;
	},

	uploadCertificate(_option, type, filename, ev) {
		const callWriteCertificate = rpc.declare({
			object: 'luci.homeproxy_plus',
			method: 'certificate_write',
			params: ['filename'],
			expect: { '': {} }
		});

		return ui.uploadFile('/tmp/homeproxy_plus_certificate.tmp', ev.target)
		.then(L.bind((_btn, res) => {
			return L.resolveDefault(callWriteCertificate(filename), {}).then((ret) => {
				if (ret.result === true)
					ui.addNotification(null, E('p', _('Your %s was successfully uploaded. Size: %sB.').format(type, res.size)));
				else
					ui.addNotification(null, E('p', _('Failed to upload %s, error: %s.').format(type, ret.error)));
			});
		}, this, ev.target))
		.catch((e) => { ui.addNotification(null, E('p', e.message)) });
	},

	validateBase64Key(length, section_id, value) {
		/* Thanks to luci-proto-wireguard */
		if (section_id && value)
			if (value.length !== length || !value.match(/^(?:[A-Za-z0-9+\/]{4})*(?:[A-Za-z0-9+\/]{2}==|[A-Za-z0-9+\/]{3}=)?$/) || value[length-1] !== '=')
				return _('Expecting: %s').format(_('valid base64 key with %d characters').format(length));

		return true;
	},

	validateCertificatePath(section_id, value) {
		if (section_id && value)
			if (!value.match(/^(\/etc\/homeproxy_plus\/certs\/|\/etc\/acme\/|\/etc\/ssl\/).+$/))
				return _('Expecting: %s').format(_('/etc/homeproxy_plus/certs/..., /etc/acme/..., /etc/ssl/...'));

		return true;
	},

	validatePortRange(section_id, value) {
		if (section_id && value) {
			value = value.match(/^(\d+)?\:(\d+)?$/);
			if (value && (value[1] || value[2])) {
				if (!value[1])
					value[1] = 0;
				else if (!value[2])
					value[2] = 65535;

				if (value[1] < value[2] && value[2] <= 65535)
					return true;
			}

			return _('Expecting: %s').format( _('valid port range (port1:port2)'));
		}

		return true;
	},

	validateUniqueValue(uciconfig, ucisection, ucioption, section_id, value) {
		if (section_id) {
			if (!value)
				return _('Expecting: %s').format(_('non-empty value'));
			if (ucioption === 'node' && value === 'urltest')
				return true;

			let duplicate = false;
			uci.sections(uciconfig, ucisection, (res) => {
				if (res['.name'] !== section_id)
					if (res[ucioption] === value)
						duplicate = true
			});
			if (duplicate)
				return _('Expecting: %s').format(_('unique value'));
		}

		return true;
	},

	validateUUID(section_id, value) {
		if (section_id) {
			if (!value)
				return _('Expecting: %s').format(_('non-empty value'));
			else if (value.match('^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$') === null)
				return _('Expecting: %s').format(_('valid uuid'));
		}

		return true;
	}
});
