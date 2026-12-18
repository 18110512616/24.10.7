/* LuCI 区块：在线升级（供 system/flash 页面内嵌使用）
 * 前端只调用 /usr/sbin/fwupgrade 与 /usr/sbin/fwupgrade-ctl，逻辑全在脚本里。
 */
'use strict';
'require baseclass';
'require fs';
'require ui';
'require poll';

var ctx = {};

function refresh() {
	return fs.exec('/usr/sbin/fwupgrade', ['json']).then(function (res) {
		var d = {};
		try { d = JSON.parse((res.stdout || '{}').trim() || '{}'); } catch (e) {}
		var s = d.state || {};
		var pct = Number(s.percent || 0);

		ctx.statusEl.textContent =
			'当前固件：v' + (d.local_ver || '未知') + '（' + (d.local || '无 /etc/fwver') +
			(d.local_time ? '，' + d.local_time : '') + '）\n' +
			'可用版本：' + (s.build || '点「检查更新」获取') + '\n' +
			'状态：' + (s.state || 'idle') + '  ' + pct + '%  ' + (s.message || '');

		ctx.progressEl.firstChild.style.width = Math.max(0, Math.min(100, pct)) + '%';

		if (ctx.tokenRow) ctx.tokenRow.style.display = (d.token === false) ? '' : 'none';

		// 状态超过 3 分钟没更新，认为任务已中断，停止轮询并提示
		var stale = s.state === 'running' && s.updated &&
			(Date.now() / 1000 - Number(s.updated)) > 180;
		if (stale)
			ctx.statusEl.textContent += '\n（状态超过 3 分钟未更新，任务可能已中断，可重新点「升级」）';

		if (((s.state && s.state !== 'running') || stale) && ctx.polling) {
			ctx.polling = false;
			poll.remove();
		}
	});
}

function saveToken(ev) {
	var inp = document.getElementById('fwtoken');
	var v = (inp && inp.value || '').trim();
	if (!v) { ctx.logEl.style.display = 'block'; ctx.logEl.textContent = '请先粘贴 GitHub 只读 PAT'; return; }
	ctx.logEl.style.display = 'block';
	ctx.logEl.textContent = '正在保存令牌…';
	return fs.write('/etc/fwupgrade.conf', 'FW_TOKEN="' + v + '"\n').then(function () {
		ctx.logEl.textContent = '令牌已保存，开始检查更新…';
		return handleCheck();
	}).catch(function (e) {
		ctx.logEl.textContent = '保存失败：' + (e && e.message ? e.message : e);
	});
}

function startPolling() {
	if (ctx.polling) return;
	ctx.polling = true;
	poll.add(refresh, 3);
}

function handleCheck(ev) {
	ctx.logEl.style.display = 'block';
	ctx.logEl.textContent = '正在检查…';
	return fs.exec('/usr/sbin/fwupgrade', ['check']).then(function (res) {
		ctx.logEl.textContent = (res.stdout || '') + (res.stderr || '');
		return refresh();
	});
}

function handleUpgrade(ev, nokeep) {
	var msg = nokeep
		? '将下载固件并「不保留配置」刷写，/etc/config 会全部重置，确认继续？'
		: '将下载固件并刷写，配置保留，设备随后重启，确认继续？';
	if (!confirm(msg))
		return;

	ctx.logEl.style.display = 'block';
	ctx.logEl.textContent = '正在启动升级任务…';

	// 用户点「升级」就是要重刷远端镜像，即使本地构建号已经相同
	// （脚本默认见本地==远端就跳过，必须显式带 --force 才会真正写盘）
	var args = [ 'start', '--force' ];
	if (nokeep) args.push('--no-keep');

	return fs.exec('/usr/sbin/fwupgrade-ctl', args).then(function (res) {
		ctx.logEl.textContent = (res.stdout || '') + (res.stderr || '') || '已提交，正在后台下载…';
		startPolling();
	}).catch(function (e) {
		ctx.logEl.textContent = '启动升级失败：' + (e && e.message ? e.message : e);
	});
}

return baseclass.extend({
	render: function () {
	ctx.statusEl = E('pre', {
		'style': 'margin:0 0 12px;padding:12px;background:rgba(127,127,127,.12);border-radius:6px;white-space:pre-wrap;font-size:13px;min-height:64px'
	}, [ '正在读取固件版本…' ]);

	ctx.progressEl = E('div', {
		'style': 'height:8px;background:rgba(127,127,127,.2);border-radius:4px;overflow:hidden;margin-bottom:12px'
	}, [
		E('div', { 'style': 'height:100%;width:0%;background:#2f7ed8;transition:width .3s' })
	]);

	ctx.tokenRow = null;

	ctx.logEl = E('pre', {
		'style': 'margin:12px 0 0;padding:10px;background:rgba(127,127,127,.08);border-radius:6px;white-space:pre-wrap;font-size:12px;max-height:260px;overflow:auto;display:none'
	});

	var node = E('div', { 'class': 'cbi-map', 'id': 'fwupgrade-section' }, [
		E('h3', {}, [ '在线升级（整盘刷写）' ]),
		E('div', { 'class': 'cbi-section' }, [
			E('p', { 'style': 'margin:0 0 12px;color:#888' }, [
				'从固件仓的固定 Release 拉取整盘镜像升级。升级会重启设备，期间断网 1~3 分钟。'
			]),
			ctx.statusEl,
			ctx.progressEl,
			E('div', { 'id': 'fwtoken-row', 'style': 'display:none;margin:0 0 12px' }, [
				E('label', { 'style': 'display:block;font-size:12px;color:#c88;margin-bottom:6px' }, [
					'固件仓是私有库，需要一次填一个 GitHub 只读 PAT（保存到 /etc/fwupgrade.conf，刷机后仍保留）'
				]),
				E('div', { 'style': 'display:flex;gap:8px;flex-wrap:wrap' }, [
					E('input', { 'id': 'fwtoken', 'type': 'password', 'placeholder': 'github_pat_...',
						'style': 'flex:1;min-width:220px;padding:6px 8px;border-radius:4px;border:1px solid rgba(127,127,127,.4)' }),
					E('button', { 'class': 'cbi-button cbi-button-save', 'click': function (ev) { return saveToken(ev); } }, [ '保存令牌' ])
				])
			]),
			E('div', { 'style': 'display:flex;gap:8px;flex-wrap:wrap' }, [
				E('button', { 'class': 'cbi-button cbi-button-action', 'click': function (ev) { return handleCheck(ev); } }, [ '检查更新' ]),
				E('button', { 'class': 'cbi-button cbi-button-apply', 'click': function (ev) { return handleUpgrade(ev, false); } }, [ '升级（保留配置）' ]),
				E('button', { 'class': 'cbi-button cbi-button-reset', 'click': function (ev) { return handleUpgrade(ev, true); } }, [ '升级（不保留配置）' ])
			]),
			E('p', { 'style': 'margin:12px 0 0;font-size:12px;color:#c88' }, [
				'注意：整盘写入没有 A/B 分区，刷坏只能靠 PVE 控制台 + installer ISO 救回；' +
				'「不保留配置」会清空 /etc/config（含下载用的 token 配置）。'
			]),
			ctx.logEl
		])
	]);

	ctx.tokenRow = node.querySelector('#fwtoken-row');
	refresh();

	return node;
	}
});
