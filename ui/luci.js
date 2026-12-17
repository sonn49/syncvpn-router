'use strict';
'require view';
'require fs';

// SyncVPN — страница LuCI «Службы → SyncVPN». Собирает router/build.py --ui из ui/luci.js + ui/app.css + ui/app.js.

const BIN = '/usr/bin/syncvpn';
const APP_CSS = /*APP_CSS_JSON*/"";

/*APP_JS*/

function run(args) {
	return fs.exec(BIN, args).then(function(r) {
		if (r.code !== 0 && !r.stdout) throw new Error((r.stderr || '').trim().split('\n').pop() || ('код ' + r.code));
		return r.stdout || '';
	});
}

function json(args) {
	return run(args).then(function(out) {
		try { return JSON.parse(out); } catch (e) { throw new Error((out || '').trim().split('\n').pop() || 'некорректный ответ роутера'); }
	});
}

// Тёмная тема LuCI (bootstrap-dark, argon dark…): по цвету фона страницы.
function luciDark() {
	const m = /rgba?\((\d+),\s*(\d+),\s*(\d+)/.exec(getComputedStyle(document.body).backgroundColor || '');
	if (!m) return window.matchMedia && matchMedia('(prefers-color-scheme: dark)').matches;
	return (0.299 * m[1] + 0.587 * m[2] + 0.114 * m[3]) < 110;
}

return view.extend({
	render: function() {
		if (!document.getElementById('syncvpn-css')) {
			const st = document.createElement('style');
			st.id = 'syncvpn-css';
			st.textContent = APP_CSS;
			document.head.appendChild(st);
		}
		const root = E('div', { 'class': 'inluci', 'data-theme': luciDark() ? 'dark' : 'light' });
		window.SyncVPNApp.mount(root, {
			platform: 'openwrt',
			state: function() { return json(['ui-state']); },
			log: function() { return json(['ui-log']); },
			doctor: function() { return json(['doctor', '--json']); },
			job: function(cmd, arg) { return run(arg ? ['ui-job', cmd, arg] : ['ui-job', cmd]).then(function(o) { return { result: o.trim() }; }); },
			save: function(text) {
				const f = '/tmp/syncvpn/ui-save-' + Date.now() + '-' + Math.random().toString(36).slice(2, 8) + '.txt';
				return fs.write(f, text).then(function() { return run(['ui-save', f]); })
					.then(function(o) { return { result: o.trim() }; });
			}
		});
		return root;
	},
	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
