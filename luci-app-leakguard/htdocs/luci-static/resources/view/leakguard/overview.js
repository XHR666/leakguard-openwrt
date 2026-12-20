'use strict';
'require view';
'require fs';
'require ui';

return view.extend({
	load: function() {
		return Promise.all([
			fs.read('/tmp/leakguard/status.json').catch(function() { return '{}'; }),
			fs.read('/etc/leakguard.token').catch(function() { return ''; }),
			fs.read('/tmp/leakguard/leakguard.log').catch(function() { return ''; }),
			fs.read('/tmp/leakguard/ui-actions.log').catch(function() { return ''; })
		]);
	},

	render: function(data) {
		var self = this;
		var status = {};
		try { status = JSON.parse(data[0] || '{}'); } catch (e) { status = {}; }
		var token = (data[1] || '').trim();
		var log = data[2] || '';
		var actionLog = data[3] || '';
		var busy = false;

		function text(v) {
			return (v === undefined || v === null || v === '') ? '—' : String(v);
		}
		function yesno(v) { return v === true ? '是' : (v === false ? '否' : '—'); }
		function stateText(s) {
			var map = { OK: '正常', ALLOWED: '已允许', MISMATCH: '不一致', LEAK: '检测到异常（仅告警）', AWG_DOWN: 'AWG 隧道失联', BLOCKED: '已阻断', DIRECT: '直连', UNKNOWN: '未知' };
			return map[s] || text(s);
		}
		function proxySourceText(s) {
			var map = { self_vps: '自建 VPS', kernel_awg: '内核 AWG', airport: '机场', direct: '直连', unknown: '未知' };
			if (s.proxy_source === undefined || s.proxy_source === null || s.proxy_source === '') return '—';
			var key = String(s.proxy_source);
			var label = (s.proxy_source_label !== undefined && s.proxy_source_label !== null && s.proxy_source_label !== '')
				? String(s.proxy_source_label) : (map[key] || '未知');
			return label + '（' + key + '）';
		}
		function proxyChainText(s) {
			var chain = text(s.proxy_chain);
			var node = text(s.proxy_node);
			var type = text(s.proxy_type);
			var parts = [];
			if (chain !== '—') parts.push('链路: ' + chain);
			if (node !== '—') parts.push('节点: ' + node);
			if (type !== '—') parts.push('类型: ' + type);
			return parts.length ? parts.join('；') : '—';
		}
		function line(s) { return String(s || '').slice(-16000); }

		function api(action) {
			return fetch('/cgi-bin/leakguard?action=' + encodeURIComponent(action), {
				cache: 'no-store',
				credentials: 'same-origin',
				headers: token ? { 'Authorization': 'Bearer ' + token } : {}
			})
				.then(function(r) { return r.json(); })
				.then(function(j) {
					if (!j.ok) throw new Error(j.error || 'LeakGuard 请求失败');
					return j;
				});
		}

		function notify(msg, cls) {
			ui.addNotification(null, E('p', {}, msg), cls || 'info');
		}

		var tokenInput = E('input', {
			'type': 'text', 'readonly': 'readonly', 'value': token,
			'style': 'width:100%;font-family:monospace'
		});
		var copyButton = E('button', {
			'class': 'cbi-button cbi-button-neutral',
			'click': function() {
				if (navigator.clipboard) {
					navigator.clipboard.writeText(token).then(function() {
						notify('控制令牌已复制到剪贴板', 'info');
					}).catch(function() { tokenInput.select(); notify('复制失败，已选中文本，请手动复制', 'warning'); });
				} else { tokenInput.select(); notify('已选中文本，请手动复制', 'info'); }
			}
		}, '复制');

		var lastAction = E('div', { 'class': 'cbi-section-descr' }, '尚未执行操作');
		var lastRefresh = E('div', { 'class': 'cbi-section-descr' }, '页面状态来自路由器 /tmp/leakguard/status.json');

		var rowState = E('td', { 'class': 'td' });
		var rowBlocked = E('td', { 'class': 'td' });
		var rowEgress = E('td', { 'class': 'td' });
		var rowDns = E('td', { 'class': 'td' });
		var rowMismatch = E('td', { 'class': 'td' });
		var rowDryRun = E('td', { 'class': 'td' });
		var rowRecoverable = E('td', { 'class': 'td' });
		var rowMode = E('td', { 'class': 'td' });
		var rowProxySource = E('td', { 'class': 'td' });
		var rowProxyChain = E('td', { 'class': 'td' });

		function renderStatus(s) {
			s = s || {};
			rowState.textContent = stateText(s.leak_state);
			rowBlocked.textContent = yesno(s.blocked);
			rowEgress.textContent = text(s.egress_ip) + '  ' + text(s.egress_loc);
			rowDns.textContent = text(s.dns_geo) + '  ' + text(s.dns_ip);
			rowMismatch.textContent = yesno(s.mismatch);
			rowDryRun.textContent = yesno(s.dry_run);
			rowRecoverable.textContent = yesno(s.recoverable);
			rowMode.textContent = text(s.proxy_mode);
			rowProxySource.textContent = proxySourceText(s);
			rowProxyChain.textContent = proxyChainText(s);
			lastRefresh.textContent = '状态读取时间: ' + (s.ts ? new Date(s.ts * 1000).toLocaleString() : '未知') + '；来自路由器 status.json';
		}
		renderStatus(status);

		var statusTable = E('table', { 'class': 'table' }, [
			E('tr', { 'class': 'tr' }, [E('td', { 'class': 'td', 'width': '35%' }, '状态'), rowState]),
			E('tr', { 'class': 'tr' }, [E('td', { 'class': 'td' }, '是否阻断'), rowBlocked]),
			E('tr', { 'class': 'tr' }, [E('td', { 'class': 'td' }, '出口 IP / 地区'), rowEgress]),
			E('tr', { 'class': 'tr' }, [E('td', { 'class': 'td' }, 'DNS 地区 / 服务器'), rowDns]),
			E('tr', { 'class': 'tr' }, [E('td', { 'class': 'td' }, '出口/DNS 不一致'), rowMismatch]),
			E('tr', { 'class': 'tr' }, [E('td', { 'class': 'td' }, 'Dry-run 模式'), rowDryRun]),
			E('tr', { 'class': 'tr' }, [E('td', { 'class': 'td' }, '可恢复'), rowRecoverable]),
			E('tr', { 'class': 'tr' }, [E('td', { 'class': 'td' }, '代理模式'), rowMode]),
			E('tr', { 'class': 'tr' }, [E('td', { 'class': 'td' }, '当前代理来源'), rowProxySource]),
			E('tr', { 'class': 'tr' }, [E('td', { 'class': 'td' }, '代理链路 / 节点'), rowProxyChain])
		]);

		var logPre = E('pre', { 'style': 'white-space:pre-wrap;max-height:240px;overflow:auto;font-size:12px' }, '（空）');
		var actionPre = E('pre', { 'style': 'white-space:pre-wrap;max-height:180px;overflow:auto;font-size:12px' }, '（空）');
		var leasesDiv = E('div', { 'id': 'lg-leases' }, E('em', {}, '正在加载 DHCP 租约…'));

		function updateLogs() {
			Promise.all([
				fs.read('/tmp/leakguard/leakguard.log').catch(function() { return ''; }),
				fs.read('/tmp/leakguard/ui-actions.log').catch(function() { return ''; })
			]).then(function(x) {
				logPre.textContent = line(x[0]) || '（空）';
				actionPre.textContent = line(x[1]) || '（空）';
			});
		}

		function refreshLeases() {
			if (!token) { leasesDiv.innerHTML = ''; leasesDiv.appendChild(E('em', {}, '未配置控制令牌')); return; }
			api('lg_get').then(function(j) {
				leasesDiv.innerHTML = '';
				if (!j.leases || !j.leases.length) { leasesDiv.appendChild(E('em', {}, '当前没有 DHCP 租约')); return; }
				var table = E('table', { 'class': 'table' }, [
					E('tr', { 'class': 'tr' }, [E('th', { 'class': 'th' }, 'IP'), E('th', { 'class': 'th' }, 'MAC'), E('th', { 'class': 'th' }, '主机名')])
				]);
				j.leases.forEach(function(l) {
					table.appendChild(E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td' }, text(l.ip)),
						E('td', { 'class': 'td' }, text(l.mac)),
						E('td', { 'class': 'td' }, text(l.host))
					]));
				});
				leasesDiv.appendChild(table);
			}).catch(function(e) {
				leasesDiv.innerHTML = ''; leasesDiv.appendChild(E('em', {}, '读取 DHCP 租约失败: ' + e.message));
			});
		}
		refreshLeases();

		var buttons = [];
		function setBusy(v) {
			busy = v;
			buttons.forEach(function(b) { b.disabled = v; });
		}
		function run(action, label, expectedBlocked) {
			if (busy) return;
			if (!token) { notify('缺少控制令牌，请先运行路由器安装脚本。', 'danger'); return; }
			setBusy(true);
			lastAction.textContent = '执行中：' + label + '（已向路由器发送请求，等待真实状态…）';
			notify('正在执行：' + label + '…', 'info');
			var started = Date.now();
			return api(action).then(function(j) {
				if (j.status) renderStatus(j.status);
				var actual = (j.status ? j.status.blocked : undefined);
				var ok = (j.ok === true);
				var verified = (j.verified === true);
				if (expectedBlocked !== null && expectedBlocked !== undefined) {
					verified = (actual === expectedBlocked);
				}
				var ms = Date.now() - started;
				var msg;
				if (!ok) { msg = label + ' 执行失败（' + (j.error || '未知错误') + '）'; }
				else if (expectedBlocked !== null && expectedBlocked !== undefined && !verified) {
					msg = label + ' 已提交，但当前状态未变成「' + (expectedBlocked ? '已阻断' : '已允许') + '」' +
						(j.status && j.status.dry_run ? '（DRY_RUN 模式不会真正阻断，状态显示 blocked=' + text(actual) + '）' : '（实际 blocked=' + text(actual) + '）') + '；请查日志。';
				} else { msg = label + ' 完成，已读回真实状态（用时 ' + ms + 'ms）'; }
				lastAction.textContent = '最近操作: ' + label + ' | ' + (verified ? '已核对' : '未核对/未生效') + ' | ' + msg;
				notify(msg, (!ok || !verified) ? 'warning' : 'info');
				updateLogs();
			}).catch(function(e) {
				lastAction.textContent = '最近操作: ' + label + ' | 失败: ' + e.message;
				notify(label + ' 失败：' + e.message, 'danger');
			}).then(function() {
				setBusy(false);
			});
		}

		buttons.push(
			E('button', { 'class': 'cbi-button cbi-button-action', 'click': function() { run('check', '立即检测', null); } }, '立即检测'),
			E('button', { 'class': 'cbi-button cbi-button-positive', 'click': function() { run('allow', '允许', false); } }, '允许'),
			E('button', { 'class': 'cbi-button cbi-button-negative', 'click': function() {
				if (!window.confirm('确认立即执行全网阻断（丢弃局域网到外网的转发流量）？可随时点击「允许」解除。')) return;
				run('block', '阻断', true);
			} }, '阻断'),
			E('button', { 'class': 'cbi-button cbi-button-neutral', 'click': function() {
				if (busy) return;
				setBusy(true);
				api('status').then(function(j) {
					if (j.status) renderStatus(j.status); else renderStatus(j);
					notify('已刷新真实状态', 'info');
				}).catch(function(e) { notify('刷新失败：' + e.message, 'danger'); }).then(function() { setBusy(false); });
			} }, '刷新')
		);

		return E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, 'LeakGuard 防泄漏'),
			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, '当前状态'),
				E('div', { 'class': 'cbi-section-descr' }, '以下数值来自路由器上的真实状态文件；操作后重新读取并核对，不用页面假成功。'),
				statusTable, lastAction, lastRefresh,
				E('div', { 'class': 'cbi-page-actions' }, buttons)
			]),
			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, '控制令牌'),
				E('p', { 'class': 'cbi-section-descr' }, '用于 Android App 的 LeakGuard Token。不要公开或发到聊天。'),
				E('div', { 'style': 'display:flex;gap:8px;align-items:center' }, [tokenInput, copyButton])
			]),
			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, 'DHCP 租约'),
				leasesDiv
			]),
			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, '最近操作日志'),
				actionPre
			]),
			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, 'LeakGuard 运行日志'),
				logPre
			])
		]);
	},

	handleSave: null,
	handleSaveApply: null,
	handleReset: null
});
