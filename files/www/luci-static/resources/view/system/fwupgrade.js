/* LuCI 视图：系统 → 固件升级
 * 前端只调用 /usr/sbin/fwupgrade，所有逻辑（下载/校验/刷写）都在脚本里。
 */
'use strict';
'require view';
'require fs';
'require ui';
'require poll';

return view.extend({
	load: function () {
		return fs.exec('/usr/sbin/fwupgrade', ['json']).then(function (res) {
			try { return JSON.parse((res.stdout || '').trim() || '{}'); }
			catch (e) { return {}; }
		});
	},

	render: function (st) {
		var self = this;

		this.statusEl = E('pre', {
			'style': 'margin:0 0 12px;padding:12px;background:rgba(127,127,127,.12);border-radius:6px;white-space:pre-wrap;font-size:13px;min-height:64px'
		}, [ '本地构建：' + (st.local || '未知') ]);

		this.progressEl = E('div', {
			'style': 'height:8px;background:rgba(127,127,127,.2);border-radius:4px;overflow:hidden;margin-bottom:12px'
		}, [
			E('div', {
				'style': 'height:100%;width:0%;background:#2f7ed8;transition:width .3s'
			})
		]);

		this.logEl = E('pre', {
			'style': 'margin:12px 0 0;padding:10px;background:rgba(127,127,127,.08);border-radius:6px;white-space:pre-wrap;font-size:12px;max-height:260px;overflow:auto;display:none'
		});

		return E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, [ '固件升级' ]),
			E('div', { 'class': 'cbi-section' }, [
				E('p', { 'style': 'margin:0 0 12px;color:#888' }, [
					'从固件仓的固定 Release 拉取整盘镜像升级。升级会重启设备，期间断网 1~3 分钟。'
				]),
				this.statusEl,
				this.progressEl,
				E('div', { 'style': 'display:flex;gap:8px;flex-wrap:wrap' }, [
					E('button', {
						'class': 'cbi-button cbi-button-action',
						'click': ui.createHandlerFn(this, 'handleCheck')
					}, [ '检查更新' ]),
					E('button', {
						'class': 'cbi-button cbi-button-apply',
						'click': ui.createHandlerFn(this, 'handleUpgrade', false)
					}, [ '升级（保留配置）' ]),
					E('button', {
						'class': 'cbi-button cbi-button-reset',
						'click': ui.createHandlerFn(this, 'handleUpgrade', true)
					}, [ '升级（不保留配置）' ])
				]),
				E('p', { 'style': 'margin:12px 0 0;font-size:12px;color:#c88' }, [
					'注意：整盘写入没有 A/B 分区，刷坏只能靠 PVE 控制台 + installer ISO 救回；' +
					'「不保留配置」会清空 /etc/config（含本页下载用的 token 配置）。'
				]),
				this.logEl
			])
		]);
	},

	handleCheck: function () {
		var self = this;
		this.logEl.style.display = 'block';
		this.logEl.textContent = '正在检查…';
		return fs.exec('/usr/sbin/fwupgrade', ['check']).then(function (res) {
			self.logEl.textContent = (res.stdout || '') + (res.stderr || '');
			return self.refresh();
		});
	},

	handleUpgrade: function (nokeep) {
		var self = this;
		var msg = nokeep
			? '将下载固件并「不保留配置」刷写，/etc/config 会全部重置，确认继续？'
			: '将下载固件并刷写，配置保留，设备随后重启，确认继续？';
		if (!confirm(msg))
			return;

		this.logEl.style.display = 'block';
		this.logEl.textContent = '正在启动升级任务…';

		// 交给 fwupgrade-ctl + procd 起后台实例，ubus exec 立即返回，
		// 避开直接跑 apply --detach 时卡满 rpcd 30s 超时的问题
		var args = [ 'start' ];
		if (nokeep) args.push('--no-keep');

		return fs.exec('/usr/sbin/fwupgrade-ctl', args).then(function (res) {
				self.logEl.textContent = (res.stdout || '') + (res.stderr || '') || '已提交，正在后台下载…';
				self.startPolling();
			});
	},

	startPolling: function () {
		var self = this;
		if (this._polling) return;
		this._polling = true;
		poll.add(function () { return self.refresh(); }, 3);
	},

	refresh: function () {
		var self = this;
		return fs.exec('/usr/sbin/fwupgrade', ['json']).then(function (res) {
			var d = {};
			try { d = JSON.parse((res.stdout || '{}').trim() || '{}'); } catch (e) {}
			var s = d.state || {};
			var pct = Number(s.percent || 0);

			self.statusEl.textContent =
				'本地构建：' + (d.local || '未知（无 /etc/fwver）') +
				(d.local_time ? '（' + d.local_time + '）' : '') + '\n' +
				'远端构建：' + (s.build || '未检查') + '\n' +
				'状态：' + (s.state || 'idle') + '  ' + pct + '%  ' + (s.message || '');

			var bar = self.progressEl.firstChild;
			bar.style.width = Math.max(0, Math.min(100, pct)) + '%';

			// 状态超过 3 分钟没更新，认为任务已中断，停止轮询并提示
			var stale = s.state === 'running' && s.updated &&
				(Date.now() / 1000 - Number(s.updated)) > 180;
			if (stale) {
				self.statusEl.textContent += '\n（状态超过 3 分钟未更新，任务可能已中断，可重新点「升级」）';
			}

			if ((s.state && s.state !== 'running') || stale) {
				if (self._polling) {
					self._polling = false;
					poll.remove();
				}
			}
		});
	}
});
