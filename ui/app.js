/* SyncVPN Router Web UI. Built via router/build.py --ui. */
(function () {
"use strict";

const COUNTRIES = { at: "Австрия", ca: "Канада", ch: "Швейцария", de: "Германия", ee: "Эстония", es: "Испания", fi: "Финляндия", fr: "Франция",
  gb: "Великобритания", jp: "Япония", kz: "Казахстан", lt: "Литва", lv: "Латвия", ng: "Нигерия", nl: "Нидерланды",
  no: "Норвегия", pl: "Польша", ru: "Россия", se: "Швеция", sg: "Сингапур", tr: "Турция", us: "США" };
const PROTO = { hy2: "Hysteria2", reality: "VLESS Reality", xhttp: "XHTTP · CDN", ws: "WebSocket", vless: "VLESS", trojan: "Trojan", shadowsocks: "Shadowsocks", vmess: "VMess" };
const JOBS = { update: "Обновляю подписку…", restart: "Перезапускаю VPN…", check: "Проверяю VPN…", doctor: "Запускаю диагностику…", "ui-apply": "Применяю настройки…",
  ping: "Проверяю задержку серверов…", on: "Включаю VPN…", off: "Выключаю VPN…", "ui-key": "Проверяю новый ключ…",
  edition: "Меняю режим: ставлю ядро и перезапускаю VPN…" };
const DONE = { update: "Подписка обновлена", restart: "VPN перезапущен", check: "VPN работает", doctor: "Диагностика завершена", "ui-apply": "Применено",
  ping: "Задержка проверена", on: "VPN включён", off: "VPN выключен", "ui-key": "Ключ применён", edition: "Режим сменён" };
const TABS = [["servers", "Серверы"], ["rules", "Правила"], ["journal", "Журнал"], ["devices", "Устройства"], ["settings", "Настройки"]];

const I = {
  power: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round"><path d="M12 3v8"/><path d="M6.3 6.8a8 8 0 1 0 11.4 0"/></svg>',
  refresh: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M20 11a8 8 0 1 0-2.3 5.7"/><path d="M20 4v7h-7"/></svg>',
  bolt: '<svg viewBox="0 0 24 24" fill="currentColor"><path d="M13 2 4 14h7l-1 8 9-12h-7z"/></svg>',
  check: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"><path d="m5 12 5 5 9-10"/></svg>'
};
const LOGO = '<svg class="logo" viewBox="0 0 36 26" aria-hidden="true"><g transform="translate(6.5) skewX(-14)"><rect class="a" x="9" width="20" height="11.5" rx="5.75"/><rect class="b" y="14.5" width="20" height="11.5" rx="5.75"/></g></svg>';

// ─── Мелочи ───
function el(tag, attrs) {
  const e = document.createElement(tag);
  const a = attrs || {};
  for (const k in a) {
    const v = a[k];
    if (v == null || v === false) continue;
    if (k === "class") e.className = v;
    else if (k === "text") e.textContent = v;
    else if (k === "html") e.innerHTML = v;
    else if (k.slice(0, 2) === "on") e.addEventListener(k.slice(2), v);
    else if (k === "style") e.style.cssText = v;
    else if (k === "value") e.value = v;
    else if (k in e && typeof v !== "string") e[k] = v;
    else e.setAttribute(k, v === true ? "" : v);
  }
  for (let i = 2; i < arguments.length; i++) add(e, arguments[i]);
  return e;
}
function add(e, k) {
  if (k == null || k === false) return;
  if (Array.isArray(k)) { k.forEach((x) => add(e, x)); return; }
  e.append(k instanceof Node ? k : String(k));
}
function fill(e) { e.textContent = ""; for (let i = 1; i < arguments.length; i++) add(e, arguments[i]); return e; }
function icon(name) { return el("span", { html: I[name], style: "display:inline-flex" }); }
function ls(k, v) { try { if (v === undefined) return localStorage.getItem("svpn." + k); localStorage.setItem("svpn." + k, v); } catch (e) { return null; } }
function ago(ts, now) {
  if (!ts) return "—";
  const s = Math.max(0, now - ts);
  if (s < 60) return "только что";
  if (s < 3600) return Math.floor(s / 60) + " мин назад";
  if (s < 86400) return Math.floor(s / 3600) + " ч назад";
  return Math.floor(s / 86400) + " дн назад";
}
function dur(s) {
  if (s == null) return "—";
  if (s < 60) return "меньше минуты";
  if (s < 3600) return Math.floor(s / 60) + " мин";
  if (s < 86400) return Math.floor(s / 3600) + " ч " + Math.floor((s % 3600) / 60) + " мин";
  return Math.floor(s / 86400) + " дн " + Math.floor((s % 86400) / 3600) + " ч";
}
function clock(ts) {
  const d = new Date(ts * 1000), n = new Date(), p = (x) => (x < 10 ? "0" : "") + x;
  const t = p(d.getHours()) + ":" + p(d.getMinutes());
  return d.toDateString() === n.toDateString() ? t : p(d.getDate()) + "." + p(d.getMonth() + 1) + " " + t;
}
function date(ts) { const d = new Date(ts * 1000), p = (x) => (x < 10 ? "0" : "") + x; return p(d.getDate()) + "." + p(d.getMonth() + 1) + "." + d.getFullYear(); }
function bytes(n) {
  if (n == null) return "—";
  const u = ["Б", "КБ", "МБ", "ГБ", "ТБ"]; let i = 0;
  while (n >= 1024 && i < u.length - 1) { n /= 1024; i++; }
  return (n >= 100 || i === 0 ? Math.round(n) : n.toFixed(1)) + " " + u[i];
}
function rate(bps) {
  if (!bps || bps < 1) return "0 Кбит/с";
  const b = bps * 8;
  if (b < 1e6) return Math.round(b / 1e3) + " Кбит/с";
  return (b / 1e6 >= 100 ? Math.round(b / 1e6) : (b / 1e6).toFixed(1)) + " Мбит/с";
}
// Заголовки подписки бывают «base64:…» (как у Happ).
function b64text(s) {
  if (!s || s.indexOf("base64:") !== 0) return s || "";
  try { return new TextDecoder().decode(Uint8Array.from(atob(s.slice(7)), (c) => c.charCodeAt(0))); } catch (e) { return ""; }
}
// Флаги-эмодзи Windows не рисует (видны буквы) — тогда показываем код страны плашкой.
const FLAGS_OK = (function () {
  try {
    const c = document.createElement("canvas"); c.width = c.height = 20;
    const x = c.getContext("2d"); x.textBaseline = "top"; x.font = "16px sans-serif"; x.fillText("\u{1F1E9}\u{1F1EA}", 0, 0);
    const d = x.getImageData(0, 0, 20, 20).data;
    for (let i = 0; i < d.length; i += 4) if (d[i + 3] > 50 && (Math.abs(d[i] - d[i + 1]) > 30 || Math.abs(d[i + 1] - d[i + 2]) > 30)) return true;
    return false;
  } catch (e) { return true; }
})();
function splitFlag(name) {
  const m = /^((?:\uD83C[\uDDE6-\uDDFF]){2})\s*/.exec(name || "");
  return m ? [m[1], name.slice(m[0].length)] : ["", name || ""];
}
function flagEl(f) {
  if (!f) return null;
  if (FLAGS_OK) return el("span", { class: "flag", text: f });
  const cc = Array.from(f).map((c) => String.fromCharCode(c.codePointAt(0) - 0x1F1E6 + 65)).join("");
  return el("span", { class: "flag code", text: cc });
}
function nameEl(name) { const p = splitFlag(name); return [flagEl(p[0]), el("span", { text: p[1] || name })]; }
function msClass(ms) { return ms == null ? "bad" : ms < 150 ? "ok" : ms < 350 ? "warn" : "bad"; }
function ipv4ToInt(v) {
  return v.split(".").reduce((n, octet) => ((n << 8) | Number(octet)) >>> 0, 0);
}
function intToIpv4(n) {
  return [(n >>> 24) & 255, (n >>> 16) & 255, (n >>> 8) & 255, n & 255].join(".");
}
function validDevice(s) {
  if (/^([0-9a-f]{2}:){5}[0-9a-f]{2}$/i.test(s)) return true;
  const m = /^(\d{1,3}(?:\.\d{1,3}){3})(?:\/(\d{1,2}))?$/.exec(s);
  if (!m || !m[1].split(".").every((n) => Number(n) <= 255)) return false;
  if (!m[2]) return true;
  const bits = Number(m[2]);
  if (bits > 32) return false;
  const mask = bits === 0 ? 0 : (-1 << (32 - bits)) >>> 0;
  return ((ipv4ToInt(m[1]) & mask) >>> 0) === ipv4ToInt(m[1]);
}
function normDevice(s) {
  const t = (s || "").trim();
  if (/^([0-9a-f]{2}:){5}[0-9a-f]{2}$/i.test(t)) return t.toLowerCase();
  const m = /^(\d{1,3}(?:\.\d{1,3}){3})\/(\d{1,2})$/.exec(t);
  if (!m || Number(m[2]) > 32 || !m[1].split(".").every((n) => Number(n) <= 255)) return t;
  const bits = Number(m[2]);
  const mask = bits === 0 ? 0 : (-1 << (32 - bits)) >>> 0;
  return intToIpv4((ipv4ToInt(m[1]) & mask) >>> 0) + "/" + bits;
}
function addDeviceRule(list, raw) {
  const v = normDevice(raw);
  if (!validDevice(v)) return { ok: false, value: v };
  if (!list.some((x) => x.toLowerCase() === v.toLowerCase())) list.push(v);
  return { ok: true, value: v };
}

function inSubnet(ip, rule) {
  if (!ip || !rule.includes("/") || !validDevice(rule) || !/^\d{1,3}(?:\.\d{1,3}){3}$/.test(ip) || !validDevice(ip)) return false;
  const [addr, bits] = rule.split("/");
  const mask = Number(bits) === 0 ? 0 : (-1 << (32 - Number(bits))) >>> 0;
  return ((ipv4ToInt(ip) & mask) >>> 0) === ((ipv4ToInt(addr) & mask) >>> 0);
}

function deviceRoute(mode, rules, device) {
  const subnet = rules.find((x) => inSubnet(device.ip, x));
  const listed = !!subnet || rules.some((x) => x === device.ip || (device.mac && x.toLowerCase() === device.mac.toLowerCase()));
  return { via: mode === "only" ? listed : !listed, subnet };
}

// Строка списка как её поймёт модуль: ссылка → адрес сайта, кириллица → punycode, без www.
function normSite(line) {
  let s = (line || "").trim();
  if (!s || s[0] === "#" || /^(full|domain|keyword|regexp):/.test(s)) return s;
  if (/^[0-9.]+(\/\d+)?$/.test(s) || /^[0-9a-f]*:[0-9a-f:]*(\/\d+)?$/i.test(s)) return s;
  s = s.replace(/^\*\./, "");
  try { s = new URL(/^[a-z][a-z0-9+.-]*:\/\//i.test(s) ? s : "http://" + s).hostname; } catch (e) { /* как есть */ }
  return s.toLowerCase().replace(/^www\./, "").replace(/\.$/, "");
}
function normList(text) { const seen = new Set(); return (text || "").split("\n").map(normSite).filter((s) => s && !seen.has(s) && seen.add(s)); }
// xn--… обратно в кириллицу для показа (RFC 3492).
function punyLabel(label) {
  const base = 36, tmin = 1, tmax = 26;
  const adapt = (delta, num, first) => {
    delta = first ? Math.floor(delta / 700) : delta >> 1; delta += Math.floor(delta / num);
    let k = 0; while (delta > 455) { delta = Math.floor(delta / 35); k += base; }
    return k + Math.floor(36 * delta / (delta + 38));
  };
  const s = label.slice(4); let out = [], n = 128, i = 0, bias = 72, p = 0;
  const d = s.lastIndexOf("-");
  if (d >= 0) { out = Array.from(s.slice(0, d)); p = d + 1; }
  while (p < s.length) {
    const old = i;
    for (let w = 1, k = base; ; k += base) {
      if (p >= s.length) return label;
      const c = s.charCodeAt(p++);
      const digit = c >= 48 && c <= 57 ? c - 22 : c >= 97 && c <= 122 ? c - 97 : c >= 65 && c <= 90 ? c - 65 : base;
      if (digit >= base) return label;
      i += digit * w;
      const t = k <= bias ? tmin : k >= bias + tmax ? tmax : k - bias;
      if (digit < t) break;
      w *= base - t;
    }
    bias = adapt(i - old, out.length + 1, old === 0); n += Math.floor(i / (out.length + 1)); i %= out.length + 1;
    out.splice(i++, 0, String.fromCodePoint(n));
  }
  return out.join("");
}
function showSite(s) {
  return /xn--/i.test(s) ? s.split(".").map((l) => { const m = /^((?:full|domain):)?(xn--.*)$/i.exec(l); return m ? (m[1] || "") + punyLabel(m[2].toLowerCase()) : l; }).join(".") : s;
}
function showList(text) { return (text || "").split("\n").map(showSite).join("\n"); }
// googlevideo.com из rr3---sn-x.googlevideo.com: правило на сайт целиком полезнее, чем на один узел.
function validSource(s) {
  const v = (s || "").trim();
  return /^https:\/\/[^\s/]+\/\S+$/.test(v) || /^(vless|hysteria2|hy2|trojan|ss|vmess):\/\/[^\s#]{6,}(#.*)?$/i.test(v);
}
function safeHref(u) { return typeof u === "string" && /^https?:\/\//i.test(u) ? u : ""; }
function platformLabel(s) {
  if (s.platform === "openwrt") return "OpenWrt" + (s.fw_backend === "ipt" ? " (fw3/iptables)" : " (fw4/nftables)");
  if (s.platform === "keenetic") return s.keenetic_mode === "xkeen" ? "Keenetic + XKeen" : "Keenetic (автономный)";
  if (s.platform === "merlin") return "Asuswrt-Merlin";
  if (s.platform === "padavan") return "Padavan";
  if (s.platform === "mikrotik") return "MikroTik RouterOS";
  if (s.platform === "linux") return "Linux Gateway";
  return s.platform || "Router";
}
function canDevices(s) { return s.can_devices !== undefined ? !!s.can_devices : s.platform === "openwrt"; }
function baseDomain(host) {
  const p = host.toLowerCase().replace(/^www\./, "").split(".");
  if (p.length <= 2 || /^\d+$/.test(p[p.length - 1])) return p.join(".");
  const two = p[p.length - 1].length === 2 && /^(co|com|net|org|gov|edu|ac|msk|spb)$/.test(p[p.length - 2]);
  return p.slice(two ? -3 : -2).join(".");
}

// ─── Приложение ───
function mount(root, io) {
  if (typeof root._syncvpnDestroy === "function") root._syncvpnDestroy();
  let destroyed = false;
  let onboardKey = "", replacementKey = "";
  let S = null, tab = ls("tab") || "servers", waiting = null, firstPing = true, pollT = null, logT = null, pollSeq = 0, netErr = "";
  let rules = null, rulesSaved = "", devs = null, devsSaved = "", logData = null, logFilter = "", logKind = "all";
  let lastOut = null, lastAt = 0, hist = [], speed = { up: 0, down: 0, dup: 0, ddown: 0 };
  let sortByPing = ls("sort") === "ping", lteOpen = ls("lte") === "1", busyServer = null, pingOne = null, keyForm = false, docItems = null, docBusy = false;
  const toastBox = el("div", { class: "toasts" });

  root.classList.add("svpn");
  const view = el("div", { class: "wrap" });
  root.replaceChildren(view, toastBox);

  function toast(text, kind) {
    const t = el("div", { class: "toast " + (kind || "") }, text);
    toastBox.append(t); setTimeout(() => t.remove(), kind === "bad" ? 7000 : 3500);
  }

  // ─── Данные ───
  function refresh() {
    clearTimeout(pollT);
    if (destroyed) return Promise.resolve();
    const seq = ++pollSeq;
    return io.state().then((st) => {
      if (destroyed || seq !== pollSeq) return;
      netErr = "";
      onState(st);
    }).catch((e) => {
      if (destroyed || seq !== pollSeq) return;
      const msg = String(e.message || e);
      if (!S) view.replaceChildren(el("div", { class: "card" }, el("b", { text: "Нет связи с роутером" }), el("div", { class: "muted", text: msg })));
      else if (netErr !== msg) { netErr = msg; softRender(); }
    }).then(() => {
      if (destroyed || seq !== pollSeq) return;
      const busy = S && S.job && S.job.running;
      pollT = setTimeout(refresh, busy || waiting ? 1500 : document.hidden ? 15000 : 3000);
    });
  }
  function onState(st) {
    const nowMs = Date.now();
    // Скорость: разница счётчиков ядра между опросами.
    const out = st.metrics && st.metrics.out;
    if (out && st.obmap) {
      const sum = { up: 0, down: 0, dup: 0, ddown: 0 };
      for (const t in out) {
        const k = (st.obmap[t] || {}).k;
        if (k === "vpn") { sum.up += out[t].uplink || 0; sum.down += out[t].downlink || 0; }
        else if (k === "direct") { sum.dup += out[t].uplink || 0; sum.ddown += out[t].downlink || 0; }
      }
      if (lastOut && nowMs > lastAt) {
        const dt = (nowMs - lastAt) / 1000;
        for (const k in sum) speed[k] = Math.max(0, (sum[k] - lastOut[k]) / dt);
        hist.push([speed.down, speed.up]); if (hist.length > 40) hist.shift();
      }
      lastOut = sum; lastAt = nowMs;
    }
    S = st;
    if (st.source_kind === "pending" && tab !== "settings") tab = "servers";
    if (waiting && waiting.id !== null) {
      const match = st.job.id === waiting.id && (st.job.cmd || "").split(" ")[0] === waiting.cmd;
      if (match && !st.job.running && st.job.rc != null) finishJob();
      else if (st.job.id > waiting.id || nowMs - waiting.at > 180000) {
        waiting = null; busyServer = null; pingOne = null;
        toast("Нет результата операции. Проверьте состояние роутера перед повтором.", "bad");
        render();
      }
    }
    if (rules === null || (rules && !rulesDirty() && rulesSaved !== rulesKey(fromState()))) resetRules();
    if (devs === null || (devs && !devsDirty() && devsSaved !== devsKey(devsFromState()))) resetDevs();
    if (firstPing && !waiting && st.source_kind !== "pending" && st.running && !st.off && (st.servers || []).length && !st.job.running) {
      firstPing = false;
      if (!st.ping || !st.ping.at || st.now - st.ping.at > 1800 || (st.updated && st.ping.at < st.updated)) runJob("ping", "", { silent: true });
    }
    softRender();
  }
  function finishJob() {
    const w = waiting, j = S.job; waiting = null; busyServer = null; pingOne = null;
    const lines = (j.log || "").trim().split("\n").filter(Boolean);
    if (j.rc === 0) { if (!w.silent) toast(w.done || DONE[w.cmd] || "Готово", "ok"); }
    else toast((w.label || "Не получилось") + ": " + (lines[lines.length - 1] || "ошибка"), "bad");
    if (j.rc === 0) {
      if (w.rulesKey != null) rulesSaved = w.rulesKey;
      if (w.devsKey != null) devsSaved = w.devsKey;
      if (w.cmd === "ui-key") { keyForm = false; onboardKey = replacementKey = ""; }
    }
    if (w.rulesKey != null || w.devsKey != null || w.cmd === "ui-key") render();
    if (w.then) w.then(j.rc);
  }
  // После смены сервера, включения и перезапуска — сразу проверить выход, чтобы «Выход: …» не показывал прошлый сервер.
  function recheck(rc) { if (rc === 0) setTimeout(() => runJob("check", "", { silent: true }), 400); }
  function runJob(cmd, arg, opt) {
    if (waiting || (S && S.job.running)) { toast("Роутер ещё занят предыдущим действием — секунду", "bad"); return Promise.resolve(false); }
    clearTimeout(pollT); pollSeq++;
    waiting = Object.assign({ cmd: cmd, id: null, at: Date.now() }, opt || {});
    render();
    return io.job(cmd, arg || "").then((r) => {
      const res = (r && r.result) || "";
      if (/busy/.test(res)) { waiting = null; busyServer = pingOne = null; render(); toast("Роутер ещё занят предыдущим действием — секунду", "bad"); refresh(); return false; }
      const m = /started\s+(\d+)/.exec(res);
      if (!m) throw new Error("Роутер не подтвердил запуск");
      waiting.id = Number(m[1]);
      return refresh().then(() => true);
    }).catch((e) => { waiting = null; busyServer = pingOne = null; render(); toast("Не получилось: " + e.message, "bad"); refresh(); return false; });
  }
  function save(text, opt) {
    if (waiting || S.job.running) { toast("Роутер занят, дождитесь результата", "bad"); return Promise.resolve(false); }
    clearTimeout(pollT); pollSeq++;
    waiting = Object.assign({ cmd: "ui-apply", id: null, at: Date.now() }, opt || {});
    render();
    return io.save(text).then((r) => {
      const res = (r && r.result) || "";
      let ok = false;
      if (/^unchanged\s*$/.test(res)) {
        if (waiting.rulesKey != null) rulesSaved = waiting.rulesKey;
        if (waiting.devsKey != null) devsSaved = waiting.devsKey;
        waiting = null; ok = true; if (!(opt && opt.quietSame)) toast("Без изменений"); }
      else if (/busy/.test(res)) { waiting = null; busyServer = pingOne = null; render(); toast("Роутер ещё занят предыдущим действием — секунду", "bad"); }
      else if (/started/.test(res)) {
        ok = true;
        const m = /started\s+(\d+)/.exec(res);
        if (!m) throw new Error("Роутер не подтвердил запуск");
        waiting.id = Number(m[1]);
        if (!(opt && opt.cmd) && /^key=/m.test(text)) waiting.cmd = "ui-key";
      } else { waiting = null; busyServer = pingOne = null; render(); toast("Не сохранилось: " + (res.split("\n").pop() || "ошибка"), "bad"); }
      return refresh().then(() => ok);
    }).catch((e) => { waiting = null; busyServer = pingOne = null; render(); toast("Не сохранилось: " + e.message, "bad"); render(); refresh(); return false; });
  }

  // ─── Справочники ───
  function servers() { return (S && S.servers) || []; }
  function byHost(host) { return servers().find((s) => s.host === host && !s.lte) || servers().find((s) => s.host === host); }
  function hostName(host) {
    const s = servers().find((x) => x.host === host && !x.lte); if (s) return s.name;
    const m = /^([a-z]{2})(\d+)\./.exec(host || "");
    return m ? (COUNTRIES[m[1]] || m[1].toUpperCase()) + " " + m[1].toUpperCase() + "-" + m[2] : "резерв через CDN";
  }
  function route(tag) {
    if (!tag) return ["—", "dir"];
    const o = (S.obmap || {})[tag] || {};
    if (tag === "direct" || o.k === "direct") return ["напрямую", "dir"];
    if (o.k === "block") return ["заблокировано", "blk"];
    const s = servers().find((x) => x.tag === tag);
    if (s) return [s.name, "vpn"];
    if (o.k === "vpn") return [hostName(o.host), "vpn"];
    if (o.k === "loop") return [o.host ? hostName(o.host) : "Автовыбор", "vpn"];
    return [tag, "vpn"];
  }

  // ─── Отрисовка ───
  function render() {
    if (!S) return;
    view.replaceChildren(...[header(), hero(), banners(), tabsBar(), body()].filter(Boolean));
  }
  // Опрос раз в 3 с: пока человек печатает или открыто меню строки — меняем только живые цифры наверху.
  function softRender() {
    if (!S) return;
    const ae = document.activeElement, typing = ae && view.contains(ae) && /INPUT|TEXTAREA|SELECT/.test(ae.tagName) && ae.type !== "checkbox" && ae.type !== "radio";
    const menu = !floatMenu.hidden;
    const heroEl = view.querySelector(".hero-card");
    if ((typing || menu || (tab === "rules" && rulesDirty()) || (tab === "devices" && devsDirty())) && heroEl) {
      if (!(typing && heroEl.contains(ae))) heroEl.replaceWith(hero());
      const bw = view.querySelector(".banners-wrap");
      if (bw) bw.replaceWith(banners());
      return;
    }
    render();
  }
  function header() {
    return el("div", { class: "top" }, el("span", { class: "brand", html: (S.off ? LOGO.replace('class="logo"', 'class="logo off"') : LOGO) + '<span class="word">syncvpn</span>' }), el("span", { class: "where", text: "на роутере" }),
      el("span", { class: "ver", text: "модуль " + S.version + " · Xray " + (S.xray || "—") }));
  }
  function runDoctor() {
    if (!io.doctor || docBusy) return;
    docBusy = true; render();
    io.doctor().then((items) => { docItems = Array.isArray(items) ? items : []; }).catch((e) => { toast("Диагностика: " + e.message, "bad"); })
      .then(() => { docBusy = false; render(); });
  }
  function hero() {
    if (S.source_kind === "pending") {
      const busy = !!waiting || !!(S.job && S.job.running), trial = safeHref(S.trial_url);
      return el("div", { class: "card hero-card onboard" },
        el("div", { class: "title", text: "Подключите VPN на роутере" }),
        el("div", { class: "muted", text: "Вставьте ссылку подписки или любой ключ (VLESS, Hysteria2, Trojan, Shadowsocks, VMess). Все функции — Автовыбор, Hysteria2 и обход LTE — проверены и гарантированно работают с SyncVPN." }),
        el("div", { class: "row" },
          el("input", { class: "inp grow", id: "svpn-onboard-key", value: onboardKey, oninput: (e) => { onboardKey = e.target.value; }, placeholder: "https://… или vless:// / hy2:// / trojan:// / ss://", autocomplete: "off", disabled: busy }),
          el("button", { class: "btn accent", disabled: busy, onclick: () => {
            const url = (view.querySelector("#svpn-onboard-key").value || "").trim();
            if (!validSource(url)) { toast("Нужна ссылка подписки https://… или ключ vless://, hy2://, trojan://, ss://, vmess://", "bad"); return; }
            save("key=" + url + "\n", { cmd: "ui-key", done: "Ключ подключён", label: "Ключ не подошёл", then: recheck });
          } }, busy ? el("span", { class: "spin" }) : null, "Подключить")),
        trial ? el("div", { class: "row trial-row" },
          el("a", { class: "btn", href: trial, target: "_blank", rel: "noopener noreferrer", text: "Получить бесплатный тест SyncVPN" }),
          el("span", { class: "muted small", text: "Условия теста и продления указаны в Telegram" })) : null);
    }
    const bypass = S.intercept === false;
    const empty = canDevices(S) && S.devmode === "only" && !(S.only || "").split("\n").some((x) => validDevice(x.trim()));
    const on = S.running && !S.off && !bypass, jobOn = S.job.running && /^(on|off|restart)$/.test((S.job.cmd || "").split(" ")[0]);
    const pw = el("button", { class: "power " + (S.off ? "" : (!S.running || bypass || S.health === "fail") ? "bad" : "on"), html: I.power, disabled: S.platform === "mikrotik" || !!waiting || !!jobOn,
      title: S.platform === "mikrotik" ? "Управление маршрутом в RouterOS" : S.off ? "Включить VPN" : "Выключить VPN",
      onclick: () => {
        if (S.off) runJob("on", "", { label: "Не включился" });
        else if (confirm("Выключить VPN? Весь интернет дома пойдёт напрямую — и после перезагрузки роутера тоже, пока не включите здесь же.")) runJob("off", "");
      } });
    let state, s1, s2 = null;
    if (S.off) { state = "VPN выключен"; s1 = el("div", { class: "sub1 muted", text: "Весь интернет идёт напрямую. Нажмите кнопку, чтобы включить." }); }
    else if (!S.running) { state = el("span", { style: "color:var(--bad)", text: "VPN не запущен" }); s1 = el("div", { class: "sub1 muted", text: "Проверьте диагностику или нажмите «Перезапустить» в настройках." }); }
    else {
      state = bypass ? "Перехват трафика не работает" : empty ? "Для VPN не выбраны устройства"
        : S.health === "fail" ? "VPN не отвечает" : S.health === "ok" ? "VPN работает" : "VPN запущен";
      const auto = !S.pick || S.pick_missing || S.pick_down;
      s1 = el("div", { class: "sub1" }, auto ? [el("b", { text: "Автовыбор" }), S.auto_now ? [" → ", nameEl(S.auto_now)] : ""] : [el("b", {}, nameEl(S.pick))]);
      if (bypass || empty) s1 = el("div", { class: "sub1 muted", text: bypass ? "Устройства могут выходить напрямую. Проверьте подключение в настройках." : "Выберите устройства на вкладке «Устройства»." });
      s1.querySelectorAll(".flag").forEach((f) => (f.style.marginRight = "4px"));
      const c = bypass || empty || (S.health === "fail" && S.check && S.check.ok) ? null : S.check;
      s2 = el("div", { class: "sub2" }, c ? (c.ok ? ["Выход: ", /^[A-Z]{2}$/i.test(c.loc || "") ? [flagEl(String.fromCodePoint.apply(null, c.loc.toUpperCase().split("").map((x) => 0x1F1E6 + x.charCodeAt(0) - 65))), " "] : "",
        c.value, c.ms ? " · " + c.ms + " мс" : "", " · ", el("span", { class: "nowrap", text: ago(c.at, S.now) }), " · "] : [el("span", { style: "color:var(--bad)", text: "проверка не прошла " + ago(c.at, S.now) }), " · "]) : "",
        el("a", { text: waiting && waiting.cmd === "check" ? "проверяю…" : "проверить", onclick: () => runJob("check", "", { label: "Проверка не прошла" }) }));
    }
    const sp = el("div", { class: "speed" });
    if (on && S.metrics) {
      add(sp, [el("div", {}, el("span", { class: "l", text: "через VPN " }), el("b", { text: "↓ " + rate(speed.down) })),
        el("div", { class: "l", text: "↑ " + rate(speed.up) + (speed.ddown > 1000 ? " · напрямую ↓ " + rate(speed.ddown) : "") }), spark()]);
    }
    const card = el("div", { class: "card hero-card" }, el("div", { class: "hero" }, pw, el("div", { class: "grow" }, el("div", { class: "state" }, state), s1, s2), sp), subLine());
    return card;
  }
  function spark() {
    if (hist.length < 2) return null;
    const max = Math.max(1, ...hist.map((h) => Math.max(h[0], h[1])));
    const path = (i) => hist.map((h, k) => (k ? "L" : "M") + (k * 140 / 39).toFixed(1) + " " + (29 - h[i] / max * 27).toFixed(1)).join(" ");
    return el("span", { html: '<svg class="spark" viewBox="0 0 140 30" preserveAspectRatio="none"><path d="' + path(0) + '"/><path class="u" d="' + path(1) + '"/></svg>' });
  }
  function subLine() {
    const u = S.sub || {}, items = [];
    if (u.expire > 0) {
      const left = Math.floor((u.expire - S.now) / 86400);
      items.push(el("div", { class: "it" }, el("span", { text: "Подписка до" }),
        el("b", { style: left < 3 ? "color:var(--bad)" : left < 7 ? "color:var(--warn)" : "", text: date(u.expire) + (left >= 0 ? " · " + left + " дн" : " · закончилась") })));
    } else if (u.expire === 0) items.push(el("div", { class: "it" }, el("span", { text: "Подписка" }), el("b", { text: "бессрочно" })));
    if (u.download != null) {
      const used = (u.upload || 0) + (u.download || 0);
      const it = el("div", { class: "it" }, el("span", { text: "Трафик" }), el("b", { text: bytes(used) + " из " + (u.total > 0 ? bytes(u.total) : "∞") }));
      if (u.total > 0) { const p = Math.min(100, used / u.total * 100); it.append(el("div", { class: "bar" }, el("i", { class: p > 90 ? "bad" : p > 75 ? "warn" : "", style: "width:" + p.toFixed(1) + "%" }))); }
      items.push(it);
    }
    const upd = waiting && waiting.cmd === "update";
    // «Обновлена» и кнопка — одним куском, чтобы на телефоне кнопка не уезжала на свою строку.
    items.push(el("div", { class: "upd" }, el("div", { class: "it" }, el("span", { text: "Обновлена" }), el("b", { text: ago(S.updated, S.now) })),
      el("button", { class: "iconbtn" + (upd ? " spinning" : ""), html: I.refresh, title: "Обновить подписку сейчас", disabled: !!S.job.running,
        onclick: () => runJob("update", "", { label: "Подписка не обновилась" }) })));
    const renew = u.renew && /^https?:/.test(u.renew) ? el("a", { href: u.renew, target: "_blank", rel: "noopener noreferrer", class: "small", style: "margin-left:auto", text: b64text(u.renew_text) || "Продлить" }) : null;
    return el("div", { class: "subline" }, items, renew);
  }
  function banners() {
    const out = [];
    if (netErr) out.push(el("div", { class: "banner bad" }, el("div", {}, el("b", { text: "Нет связи с роутером" }), " — пробую снова… (" + netErr + ")")));
    if (S.notice) out.push(el("div", { class: "banner bad" }, el("div", {}, el("b", { text: "Сообщение сервера: " }), S.notice)));
    if (S.clock_ok === false) out.push(el("div", { class: "banner bad" }, el("div", {}, el("b", { text: "Системное время роутера сбито" }),
      " — TLS и VPN не будут работать, пока часы не синхронизируются по NTP.")));
    if (S.platform === "mikrotik") out.push(el("div", { class: "banner info", text: "Состояние относится к контейнеру. После проверки VPN включите нужные адреса в syncvpn_clients. Перед остановкой отключите их в RouterOS." }));
    if (S.offload_warn) out.push(el("div", { class: "banner warn" }, el("div", {}, el("b", { text: "Аппаратное ускорение: " }), S.offload_warn)));
    else if (S.flow_offloading) out.push(el("div", { class: "banner warn" }, el("div", {}, el("b", { text: "Включён Flow Offloading" }),
      " — он может мешать прозрачному прокси (TPROXY) или пускать часть трафика мимо VPN. Выключите его в настройках межсетевого экрана.")));
    if (S.fw_mode === "redirect" && !S.off && S.source_kind !== "pending") out.push(el("div", { class: "banner info" }, el("div", {}, el("b", { text: "Режим совместимости REDIRECT: " }),
      "перехватываются TCP и DNS. UDP/443 блокируется, приложения могут перейти на TCP. Другие UDP-соединения могут идти напрямую.")));
    if (S.pick_down && S.pick) out.push(el("div", { class: "banner warn" }, el("div", {}, el("b", { text: "«" + S.pick + "» не отвечает" }),
      " с " + clock(S.pick_down) + " — пока работает «Автовыбор». Вернусь на него сам, как только он оживёт.")));
    if (S.pick_missing) out.push(el("div", { class: "banner warn" }, el("div", {}, "Выбранного сервера «" + S.pick_missing + "» больше нет в подписке — работает «Автовыбор».")));
    if (S.update_error) out.push(el("div", { class: "banner warn" }, el("div", {}, el("b", { text: "Последнее обновление: " }), S.update_error)));
    const ann = b64text((S.sub || {}).announce).trim();
    if (ann && ls("ann") !== String(ann.length) + ann.slice(0, 40)) {
      const b = el("div", { class: "banner info" }, el("div", { style: "white-space:pre-line", text: ann }),
        el("span", { class: "x", text: "✕", title: "Скрыть", onclick: () => { ls("ann", String(ann.length) + ann.slice(0, 40)); b.remove(); } }));
      out.push(b);
    }
    return el("div", { class: "banners-wrap" }, out);
  }
  function tabsBar() {
    return el("div", { class: "tabs" }, TABS.filter((t) => S.source_kind !== "pending" || ["servers", "settings"].includes(t[0])).map((t) => el("button", { class: "tab" + (tab === t[0] ? " on" : ""), onclick: () => { tab = t[0]; ls("tab", tab); render(); if (tab === "journal") loadLog(); } },
      t[1], t[0] === "servers" ? el("span", { class: "cnt", text: servers().length || "" }) : t[0] === "rules" && rulesDirty() ? el("span", { class: "cnt", text: "●" }) : null)));
  }
  function body() {
    if (tab === "rules") return rulesTab();
    if (tab === "journal") return journalTab();
    if (tab === "devices") return devicesTab();
    if (tab === "settings") return settingsTab();
    return serversTab();
  }

  // ─── Серверы ───
  function serversTab() {
    if (S.source_kind === "pending") {
      return el("div", { class: "card" },
        el("div", { class: "empty", text: "После подключения ключа или подписки выше здесь появятся серверы, «Автовыбор» и проверка задержки." }));
    }
    const ping = S.ping || {}, list = servers(), pick = S.pick_missing ? "" : S.pick || "", lite = S.edition === "lite", oh = obsByHost();
    const pinging = waiting && waiting.cmd === "ping" && !pingOne;
    const tb = el("div", { class: "toolbar" },
      el("button", { class: "btn primary", disabled: !!S.job.running || !S.running, onclick: () => runJob("ping", "", { done: "Задержка проверена", label: "Проверка не прошла" }) },
        pinging ? el("span", { class: "spin" }) : icon("bolt"), pinging ? "Проверяю…" : lite ? "Проверить" : "Проверить все"),
      el("select", { class: "sel", onchange: (e) => { sortByPing = e.target.value === "ping"; ls("sort", sortByPing ? "ping" : "list"); render(); } },
        el("option", { value: "list", text: "Как в подписке", selected: !sortByPing }), el("option", { value: "ping", text: "Быстрые сверху", selected: sortByPing })),
      el("span", { class: "muted small note", text: lite
        ? "Лёгкий режим: пинг — у «Автовыбора» и выбранного сервера; у серверов «Автовыбора» «≈» — время подключения по замеру ядра. Остальные меряет полный режим (Настройки)."
        : ping.at ? "Пинг — отклик через сервер, проверено " + ago(ping.at, S.now) + ". Наведите на цифру — время первого подключения." : "Пинг — отклик через сервер по открытому соединению." }));
    const cards = [autoCard(pick === "" || S.pick_down)];
    const msOf = (s) => (ping.servers || {})[s.name] ?? (lite ? oh[s.host] : undefined) ?? 1e9;
    const sorted = (arr) => sortByPing ? arr.slice().sort((a, b) => msOf(a) - msOf(b)) : arr;
    sorted(list.filter((s) => !s.lte)).forEach((s) => cards.push(srvCard(s, pick === s.name && !S.pick_down, ping)));
    const lte = sorted(list.filter((s) => s.lte));
    const out = [tb, el("div", { class: "grid" }, cards)];
    if (lte.length) {
      out.push(el("div", { role: "button", tabindex: "0", onkeydown: activateCard, class: "grp", onclick: () => { lteOpen = !lteOpen; ls("lte", lteOpen ? "1" : "0"); render(); } },
        el("b", { text: (lteOpen ? "▾ " : "▸ ") + "Обход LTE (" + lte.length + ")" }), "— для роутера с SIM-картой, когда оператор пускает только к разрешённым сайтам"));
      if (lteOpen || lte.some((s) => s.name === pick)) out.push(el("div", { class: "grid" }, lte.map((s) => srvCard(s, pick === s.name && !S.pick_down, ping))));
    }
    if (!list.length) out.push(el("div", { class: "empty", text: "Список серверов придёт со следующим обновлением подписки." }));
    out.push(el("div", { class: "hint", style: "margin-top:12px", text: S.fallback
      ? "Выбранный сервер перестал отвечать — роутер сам временно переключится на «Автовыбор» и вернётся, когда сервер оживёт (Настройки)."
      : "Выбранный вручную сервер роутер сам не меняет (Настройки → «Если выбранный сервер не отвечает»)." }));
    return el("div", {}, out);
  }
  function msBadge(ms, cold, tag) {
    const ping = S.ping || {};
    const busy = pingOne === tag && waiting;
    const has = ms !== undefined && ping.at;
    const b = el("button", { class: "ms " + (has ? msClass(ms) : ""), title: has && cold != null ? "Первое подключение: " + cold + " мс. Нажмите — проверить ещё раз" : "Нажмите — проверить",
      onclick: (e) => { e.stopPropagation(); if (waiting || S.job.running) return; pingOne = tag; runJob("ping", tag, { silent: true }); } },
      busy ? el("span", { class: "spin" }) : has ? (ms == null ? "нет ответа" : ms + " мс") : "—");
    return b;
  }
  function autoCard(sel) {
    const ping = S.ping || {}, obs = (S.metrics && S.metrics.obs) || {}, om = S.obmap || {};
    const chips = [], seen = new Set();
    Object.keys(obs).sort().forEach((t) => {
      const o = om[t] || {}, nm = o.host ? hostName(o.host) : t;
      if (seen.has(nm)) return; seen.add(nm);
      const p = splitFlag(nm);
      chips.push(el("span", { class: (nm === S.auto_now ? "cur" : "") + (obs[t].alive ? "" : " dead"), title: obs[t].alive ? "Отвечает" + (obs[t].delay ? ", " + obs[t].delay + " мс по замеру ядра" : "") : "Сейчас не отвечает" },
        flagEl(p[0]), " ", p[1] || nm));
    });
    if (!chips.length) (S.pool || []).forEach((p) => { const nm = hostName(p.slice(p.indexOf(":") + 1)); if (!seen.has(nm)) { seen.add(nm); chips.push(el("span", {}, nameEl(nm))); } });
    return el("div", { role: "button", tabindex: "0", onkeydown: activateCard, class: "srv auto" + (sel ? " sel" : "") + (busyServer === "" ? " busy" : ""), onclick: () => choose("") },
      sel ? el("span", { class: "chk", html: I.check }) : null,
      el("div", { class: "nm" }, icon("bolt"), el("span", { text: "Автовыбор" }), el("span", { class: "muted small", style: "font-weight:400", text: "· рекомендуем" })),
      el("div", { class: "ft" }, el("span", { class: "pr", text: S.auto_now ? "Сейчас: " + S.auto_now : "Сам берёт самый быстрый из этих и переключается, если тот перестал отвечать" }),
        msBadge(ping.auto, ping.auto_cold, "auto")),
      chips.length ? el("div", { class: "pool" }, chips) : null);
  }
  function activateCard(e) {
    if (e.target === e.currentTarget && (e.key === "Enter" || e.key === " ")) {
      e.preventDefault(); e.currentTarget.click();
    }
  }
  function srvCard(s, sel, ping) {
    // Лёгкий режим: вход замера есть только у выбранного сервера (даже «упавшего»); у остальных — замер ядра, если сервер в «Автовыборе».
    const own = S.edition !== "lite" || (S.pick === s.name && !S.pick_missing);
    return el("div", { role: "button", tabindex: "0", onkeydown: activateCard, class: "srv" + (sel ? " sel" : "") + (busyServer === s.name ? " busy" : ""), title: s.host, onclick: () => choose(s.name) },
      sel ? el("span", { class: "chk", html: I.check }) : null,
      el("div", { class: "nm" }, nameEl(s.name)),
      el("div", { class: "ft" }, el("span", { class: "pr", text: PROTO[s.proto] || s.proto || "" }),
        own ? msBadge((ping.servers || {})[s.name], (ping.cold || {})[s.name], s.tag) : obsBadge(obsByHost()[s.host])));
  }
  // Задержка по замеру ядра (observatory «Автовыбора»: новое подключение раз в 45 с) — по адресу сервера.
  function obsByHost() {
    const obs = (S.metrics && S.metrics.obs) || {}, om = S.obmap || {}, m = {};
    for (const t in obs) {
      const o = om[t] || {}, d = obs[t].delay;
      if (o.host && obs[t].alive && d > 0 && d < 60000) m[o.host] = Math.min(m[o.host] || 1e9, d);
    }
    return m;
  }
  function obsBadge(ms) {
    return el("span", { class: "ms " + (ms ? msClass(ms) : ""), style: "cursor:default",
      title: ms ? "Время подключения по замеру ядра: сервер в «Автовыборе», ядро проверяет его само" : "В лёгком режиме задержку меряем только у выбранного сервера — выберите его или включите полный режим (Настройки)" },
      ms ? "≈" + ms + " мс" : "—");
  }
  function choose(name) {
    const cur = S.pick || "";
    if (name === cur && !(name && S.pick_down)) return;
    if (waiting || S.job.running) { toast("Роутер ещё занят предыдущим действием — секунду", "bad"); return; }
    busyServer = name;
    save("server=" + name + "\n", { done: name ? "Сервер: " + name : "Автовыбор включён", label: "Не переключилось", quietSame: true, then: recheck })
      .then(() => { if (!waiting) busyServer = null; render(); });
  }

  // ─── Правила ───
  function fromState() {
    const via = (S.via || "").split("\n").map((l) => l.trim()).filter((l) => l && l[0] !== "#").map((l) => { const p = l.split(/\s+/); return { site: showSite(p[0]), host: p[1] || "" }; });
    return { mode: S.mode || "all", proxy: showList(S.proxy).trim(), direct: showList(S.direct).trim(), block: showList(S.block).trim(), via: via };
  }
  function rulesKey(r) { return JSON.stringify([r.mode, normList(r.proxy), normList(r.direct), normList(r.block), r.via.filter((v) => normSite(v.site) || v.host).map((v) => normSite(v.site) + " " + v.host)]); }
  function resetRules() { rules = fromState(); rulesSaved = rulesKey(rules); }
  function rulesDirty() { return rules && rulesKey(rules) !== rulesSaved; }
  function rulesText(r) {
    return ["mode=" + r.mode, "[direct]"].concat(normList(r.direct), "[proxy]", normList(r.proxy), "[block]", normList(r.block), "[via]",
      r.via.filter((v) => normSite(v.site) && v.host).map((v) => normSite(v.site) + " " + v.host)).join("\n") + "\n";
  }
  function saveRules(msg) {
    if (rules.via.some((v) => Boolean(normSite(v.site)) !== Boolean(v.host))) {
      toast("В разделе «Через конкретный сервер» укажите и сайт, и сервер (или уберите неполную строку)", "bad");
      return Promise.resolve(false);
    }
    return save(rulesText(rules), { rulesKey: rulesKey(rules), done: msg || "Правила применены", label: "Правила не применились" });
  }
  function rulesTab() {
    const r = rules, mode = (v, title, descr) => el("label", { class: "opt" + (r.mode === v ? " on" : "") },
      el("input", { type: "radio", name: "svpn-mode", checked: r.mode === v, onchange: () => { r.mode = v; render(); } }),
      el("div", {}, el("b", { text: title }), el("span", { text: descr })));
    const ta = (key, ph) => el("textarea", { class: "ta", placeholder: ph, value: r[key], oninput: (e) => { r[key] = e.target.value; bar(); } });
    const list = servers();
    const viaRows = r.via.map((v, i) => el("div", { class: "via" },
      el("input", { class: "inp", placeholder: "chatgpt.com", value: v.site, oninput: (e) => { v.site = e.target.value; bar(); } }),
      el("select", { class: "sel", onchange: (e) => { v.host = e.target.value; bar(); } },
        el("option", { value: "", text: "— сервер —" }), list.filter((s, k, a) => a.findIndex((x) => x.host === s.host) === k)
          .map((s) => el("option", { value: s.host, text: s.name, selected: s.host === v.host })),
        v.host && !byHost(v.host) ? el("option", { value: v.host, selected: true, text: v.host + " (нет в подписке)" }) : null),
      el("button", { class: "btn", title: "Убрать", onclick: () => { r.via.splice(i, 1); render(); } }, "✕")));
    const saveBar = el("div", { class: "savebar", id: "svpn-savebar" });
    function bar() {
      const dirty = rulesDirty(), busy = waiting && waiting.cmd === "ui-apply";
      saveBar.classList.toggle("show", !!(dirty || busy));
      fill(saveBar, el("button", { class: "btn primary", disabled: !dirty || !!waiting || !!S.job.running, onclick: () => saveRules() }, busy ? el("span", { class: "spin" }) : null, "Сохранить и применить"),
        dirty ? el("button", { class: "btn", onclick: () => { resetRules(); render(); } }, "Отменить") : null,
        el("span", { class: "muted small", text: busy ? "Применяю — VPN перезапустится на пару секунд…" : "Есть несохранённые изменения" }));
    }
    bar();
    return el("div", {},
      el("div", { class: "card" }, el("h2", { text: "Что пускать через VPN" }),
        mode("all", "Всё, кроме российских сайтов (рекомендуем)", "Госуслуги, банки, Яндекс, маркетплейсы — напрямую, остальное — через VPN."),
        mode("full", "Внешний трафик через VPN", "Включая российские сайты. Действуют исключения для локальной сети, транспорта и правил подписки. Те, что не пускают из-за границы (банки, Госуслуги), добавьте в «Всегда напрямую»."),
        mode("list", "Только заблокированные сайты и мой список", "Через VPN — заблокированные в России" + (S.blocked ? " (" + S.blocked + " сайтов + Telegram)" : " (включая Telegram)") + " и «Всегда через VPN». Остальное — напрямую.")),
      el("div", { class: "card" }, el("h2", { text: "Свои сайты" }),
        el("div", { class: "hint", style: "margin:-6px 0 4px", text: "По одному в строке: сайт (с поддоменами), IP или подсеть. Можно вставить ссылку целиком. Правила работают в любом режиме и выше правил сервера." }),
        el("label", { class: "f", text: "Всегда через VPN" }), ta("proxy", "chatgpt.com\ninstagram.com"),
        el("label", { class: "f", text: "Всегда напрямую" }), ta("direct", "sberbank.ru\nkinopoisk.ru"),
        el("div", { class: "hint", text: "Банк, игра или сервис, которые не пускают из-за границы." }),
        el("label", { class: "f", text: "Блокировать" }), ta("block", "doubleclick.net\nads.example.com"),
        el("div", { class: "hint", text: "Никуда не пускать: реклама, трекеры, телеметрия. Сайт просто не откроется." })),
      el("div", { class: "card" }, el("h2", { text: "Через конкретный сервер" }),
        el("div", { class: "hint", style: "margin:-6px 0 10px", text: "Сайт всегда идёт через выбранный сервер, что бы ни выбрал «Автовыбор». Например, ChatGPT — через США." }),
        viaRows, el("button", { class: "btn", onclick: () => { r.via.push({ site: "", host: "" }); render(); } }, "+ Добавить сайт")),
      saveBar);
  }

  // ─── Журнал ───
  function loadLog() {
    clearTimeout(logT);
    if (destroyed || tab !== "journal") return;
    io.log().then((d) => { if (destroyed) return; const first = !logData; logData = d; if (tab !== "journal") return; if (first || !view.querySelector(".log, .jr-events")) render(); else renderLogTable(); })
      .catch(() => {}).then(() => { if (!destroyed && tab === "journal") logT = setTimeout(loadLog, document.hidden ? 15000 : 3000); });
  }
  function addRule(kind, site) {
    if (!rules) resetRules();
    const r = rules, names = { proxy: "«Всегда через VPN»", direct: "«Всегда напрямую»", block: "«Блокировать»" };
    ["proxy", "direct", "block"].forEach((k) => { r[k] = normList(r[k]).filter((x) => x !== site).map(showSite).join("\n"); });
    r[kind] = (r[kind] ? r[kind] + "\n" : "") + showSite(site);
    saveRules(showSite(site) + " → " + names[kind]);
  }
  // Меню строки журнала — одно плавающее (position: fixed) поверх всего: таблица в контейнере с прокруткой его обрезала бы.
  const floatMenu = el("div", { class: "pop float", hidden: true });
  function closeMenu() { floatMenu.hidden = true; floatMenu.dataset.for = ""; }
  function rowMenu(dst) {
    const host = dst.replace(/:\d+$/, "").replace(/^\[|\]$/g, "");
    const isIp = /^[0-9.]+$/.test(host) || host.indexOf(":") >= 0;
    const site = isIp ? host : baseDomain(host);
    const act = (f) => () => { closeMenu(); f(); };
    return el("button", { class: "dots", text: "⋯", title: "Правило для " + showSite(site), onclick: (e) => {
      e.stopPropagation();
      if (!floatMenu.hidden && floatMenu.dataset.for === dst) { closeMenu(); return; }
      fill(floatMenu, el("div", { class: "muted small", style: "padding:6px 10px 4px", text: showSite(site) }),
        el("button", { text: "Всегда через VPN", onclick: act(() => addRule("proxy", site)) }),
        el("button", { text: "Всегда напрямую", onclick: act(() => addRule("direct", site)) }),
        el("button", { text: "Блокировать", onclick: act(() => addRule("block", site)) }),
        isIp ? null : el("button", { text: "Через конкретный сервер…", onclick: act(() => {
          if (!rules) resetRules(); rules.via.push({ site: showSite(site), host: "" }); tab = "rules"; ls("tab", tab); render(); }) }));
      floatMenu.dataset.for = dst; floatMenu.hidden = false;
      const r = e.currentTarget.getBoundingClientRect(), h = floatMenu.offsetHeight, w = floatMenu.offsetWidth;
      floatMenu.style.top = Math.max(8, r.bottom + h + 8 > innerHeight ? r.top - h - 4 : r.bottom + 4) + "px";
      floatMenu.style.left = Math.max(8, Math.min(innerWidth - w - 8, r.right - w)) + "px";
    } });
  }
  function logRows() {
    const d = logData || { conns: [], names: {} }, q = logFilter.toLowerCase();
    const rows = [];
    for (const c of d.conns || []) {
      const rt = c.rej ? ["отклонено", "blk"] : route(c.out);
      if (logKind === "vpn" && rt[1] !== "vpn") continue;
      if (logKind === "dir" && rt[1] !== "dir") continue;
      if (logKind === "blk" && rt[1] !== "blk") continue;
      const dev = (d.names || {})[c.src] || c.src;
      const dst = c.dst.replace(/^(tcp|udp):/, "").replace(/:(443|80)$/, "");
      if (q && (dst + " " + dev + " " + rt[0]).toLowerCase().indexOf(q) < 0) continue;
      rows.push(el("tr", {}, el("td", { class: "t", text: c.t }), el("td", { class: "d", title: c.src, text: dev }),
        el("td", { class: "s", text: showSite(dst) + (/^udp:/.test(c.dst) ? " · UDP" : "") }),
        el("td", { class: "r" }, el("span", { class: "tag " + rt[1], text: rt[0] })), el("td", { class: "r" }, rowMenu(c.dst.replace(/^(tcp|udp):/, "")))));
      if (rows.length >= 250) break;
    }
    return rows;
  }
  function renderLogTable() {
    if (!floatMenu.hidden) return;   // открыто меню строки — не сбрасываем
    const t = view.querySelector(".log tbody"); if (t) t.replaceChildren(...logRows());
    const e = view.querySelector(".jr-events"); if (e) e.replaceChildren(...evRows());
    if (!t && logData && (logData.conns || []).length && S.journal) render();
  }
  function evRows() {
    const evs = (logData && logData.events) || [];
    return evs.length ? evs.slice(0, 80).map((e) => el("div", { class: "ev" }, el("span", { class: "t", text: clock(e.at) }), el("span", { text: e.text })))
      : [el("div", { class: "empty", text: logData ? "Здесь появится, что роутер делал сам: обновления подписки, переключения, перезапуски." : "Загружаю…" })];
  }
  function journalTab() {
    const d = logData, on = S.journal;
    const sw = el("label", { class: "switch" }, el("input", { type: "checkbox", checked: on, disabled: !!S.job.running,
      onchange: (e) => save("journal=" + (e.target.checked ? "on" : "off") + "\n", { done: e.target.checked ? "Журнал включён" : "Журнал выключен", label: "Не применилось" }).then(loadLog) }), el("i"));
    const head = el("div", { class: "card" }, el("div", { class: "setting", style: "padding:0" }, sw,
      el("div", { class: "grow" }, el("b", { text: "Записывать соединения" }),
        el("span", { class: "muted small", text: "Какое устройство куда ходит и через что: сервер, напрямую или блок. Хранится только в памяти роутера (последние ~3000), стирается при выключении журнала и перезагрузке." }))));
    const out = [head];
    if (on) {
      const tbody = el("tbody", {}, logRows());
      out.push(el("div", { class: "card" },
        el("div", { class: "toolbar" },
          el("input", { class: "inp grow", placeholder: "Поиск: сайт, устройство, сервер", value: logFilter, oninput: (e) => { logFilter = e.target.value; renderLogTable(); } }),
          el("select", { class: "sel", onchange: (e) => { logKind = e.target.value; renderLogTable(); } },
            [["all", "Все"], ["vpn", "Через VPN"], ["dir", "Напрямую"], ["blk", "Заблокировано"]].map((o) => el("option", { value: o[0], text: o[1], selected: logKind === o[0] })))),
        d && (d.conns || []).length ? el("div", { style: "overflow-x:auto" }, el("table", { class: "log" }, tbody))
          : el("div", { class: "empty", text: d ? "Пока пусто — откройте любой сайт на устройстве дома." : "Загружаю…" }),
        el("div", { class: "hint", text: "⋯ у строки — сразу добавить сайт в свои правила." })));
    }
    out.push(el("div", { class: "card" }, el("h2", { text: "События" }), el("div", { class: "jr-events" }, evRows())));
    if (!logT) setTimeout(loadLog, 0);
    return el("div", {}, out);
  }

  // ─── Устройства ───
  function devsFromState() { return { mode: S.devmode || "all", skip: (S.skip || "").split("\n").map((x) => x.trim()).filter(Boolean), only: (S.only || "").split("\n").map((x) => x.trim()).filter(Boolean), add: "" }; }
  function devsKey(d) { return JSON.stringify([d.mode, d.skip.map((x) => x.toLowerCase()).sort(), d.only.map((x) => x.toLowerCase()).sort()]); }
  function resetDevs() { devs = devsFromState(); devsSaved = devsKey(devs); }
  function devsDirty() { return devs && devsKey(devs) !== devsSaved; }
  function devicesTab() {
    const list = S.devices || [];
    if (!canDevices(S)) {
      const msg = S.platform === "mikrotik"
        ? "На MikroTik список устройств задаётся в RouterOS через <b>/ip/firewall/address-list</b> (список <b>syncvpn_clients</b>). При установке запись для всей подсети выключена."
        : "В режиме XKeen устройства выбирает политика XKeen в веб-интерфейсе Keenetic. Без неё через VPN идут все устройства дома.<br>«Интернет → Приоритеты подключений» → политика <b>XKeen</b> → вкладка «Применение политик».";
      return el("div", {}, el("div", { class: "card" }, el("h2", { text: "Какие устройства идут через VPN" }),
        el("p", { class: "muted", style: "margin:0", html: msg })),
        list.length ? el("div", { class: "card" }, el("h2", { text: "Устройства дома" }), list.map((d) => el("div", { class: "dev" }, el("div", { class: "grow" }, el("b", { text: d.name || d.ip }), el("span", { text: d.ip + (d.mac ? " · " + d.mac : "") }))))) : null);
    }
    const D = devs, key = D.mode === "only" ? "only" : "skip";
    const rows = list.map((d) => {
      const { via, subnet } = deviceRoute(D.mode, D[key], d);
      return el("div", { class: "dev" }, el("label", { class: "switch" }, el("input", { type: "checkbox", checked: via, disabled: !!subnet, onchange: (e) => {
        const want = e.target.checked, inList = D.mode === "only" ? want : !want;
        D[key] = D[key].filter((x) => x.toLowerCase() !== (d.mac || "").toLowerCase() && x !== d.ip);
        if (inList) D[key].push(d.mac || d.ip);
        render(); } }), el("i")),
        el("div", { class: "grow" }, el("b", { text: d.name || "Без имени" }), el("span", { text: d.ip + (d.mac ? " · " + d.mac : "") }),
          subnet ? el("span", { text: "Действует правило " + subnet + ". Удалите подсеть ниже, чтобы переключить устройство." }) : null),
        el("span", { class: "tag " + (via ? "vpn" : "dir"), text: via ? "через VPN" : "напрямую" }));
    });
    const extra = D[key].filter((x) => !list.some((d) => x.toLowerCase() === (d.mac || "").toLowerCase() || x === d.ip));
    const dirty = devsDirty(), busy = waiting && waiting.cmd === "ui-apply";
    return el("div", {},
      el("div", { class: "card" }, el("h2", { text: "Какие устройства идут через VPN" }),
        el("label", { class: "opt" + (D.mode === "all" ? " on" : "") }, el("input", { type: "radio", name: "svpn-dev", checked: D.mode === "all", onchange: () => { D.mode = "all"; render(); } }),
          el("div", {}, el("b", { text: "Все, кроме выключенных ниже" }), el("span", { text: "Новые устройства сразу идут через VPN." }))),
        el("label", { class: "opt" + (D.mode === "only" ? " on" : "") }, el("input", { type: "radio", name: "svpn-dev", checked: D.mode === "only", onchange: () => { D.mode = "only"; render(); } }),
          el("div", {}, el("b", { text: "Только включённые ниже" }), el("span", { text: "Остальные (и новые) — напрямую. Удобно, если VPN нужен одному телевизору или приставке." })))),
      el("div", { class: "card" }, el("h2", { text: "Устройства дома" }),
        el("p", { class: "hint", text: "Для IPv6 выбирайте MAC. В режиме «Только включённые» даже одно правило по IPv4 блокирует внешний IPv6 для всей выбранной LAN. В режиме «Все» исключения по IP действуют только на IPv4." }), rows.length ? rows : el("div", { class: "empty", text: "Роутер ещё никому не раздал адрес (DHCP)." }),
        extra.length ? el("div", { class: "extra-devs" }, el("span", { class: "hint", text: D.mode === "only" ? "Вручную через VPN:" : "Вручную мимо VPN:" }),
          extra.map((x) => el("span", { class: "chip" }, x, el("button", { type: "button", title: "Убрать", onclick: () => { D[key] = D[key].filter((v) => v.toLowerCase() !== x.toLowerCase()); render(); } }, "✕")))) : null,
        el("div", { class: "row dev-add", style: "margin-top:12px" }, el("input", { class: "inp grow", placeholder: "IP, подсеть или MAC вручную", value: D.add, oninput: (e) => { D.add = e.target.value; } }),
          el("button", { class: "btn", onclick: () => { const res = addDeviceRule(D[key], D.add); if (!res.ok) { toast("Нужен IP (192.168.1.50), подсеть (192.168.1.0/24) или MAC (aa:bb:cc:dd:ee:ff)", "bad"); return; } D.add = ""; render(); } },
            D.mode === "only" ? "Добавить в «через VPN»" : "Добавить в «мимо VPN»"))),
      el("div", { class: "savebar" + (dirty || busy ? " show" : "") }, el("button", { class: "btn primary", disabled: !dirty || !!waiting || !!S.job.running, onclick: () => {
        save(["devmode=" + D.mode, "[skip]"].concat(D.skip, "[only]", D.only).join("\n") + "\n", { devsKey: devsKey(D), done: "Устройства применены", label: "Не применилось" }); } },
        busy ? el("span", { class: "spin" }) : null, "Сохранить и применить"),
        dirty ? el("button", { class: "btn", onclick: () => { resetDevs(); render(); } }, "Отменить") : null,
        el("span", { class: "muted small", text: busy ? "Применяю — VPN перезапустится на пару секунд…" : "Есть несохранённые изменения" })));
  }

  // ─── Настройки ───
  function settingsTab() {
    const u = S.sub || {}, sys = S.sys || {}, busy = !!waiting || S.job.running;
    const kv = (rows) => el("dl", { class: "kv" }, rows.filter(Boolean).map((r) => [el("dt", { text: r[0] }), el("dd", {}, r[1])]));
    const left = u.expire > 0 ? Math.floor((u.expire - S.now) / 86400) : null;
    const links = [];
    if (u.renew && /^https?:/.test(u.renew)) links.push(el("a", { class: "btn primary", href: u.renew, target: "_blank", rel: "noopener noreferrer", text: b64text(u.renew_text) || "Продлить" }));
    if (u.support && /^https?:/.test(u.support)) links.push(el("a", { class: "btn", href: u.support, target: "_blank", rel: "noopener noreferrer", text: "Поддержка" }));
    if (u.web && /^https?:/.test(u.web)) links.push(el("a", { class: "btn", href: u.web, target: "_blank", rel: "noopener noreferrer", text: "Страница подписки" }));
    const keyBox = el("div", { hidden: !keyForm, style: "margin-top:12px" },
      el("div", { class: "hint", text: "Вставьте ссылку подписки (https://…) или ключ (vless://, hy2://, trojan://, ss://, vmess://). При ошибке останется прежний." }),
      el("div", { class: "row", style: "margin-top:6px" }, el("input", { class: "inp grow", id: "svpn-newkey", disabled: !!busy, value: replacementKey, oninput: (e) => { replacementKey = e.target.value; }, placeholder: "https://… или vless:// / hy2://", autocomplete: "off" }),
        el("button", { class: "btn primary", onclick: () => {
          const url = (view.querySelector("#svpn-newkey").value || "").trim();
          if (!validSource(url)) { toast("Нужна ссылка подписки https://… или ключ vless://, hy2://, trojan://, ss://, vmess://", "bad"); return; }
          save("key=" + url + "\n", { cmd: "ui-key", done: "Ключ применён", label: "Ключ не подошёл", then: recheck });
        } }, "Сменить"), el("button", { class: "btn", onclick: () => { keyForm = false; replacementKey = ""; render(); } }, "Отмена")));
    const fb = el("label", { class: "switch" }, el("input", { type: "checkbox", checked: S.fallback, disabled: !!busy,
      onchange: (e) => save("fallback=" + (e.target.checked ? "on" : "off") + "\n", { done: "Сохранено", label: "Не сохранилось" }) }), el("i"));
    const job = S.job, showJob = !!(job.log && job.rc !== null);
    // Режим модуля: авто (по памяти) | полный | лёгкий. Смена — фоновая задача: ядро нужного сорта, пересборка, перезапуск.
    const edSet = S.edition_set || "auto", memMb = sys.mem_total ? Math.round(sys.mem_total / 1024) : 0;
    const autoEd = sys.mem_total && S.lite_kb ? (sys.mem_total < S.lite_kb ? "lite" : "full") : S.edition;
    const edName = (e) => e === "lite" ? "лёгкий" : "полный";
    const edOpt = (v, title, descr) => el("label", { class: "opt" + (edSet === v ? " on" : "") },
      el("input", { type: "radio", name: "svpn-ed", checked: edSet === v, disabled: !!busy || S.source_kind === "pending",
        onchange: () => save("edition=" + v + "\n", { cmd: "edition", done: "Режим: " + (v === "auto" ? "сам по памяти (" + edName(autoEd) + ")" : edName(v)), label: "Режим не сменился" }) }),
      el("div", {}, el("b", { text: title }), el("span", { text: descr })));
    const trial = safeHref(S.trial_url);
    const themePref = ls("theme") || "auto";
    const themeRow = io.setTheme ? ["Тема оформления", el("div", { class: "theme-seg" },
      [["auto", "Авто"], ["light", "Светлая"], ["dark", "Тёмная"]].map((t) => el("button", { class: themePref === t[0] ? "on" : "", onclick: () => { io.setTheme(t[0]); render(); } }, t[1])))] : null;
    return el("div", {},
      el("div", { class: "card" }, el("h2", { text: "Подписка" + (u.title ? " · " + b64text(u.title) : "") }), kv([
        ["Источник", S.source_kind === "syncvpn" ? "SyncVPN (все функции активны)" : S.source_kind === "universal" ? "Сторонний ключ / подписка" : "Не подключена"],
        ["Действует до", u.expire > 0 ? date(u.expire) + (left >= 0 ? " (осталось " + left + " дн)" : " — закончилась") : u.expire === 0 ? "бессрочно" : "—"],
        u.download != null ? ["Трафик", bytes((u.upload || 0) + (u.download || 0)) + " из " + (u.total > 0 ? bytes(u.total) : "∞")] : null,
        ["Обновление", "раз в " + (u.hours || 1) + " ч · последнее " + ago(S.updated, S.now)],
        ["Ключ", [el("span", { class: "mono", text: S.key || "—" }), " ", el("a", { text: S.key ? "сменить" : "добавить", onclick: () => { keyForm = true; render(); } })]],
        S.notice ? ["Сообщение сервера", el("span", { style: "color:var(--bad)", text: S.notice })] : null
      ]), keyBox,
      S.source_kind !== "syncvpn" && trial ? el("div", { class: "hint", style: "margin-top:10px" },
        "Автовыбор, Hysteria2 и обход LTE проверены и гарантированно работают с SyncVPN. ",
        el("a", { href: trial, target: "_blank", rel: "noopener noreferrer", text: "Попробовать бесплатно →" })) : null,
      links.length ? el("div", { class: "row", style: "margin-top:14px" }, links) : null),
      el("div", { class: "card" }, el("h2", { text: "Надёжность" }),
        el("div", { class: "setting" },
          el("label", { class: "switch" }, el("input", { type: "checkbox", checked: !!S.hy2_compat, disabled: !!busy,
            onchange: (e) => save("hy2_compat=" + (e.target.checked ? "on" : "off") + "\n", { done: "Режим Hysteria2 изменён", label: "Не применилось", then: recheck }) }), el("i")),
          el("div", { class: "grow" }, el("b", { text: "Совместимость Hysteria2" }),
            el("span", { class: "muted small", text: "Если после обновления снизилась скорость или серверы Hysteria2 перестали отвечать, включите прежние настройки соединения." }))),
        el("div", { class: "setting" }, fb, el("div", { class: "grow" }, el("b", { text: "Если выбранный сервер не отвечает — временно «Автовыбор»" }),
          el("span", { class: "muted small", text: "Роутер проверяет выбранный сервер каждые 5 минут. Не ответил дважды подряд — временно переходит на «Автовыбор», ожил — возвращается сам." }))),
        el("div", { class: "setting" }, el("div", { class: "grow" }, el("b", { text: "Сторож" }),
          el("span", { class: "muted small", text: "Каждые 5 минут: упало ядро — поднимает; через VPN ничего не открывается при живом интернете — перезапускает; роутер был выключен — сразу обновляет подписку. Что он делал — во вкладке «Журнал → События»." })))),
      el("div", { class: "card" }, el("h2", { text: "Режим роутера · сейчас " + edName(S.edition) }),
        edOpt("auto", "Сам по памяти роутера" + (memMb ? " — " + memMb + " МБ, значит " + edName(autoEd) : ""),
          "Меньше " + Math.round((S.lite_kb || 180000) / 1024) + " МБ (роутеры со 128 МБ) — лёгкий, больше — полный. Рекомендуем."),
        edOpt("full", "Полный", "Полное ядро Xray, пинг каждого сервера. Для роутеров от 256 МБ."),
        edOpt("lite", "Лёгкий — для 128 МБ", "Экономит память. Доступны «Автовыбор» и выбранный сервер. Для gRPC нужно полное ядро."),
        S.edition === "full" && memMb && memMb * 1024 < (S.lite_kb || 180000) ? el("div", { class: "hint", style: "color:var(--bad)", text: "У роутера " + memMb + " МБ — полному режиму памяти может не хватить: если интернет начнёт пропадать, верните «Сам по памяти»." }) : null),
      el("div", { class: "card" }, el("h2", { text: "Обслуживание" }),
        el("div", { class: "row" },
          el("button", { class: "btn", disabled: !!busy || S.off || S.source_kind === "pending", onclick: () => runJob("check", "", { label: "Проверка не прошла" }) }, "Проверить VPN"),
          el("button", { class: "btn", disabled: !!busy || S.source_kind === "pending", onclick: () => runJob("update", "", { label: "Подписка не обновилась" }) }, "Обновить подписку"),
          el("button", { class: "btn", disabled: !!busy || S.off || S.source_kind === "pending", onclick: () => runJob("restart", "", { label: "Не перезапустился" }) }, "Перезапустить VPN"),
          io.doctor ? el("button", { class: "btn", disabled: docBusy, onclick: runDoctor }, docBusy ? el("span", { class: "spin" }) : null, "Диагностика") : null),
        docItems ? (docItems.length ? el("div", { class: "doc-list" }, docItems.map((it) => el("div", { class: "doc-row" },
          el("span", { class: "st " + it.status, text: it.status }),
          el("div", { class: "grow" }, el("b", { text: it.name }), " — " + it.detail, it.fix ? el("div", { class: "fix", text: "→ " + it.fix }) : null))))
          : el("div", { class: "hint", style: "margin-top:10px", text: "Диагностика не вернула данных." })) : null,
        busy ? el("p", { class: "row muted", style: "margin:12px 0 0" }, el("span", { class: "spin" }), JOBS[(job.cmd || "").split(" ")[0]] || "Выполняю…")
          : showJob ? el("pre", { class: "out " + (job.rc === 0 ? "ok" : "bad"), text: job.log }) : null),
      el("div", { class: "card" }, el("h2", { text: "Роутер" }), kv([
        ["Модель", ((sys.model || "").replace(/-+/g, " ").trim() || "—") + " · " + platformLabel(S)],
        ["Модуль", S.version + " (обновляется сам раз в сутки)"],
        ["Ядро Xray", (S.xray || "—") + (S.core_edition === "lite" ? " лёгкое" : "") + (sys.xray_up ? " · работает " + dur(sys.xray_up) : "") + (sys.xray_rss ? " · " + Math.round(sys.xray_rss / 1024) + " МБ памяти" : "")],
        sys.mem_total ? ["Память роутера", "свободно " + Math.round(sys.mem_avail / 1024) + " из " + Math.round(sys.mem_total / 1024) + " МБ · нагрузка " + sys.load] : null,
        S.intercept !== null ? ["Перехват трафика", (S.intercept ? "включён" : "выключен") + (S.fw_mode ? " (" + S.fw_mode.toUpperCase() + ")" : "") + (S.lan_if ? " · LAN: " + S.lan_if : "")] : null,
        themeRow,
        ["Удалить модуль", el("span", { class: "mono", text: S.platform === "mikrotik" ? "RouterOS → uninstall-mikrotik.rsc" : "syncvpn uninstall" })]
      ])));
  }

  const onDocClick = (e) => { if (!floatMenu.contains(e.target)) closeMenu(); };
  const onVisChange = () => { if (!destroyed && !document.hidden) { refresh(); if (tab === "journal") loadLog(); } };
  document.addEventListener("click", onDocClick);
  window.addEventListener("scroll", closeMenu, true);
  root.append(floatMenu);
  document.addEventListener("visibilitychange", onVisChange);
  function destroy() {
    if (destroyed) return;
    destroyed = true;
    clearTimeout(pollT); clearTimeout(logT);
    document.removeEventListener("click", onDocClick);
    window.removeEventListener("scroll", closeMenu, true);
    document.removeEventListener("visibilitychange", onVisChange);
    floatMenu.remove();
    if (root._syncvpnDestroy === destroy) delete root._syncvpnDestroy;
  }
  root._syncvpnDestroy = destroy;
  view.append(el("div", { class: "card muted", text: "Загружаю…" }));
  refresh();
  if (tab === "journal") loadLog();
  return destroy;
}

window.SyncVPNApp = { mount, deviceRoute, validDevice, normDevice, addDeviceRule, validSource, platformLabel, canDevices };
})();
