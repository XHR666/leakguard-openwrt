'use strict';
'require view';
'require fs';
'require ui';

return view.extend({
	load: function() {
		return Promise.all([
			fs.read('/tmp/leakguard/status.json').catch(function() { return '{}'; }),
			fs.read('/etc/leakguard.token').catch(function() { return ''; }),
			fs.read('/tmp/leakguard/leakguard.log').catch(function() { return ''; })
		]);
	},

	render: function(data) {
		var self = this;
		var status = {};
		try { status = JSON.parse(data[0] || '{}'); } catch (e) { status = {}; }
		var token = (data[1] || '').trim();
		var log = data[2] || '';
		if (log.length > 16000)
			log = log.slice(log.length - 16000);

		function text(v) {
			return (v === undefined || v === null || v === '') ? '—' : String(v);
		}

		function api(action) {
			return fetch('/cgi-bin/leakguard?t=' + encodeURIComponent(token) + '&action=' + action,
				{ cache: 'no-store', credentials: 'same-origin' })
				.then(function(r) { return r.json(); })
				.then(function(j) {
					if (!j.ok) throw new Error(j.error || 'LeakGuard request failed');
					return j;
				});
		}

		function refresh() {
			window.location.reload();
		}

		function run(action, label) {
			if (!token) {
				ui.addNotification(null, E('p', {}, 'No token: run the installer first.'), 'danger');
				return;
			}
			return api(action).then(function() {
				ui.addNotification(null, E('p', {}, label + ': OK'), 'info');
				setTimeout(refresh, 400);
			}).catch(function(e) {
				ui.addNotification(null, E('p', {}, label + ': ' + e.message), 'danger');
			});
		}

		var tokenInput = E('input', {
			'type': 'text',
			'readonly': 'readonly',
			'value': token,
			'style': 'width:100%;font-family:monospace'
		});

		var copyButton = E('button', {
			'class': 'cbi-button cbi-button-neutral',
			'click': function() {
				if (navigator.clipboard)
					navigator.clipboard.writeText(token);
				else
					tokenInput.select();
			}
		}, 'Copy');

		var statusTable = E('table', { 'class': 'table' }, [
			E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td', 'width': '35%' }, 'State'),
				E('td', { 'class': 'td' }, text(status.leak_state))
			]),
			E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td' }, 'Blocked'),
				E('td', { 'class': 'td' }, text(status.blocked))
			]),
			E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td' }, 'Egress IP'),
				E('td', { 'class': 'td' }, text(status.egress_ip) + '  ' + text(status.egress_loc))
			]),
			E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td' }, 'DNS'),
				E('td', { 'class': 'td' }, text(status.dns_geo) + '  ' + text(status.dns_ip))
			]),
			E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td' }, 'Mismatch'),
				E('td', { 'class': 'td' }, text(status.mismatch))
			]),
			E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td' }, 'Dry run'),
				E('td', { 'class': 'td' }, text(status.dry_run))
			])
		]);

		var actions = E('div', { 'class': 'cbi-page-actions' }, [
			E('button', { 'class': 'cbi-button cbi-button-action', 'click': function() { run('check', 'Check'); } }, 'Check now'),
			E('button', { 'class': 'cbi-button cbi-button-positive', 'click': function() { run('allow', 'Allow'); } }, 'Allow'),
			E('button', { 'class': 'cbi-button cbi-button-negative', 'click': function() { run('block', 'Block'); } }, 'Block'),
			E('button', { 'class': 'cbi-button cbi-button-neutral', 'click': refresh }, 'Refresh')
		]);

		var leases = E('div', { 'id': 'lg-leases' }, E('em', {}, 'Loading leases…'));
		if (token) {
			api('lg_get').then(function(j) {
				leases.innerHTML = '';
				if (!j.leases || !j.leases.length) {
					leases.appendChild(E('em', {}, 'No DHCP leases.'));
					return;
				}
				var table = E('table', { 'class': 'table' });
				j.leases.forEach(function(l) {
					table.appendChild(E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td' }, text(l.ip)),
						E('td', { 'class': 'td' }, text(l.mac)),
						E('td', { 'class': 'td' }, text(l.host))
					]));
				});
				leases.appendChild(table);
			}).catch(function(e) {
				leases.innerHTML = '';
				leases.appendChild(E('em', {}, 'Lease API: ' + e.message));
			});
		}

		return E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, 'LeakGuard'),
			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, 'Status'),
				statusTable,
				actions
			]),
			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, 'Control token'),
				E('p', { 'class': 'cbi-section-descr' },
					'Use this token in the Android app: LeakGuard Token. Keep it private.'),
				E('div', { 'style': 'display:flex;gap:8px;align-items:center' }, [tokenInput, copyButton])
			]),
			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, 'DHCP leases'),
				leases
			]),
			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, 'Recent log'),
				E('pre', {
					'style': 'white-space:pre-wrap;max-height:360px;overflow:auto;font-size:12px'
				}, log || '(empty)')
			])
		]);
	},

	handleSave: null,
	handleSaveApply: null,
	handleReset: null
});
