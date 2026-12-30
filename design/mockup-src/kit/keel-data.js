/* KEEL-DATA-KIT:BEGIN v1 */
const KD = (() => {
// Keel data kit v1.1: mock data and pure logic shared by every board. API reference: kit/DATA-KIT.md.
// Deterministic. Now = Fri Dec 4 2026, 1:52 PM ET: day 0 (days are calendar-day offsets), minute 832 (minutes of the day, ET).
const {max, min, round, floor, abs, sqrt, exp, log, sin, sign, imul} = Math;
const NOWM = 832, MIN = '−', DASH = '—';
const r2 = v => round(v * 100) / 100;
const rd = (v, d) => {const p = 10 ** d; return round(v * p) / p;};
const clamp = (v, a, b) => (v < a ? a : v > b ? b : v);
const sum = (a, f) => {let s = 0; for (let i = 0; i < a.length; i++) s += f(a[i], i); return s;};
const tk = t => max(0, round(t || 0));
const isNow = (d, m) => d > 0 || (d === 0 && m >= NOWM);
const fz = o => {if (o && typeof o === 'object' && !Object.isFrozen(o)) {Object.freeze(o); Object.keys(o).forEach(k => {const d = Object.getOwnPropertyDescriptor(o, k); if ('value' in d) fz(d.value);});} return o;};
const memo = n => {const m = new Map(); return (k, f) => {let v = m.get(k); if (v === undefined) {v = f(); if (m.size >= n) m.delete(m.keys().next().value); m.set(k, v);} return v;};};
const hs = (a, b) => {let x = imul(a | 0, 0x9E3779B1) ^ imul((b | 0) + 0x632BE5AB, 0x85EBCA6B); x ^= x >>> 15; x = imul(x, 0x2C1B3C6D); x ^= x >>> 12; x = imul(x, 0x297A2D39); x ^= x >>> 15; return (x >>> 0) / 4294967296;};
const seedOf = s => {let h = 2166136261; for (let i = 0; i < s.length; i++) h = imul(h ^ s.charCodeAt(i), 16777619); return h | 0;};
const gz = (a, b) => (hs(a, b) + hs(a, b + 7919) + hs(a, b + 15485) - 1.5) * 2;

// NYSE holidays (yymmdd, named in yearly order) and 1:00 PM half days
const MON = 'Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec'.split(' '), MONL = 'January February March April May June July August September October November December'.split(' '), WDL = 'Sunday Monday Tuesday Wednesday Thursday Friday Saturday'.split(' '), WD = WDL.map(w => w.slice(0, 3));
const norm = (day, minute) => {let d = day | 0, m = +minute; while (m < 0) {m += 1440; d--;} while (m >= 1440) {m -= 1440; d++;} return [d, m];};
const dateOf = d => new Date(Date.UTC(2026, 11, 4 + d));
const offOf = (y, m, dd) => round((Date.UTC(y, m, dd) - Date.UTC(2026, 11, 4)) / 864e5);
const dow = d => (((5 + d) % 7) + 7) % 7;
const HOL = {}, HALF = {}, HN = 'New Year’s Day|Martin Luther King Jr. Day|Presidents’ Day|Good Friday|Memorial Day|Juneteenth|Independence Day|Labor Day|Thanksgiving|Christmas'.split('|');
const ymd = s => offOf(2000 + +s.slice(0, 2), s.slice(2, 4) - 1, +s.slice(4));
'250526 250619 250704 250901 251127 251225 260101 260119 260216 260403 260525 260619 260703 260907 261126 261225 270101 270118 270215 270326'.split(' ').forEach((s, i) => {HOL[ymd(s)] = HN[(i + 4) % 10];});
'250703 251128 251224 260702 261127 261224'.split(' ').forEach(s => {HALF[ymd(s)] = 1;});
const DMIN = -660, DMAX = 130;
const TDF = new Uint8Array(DMAX - DMIN + 2);
for (let d = DMIN; d <= DMAX + 1; d++) {const w = dow(d); TDF[d - DMIN] = w > 0 && w < 6 && !HOL[d] ? 1 : 0;}
const isTD = d => d >= DMIN && d <= DMAX + 1 && TDF[d - DMIN] === 1;
const closeOf = d => (HALF[d] ? 780 : 960);
const prevTD = d => {do d--; while (!isTD(d) && d > DMIN); return d;};
const nextTD = d => {do d++; while (!isTD(d) && d < DMAX); return d;};
const TD = []; for (let d = 0; TD.length < 404; d--) if (isTD(d)) TD.push(d); // trading days, newest first
const TDI = new Map(TD.map((d, i) => [d, i])), TDN = 400;
// sessions (docs/HOURS-SPEC.md): the trade date starts with the Early hour at 8:00 PM the evening before (Sunday 6:00 PM), overnight 9:00 PM to 4:00 AM
const eve = d => (dow(d) ? 1200 : 1080);
// the weekend session: Friday 8:00 PM to Sunday 9:00 PM before a Monday that trades. IBKR opened it on 2026-12-17: the past weeks of this mock have none
const wknd = (d, m) => {if (d < 0) return false; const w = dow(d); return w === 5 ? m >= 1200 && isTD(d + 3) : w === 6 ? isTD(d + 2) : w === 0 && m < 1260 && isTD(d + 1);};
const sess = (d, m) => {if (wknd(d, m)) return 'weekend'; if (m >= eve(d)) return isTD(d + 1) ? (m < 1260 ? 'early' : 'overnight') : 'closed'; if (!isTD(d)) return 'closed'; if (m < 240) return 'overnight'; if (m < 570) return 'pre'; const c = closeOf(d); return m < c ? 'regular' : m < c + 240 ? 'after' : 'closed';};
const tradeDate = (day = 0, minute = NOWM) => {const [d, m] = norm(day, minute); return isTD(d) && m < 1200 ? d : nextTD(d);};
// the sessions of trade date T: [key, start day, start minute, end day, end minute]; a half day has a closed gap from 5:00 PM
const tdSegs = T => {if (!isTD(T)) return []; const p = T - 1, c = closeOf(T), o = [wknd(p, 0) ? ['weekend', T - 3, 1200, p, 1260] : ['early', p, eve(p), p, 1260], ['overnight', p, 1260, T, 240], ['pre', T, 240, T, 570], ['regular', T, 570, T, c], ['after', T, c, T, c + 240]]; if (c + 240 < 1200) o.push(['closed', T, c + 240, T, 1200]); return o;};
// the bar segments of trade date T [calendar day, from, to, session]: with ext from 8:00 PM the evening before (Sunday 6:00 PM), split at midnight
const segsOf = (T, ext) => (!isTD(T) ? [] : ext ? tdSegs(T).filter(z => z[0] !== 'closed').flatMap(([k, d0, a, d1, b]) => (d0 === d1 ? [[d0, a, b, k]] : Array.from({length: d1 - d0 + 1}, (_, i) => [d0 + i, i ? 0 : a, d0 + i === d1 ? b : 1440, k]))) : [[T, 570, closeOf(T), 'regular']]);
// session clock: a regular minute counts 1, pre-market 0.15, after-hours 0.1; a night counts 18.8 (9.2 until 4:00 AM, 9.6 from the Early hour, which moves at half the overnight pace)
const within = (d, m) => {let t = 0; if (isTD(d)) {const c = closeOf(d); t = (9.2 * min(m, 240)) / 240; if (m > 240) t += 0.15 * (min(m, 570) - 240); if (m > 570) t += min(m, c) - 570; if (m > c) t += 0.1 * (min(m, c + 240) - c);}
const s = eve(d); if (m > s && isTD(d + 1)) {const w = 9.6 / ((1260 - s) / 2 + 180); t += (w * (min(m, 1260) - s)) / 2 + w * max(0, m - 1260);} return t;};
const T0 = new Float64Array(DMAX - DMIN + 2); for (let d = DMIN; d <= DMAX; d++) T0[d - DMIN + 1] = T0[d - DMIN] + within(d, 1440);
const tau = (d, m) => T0[d - DMIN] + within(d, m);

// KD.fmt: thousands separators, a real minus sign (U+2212), an em dash when missing
const bad = v => v == null || v !== v || abs(v) === Infinity;
const grp = s => {let i = s.indexOf('.'); if (i < 0) i = s.length; let o = s.slice(i); while (i > 3) {o = ',' + s.slice(i - 3, i) + o; i -= 3;} return s.slice(0, i) + o;};
const fnum = (v, d, pos, pre) => {if (bad(v)) return DASH; const s = abs(v).toFixed(d); return (+s === 0 ? '' : v < 0 ? MIN : pos) + pre + grp(s);};
const cut = x => String(+x.toFixed(x >= 100 ? 0 : 1));
// time zone and 12/24-hour format (docs/TIME.md)
const NY = 'America/New_York', BASE_MS = Date.UTC(2026, 11, 4), p2 = n => String(n).padStart(2, '0'), gd = (o, k, f) => Object.defineProperty(o, k, {enumerable: true, get: f}), w3 = d => WD[dow(d)], wL = d => WDL[dow(d)];
const TZ_DEF = 'ny|America/New_York|New York · market time|ET|\u7f8e\u4e1c;system||System||;chicago|America/Chicago|Chicago|CT|\u7f8e\u4e2d;la|America/Los_Angeles|Los Angeles|PT|\u7f8e\u897f;london|Europe/London|London||\u4f26\u6566;frankfurt|Europe/Berlin|Frankfurt||\u6cd5\u5170\u514b\u798f;hk|Asia/Hong_Kong|Hong Kong|HKT|\u9999\u6e2f;shanghai|Asia/Shanghai|Shanghai||\u4e0a\u6d77;tokyo|Asia/Tokyo|Tokyo|JST|\u4e1c\u4eac;singapore|Asia/Singapore|Singapore||\u65b0\u52a0\u5761;sydney|Australia/Sydney|Sydney||\u6089\u5c3c;utc|UTC|UTC||UTC'.split(';').map(r => {const a = r.split('|'); a[3] = a[3] || a[2]; return a;});
const TZ_BY = Object.fromEntries(TZ_DEF.map(z => [z[0], z])), TZ_IANA = Object.fromEntries(TZ_DEF.filter(z => z[1]).map(z => [z[1], z]));
const US_Z = {}, ZH_US = {ET: '\u7f8e\u4e1c', CT: '\u7f8e\u4e2d', PT: '\u7f8e\u897f'};
'ET:Detroit US/Eastern|CT:US/Central|MT:Denver Boise Phoenix US/Mountain US/Arizona|PT:US/Pacific|AKT:Anchorage US/Alaska|HST:Pacific/Honolulu US/Hawaii'.split('|').forEach(g => {const [t, l] = g.split(':'); l.split(' ').forEach(k => {US_Z[/^(US|Pacific)\//.test(k) ? k : 'America/' + k] = t;});});
let curZone = 'ny', curFmt = '12', c24 = false, sysOver = null;
const sysIana = () => {if (sysOver) return sysOver; try {return Intl.DateTimeFormat().resolvedOptions().timeZone || NY;} catch (e) {return NY;}};
const tzInfo = z => {
const id = TZ_BY[z] ? z : curZone;
if (id !== 'system') {const [, iana, label, short, zh] = TZ_BY[id]; return {id, iana, label, short, zh};}
const raw = sysIana(), iana = /^(Etc\/)?(UTC|GMT)$/i.test(raw) ? 'UTC' : raw, hit = TZ_IANA[iana];
const city = iana === 'Europe/Berlin' ? 'Frankfurt' : iana === 'UTC' ? 'UTC' : String(iana).split('/').pop().replace(/_/g, ' ');
const us = US_Z[iana] || (/^America\/(Indiana|Kentucky)\//.test(iana) ? 'ET' : /^America\/North_Dakota\//.test(iana) ? 'CT' : ''), short = hit ? hit[3] : us || city;
return {id: 'system', iana, label: 'System · ' + city, short, zh: hit ? hit[4] : ZH_US[us] || short};
};
const isNY = z => tzInfo(z).iana === NY, tzName = (z, zh) => tzInfo(z)[zh ? 'zh' : 'short'];
const DTFM = new Map(), DIFFM = new Map();
const dtf = iana => {let f = DTFM.get(iana); if (!f) {try {f = new Intl.DateTimeFormat('en-CA', {timeZone: iana, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23'});} catch (e) {f = dtf('UTC');} DTFM.set(iana, f);} return f;};
const offAtUtc = (iana, ms) => {if (iana === 'UTC') return 0; const [y, mo, dd, h, mi] = dtf(iana).format(new Date(ms)).split(/\D+/).map(Number); return round((Date.UTC(y, mo - 1, dd, h % 24, mi) - floor(ms / 60000) * 60000) / 60000);};
const nyToUtc = (d, m) => {const [nd, nm] = norm(d, m), w = BASE_MS + nd * 864e5 + floor(nm) * 60000, o1 = offAtUtc(NY, w + 18e6), u = w - o1 * 60000, o2 = offAtUtc(NY, u); return o2 === o1 ? u : w - o2 * 60000;};
const exDiff = (iana, d, m) => {const u = nyToUtc(d, m); return offAtUtc(iana, u) - offAtUtc(NY, u);};
const diffMin = (iana, d, m) => {
if (iana === NY) return 0;
const k = iana + '|' + d; let v = DIFFM.get(k);
if (v === undefined) {const a = exDiff(iana, d, 0), b = exDiff(iana, d, 720), c = exDiff(iana, d, 1439); v = a === b && b === c ? a : Int16Array.from({length: 48}, (_, i) => exDiff(iana, d, i * 30)); if (DIFFM.size > 4000) DIFFM.clear(); DIFFM.set(k, v);}
return typeof v === 'number' ? v : v[clamp(floor(m / 30), 0, 47)];
};
const toZ = (d, m, z) => {const [nd, nm] = norm(d, m); return norm(nd, nm + diffMin(tzInfo(z).iana, nd, nm));};
const toZone = (d, m, z) => {const [day, minute] = toZ(d, m, z); return {day, minute};};
const tzOffMin = (z, d = 0, m = NOWM) => offAtUtc(tzInfo(z).iana, nyToUtc(d, m));
const tzOffset = (z, d = 0, m = NOWM) => {const o = tzOffMin(z, d, m), a = abs(o), mm = a % 60; return `UTC${o < 0 ? MIN : '+'}${floor(a / 60)}${mm ? ':' + p2(mm) : ''}`;};
const zf = o => [(o && o.zone) || curZone, o && o.fmt ? o.fmt === '24' : c24];
const z2 = (a, b, c, d, o) => {const [z, f] = zf(o); return [z, f, ...toZ(a, b, z), ...toZ(c, d, z)];};
const rc = (m, f, s, p, ax) => {m = ((floor(m) % 1440) + 1440) % 1440; const h = floor(m / 60), mm = m % 60, h12 = h % 12 || 12, ss = s == null ? '' : ':' + p2(floor(s)); return f ? `${p2(h)}:${p2(mm)}${ss}` : ax ? (mm ? `${h12}:${p2(mm)}` : `${h12} ${h < 12 ? 'AM' : 'PM'}`) : `${p ? p2(h12) : h12}:${p2(mm)}${ss} ${h < 12 ? 'AM' : 'PM'}`;};
const hmIn = (d, m, o) => {const [z, f] = zf(o), [ld, lm] = toZ(d, m, z), b = rc(lm, f, o && o.sec, o && o.pad2, o && o.axis); if (o && o.zh) return `${tzName(z, 1)} ${b}`; const wd = o && (o.weekday === true || (o.refDay != null && ld !== o.refDay)) ? w3(ld) + ' ' : ''; return wd + b + (o && o.tz ? ' ' + tzName(z) : '');};
const hm = (m, s, d = 0) => hmIn(d, m, s == null ? null : {sec: s});
const dayShort = d => {const x = dateOf(d); return `${MON[x.getUTCMonth()]} ${x.getUTCDate()}`;};
const dayLabel = d => `${w3(d)}, ${dayShort(d)}`, longDate = d => {const x = dateOf(d); return `${wL(d)}, ${MONL[x.getUTCMonth()]} ${x.getUTCDate()}`;};
const dateTime = (d, m, o) => {const [z, f] = zf(o), [ld, lm] = toZ(d, m, z), st = o && o.style; if (st === 'longDate') return longDate(ld); const t = rc(lm, f, o && o.sec) + (o && o.tz ? ' ' + tzName(z) : ''); return st === 'mbar' ? `${w3(ld)} ${dayShort(ld)}\u00a0\u00a0${t}` : st === 'short' ? `${dayShort(ld)}, ${t}` : st === 'shortDot' ? `${dayShort(ld)} · ${t}` : `${dayLabel(ld)}, ${t}`;};
const span = (a, b, c, d, o) => {const [z, f, d0, m0, d1, m1] = z2(a, b, c, d, o), far = (o && o.wdLong) || d1 - d0 > 1, W = o && o.wdLong ? wL : w3; let t0 = rc(m0, f), t1 = rc(m1, f); if ((!o || o.collapse !== false) && !f && !far && d0 === d1 && (m0 < 720) === (m1 < 720)) t0 = t0.slice(0, -3); return `${far ? W(d0) + ' ' : ''}${t0}${o && o.sep != null ? o.sep : '–'}${far ? W(d1) + ' ' : ''}${t1}${o && o.tz ? ' ' + tzName(z) : ''}`;};
const repeatSpan = (a, b, c, d, o) => {const [z, f, d0, m0, d1, m1] = z2(a, b, c, d, o), nb = o && o.noBefore, bef = m0 >= 1020 ? ' the evening before' : ' the day before'; return `${o && o.bare ? '' : 'from '}${rc(m0, f)}${!nb && d0 < 0 && d1 >= 0 ? bef : ''} to ${rc(m1, f)}${d1 > 0 ? ' the next day' : !nb && d0 < 0 && d1 < 0 ? bef : ''}${o && o.tz ? ' ' + tzName(z) : ''}`;};
const weekSpan = (a, b, c, d, o) => {const [z, f, d0, m0, d1, m1] = z2(a, b, c, d, o); return `${wL(d0)} ${rc(m0, f)} to ${wL(d1)} ${rc(m1, f)}${!o || o.tz !== false ? ' ' + tzName(z) : ''}`;};
const placedLabel = (d, m) => {if (d) return dayShort(d); const [ld, lm] = toZ(0, m), t = rc(lm, c24); return ld === 0 && toZ(0, NOWM)[0] === 0 ? 'Today ' + t : `${w3(ld)} ${t}`;};
const timeKey = () => `${curZone === 'system' ? 'system:' + sysIana() : curZone}|${curFmt}`;
const getTime = () => {const t = tzInfo(curZone); return {zone: curZone, format: curFmt, iana: t.iana, short: t.short, zh: t.zh, offset: tzOffset(curZone), ny: isNY(curZone)};};
const setTime = (z, f, sys) => {if (z != null && TZ_BY[z]) curZone = z; if (f === '12' || f === '24') {curFmt = f; c24 = f === '24';} if (sys !== undefined) sysOver = sys || null; return getTime();};
const timeZones = (d = 0, m = NOWM) => TZ_DEF.map(([id]) => ({...tzInfo(id), offset: tzOffset(id, d, m), offsetMin: tzOffMin(id, d, m)}));
const parseTimeInput = (text, td = 0, zone) => {
const m = /^(\d{1,2})(?::(\d{2}))?\s*(am|pm|a|p)?$/i.exec(String(text == null ? '' : text).trim()), no = {ok: false}; if (!m) return no;
const h = +m[1], mi = m[2] == null ? 0 : +m[2], ap = m[3] ? m[3][0].toLowerCase() : '';
if (mi > 59 || (m[2] == null && !ap) || (ap ? h < 1 || h > 12 : h > 23)) return no;
const lm = (ap ? (h % 12) + (ap === 'p' ? 12 : 0) : h) * 60 + mi, z = zone || curZone, a0 = (td - 1) * 1440 + 1200, a1 = td * 1440 + 1200, [l0, m0] = toZ(td - 1, 1200, z);
let ld = lm >= m0 ? l0 : l0 + 1, nyA = ld * 1440 + lm - diffMin(tzInfo(z).iana, td, 720);
for (let i = 0; i < 3; i++) {const [cd, cm] = toZ(...norm(0, nyA), z), e = (ld - cd) * 1440 + (lm - cm); if (!e) break; nyA += e;}
if (nyA < a0) nyA += 1440; else if (nyA >= a1) nyA -= 1440;
const [nyD, nyM] = norm(0, nyA), [cd, cm] = toZ(nyD, nyM, z);
return cm !== lm || nyA < a0 || nyA >= a1 ? no : {ok: true, day: nyD, minute: nyM, localDay: cd, localMinute: cm, weekday: cd !== td ? w3(cd) : '', nyText: `${hmIn(nyD, nyM, {zone: 'ny', tz: true})}, ${dayLabel(nyD)}`, display: rc(cm, c24)};
};
const chartTime = () => ({tick: (d, m) => hmIn(d, m, {axis: true}), hm: (d, m) => hmIn(d, m), toZ: (d, m) => toZ(d, m), wd: w3, ny: isNY(), dateTime: (d, m) => dateTime(d, m)});
const fx = (v, d = 2) => fnum(v, d, '', ''), fsg = (v, d = 2) => fnum(v, d, '+', ''), fpct = (v, d = 2) => (bad(v) ? DASH : fsg(v, d) + '%');
const fk = v => {if (bad(v)) return DASH; const a = abs(v), s = v < 0 ? MIN : ''; return s + (a >= 999.95e6 ? cut(a / 1e9) + 'B' : a >= 999950 ? cut(a / 1e6) + 'M' : a >= 999.5 ? cut(a / 1e3) + 'k' : String(round(a)));};
const fmt = {
n: fx, // '1,234.50'
sg: fsg, // '+1,234.50'
pct: fpct, // '+3.34%'
usd: (v, d = 2) => fnum(v, d, '', '$'), // '−$5'
k: fk, // '1.2k', '3.4M'
vol: v => (bad(v) ? DASH : v >= 1e9 ? (v / 1e9).toFixed(2) + 'B' : v >= 1e6 ? (v / 1e6).toFixed(2) + 'M' : v >= 1e3 ? (v / 1e3).toFixed(1) + 'K' : String(round(v))), // '182.40M'
hm, // hm(832) '1:52 PM'
hmIn, dateTime, span, repeatSpan, weekSpan, placed: placedLabel, tzName, tzOffset, toZone, isNY, timeKey, wd: d => WD[dow(d)], wdl: d => WDL[dow(d)],
dayLabel, // 'Fri, Dec 4'
dayShort, // 'Dec 4'
dp: sym => (INST[sym] ? INST[sym].dp : 2) // decimals
};

// ROWS: name, last, chg %, beta, IV, type, primary exchange, conId, industry, category, subcategory, average volume,
// dividend [ttm, next 12 months, next ex-date, next amount] or 0, shortable shares, fee rate %
const thText = () => `Mon–Fri ${tzName()} · Early ${span(-1, 1200, -1, 1260)}${toZ(-1, 1200)[0] < 0 ? ' the evening before' : ''} · weekend ${span(0, 1200, 2, 1260, {wdLong: true})} · overnight ${span(-1, 1260, 0, 240, {collapse: false})} · pre-market ${span(0, 240, 0, 570)} · regular ${span(0, 570, 0, 960, {collapse: false})} · after-hours ${span(0, 960, 0, 1200)}`;
const ixhText = () => `Mon–Fri ${tzName()} · regular ${span(0, 570, 0, 960, {collapse: false})} (an index is calculated in regular hours only)`;
const SEMI = ['Technology', 'Semiconductors', 'Electronic Compo-Semicon'], NET = ['Communications', 'Internet'], FUND = ['Funds', 'Equity Fund'];
const ROWS = {
NVDA: ['NVIDIA Corp', 184.35, 3.34, 1.72, 0.48, 'STK', 'NASDAQ', 4815747, ...SEMI, 182.4e6, [0.04, 0.04, 'Mar 10 2027', 0.01], 68.4e6, 0.25],
AAPL: ['Apple Inc', 221.26, -2.14, 1.12, 0.27, 'STK', 'NASDAQ', 265598, 'Technology', 'Computers', 'Computers', 54.2e6, [1.04, 1.06, 'Feb 8 2027', 0.26], 112.7e6, 0.25],
MSFT: ['Microsoft Corp', 451.55, 0.81, 0.94, 0.24, 'STK', 'NASDAQ', 272093, 'Technology', 'Software', 'Applications Software', 21.6e6, [3.4, 3.64, 'Feb 18 2027', 0.91], 58.3e6, 0.25],
AMZN: ['Amazon.com Inc', 217.61, 2.07, 1.21, 0.33, 'STK', 'NASDAQ', 3691937, ...NET, 'E-Commerce/Products', 38.5e6, 0, 74.9e6, 0.25],
META: ['Meta Platforms Inc', 602.78, -0.84, 1.28, 0.36, 'STK', 'NASDAQ', 107113386, ...NET, 'Internet Content-Entmnt', 13.4e6, [2.1, 2.1, 'Dec 14 2026', 0.525], 21.2e6, 0.25],
TSLA: ['Tesla Inc', 346.77, -0.35, 2.05, 0.46, 'STK', 'NASDAQ', 76792991, 'Consumer, Cyclical', 'Auto Manufacturers', 'Auto-Cars/Light Trucks', 96.3e6, 0, 31.6e6, 0.31],
AMD: ['Advanced Micro Devices', 141.12, 3.16, 1.85, 0.52, 'STK', 'NASDAQ', 4391, ...SEMI, 41.8e6, 0, 39.5e6, 0.25],
SPY: ['SPDR S&P 500 ETF Trust', 613.3, 1.12, 1, 0.15, 'ETF', 'ARCA', 756733, ...FUND, 'Growth&Income-Large Cap', 62.1e6, [7.38, 7.52, 'Dec 18 2026', 1.97], 44.8e6, 0.26],
QQQ: ['Invesco QQQ Trust', 535.33, 1.46, 1.14, 0.19, 'ETF', 'NASDAQ', 320227571, ...FUND, 'Growth-Large Cap', 39.4e6, [3.12, 3.2, 'Dec 21 2026', 0.84], 27.3e6, 0.27],
AVGO: ['Broadcom Inc', 171.4, 1.92, 1.45, 0.42, 'STK', 'NASDAQ', 313130367, ...SEMI, 24.7e6, [2.42, 2.6, 'Dec 21 2026', 0.65], 18.9e6, 0.25],
TSM: ['Taiwan Semiconductor ADR', 196.8, 2.41, 1.33, 0.38, 'STK', 'NYSE', 6223250, 'Technology', 'Semiconductors', 'Semicon Compo-Intg Circu', 14.1e6, [3.34, 3.6, 'Dec 10 2026', 0.84], 23.5e6, 0.25],
IWM: ['iShares Russell 2000 ETF', 236.2, 0.88, 1.18, 0.21, 'ETF', 'ARCA', 9579970, ...FUND, 'Growth&Income-Small Cap', 28.6e6, [2.48, 2.52, 'Dec 16 2026', 0.71], 19.4e6, 0.42],
GOOGL: ['Alphabet Inc Class A', 192.44, 1.12, 1.08, 0.3, 'STK', 'NASDAQ', 208813719, ...NET, 'Web Portals/ISP', 27.9e6, [0.84, 0.84, 'Dec 7 2026', 0.21], 61.8e6, 0.25],
NFLX: ['Netflix Inc', 928.1, -0.42, 1.2, 0.34, 'STK', 'NASDAQ', 15124833, ...NET, 'Internet Content-Entmnt', 3.4e6, 0, 6.2e6, 0.25],
INTC: ['Intel Corp', 24.18, 1.6, 1.1, 0.44, 'STK', 'NASDAQ', 270639, ...SEMI, 71.5e6, 0, 86.1e6, 0.28]
};
const SYMS = Object.keys(ROWS);
// UNI, the wider universe (scanners, search): symbol,name,last,chg %,average volume,IV,beta,industry code (IC),dividend yield %
const UNI = Object.entries({
'STK NASDAQ': 'MU,Micron Technology,118.42,4.87,24e6,0.45,1.48,S,0.39;QCOM,Qualcomm Inc,172.35,2.21,8.5e6,0.36,1.25,S,2;ARM,Arm Holdings ADR,148.9,4.1,9e6,0.51,1.9,S,0;SMCI,Super Micro Computer,46.28,7.82,38e6,0.92,2.2,C,0;MRVL,Marvell Technology,96.14,5.41,15e6,0.47,1.6,S,0.25;' +
'PLTR,Palantir Technologies,78.55,2.96,55e6,0.47,2.1,W,0;COIN,Coinbase Global,268.4,3.05,9.5e6,0.78,2.6,D,0;COST,Costco Wholesale Corp,988.4,-0.66,1.9e6,0.21,0.8,R,0.5;RIVN,Rivian Automotive,13.27,-5.08,31e6,0.81,2,A,0;SOFI,SoFi Technologies,15.93,3.72,42e6,0.47,1.8,D,0',
'STK NYSE': 'ORCL,Oracle Corp,188.72,0.94,9e6,0.31,1.05,W,0.9;CRM,Salesforce Inc,341.1,-1.86,6.5e6,0.33,1.2,W,0.5;UBER,Uber Technologies,71.36,-2.48,19e6,0.41,1.35,N,0;DIS,Walt Disney Co,112.84,-1.12,9.5e6,0.27,1.15,M,0.9;JPM,JPMorgan Chase & Co,248.61,0.72,9e6,0.22,1.05,B,2.2;' +
'BAC,Bank of America Corp,46.92,0.58,36e6,0.26,1.3,B,2.3;XOM,Exxon Mobil Corp,108.25,-1.94,14e6,0.23,0.85,E,3.6;F,Ford Motor Co,10.84,-3.21,52e6,0.39,1.5,A,5.5;NIO,NIO Inc ADR,4.62,-4.55,44e6,0.84,2.3,A,0;PFE,Pfizer Inc,25.71,-2.87,33e6,0.28,0.65,P,6.6',
'ETF ARCA': 'DIA,SPDR Dow Jones Industrial ETF,448.3,0.74,3.2e6,0.13,0.95,F,1.5;GLD,SPDR Gold Shares,251.66,-0.31,7e6,0.16,0.15,G,0;SOXL,Direxion Daily Semiconductor Bull 3X,31.84,9.12,72e6,1.05,4.5,X,0.3',
'ETF NASDAQ': 'SMH,VanEck Semiconductor ETF,262.75,3.02,6.5e6,0.34,1.5,X,0.4;TLT,iShares 20+ Year Treasury Bond ETF,91.48,0.38,28e6,0.15,-0.2,T,4.2'
}).flatMap(([k, rows]) => rows.split(';').map(r => r.split(',').map((x, i) => (i > 1 && i !== 7 ? +x : x)).concat(k.split(' '))));
const IC = {S: SEMI, C: ['Technology', 'Computers', 'Computers'], W: ['Technology', 'Software', 'Applications Software'], N: ['Communications', 'Internet', 'Internet Application Sftwr'], M: ['Communications', 'Media', 'Multimedia'],
A: ['Consumer, Cyclical', 'Auto Manufacturers', 'Auto-Cars/Light Trucks'], R: ['Consumer, Cyclical', 'Retail', 'Retail-Discount'], B: ['Financial', 'Banks', 'Money Center Banks'], D: ['Financial', 'Diversified Finan Serv', 'Finance-Other Services'],
E: ['Energy', 'Oil&Gas', 'Oil Comp-Integrated'], P: ['Consumer, Non-cyclical', 'Pharmaceuticals', 'Medical-Drugs'], F: [...FUND, 'Growth&Income-Large Cap'], X: [...FUND, 'Sector Fund-Technology'], G: ['Funds', 'Commodity Fund', 'Precious Metals'], T: ['Funds', 'Bond Fund', 'Government-Long Term']};const STOCKS = SYMS.concat(UNI.map(u => u[0]));
const INST = {}, reg = (sym, name, last, chg, vol, type, exch, avgVol) => (INST[sym] = {sym, name, last, chg, prev: r2(last / (1 + chg / 100)), vol, dp: 2, tick: 0.01, type, exch, avgVol});
SYMS.forEach(s => {const r = ROWS[s]; reg(s, r[0], r[1], r[2], r[4], r[5], r[6], r[11]);});
UNI.forEach(u => reg(u[0], u[1], u[2], u[3], u[5], u[9], u[10], u[4]));
// the four indices: read-only, regular hours only; outside them the strip shows the ETF in proxy. SPX is about 10.03 × SPY; each ETF's day change follows its index
const INDS = [['SPX', 'S&P 500 Index', 6151.4, 1.12, 0.14, 'CBOE', 416904, 1, 'SPY'], ['NDX', 'Nasdaq 100 Index', 21604.55, 1.46, 0.18, 'NASDAQ', 416843, 1.14, 'QQQ'], ['RUT', 'Russell 2000 Index', 2410.33, 0.88, 0.2, 'RUSSELL', 416888, 1.18, 'IWM'],
['VIX', 'CBOE Volatility Index', 15.82, 3.1, 0.95, 'CBOE', 13455763, null, null]];
INDS.forEach(([s, name, last, chg, vol, exch, , , pr]) => {const I = reg(s, name, last, chg, vol, 'IND', exch, 0); I.mr = s === 'VIX'; I.pr = pr;});
const stepOf = p => (p >= 800 ? 10 : p >= 250 ? 5 : p >= 25 ? 2.5 : 0.5); // option strike step
const sigD = I => (I.vol / sqrt(252)) * 0.85;

// the canonical account, positions, orders, fills, alerts and lists (kit/t_data.js checks them)
const ACCOUNT = ({id: 'DU•••4821', mode: 'PAPER', currency: 'USD', netLiq: 248840.3, dayPnl: 0 /* the positions' sum, set and frozen after FILLS */, unrealized: 27074.2, realized: 412.6, excessLiquidity: 122059, buyingPower: 382250, initMargin: 153278, maintMargin: 126782,
cash: -237295.7, stockValue: 487926.2, optionValue: -1790, leverage: 1.97, accruedDividends: 42.18, accruedInterest: -42.38, sma: 96410, cushion: 0.49, dayTradesLeft: 3, equityWithLoan: 248840.5, availableFunds: 95562.5,
get asOf() {return hmIn(0, 830, {refDay: 0});}, asOfMinute: 830, lookAhead: {get at() {return hmIn(0, 960, {refDay: 0});}, atMinute: 960, initMargin: 168410, maintMargin: 131940, excessLiquidity: 116900.3, availableFunds: 80430.5}, postExpiration: {label: 'Dec 18', margin: 117180, excess: 131660.3}});
// one sentence per account figure for the hover explanations; IB's own term in brackets where it differs
const ACCOUNT_HELP = fz({
netLiq: 'What the account would be worth if you closed everything now (IB: Net Liquidation Value).', dayPnl: 'What the account made or lost today, counted from yesterday’s close (IB: Daily P&L).',
unrealized: 'Gain or loss on what you still hold, against what you paid for it (IB: Unrealized P&L).', realized: 'Gain or loss locked in by today’s closing trades, after commission (IB: Realized P&L).',
excessLiquidity: 'How far the account is above its maintenance margin: at zero IB starts closing positions.', buyingPower: 'How much more stock you could buy on margin right now.',
initMargin: 'The margin IB asks for to open what you hold (IB: Initial Margin Requirement).', maintMargin: 'The margin you must keep to hold what you have (IB: Maintenance Margin Requirement).',
cash: 'Cash in the account; below zero it is a margin loan you pay interest on (IB: Total Cash Value).', stockValue: 'What your shares are worth at the last price (IB: Stock Market Value).',
optionValue: 'What your options are worth at their marks; short options count against you (IB: Option Market Value).', leverage: 'Everything you hold, long and short, divided by net liquidation (IB: Gross Position Value over Net Liquidation).',
accruedDividends: 'Dividends you have earned that IB has not paid in yet (IB: Accrued Dividend).', sma: 'A Reg T credit line that grows when your positions gain (IB: Special Memorandum Account).',
cushion: 'Excess liquidity as a share of net liquidation: the room before a margin call.', dayTradesLeft: 'Day trades you can still make in five days before the pattern day trader rule applies (IB: Day Trades Remaining).',
get lookAhead() {const [ld] = toZ(0, 960), [nld] = toZ(0, NOWM); return `What the margin will be after the next margin change, ${ld === 0 && nld === 0 ? `at ${hmIn(0, 960)} today` : `${WDL[dow(ld)]} ${hmIn(0, 960)}`} (IB: Look Ahead values).`;}, postExpiration: `What the margin and the excess would be if the options expiring ${ACCOUNT.postExpiration.label} expire as they stand (IB: Post-Expiration values).`});
const NOW = fz({day: 0, minute: NOWM, label: 'Fri, Dec 4', year: 2026, month: 11, date: 4, get time() {return hmIn(0, NOWM);}, session: 'regular'});
const OPT_T = dte => (dte + (960 - NOWM) / 1440) / 365; // years to an expiry
// dayPnl is computed below from the previous close and today's fills (dayPnlOf); the option's prevClose is its mark at Thursday's close (the kit's own model, optMarkAt(-1, 960))
const POSITIONS = [['NVDA', 600, 176.2, 4890], ['AAPL', 300, 214.5, 2028], ['MSFT', 120, 430.1, 2574], ['META', 40, 588, 591.2], ['SPY', 200, 571.3, 8400], ['QQQ', 100, 498, 3733], ['AMD', 400, 129.4, 4688]]
.map(([sym, qty, avg, unrealized]) => ({id: sym, sym, kind: 'STK', qty, avg, dayPnl: 0, unrealized, mult: 1}))
.concat({id: 'TSLA-P340', sym: 'TSLA', kind: 'OPT', qty: -2, avg: 9.8, dayPnl: 0, unrealized: 170, mult: 100, mark: 8.95, prevClose: 8.85, right: 'P', strike: 340, expiryId: '20261218', expiry: 'Dec 18 2026', dte: 14,
delta: -0.38, gamma: 0.012, theta: -0.29, vega: 0.31, label: 'TSLA Dec 18 340 P', longLabel: 'TSLA Dec 18 2026 340 Put'});
const ORDERS = fz([['o1', 4021, 'NVDA', 'SELL', 'STP', 172, 600, 'GTC', -16, 612], ['o2', 4188, 'AMD', 'BUY', 'LMT', 134, 200, 'GTC', 0, 605], ['o3', 4102, 'AAPL', 'SELL', 'LMT', 238, 100, 'GTC', -3, 880], ['o4', 4191, 'META', 'BUY', 'LMT', 596, 20, 'DAY', 0, 622]]
.map(([id, ibId, sym, side, type, px, qty, tif, day, minute], i) => ({id, ibId, sym, side, type, px, qty, filled: 0, tif, hours: i === 1 ? 'extended' : 'regular', status: i ? 'Submitted' : 'PreSubmitted', day, minute, get placed() {return placedLabel(day, minute);}})));
// where history comes from: IB Gateway returns today's executions only; yesterday is Keel's own record, older days an imported statement
const SOURCES = fz({ib: {label: 'IBKR', note: 'From IBKR, which returns today only.'}, keel: {label: 'Recorded by Keel', note: 'Keel was running that day and kept its own record.'}, statement: {label: 'IB statement', note: 'From an imported IBKR activity statement.'}});
const srcOf = td => (td >= 0 ? 'ib' : td === -1 ? 'keel' : 'statement');
// fills belong to the trade date of their moment (a fill after 8:00 PM belongs to the next trading day); FILLS is keyed by trade date, newest first
const mkF = (id, day, minute, side, qty, sym, px, venue, commission, realized, x) => {const td = tradeDate(day, minute); return {id, day, minute, side, qty, sym, und: sym, px, venue, session: sess(day, minute), tradeDay: td, commission, realized, source: srcOf(td), ...x};};
const FILLS = {};
[mkF('f1', 0, 768, 'SLD', 50, 'AAPL', 222.8, 'ARCA', 2.4, 412.6), mkF('f2', 0, 581, 'BOT', 100, 'NVDA', 181.2, 'NASDAQ', 0.5, null), mkF('f3', 0, 375, 'BOT', 50, 'AMD', 138.9, 'ARCA', 0.35, null),
mkF('f11', -1, 1010, 'BOT', 50, 'NVDA', 178.21, 'ARCA', 0.5, null), mkF('f4', -1, 912, 'SLD', 50, 'MSFT', 448.2, 'NASDAQ', 1, 904), mkF('f5', -1, 80, 'BOT', 200, 'AMD', 136.4, 'IBEOS', 1, null), mkF('f12', -2, 1214, 'BOT', 50, 'MSFT', 450.41, 'IBEOS', 1, null),
mkF('f6', -2, 845, 'SLD', 2, 'TSLA Dec 18 340 P', 9.8, 'CBOE', 1.3, null, {und: 'TSLA', posId: 'TSLA-P340', opens: true}), mkF('f7', -2, 631, 'BOT', 20, 'META', 581.4, 'NASDAQ', 1, null),
mkF('f8', -3, 662, 'BOT', 100, 'QQQ', 498, 'ARCA', 1, null), mkF('f9', -4, 958, 'SLD', 100, 'AMD', 131.2, 'NASDAQ', 1, 1429), mkF('f10', -4, 585, 'BOT', 100, 'SPY', 571.3, 'ARCA', 1, null)].forEach(f => (FILLS[f.tradeDay] = FILLS[f.tradeDay] || []).push(f));
fz(FILLS);
// a position's day P&L, as IB's daily P&L (reqPnL / reqPnLSingle): the change in its value since the previous close, the trade date's fills included, commissions not.
// = (quantity carried into the trade date, less what was sold) × (price − previous close) + each buy q × (price − fill) + each sale q × (fill − previous close), × multiplier,
// written as qty then × price − qty carried × previous close − the fills' net cost. F: the fills counted; a: the moment (day × 1440 + minute), a fill counts from its minute.
const sqOf = f => (f.side === 'BOT' ? f.qty : -f.qty), refOf = p => (p.kind === 'OPT' ? p.prevClose : INST[p.sym].prev);
const dayPnlOf = (p, price, F, a = 1e9) => {const G = F.filter(f => (f.posId || f.sym) === p.id), q0 = p.qty - sum(G, sqOf), H = G.filter(f => f.day * 1440 + f.minute <= a);
return p.mult * ((q0 + sum(H, sqOf)) * price - q0 * refOf(p) - sum(H, f => sqOf(f) * f.px));};
POSITIONS.forEach(p => {p.dayPnl = r2(dayPnlOf(p, p.kind === 'OPT' ? p.mark : INST[p.sym].last, FILLS[0] || []));});
ACCOUNT.dayPnl = r2(sum(POSITIONS, p => p.dayPnl)); // each position rounded to the cent, the account is their sum
fz(POSITIONS); fz(ACCOUNT);
const mkC = (id, day, minute, sym, side, type, px, qty, tif, reason) => ({id, day, minute, sym, side, type, px, qty, tif, reason, source: day ? 'keel' : 'ib'});
const CANCELLED = fz({
0: [mkC('c1', 0, 665, 'NVDA', 'SELL', 'LMT', 195, 100, 'GTC', 'Cancelled by Trader'), mkC('c2', 0, 622, 'META', 'BUY', 'LMT', 590, 20, 'DAY', 'Cancelled by Trader')]
}); // today only, in IBKR's words: IBKR gives no earlier days and no trace of a changed price (the owner, 2026-12-22)
// price alerts are Keel's: IB's own alerts cannot be created or read through the API
const ALERTS = fz([['a1', 'NVDA', 'above', 190, -4], ['a2', 'AAPL', 'below', 215, -3], ['a3', 'TSLA', 'below', 340, -2]].map(([id, sym, op, px, day]) => ({id, sym, op, px, mode: 'keel', on: true, day})));
const ALERT_NOTE = 'Keel watches this while it is open. To act while Keel is closed, make it an order at IB with a price condition.';
const uniq = a => a.filter((x, i) => a.indexOf(x) === i);
const MINE = ['NVDA', 'AAPL', 'MSFT', 'AMZN', 'META', 'TSLA', 'AMD', 'SPY', 'QQQ'], MACRO = ['SPY', 'QQQ', 'IWM', 'AAPL', 'AMZN', 'META'], SEMIS = ['NVDA', 'AMD', 'AVGO', 'TSM'], ETFS = ['SPY', 'QQQ', 'IWM'];
const LISTS = fz([['all', 'All', uniq([...MINE, ...SEMIS, ...MACRO]), 1], ['held', 'Held', uniq(POSITIONS.map(p => p.sym)), 1], ['mine', 'Mine', MINE], ['macro', 'Macro', MACRO], ['semis', 'Semis', SEMIS], ['etfs', 'Index ETFs', ETFS],
['alerts', 'With alerts', uniq(ALERTS.map(a => a.sym)), 1]].map(([id, name, syms, auto]) => ({id, name, auto: !!auto, syms})));
const posOf = sym => POSITIONS.find(p => p.kind === 'STK' && p.sym === sym) || null;

const NOTIF_KINDS = fz({fill: 'Fills', order: 'Orders', reject: 'Rejected', price: 'Price alerts', opt: 'Option risk', conn: 'Connection', sys: 'Keel'});
const mkN = (id, day, minute, kind, sym, title, body, lead, todo, go, goLabel, facts, flags) => {
const o = {id, day, minute, kind, sym, title, todo, go, goLabel, needsAction: flags === 2, unread: flags > 0};
[['body', body], ['lead', lead], ['facts', facts]].forEach(([k, v]) => (typeof v === 'function' ? gd(o, k, v) : (o[k] = v)));
return o;
};
const NOTIFS = fz([
mkN('n1', 0, 575, 'reject', 'AAPL', 'Order rejected · Sell 50 AAPL stop 220.00', 'IBKR: the stop price is above the last price.',
'Your stop for 50 AAPL never went live. IBKR rejected it a second after Keel sent it: a sell stop must sit below the last price, and AAPL was at 218.40.',
'Your AAPL shares have no stop. Send it again with a stop under the last price, or decide to go without one.', 'ticketStop', 'Fix and send again',
[['Order', 'Sell 50 AAPL · Stop 220.00 · GTC'], ['Last price then', '218.40'], ['IBKR said', 'Error 201 · the stop price is above the last price'], ['Account', 'DU•••4821 · Paper']], 2),
mkN('n2', 0, 780, 'opt', 'TSLA', 'TSLA Dec 18 340 P is 2.0% out of the money', 'Short 2 puts · 14 days left · assignment would buy 200 TSLA at 340.',
'TSLA is 6.77 above your short 340 put. If it closes below 340 on Dec 18 you will likely be assigned 200 shares (68,000 in cash or margin).',
'Look at the chain: roll down / out, buy back, or keep it if you are happy to own TSLA at 340.', 'chain', 'Open the option chain',
[['Position', 'Short 2 · TSLA Dec 18 340 P'], ['Underlying', 'TSLA 346.77'], ['Delta', MIN + '0.38 per contract (IB model greeks)'], ['Assignment cost', '68,000.00']], 2),
mkN('n5', 0, 768, 'fill', 'AAPL', 'Sold 50 AAPL @ 222.80', 'Realized +412.60 after 2.40 commission.', 'Your sell limit for 50 AAPL filled in full at 222.80 on ARCA.', '', 'filled', 'Show in Filled',
[['Fill', 'SLD 50 AAPL @ 222.80 · ARCA'], ['Commission', '2.40'], ['Realized', '+412.60']], 1),
mkN('n3', 0, 692, 'price', 'NVDA', 'NVDA crossed above 183.00', 'Watched by Keel while it was open.', () => `NVDA traded through 183.00 at ${hmIn(0, 692)}. Keel was watching it, so this alert only fires while Keel is running.`,
'If you want this level watched when Keel is closed, turn it into an IB price-conditioned order.', 'chart', 'Open NVDA chart', () => [['Alert', 'NVDA above 183.00'], ['Triggered', `${hmIn(0, 692, {sec: 8})} at 183.04`], ['Watched by', 'Keel (stops when Keel quits)']], 0),
mkN('n4', 0, 660, 'conn', null, 'Connection lost for 0:42', () => `Reconnected at ${hmIn(0, 660, {sec: 42})}. Nothing was missed.`,
() => `Keel lost the connection at ${hmIn(0, 660, {sec: 0})} (error 1100) and reconnected 42 s later (1102). Prices on screen were frozen during the gap.`,
'Nothing to do. Working orders stayed live at IBKR the whole time; executions were re-read on reconnect.', 'none', '', () => [['Lost', `${hmIn(0, 660, {sec: 0})} · code 1100`], ['Restored', `${hmIn(0, 660, {sec: 42})} · code 1102`], ['Retries', '3'], ['Backfilled', '8 bars · 0 fills']], 0),
mkN('n7', 0, 605, 'order', 'AMD', 'Buy limit 134.00 × 200 AMD placed', 'GTC · working at IBKR.', 'A good-till-cancelled buy limit for 200 AMD at 134.00 is working at IBKR.', '', 'orders', 'Show in Orders',
[['Order', 'Buy 200 AMD · Limit 134.00 · GTC'], ['IB order id', '4188']], 0),
mkN('n6', 0, 581, 'fill', 'NVDA', 'Bought 100 NVDA @ 181.20', 'Position now 600 shares.', 'Your buy limit for 100 NVDA filled at 181.20 on NASDAQ.', '', 'filled', 'Show in Filled',
[['Fill', 'BOT 100 NVDA @ 181.20 · NASDAQ'], ['Commission', '0.50'], ['Position', '600 @ 176.20']], 0),
mkN('n9', -1, 1425, 'sys', null, 'Daily restart', () => `Reconnected automatically at ${hmIn(-1, 1427)}.`, () => `The daily restart came at ${hmIn(-1, 1425)} and Keel reconnected at ${hmIn(-1, 1427)}.`, '', 'none', '', () => [['Restart', hmIn(-1, 1425)], ['Reconnected', hmIn(-1, 1427)]], 0),
mkN('n8', -1, 912, 'fill', 'MSFT', 'Sold 50 MSFT @ 448.20', 'Realized +904.00.', 'Your sell limit for 50 MSFT filled at 448.20.', '', 'filled', 'Show in Filled', [['Fill', 'SLD 50 MSFT @ 448.20 · NASDAQ'], ['Realized', '+904.00']], 0),
mkN('n10', -3, 640, 'price', 'TSLA', 'TSLA fell below 350.00', 'Watched by Keel.', () => `TSLA traded below 350.00 at ${hmIn(-3, 640)}.`, '', 'chart', 'Open TSLA chart', () => [['Alert', 'TSLA below 350.00'], ['Triggered', `${hmIn(-3, 640)} at 349.96`]], 0)
]);
const NEWS = fz([
[0, 820, 'BRFG', 'SPY QQQ', 'Midday: major indices hold their gains as the rally broadens'],
[0, 775, 'DJNL', 'NVDA AMD AVGO TSM', 'Semiconductors lead the Nasdaq higher at midday'],
[0, 730, 'BRFG', 'AAPL', 'Apple shares lag as the rest of large-cap technology advances'],
[0, 695, 'DJNL', '', 'Volatility index edges up even as stocks climb'],
[0, 665, 'BRFG', 'IWM', 'Small caps join the advance; Russell 2000 up more than 1%'],
[0, 630, 'DJNL', 'TLT', 'Long-dated Treasury ETF dips in early trade'],
[0, 602, 'BRFUPDN', '', 'Analyst actions: morning summary of rating and price-target changes'],
[0, 576, 'BRFG', 'SPY QQQ', 'Opening bell: stocks open higher with technology out front'],
[0, 525, 'BRFG', '', 'Pre-market: index ETFs point to a firmer open'],
[0, 430, 'DJNL', '', 'Early pre-market: index ETFs trade higher after the overnight session'],
[-1, 980, 'BRFG', 'SPY QQQ', 'Closing summary: large caps end a quiet session slightly lower as small caps edge up'],
[-1, 915, 'DJNL', 'MSFT', 'Software shares slip into the close'],
[-1, 810, 'BRFG', 'NVDA AMD', 'Chip stocks mixed in afternoon trade as the Nasdaq slips'],
[-1, 680, 'DJNL', 'TSLA', 'Automakers mixed at midday; Tesla little changed'],
[-1, 605, 'BRFUPDN', '', 'Analyst actions: mid-morning summary of rating changes'],
[-1, 578, 'BRFG', '', 'Opening bell: a quiet start as traders wait for direction']
].map(([day, minute, provider, syms, headline], i) => ({id: 'h' + (i + 1), day, minute, provider, syms: syms ? syms.split(' ') : [], headline})));
const BULLETINS = fz([
{id: 'b1', day: 0, minute: 485, type: 'system', get title() {const m = toZ(0, 1425)[1]; return `Daily restart every ${m >= 1080 || m < 300 ? 'night' : 'day'} at ${hmIn(0, 1425, {tz: true})}`;}, text: 'Keel reconnects by itself within two minutes; working orders stay live at IBKR.'},
{id: 'b2', day: -1, minute: 1010, type: 'exchange', title: 'Holiday schedule: early close Thu Dec 24, closed Fri Dec 25', get text() {const [ld] = toZ(20, 780); return `US stock markets close at ${hmIn(20, 780, {tz: true})}${ld === 20 ? ' on Dec 24' : ` (${dayShort(ld)}) for Dec 24`} and stay closed on Dec 25.`;}}
]);

const SES = {early: ['Early', 1200, 1260], overnight: ['Overnight', 1260, 240], pre: ['Pre-market', 240, 570], regular: ['Regular', 570, 960], after: ['After-hours', 960, 1200], weekend: ['Weekend', 1200, 1260], closed: ['Closed']};
const SKEYS = Object.keys(SES).slice(0, 5);
// the owner's sentences for the order's trading hours (docs/HOURS-SPEC.md section 2)
const HX = {opt: 'Options trade in regular hours only.', optAll: 'Options are not traded 24/7.', lmt: '24/7 takes limit orders only.', day: '24/7 takes DAY and GTC orders only.', brk: 'A stop and target cannot be attached to a 24/7 order (the stop is a stop order).',
ice: '24/7 does not take iceberg orders.', cond: '24/7 does not take conditional orders.', gat: '24/7 does not take good-after-time orders.', rth: 'FOK and OPG orders work in regular trading hours only.',
gw: '24/7 needs a newer version of IBKR’s program. Update it, or choose Extended hours.', work: 'IBKR keeps a working order in its trading hours: cancel it and place a new order to change them.', mkt: 'A market order fills in regular hours only. Use a limit to trade outside them.',
refused: 'IBKR does not trade this stock 24/7 (10378). Choose Extended hours.', fok: 'FOK is for options only.', opgOpt: 'OPG is not for options.', opgType: 'OPG takes market or limit orders only.',
brtif: 'A stop and target cannot use IOC, FOK or OPG.', wtif: 'A working order can change its time in force only between DAY and GTC, or to IOC.'};
const HOURS = {get tz() {return tzName();}, rollMinute: 1200, order: SKEYS, ...Object.fromEntries(Object.keys(SES).map(k => [k, SES[k][1] == null ? {key: k, label: SES[k][0]} : {key: k, label: SES[k][0], start: SES[k][1], end: SES[k][2]}])), get text() {return thText();}, sentences: HX};
HOURS.early.sundayStart = 1080; fz(HOURS);
// the order's "Trading hours": IB's three trading sessions, in its order
const TRADING_HOURS = fz([['regular', 'Regular hours', 'regular', () => `Regular hours only, ${repeatSpan(0, 570, 0, 960, {tz: true, bare: true})}.`, {exchange: 'SMART', outsideRth: false}, 'regular hours'],
['extended', 'Extended hours', 'overnight pre regular after', () => `Outside regular hours too: ${weekSpan(-5, 1260, 0, 1200)}, with a pause from ${span(0, 1200, 0, 1260, {sep: ' to ', collapse: true})}.`, {exchange: 'SMART', outsideRth: true}, 'extended hours'],
['always', '24/7', SKEYS.join(' ') + ' weekend', 'Day and night, weekends too. Limit orders only. At the weekend IBKR sends them to one venue, where few trade.', {exchange: 'SMART', includeEarly: true}, '24/7']]
.map(([key, label, covers, hint, api, words], i) => {
const o = {key, label, covers: covers.split(' '), api, minServer: i === 2 ? 228 : null, canDefault: i < 2, mark: ['', 'EXT', '24/7'][i], words, until: [960, 1200, 1200][i]};
if (typeof hint === 'function') gd(o, 'hint', hint); else o.hint = hint;
return o;
}));
const HT = Object.fromEntries(TRADING_HOURS.map(h => [h.key, h]));
// options keep the hours of their own contract (read from a paper Gateway on 2026-12-22): OPT_X also trade 7:30 to 9:25 AM and until 4:15 PM ET, OPT_415 have a regular session until 4:15 PM, all others 9:30 AM to 4:00 PM
const OPT_X = 'NVDA AAPL MSFT AMZN META TSLA AMD AVGO TSM GOOGL NFLX INTC MU MRVL PLTR ORCL BAC F PFE SPY QQQ IWM GLD'.split(' '), OPT_415 = 'SPY QQQ IWM GLD DIA SOXL SMH TLT'.split(' ');
const optionHours = sym => {const r = String(sym || '').trim().split(/\s/)[0], ext = OPT_X.includes(r), late = OPT_415.includes(r); return {ext, close: late ? 975 : 960, until: ext || late ? 975 : 960, regular: span(0, 570, 0, late ? 975 : 960, {sep: ' \u2013 ', collapse: false, tz: true}), extended: ext ? span(0, 450, 0, 975, {sep: ' \u2013 ', collapse: false, tz: true}) : ''};};
// optionStatus(sym, hoursKey, day, minute): the status sentence for an option order, from the hours of its contract
const optionStatus = (sym, key = 'regular', day = 0, minute = NOWM) => {
const x = optionHours(sym), [d, m] = norm(day, minute), G = key === 'extended' && x.ext ? [[450, 565], [570, 975]] : [[570, x.close]], on = isTD(d) && G.find(g => m >= g[0] && m < g[1]);
if (on) return `Works now until ${hmIn(d, on[1], {tz: true})}${on[1] === 565 ? ', then from ' + hmIn(d, 570) : ''}.`;
let e = d, n = isTD(d) && G.find(g => g[0] > m); if (!n) {do e++; while (!isTD(e)); n = G[0];}
return `Starts ${ph(d, m, e, n[0], 'at ')}.`;};
const ORDER_TYPES = fz([['LMT', 'Limit', 1, 0, 'Fills at your price or better.'], ['MKT', 'Market', 0, 0, 'Fills at whatever price is there. Regular hours only.'], ['STP', 'Stop', 0, 1, 'Becomes a market order when the stop price trades.'],
['STP LMT', 'Stop limit', 1, 1, 'Becomes a limit order when the stop price trades.'], ['TRAIL', 'Trailing stop', 0, 0, 'A stop that follows the price by an amount or a percentage.'], ['MOC', 'Market on close', 0, 0, 'Fills in the closing auction.'],
['LOC', 'Limit on close', 1, 0, 'Fills in the closing auction at your price or better.']].map(([id, label, p, s, note]) => ({id, label, word: label.toLowerCase(), needsPx: !!p, needsStop: !!s, note})));
const TIFS = fz([['DAY', 'Day', 'Cancelled at the end of today’s session.'], ['GTC', 'Good till cancelled', 'Stays until it fills or you cancel it.'], ['IOC', 'Immediate or cancel', 'Fills what it can at once, cancels the rest.'], ['FOK', 'Fill or kill', 'Options only: fills in full at once or is cancelled.'],
['GTD', 'Good till date', 'Stays until the date you choose.'], ['OPG', 'At the open', 'Takes part in the opening auction only.']].map(([id, label, note]) => ({id, label, note})));
const ALGOS = fz([{id: 'Adaptive', label: 'IB Adaptive', priorities: ['Patient', 'Normal', 'Urgent'], defaultPriority: 'Normal', types: ['LMT', 'MKT'], note: 'IB works the order between the bid and the ask for a better fill. Regular hours only.'}]);
const CONDITIONS = fz([['price', 'Price', 'NVDA last is above 190.00'], ['percent', 'Percent change', 'SPY is down more than 1.5% today'], ['time', 'Time', () => 'after ' + hmIn(0, 945, {tz: true})], ['volume', 'Volume', 'AMD volume is above 40M'],
['margin', 'Margin cushion', 'margin cushion falls below 20%']].map(([id, label, example]) => {const o = {id, label}; if (typeof example === 'function') gd(o, 'example', example); else o.example = example; return o;}));

const SEARCHABLE = fz([...STOCKS, ...INDS.map(x => x[0])].map(s => ({sym: s, name: INST[s].name, type: INST[s].type, exchange: INST[s].exch})));
// search(q, limit): code prefix first, then company name
const search = (q, limit = 8) => {
const u = String(q == null ? '' : q).trim().toUpperCase(); if (!u) return [];
const rank = x => {const n = x.name.toUpperCase(); return x.sym === u ? 0 : x.sym.startsWith(u) ? 1 : n.startsWith(u) ? 2 : n.split(/[^A-Z0-9]+/).some(w => w.startsWith(u)) ? 3 : u.length > 2 && n.includes(u) ? 4 : 9;};
return SEARCHABLE.map((x, i) => [rank(x), i, x]).filter(r => r[0] < 9).sort((a, b) => a[0] - b[0] || a[1] - b[1]).slice(0, limit).map(r => r[2]);
};

// price engine: knots (closes, opens, story moments such as fills) joined in log space on the session clock; the noise between knots vanishes at each.
// ANCH: [day, minute, price]; 960 pins a close, 570 an open. GUARD: [from day, minute, to day, minute, level, 1 below | -1 above]: levels the story
// says were never touched (stops, limits, alerts); the path is mirrored at them.
// SPY and QQQ: every story price is their previous close's factor (606.51 / 598.22, 527.63 / 521.00) times the old one, so each past day's move and the index-to-ETF ratio stay; the fills (571.30, 498.00) stay.
// SPY, QQQ and IWM today: the open is pinned where it keeps SPX's, NDX's and RUT's path of today as it was (each ETF opens as far above its new previous close as its index did: +1.04%, +1.48%, +0.68%)
const ANCH = {
NVDA: [[-4, 960, 178.95], [-3, 960, 182.2], [-2, 960, 180.6], [0, 570, 180.4], [0, 581, 181.2], [0, 693, 183.12]],
AAPL: [[-4, 960, 229.4], [-3, 960, 233], [-2, 960, 230.15], [0, 570, 219.6], [0, 575, 218.4], [0, 768, 222.8]],
MSFT: [[-4, 960, 443.85], [-3, 960, 451], [-2, 960, 451.3], [-1, 912, 448.2]],
META: [[-4, 960, 586.1], [-3, 960, 590.3], [-2, 631, 581.4], [-2, 960, 596.2], [0, 570, 606.2]],
TSLA: [[-4, 960, 355.9], [-3, 570, 353.4], [-3, 641, 349.9], [-3, 960, 348.6], [-2, 845, 346.6], [-2, 960, 345.6], [0, 570, 345.9]],
AMD: [[-4, 958, 131.2], [-4, 960, 131.25], [-3, 960, 135.6], [-2, 960, 138.15], [-1, 80, 136.4], [0, 375, 138.9], [0, 570, 139.3]],
SPY: [[-4, 570, 580.33], [-4, 585, 571.3], [-4, 960, 582.31], [-3, 960, 600.51], [-2, 960, 609.43], [0, 570, 612.81]],
QQQ: [[-4, 960, 500.89], [-3, 662, 498], [-3, 960, 515.68], [-2, 960, 530.26], [0, 570, 535.42]],
IWM: [[0, 570, 235.74]]
};
const GUARD = {
NVDA: [[-16, 612, 0, 832, 172.9, -1], [-4, 0, 0, 832, 189.4, 1], [-1, 0, 0, 692, 182.8, 1]], AAPL: [[-3, 0, 0, 832, 215.7, -1], [-3, 880, 0, 832, 237.3, 1]], TSLA: [[-4, 960, -3, 640, 350.4, -1], [-2, 0, 0, 832, 341.3, -1]],
META: [[0, 0, 0, 621, 591, -1], [0, 622, 0, 832, 597.2, -1]], AMD: [[-1, 570, -1, 960, 132.7, -1], [0, 605, 0, 832, 134.7, -1]], SPY: [[-4, 0, -3, 571, 561, -1]]
};
Object.keys(GUARD).forEach(s => {INST[s].g = GUARD[s].map(([d0, m0, d1, m1, lv, sd]) => [d0 * 1440 + m0, d1 * 1440 + m1, lv, sd]);});
const endOf = d => (d === 0 ? NOWM : closeOf(d));
// a day's P&L: today is canonical, earlier days come from Keel's snapshots, closed days are null
const dayPnl = d => (d === 0 ? ACCOUNT.dayPnl : d > 0 || d < TD[TDN] || !isTD(d) ? null : r2(1900 * sin(d * 1.9 + 0.7) + 800 * sin(d * 0.37 + 2)));
const rt = (I, v) => rd(round(v / I.tick) * I.tick, I.dp);
const WAV = [390, 140, 55, 21, 8].map(p => 6.283185307179586 / p), AMP = [0.75, 0.6, 0.45, 0.35, 0.25];
const vnoise = (seed, t) => {const f = floor(t), u = t - f, a = hs(seed, f); return (u ? a + (hs(seed, f + 1) - a) * u : a) * 2 - 1;};
const SER = new Map();
const series = sym => {
let S = SER.get(sym); if (S) return S;
const I = INST[sym], seed = seedOf(sym), sd = sigD(I), n = TD.length - 2, C = new Float64Array(n + 2), O = new Float64Array(n + 1), R = new Float64Array(n + 1), A = new Map();
(ANCH[sym] || []).forEach(([d, m, p]) => {if (!A.has(d)) A.set(d, []); A.get(d).push([m, p]);});
const at = (d, m) => {const x = (A.get(d) || []).find(k => k[0] === m); return x ? x[1] : 0;};
const mkt = clamp(sd / 0.02, 0.4, 1.3); // the market's share: the P&L calendar and the charts agree
const f1 = 6.283 * hs(seed, 1), f2 = 6.283 * hs(seed, 2), f3 = 6.283 * hs(seed, 3);
const wob = i => 0.5 * sin(i / 7 + f1) + 0.35 * sin(i / 23 + f2) + 0.25 * sin(i / 61 + f3) + 0.3 * gz(seed, i);
C[0] = I.last; C[1] = I.prev;
for (let i = 1; i <= n; i++) {
const r = I.mr ? sd * 3 * (wob(i) - wob(i + 1)) : mkt * (dayPnl(TD[i]) || 0) / 98700 + sd * (0.03 + 0.6 * gz(seed, i) + 0.2 * sin(i / 9 + f1) + 0.12 * sin(i / 31 + f2));
C[i + 1] = at(TD[i + 1], closeOf(TD[i + 1])) || rd(C[i] * exp(-r), I.dp);
}
if (I.pr) {const E = series(I.pr), k = I.prev / E.I.prev; for (let i = 1; i <= n + 1; i++) C[i] = rd(E.C[i] * k, I.dp);} // an index moves with its ETF (pview)
for (let i = 0; i <= n; i++) {R[i] = log(C[i] / C[i + 1]); O[i] = at(TD[i], 570) || rd(C[i + 1] * exp((i ? 0.3 : 0.45) * R[i] + 0.25 * sd * gz(seed + 77, i)), I.dp);}
S = {I, seed, sd, sm: sd / sqrt(390), n, C, O, R, A, K: []};
SER.set(sym, S); return S;
};
const knots = (S, i) => {
let c = S.K[i]; if (c) return c;
const d = TD[i], p = TD[i + 1], e = endOf(d), pts = [[p, closeOf(p), S.C[i + 1]]];
(S.A.get(p) || []).forEach(([m, v]) => {if (m > closeOf(p)) pts.push([p, m, v]);});
(S.A.get(d) || []).forEach(([m, v]) => {if (m < 570) pts.push([d, m, v]);});
pts.push([d, 570, S.O[i]]);
(S.A.get(d) || []).forEach(([m, v]) => {if (m > 570 && m < e) pts.push([d, m, v]);});
pts.push([d, e, S.C[i]]);
return (S.K[i] = {a: pts.map(k => k[0] * 1440 + k[1]), t: pts.map(k => tau(k[0], k[1])), y: pts.map(k => log(k[2])), ph: pts.map((k, j) => AMP.map((_, w) => 6.283 * hs(S.seed + w, k[0] * 1440 + k[1] + j)))});
};
const pval = (S, d, m) => {
if (isNow(d, m)) return S.C[0];
const i = TDI.get(isTD(d) && m <= endOf(d) ? d : nextTD(d));
if (i === undefined || i > S.n) return S.C[S.n + 1];
const c = knots(S, i), a = d * 1440 + m, last = c.a.length - 2; let k = 0; while (k < last && a >= c.a[k + 1]) k++;
const t1 = c.t[k], dt = c.t[k + 1] - t1; if (dt <= 0) return exp(a < c.a[k + 1] ? c.y[k] : c.y[k + 1]);
const t = tau(d, m), x = (t - t1) / dt; if (x <= 0) return exp(c.y[k]); if (x >= 1) return exp(c.y[k + 1]);
const ph = c.ph[k]; let g = 0.2 * vnoise(S.seed + 5, t / 5) + 0.12 * vnoise(S.seed + 1, t);
for (let w = 0; w < 5; w++) g += AMP[w] * sin(t * WAV[w] + ph[w]);
return exp(c.y[k] + (c.y[k + 1] - c.y[k]) * x + S.sm * sqrt(dt * x * (1 - x)) * g);
};
const pview = (I, d, m) => {
if (I.type === 'IND' && !isNow(d, m)) {if (!isTD(d) || m < 570) {d = prevTD(d); m = closeOf(d);} else m = min(m, closeOf(d));}
// SPX, NDX and RUT are their ETF scaled: by the ratio of the previous closes, drifting today to the ratio of the canonical lasts
if (I.pr) {const E = INST[I.pr], k = I.prev / E.prev, a = tau(-1, 960), x = d < 0 ? 0 : clamp((tau(d, m) - a) / (tau(0, NOWM) - a), 0, 1); return rd(pview(E, d, m) * k * (I.last / E.last / k) ** x, I.dp);}
let v = pval(series(I.sym), d, m); const a = d * 1440 + m;
if (I.g) for (const [a0, a1, lv, s] of I.g) if (a >= a0 && a <= a1 && (v - lv) * s > 0) v = 2 * lv - v;
return rd(v, I.dp);
};
const USHAPE = (m, c) => (0.55 + 2.2 * exp(-(m - 570) / 22) + 1.6 * exp(-(c - m) / 18)) / 0.748;
const dayFactor = (S, d) => {const i = TDI.get(d); return 0.75 + 0.5 * hs(S.seed + 3, d) + min(1.2, 9 * abs(i === undefined || i > S.n ? 0 : S.R[i]));};
// a minute's share of a usual day's volume (avgVolume / 390 a minute on average) in session s; f is the day's factor; the Early hour is a tenth of overnight
const vw = (s, m, c, f) => (s === 'regular' ? f * USHAPE(m, c) : s === 'pre' ? 0.012 * f * (0.3 + (1.7 * (m - 240)) / 330) : s === 'after' ? f * (0.004 + 0.035 * exp(-(m - c) / 50)) : s === 'early' ? 0.00012 : 0.0012);
const mvol = (I, S, d, m, f) => {
if (!I.avgVol) return 0; const s = sess(d, m); if (s === 'closed') return 0;
return round((I.avgVol / 390) * (0.6 + 0.8 * hs(S.seed + 9, d * 1440 + m)) * vw(s, m, closeOf(d), f));
};
const DAYS = memo(260);
const gen = (sym, d, m0, m1) => {
const I = INST[sym], S = series(sym), n = m1 - m0, P = new Float64Array(n + 1), V = new Float32Array(n + 1), f = dayFactor(S, isTD(d) ? d : nextTD(d)), stop = d > 0 ? -1 : d === 0 ? NOWM : 1e9;
for (let j = 0; j <= n; j++) {const m = m0 + j; P[j] = pview(I, d, m); V[j] = m < stop ? mvol(I, S, d, m, f) : 0;}
return {P, V, m0, S, I};
};
const dayArr = (sym, d) => DAYS(sym + '|' + d, () => gen(sym, d, 0, 1440));
const mkBar = (D, d, s, e, session) => {
const {P, V, m0, S, I} = D, wk = S.sm * (session === 'regular' ? 0.6 : 0.25); let h = -1e99, l = 1e99, v = 0;
for (let j = s - m0; j < e - m0; j++) {const a = P[j], b = P[j + 1], k = d * 1440 + m0 + j, u = hs(S.seed + 21, k), w = hs(S.seed + 22, k), hi = max(a, b) * (1 + wk * u * u), lo = min(a, b) * (1 - wk * w * w); if (hi > h) h = hi; if (lo < l) l = lo; v += V[j];}
return {day: d, minute: s, o: P[s - m0], h: rt(I, h), l: rt(I, l), c: P[e - m0], v: I.type === 'IND' ? 0 : v, session};
};
const STATS = memo(16000);
const dstat = (sym, d, until) => {
const e = min(until == null ? 1e9 : until, endOf(d));
return STATS(sym + '|' + d + '|' + e, () => {
const D = gen(sym, d, 570, e), b = mkBar(D, d, 570, e, 'regular'); let pv = 0;
for (let j = 0; j < e - 570; j++) pv += D.V[j] * (D.P[j] + D.P[j + 1]) * 0.5;
b.vwap = b.v ? rd(pv / b.v, D.I.dp) : b.c; return b;
});
};

// px(sym, day, minute): the price path; px(s, 0, 832) is the last price, px(s, -1, 960) the previous close
const px = (sym, day = 0, minute = NOWM) => {
const I = INST[sym]; if (!I) return null;
const [d, m] = norm(day, minute), f = floor(m); if (isNow(d, m)) return I.last;
if (d < TD[TDN]) return px(sym, TD[TDN], 960);
if (f === m) return pview(I, d, m);
const a = pview(I, d, f); return rd(a + (pview(I, d, f + 1) - a) * (m - f), I.dp);
};
// tick k: the last price stays within about ±0.25% of the canonical last
const lastAt = (I, k) => {if (!k) return I.last; const s = 6.283 * hs(seedOf(I.sym), 99), A = min(0.0025, sigD(I) * 0.11); return rt(I, I.last * (1 + (A * (0.6 * (sin(k * 1.31 + s) - sin(s)) + 0.4 * (sin(k * 0.43 + 2 * s) - sin(2 * s)))) / 2));};
const VENUES = ['NSDQ', 'ARCA', 'BATS', 'EDGX', 'IEX', 'MEMX', 'NYSE'], venueOf = (I, i) => VENUES[i % 7];
const book = (I, k) => {const last = lastAt(I, k), sp = I.type === 'STK' ? clamp(round(last * 0.004), 1, 3) : 1, up = hs(seedOf(I.sym) + 31, k) < 0.5, t = I.tick; return I.type === 'IND' ? {last, bid: last, ask: last, up} : {last, bid: rd(up ? last - sp * t : last, I.dp), ask: rd(up ? last : last + sp * t, I.dp), up};};
const ladder = (I, k, side, levels) => {
const B = book(I, k), seed = seedOf(I.sym) + (side > 0 ? 41 : 43), lots = clamp(round(I.avgVol / 4e6), 2, 45), out = []; let p = side > 0 ? B.ask : B.bid, v0 = floor(hs(seed, k) * 7);
for (let i = 0; i < levels; i++) {
if (i) {const h = hs(seed + i, k * 3 + 1); if (h > 0.38 || i % 3 === 0) p = rd(p + side * I.tick * (h > 0.9 ? 2 : 1), I.dp);}
out.push({px: p, size: 100 * (1 + floor(hs(seed + i * 7, k) * lots * (1 + i * 0.25))), mm: venueOf(I, v0 + i)});
}
return out;
};
const topSize = (I, k, side) => {const r = ladder(I, k, side, 3); return I.type === 'IND' ? 0 : sum(r, x => (x.px === r[0].px ? x.size : 0));};
const lastSize = (I, k) => (I.type === 'IND' ? 0 : 100 * (1 + floor(hs(seedOf(I.sym) + 51, k) * 5)));
// two NYSE names have no subscription for their listing exchange in the mock account: delayed 15 minutes everywhere
const dataOf = sym => (sym === 'F' || sym === 'PFE' ? 'delayed' : 'live');
// the volume of today's trade date before the open: Thursday's Early hour and overnight session, then the pre-market
const PRE = segsOf(0, true).filter(z => z[0] < 0 || z[1] < 570).map(([d, a, b]) => [d, a, d < 0 ? b : min(b, 570)]), PV = memo(300);
const preVol = sym => PV(sym, () => {let v = 0; PRE.forEach(([d, a, b]) => {const D = dayArr(sym, d); for (let m = a; m < b; m++) v += D.V[m];}); return v;});
// a usual day's share of its volume done by now (the scanner's "× usual volume"): the same weights with a day factor of 1
const USUAL = sum(segsOf(0, true), ([d, a, b, s]) => {let w = 0; for (let m = a; m < min(b, d < 0 ? 1440 : NOWM); m++) w += vw(s, m, closeOf(d), 1); return w;}) / 390;
// quote(sym, tick): the live quote; tick 0 is canonical
const QT = memo(4000);
const quote = (sym, tick = 0) => {
const I = INST[sym], k = tk(tick); if (!I) return null;
return QT(sym + '|' + k, () => {
const st = dstat(sym, 0), B = book(I, k), last = B.last;
return fz({sym, last, bid: B.bid, ask: B.ask, bidSize: topSize(I, k, -1), askSize: topSize(I, k, 1), open: st.o, high: max(st.h, last), low: min(st.l, last), prevClose: I.prev, chg: rd(last - I.prev, I.dp),
chgPct: rd(((last / I.last) * (1 + I.chg / 100) - 1) * 100, 2), volume: I.avgVol ? round(st.v + preVol(sym) + (I.avgVol / 15600) * (k + 0.5 * (sin(k * 0.7 + 1) - sin(1)))) : 0, vwap: st.vwap, lastSize: lastSize(I, k), halted: false,
dir: k ? sign(last - lastAt(I, k - 1)) : 0, dataType: dataOf(sym)});
});
};
const IVM = {'1m':1,'5m':5,'15m':15,'30m':30,'1h':60,'4h':240};
const fold = (a, b) => {a.h = max(a.h, b.h); a.l = min(a.l, b.l); a.v += b.v;};
const dayBars = (sym, k, T, until, ext) => {
const out = [];
segsOf(T, ext).forEach(([d, s0, s1, name]) => {
const D = dayArr(sym, d), u = d < T ? (until < 0 ? until + 1440 : 1440) : until;
if (k === 60 && ext && s0 === 570) {const p = out.at(-1); if (p && p.minute === 540 && u > 570) {const b = mkBar(D, d, 570, min(600, s1, u), name); fold(p, b); p.c = b.c;} s0 = 600;}
for (let s = s0; s < s1 && s < u; s += k) out.push({...mkBar(D, d, s, min(s + k, s1, u), name), tradeDay: T});
});
return out;
};
const monthOf = d => {const x = dateOf(d); return x.getUTCFullYear() * 12 + x.getUTCMonth();};
const IPO = {ARM:24284,RIVN:24262,SOFI:24257,COIN:24255,PLTR:24248,UBER:24232,NIO:24224};
const mkM = (day, o, h, l, c, v, g) => ({day, minute: 570, o, h, l, c, v, session: 'regular', g});
const extMo = (sym, raw, need) => {
const I = INST[sym], m0 = IPO[sym] || 24180; if (!raw.length || raw.length >= need || raw[0].g <= m0) return raw;
const sd = seedOf(sym) + 89, sm = I.vol * .245, wk = sm * (I.mr ? .35 : .55), pre = [], w = (x, g, j, s) => rt(I, max(I.tick, x * (1 + s * wk * (.2 + .8 * hs(sd + j, g)))));
for (let g = raw[0].g - 1, c = raw[0].o; g >= m0 && raw.length + pre.length < need; g--) {
let d = offOf(floor(g / 12), g % 12, 1); while (dow(d) % 6 === 0) d++;
const o = rt(I, clamp(c * exp(-(I.mr ? log(18 / c) * .35 + .18 * gz(sd, g) : .008 + sm * (.65 * gz(sd, g) + .25 * sin(g / 7 + sd % 5)))), max(I.tick * 10, I.mr ? 10 : I.last * .08), I.mr ? 42 : I.last * 2.5));
pre.unshift(mkM(d, o, w(max(o, c), g, 1, 1), w(min(o, c), g, 2, -1), c, I.avgVol ? round(I.avgVol * 21 * (.7 + .6 * hs(sd + 3, g))) : 0, g)); c = o;
}
return pre.concat(raw);
};
const BARS = memo(400);
// bars(sym, interval, {day, until, count, ext}): OHLCV of trade date `day` (with ext from 8:00 PM)
const bars = (sym, interval = '5m', opts) => {
const I = INST[sym], o = opts || {}, k = IVM[interval]; if (!I) return [];
let day = min(0, o.day == null ? 0 : o.day | 0), until = o.until == null ? (day ? 1200 : NOWM) : clamp(+o.until, -360, 1440);
if (!day) until = min(until, NOWM); if (day < TD[TDN]) day = TD[TDN];
const ext = o.ext !== false && I.type !== 'IND', count = o.count == null ? 0 : max(1, o.count | 0);
return BARS([sym, interval, day, until, count, ext, k ? timeKey() : ''].join('|'), () => {
let raw = [];
if (k) {
for (let d = day; d >= TD[TDN] && d > day - 90; d--) {raw = dayBars(sym, k, d, d === day ? until : 1440, ext).concat(raw); if (!count || raw.length >= count) break;}
raw = (count ? raw.slice(-count) : raw).map(b => ({...b, label: hmIn(b.day, b.minute)}));
} else {
let i = TDI.get(isTD(day) ? day : prevTD(day)); if (isTD(day) && until <= 570) i++;
const qy = interval === '1Q' ? 3 : interval === '1Y' ? 12 : 0, mo = interval === '1M' || qy;
const want = count || {'1W':104,'1M':144,'1Q':48,'1Y':16}[interval] || 250, need = qy ? want * qy + qy : want, key = interval === '1W' ? d => d - (dow(d) + 6) % 7 : mo ? monthOf : d => d;
for (; i <= TDN && raw.length <= need; i++) {const d = TD[i], b = dstat(sym, d, d === day ? until : null), g = key(d), top = raw[0]; if (top && top.g === g) {top.day = d; top.o = b.o; fold(top, b);} else raw.unshift(mkM(d, b.o, b.h, b.l, b.c, b.v, g));}
if (mo) raw = extMo(sym, raw, need);
if (qy) {const out = []; for (const b of raw) {const g = floor(b.g / qy), top = out.at(-1); if (top && top.g === g) {fold(top, b); top.c = b.c;} else out.push({...b, g});} raw = out;}
raw = raw.slice(-want).map(({g, ...b}) => ({...b, tradeDay: b.day, label: qy === 12 ? String(g) : qy ? `Q${g % 4 + 1} ${floor(g / 4)}` : mo ? `${MON[g % 12]} ${floor(g / 12)}` : dayShort(b.day)}));
}
return Object.freeze(raw.map((b, t) => Object.freeze({t, ...b})));
});
};
// ma(bars, n): moving average of the closes (null until n bars exist)
const ma = (bs, n) => {const out = []; let s = 0; for (let i = 0; i < bs.length; i++) {s += bs[i].c; if (i >= n) s -= bs[i - n].c; out.push(i >= n - 1 ? s / n : null);} return out;};
// hiLo(bars, from, to): highest high and lowest low of an index range
const hiLo = (bs, from = 0, to = bs.length - 1) => {let hi = null, lo = null, hiIdx = -1, loIdx = -1; for (let i = max(0, from); i <= min(to, bs.length - 1); i++) {if (hiIdx < 0 || bs[i].h > hi) {hi = bs[i].h; hiIdx = i;} if (loIdx < 0 || bs[i].l < lo) {lo = bs[i].l; loIdx = i;}} return {hi, hiIdx, lo, loIdx};};
// spark(sym, n, day): the regular session (today: so far) as n prices
const spark = (sym, n = 40, day = 0) => {const d = isTD(day) ? day : prevTD(day), e = endOf(d), out = []; for (let i = 0; i < n && INST[sym]; i++) out.push(px(sym, d, 570 + ((e - 570) * i) / max(1, n - 1))); return out;};
// dayStats(sym, day): regular-session OHLC, volume, vwap, change; null on a closed day
const dayStats = (sym, day = 0) => {
const I = INST[sym]; if (!I || !isTD(day) || day > 0 || day < TD[TDN]) return null;
const b = dstat(sym, day), p = prevTD(day), pc = day ? px(sym, p, closeOf(p)) : I.prev;
return {open: b.o, high: b.h, low: b.l, close: b.c, volume: b.v, vwap: b.vwap, prevClose: pc, chgPct: day ? rd((b.c / pc - 1) * 100, 2) : I.chg};
};
// volumeProfile(sym, day, bins): regular-session volume by price level
const volumeProfile = (sym, day = 0, bins = 24) => {
if (!INST[sym]) return [];
const d = isTD(day) ? day : prevTD(day), D = dayArr(sym, d), e = endOf(d), st = dstat(sym, d), w = (st.h - st.l) / bins || 1, out = [];
for (let i = 0; i < bins; i++) out.push({price: rd(st.l + w * (i + 0.5), INST[sym].dp), size: 0});
for (let m = 570; m < e; m++) out[clamp(floor(((D.P[m] + D.P[m + 1]) / 2 - st.l) / w), 0, bins - 1)].size += D.V[m];
return out;
};
// volHistory(sym, n): daily implied and 30-day historical volatility, oldest first
const VH = memo(64);
const volHistory = (sym, n = 60) => VH(sym + '|' + n, () => {
if (!INST[sym]) return fz([]);
const I = INST[sym], S = series(sym), seed = S.seed + 61, w = i => 0.5 * sin(i / 13 + seed % 7) + 0.3 * sin(i / 41 + seed % 5) + 0.25 * gz(seed, i), out = [];
for (let i = min(n, TDN - 40) - 1; i >= 0; i--) {let q = 0; for (let j = i; j < i + 30; j++) q += S.R[j] * S.R[j]; out.push({day: TD[i], iv: rd(I.vol * exp(0.16 * (w(i) - w(0))), 4), hv: rd(sqrt((q / 30) * 252), 4)});}
return fz(out);
});

// Black-Scholes (r = 4%): theta per day, vega per vol point
const RF = 0.04;
const ncdf = x => {const z = abs(x) / Math.SQRT2, t = 1 / (1 + 0.3275911 * z); return 0.5 * (1 + sign(x) * (1 - ((((1.061405429 * t - 1.453152027) * t + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t * exp(-z * z)));};
const bs = (S, K, T, v, call) => {
if (T <= 1e-7 || v <= 0) {const itm = call ? S > K : S < K; return {px: max(0, call ? S - K : K - S), delta: itm ? (call ? 1 : -1) : 0, gamma: 0, theta: 0, vega: 0};}
const sq = v * sqrt(T), d1 = (log(S / K) + (RF + (v * v) / 2) * T) / sq, d2 = d1 - sq, df = exp(-RF * T), pdf = exp(-d1 * d1 / 2) / 2.5066282746;
const cp = S * ncdf(d1) - K * df * ncdf(d2), th = -(S * pdf * v) / (2 * sqrt(T)), g = {gamma: pdf / (S * sq), vega: (S * pdf * sqrt(T)) / 100};
return call ? {px: cp, delta: ncdf(d1), theta: (th - RF * K * df * ncdf(d2)) / 365, ...g} : {px: cp - S + K * df, delta: ncdf(d1) - 1, theta: min(0, (th + RF * K * df * ncdf(-d2)) / 365), ...g};
};
// the held option's vol is solved so that the model mark now equals the position's mark
const OPTP = POSITIONS.find(p => p.kind === 'OPT');
const OPT_IV = (() => {let lo = 0.05, hi = 2; for (let i = 0; i < 60; i++) {const mid = (lo + hi) / 2; if (bs(INST[OPTP.sym].last, OPTP.strike, OPT_T(OPTP.dte), mid, false).px > OPTP.mark) hi = mid; else lo = mid;} return (lo + hi) / 2;})();
const optMarkAt = (day, minute) => (isNow(day, minute) ? OPTP.mark : r2(bs(px(OPTP.sym, day, minute), OPTP.strike, OPT_T(OPTP.dte) + (-day * 1440 + NOWM - minute) / 525600, OPT_IV, false).px));
const optMarkLive = (p, spot) => {const u = spot - INST[p.sym].last; return max(0.05, r2(p.mark + p.delta * u + 0.5 * p.gamma * u * u));};

// SY: contract details and quote extras for every instrument; the 52-week range and the historical volatility come from the daily bars (lazily outside the core)
const W52 = memo(64);
const w52 = sym => W52(sym, () => {let hi = -1, lo = 1e99; for (let i = 0; i < 252; i++) {const b = dstat(sym, TD[i]); hi = max(hi, b.h); lo = min(lo, b.l);} return [hi, lo];});
const dStr = d => `${dayShort(d)} ${dateOf(d).getUTCFullYear()}`;
// estimated earnings dates (IB's scanner; confirmed dates need Wall Street Horizon): month-day and b(efore open) or a(fter close); the rest spread over Jan 12 to Feb 26 2027
const EARN = Object.fromEntries('AVGO 1210a TSM 0114b NFLX 0119a TSLA 0120a MSFT 0126a META 0127a AAPL 0128a INTC 0128a AMD 0202a GOOGL 0202a AMZN 0204a NVDA 0224a'.match(/\S+ \S+/g).map(x => {const [s, c] = x.split(' '); return [s, [offOf(c[0] === '1' ? 2026 : 2027, c.slice(0, 2) - 1, +c.slice(2, 4)), c[4]]];}));
const earnOf = s => {
const h = seedOf(s), a = offOf(2027, 0, 12); let [d, w] = EARN[s] || [a + floor(hs(h, 7) * (offOf(2027, 1, 26) - a + 1)), hs(h, 8) < 0.4 ? 'b' : 'a']; while (!isTD(d)) d++;
return {date: dStr(d), short: dayShort(d), dte: d, when: w === 'b' ? 'before open' : 'after close', est: true};
};
const SY = {};
const mkSY = (s, core, beta, conId, ind, avgVolume, dv, short, fee) => {
const I = INST[s], stk = I.type !== 'IND', y = SY[s] = {sym: s, name: I.name, last: I.last, chg: I.chg, prevClose: I.prev, beta, iv: I.vol, strikeStep: stk ? stepOf(I.last) : null, type: I.type, conId, exchange: stk ? 'SMART' : I.exch, primaryExchange: I.exch, currency: 'USD',
industry: ind[0], category: ind[1], subcategory: ind[2], minTick: 0.01, get tradingHours() {return stk ? thText() : ixhText();}, avgVolume, dividend: dv && dv[0] ? {ttm: dv[0], next12m: dv[1], nextDate: dv[2], nextAmount: dv[3]} : null, shortableShares: short ? short[0] : null, shortable: short ? short[1] : null,
feeRate: fee, optionImpliedVol: stk ? I.vol : null, historicalVol: 0, week52High: 0, week52Low: 0, core, tradable: stk, dataType: dataOf(s), earnings: I.type === 'STK' ? earnOf(s) : null, proxy: (INDS.find(x => x[0] === s) || [])[8] || null};
['week52High', 'week52Low'].forEach((k, i) => gd(y, k, () => w52(s)[i]));
if (core) y.historicalVol = volHistory(s, 1)[0].hv; else gd(y, 'historicalVol', () => volHistory(s, 1)[0].hv);
};
SYMS.forEach(s => {const r = ROWS[s]; mkSY(s, true, r[3], r[7], r.slice(8, 11), r[11], r[12], [r[13], 3], r[14]);});
UNI.forEach(([s, , last, , av, iv, beta, code, yl]) => {
const h = seedOf(s), ttm = r2((last * yl) / 100), n12 = r2(ttm * 1.02), hard = iv > 0.75; let ex = 3 + floor(hs(h, 4) * 90); while (!isTD(ex)) ex++;
mkSY(s, false, beta, 1e6 + floor(hs(h, 5) * 6e8), IC[code], av, [ttm, n12, dStr(ex), r2(n12 / 4)], [round((av * (0.3 + 0.6 * hs(h, 6))) / 1e5) * 1e5, hard ? 2 : 3], hard ? r2(1 + 6 * hs(h, 9)) : 0.25 + r2(hs(h, 9) * 0.1));
});
INDS.forEach(([s, , , , , , conId, beta]) => mkSY(s, false, beta, conId, ['Indices', s === 'VIX' ? 'Volatility Index' : 'Equity Index', s === 'VIX' ? 'Volatility' : 'Broad Market'], null, null, null, null));
fz(SY);
const UNIVERSE = fz(Object.keys(SY));
const STRIP = fz(INDS.map(([s, , , , , , , , proxy]) => {const I = INST[s]; return {sym: s, name: I.name, last: I.last, chg: I.chg, prevClose: I.prev, dp: I.dp, unit: '%', inverse: s === 'VIX', proxy, proxyName: proxy ? INST[proxy].name : null};}));
// strip(tick, minute, day): the strip cells; outside regular hours SPY, QQQ and IWM stand in for their indices (proxyFor) and VIX shows its last value, closed
const strip = (tick = 0, minute = NOWM, day = 0) => {
const [d, m] = norm(day, minute), s = sess(d, m), out = s !== 'regular', live = isNow(d, m);
return STRIP.map(c => {
const p = out ? c.proxy : null, sym = p || c.sym, I = INST[sym], q = live && quote(sym, out && !p ? 0 : tick), L = out && !p ? (isTD(d) && m >= 570 ? d : prevTD(d)) : null, b = prevTD(L == null ? tradeDate(d, m) : L), last = q ? q.last : L == null ? px(sym, d, m) : px(sym, L, closeOf(L)), ref = px(sym, b, closeOf(b));
return {sym, base: c.sym, name: I.name, last, chg: q ? q.chg : rd(last - ref, I.dp), chgPct: q ? q.chgPct : rd((last / ref - 1) * 100, 2), dp: I.dp, unit: '%', inverse: c.inverse, session: s, closed: (out && !p) || s === 'closed', proxyFor: p ? c.sym : null, dir: q ? q.dir : 0};
});
};
// depth(sym, tick, levels): the book by venue; the best rows are the quote's bid and ask
// subscribed: a full book for NASDAQ and ARCA listings; a NYSE listing shows the top of the book only (no NYSE OpenBook); an index has none
const depth = (sym, tick = 0, levels = 10) => {
const I = INST[sym]; if (!I || I.type === 'IND') return {bids: [], asks: [], subscribed: false, note: I ? 'An index has no order book.' : null};
const full = I.exch !== 'NYSE', k = tk(tick), top = side => (levels < 1 ? [] : [{...ladder(I, k, side, 1)[0], size: topSize(I, k, side)}]); // top of book: one row with the quote's size
return {bids: full ? ladder(I, k, -1, levels) : top(-1), asks: full ? ladder(I, k, 1, levels) : top(1), subscribed: full, note: full ? null : 'Top of book only. A full book needs NYSE OpenBook at IB.'};
};
// prints(sym, tick, n): the tape, newest first; the newest is the quote's last trade
const prints = (sym, tick = 0, n = 30) => {
const I = INST[sym], out = []; if (!I || I.type === 'IND') return out; const k0 = tk(tick), seed = seedOf(sym) + 71; let back = 0;
for (let j = 0; j < n; j++) {
const k = k0 - j; let p, side, t;
if (k >= 0) {const B = book(I, k); p = B.last; side = B.bid === B.ask ? 'mid' : B.up ? 'buy' : 'sell'; t = k * 1.5;}
else {back += 1.5 + 4 * hs(seed, k); t = -back; const h = hs(seed + 1, k); side = h < 0.42 ? 'buy' : h < 0.84 ? 'sell' : 'mid'; p = rt(I, px(sym, 0, NOWM + t / 60) + (side === 'buy' ? I.tick : side === 'sell' ? -I.tick : 0));}
const sec = NOWM * 60 + t, h2 = hs(seed + 2, k);
out.push({minute: floor(sec / 60), sec: floor(((sec % 60) + 60) % 60), px: p, size: k >= 0 ? lastSize(I, k) : h2 < 0.2 ? 1 + floor(h2 * 400) : 100 * (1 + floor(h2 * 6)), venue: venueOf(I, floor(hs(seed + 3, k) * 7)), side, session: sess(0, floor(sec / 60))});
}
return out;
};

// sessionAt(minute, day): 'early' | 'overnight' | 'pre' | 'regular' | 'after' | 'closed'; without a day, an ordinary weekday (never 'closed')
const at0 = (minute, day) => (day == null ? [-3, ((minute % 1440) + 1440) % 1440] : norm(day, minute)); // day -3: Tue Dec 1, between two trading days
const sessionAt = (minute = NOWM, day) => sess(...at0(minute, day));
// seek(d, m, f): the first session boundary after (d, m) where f(day, minute) holds
const BND = [0, 240, 570, 780, 960, 1020, 1080, 1200, 1260];
const seek = (d, m, f) => {for (let k = 0; k < 15; k++, d++, m = -1) for (const b of BND) if (b > m && f(d, b)) return [d, b]; return [d, 0];};
// sessionInfo(minute, day): the session, when it ends, what follows, and the toolbar's words
const sessionInfo = (minute = NOWM, day) => {
const [d, m] = at0(minute, day), key = sess(d, m), [e, at] = seek(d, m, (x, b) => sess(x, b) !== key), next = sess(e, at), [l0] = toZ(d, m), [l1, lm] = toZ(e, at), t = rc(lm, c24), other = /^(closed|weekend)$/.test(key) && l1 !== l0;
const text = {regular: `Regular, closes ${t}`, after: `After-hours, until ${t}`, early: `Early, until ${t}`, overnight: `Overnight, pre-market at ${t}`, pre: `Pre-market, opens ${t}`, weekend: `Weekend, until ${other ? wL(l1) + ' ' : ''}${t}`, closed: `Closed, ${SES[next][0]} opens ${other ? wL(l1) + ' ' : ''}${t}`}[key];
return {key, label: SES[key][0], closesAt: (other ? w3(l1) + ' ' : '') + t, closesAtMinute: at, next, nextLabel: SES[next][0], text};
};
const segOf = ([key, d0, a, d1, b]) => {
const [l0, m0] = toZ(d0, a), [l1, m1] = toZ(d1, b), far = d1 - d0 > 1;
return {key, label: SES[key][0], startDay: d0, start: a, endDay: d1, end: b, text: far ? `${w3(l0)} ${rc(m0, c24)} – ${w3(l1)} ${rc(m1, c24)}` : `${rc(m0, c24)} – ${rc(m1, c24)}`, hoursLong: ((d1 - d0) * 1440 + b - a) / 60};
};
const TYPEA = {MKT: 'a market order', STP: 'a stop', 'STP LMT': 'a stop limit', TRAIL: 'a trailing stop', MOC: 'a market-on-close order', LOC: 'a limit-on-close order'}, RTH = /^(IOC|FOK|OPG)$/, RTHX = /^(FOK|OPG)$/; // IB takes IOC outside regular hours, FOK and OPG not (previews of 2026-12-22)
// hoursCheck(order): which trading hours, order types and times in force combine (docs/HOURS-SPEC.md); an inert choice carries the sentence that says why
const hoursCheck = order => {
const o = order || {}, hours = HT[o.hours] ? o.hours : 'regular', type = o.type || 'LMT', tif = o.tif || 'DAY', opt = o.kind === 'OPT' || o.option === true || /\s/.test(String(o.sym || '').trim()), always = hours === 'always', lab = HT[hours].label, rth = RTH.test(tif), optR = opt && !optionHours(o.sym).ext;
const cond = !!(o.condition || (o.conditions && o.conditions.length)), problems = [], alt = ' Choose Regular or Extended hours for ';
const why = k => (optR ? (k === 'regular' ? null : HX.opt) : opt && k === 'always' ? HX.optAll : o.working ? (k === hours ? null : HX.work) : k === 'regular' ? null : k === 'extended' ? (RTHX.test(tif) ? HX.rth : null) : type !== 'LMT' ? HX.lmt : !/^(DAY|GTC)$/.test(tif) ? HX.day : o.bracket ? HX.brk
: o.iceberg || o.displaySize > 0 ? HX.ice : cond ? HX.cond : o.goodAfter ? HX.gat : o.server != null && o.server < 228 ? HX.gw : null);
const fact = t => (o.working && t !== tif && !/^(DAY|GTC|IOC)$/.test(t) ? HX.wtif : t === 'FOK' && !opt ? HX.fok : o.bracket && RTH.test(t) ? HX.brtif : t === 'OPG' ? (opt ? HX.opgOpt : /^(MKT|LMT)$/.test(type) ? null : HX.opgType) : null);
const H = Object.fromEntries(TRADING_HOURS.map(h => [h.key, why(h.key)]));
if (o.hours != null ? !HT[o.hours] : o.session != null) problems.push({field: 'hours', text: `${o.hours != null ? `Unknown trading hours “${o.hours}”` : 'The order has “session”: trading hours now go in “hours”'}. Use regular, extended or always; this order would be Regular hours.`});
if (H[hours]) problems.push({field: 'hours', text: H[hours]});
if (fact(tif)) problems.push({field: 'tif', text: fact(tif)});
return {ok: !problems.length, hours, problems, warnings: type === 'MKT' && hours === 'extended' && !optR ? [HX.mkt] : [], locked: optR ? HX.opt : o.working ? HX.work : null,
inert: {hours: H, type: Object.fromEntries(ORDER_TYPES.map(t => [t.id, always && t.id !== 'LMT' ? `${lab} takes limit orders only.${alt}${TYPEA[t.id]}.` : null])),
tif: Object.fromEntries(TIFS.map(({id: t}) => [t, always && !/^(DAY|GTC)$/.test(t) ? `${HX.day}${RTHX.test(t) ? ' Choose Regular hours for ' : alt}${/^[IO]/.test(t) ? 'an' : 'a'} ${t} order.` : hours === 'extended' && RTHX.test(t) ? HX.rth : fact(t)])),
bracket: always ? `${HX.brk}${alt}a bracket.` : rth ? HX.brtif : null}};
};
// "at 4:00 PM ET", "at 9:30 AM ET tomorrow" (when neither date shifted with the zone), "Sunday 9:00 PM ET"
const ph = (d0, m0, d, m, at) => {
const [l0] = toZ(d0, m0), [l1, lm] = toZ(d, m), t = `${rc(lm, c24)} ${tzName()}`;
return l1 === l0 ? at + t : l1 === l0 + 1 && isTD(d) && l0 === d0 && l1 === d ? `${at}${t} tomorrow` : `${wL(l1)} ${t}`;
};
// hoursStatus(hoursKey, tif, day, minute): the status sentence under the Trading hours control
const hoursStatus = (hoursKey = 'regular', tif = 'DAY', day = 0, minute = NOWM) => {
const H = HT[hoursKey] || HT.regular, k = H.key, cv = (x, b) => H.covers.includes(sess(x, b)), [d, m] = norm(day, minute), s = sess(d, m), on = H.covers.includes(s), T = tradeDate(d, m);
const [sd, sm] = seek(d, m, cv), [ed, em] = seek(d, m, (x, b) => !cv(x, b) || tradeDate(x, b) !== T), S = `Starts ${ph(d, m, sd, sm, 'at ')}`, E = `${ph(d, m, ed, em, 'at ')}${ed === T && closeOf(T) < 960 ? ': the market closes early' : ''}`; // a half day says why it ends so soon
if (k === 'always') {
if (!/^(DAY|GTC)$/.test(tif)) return HX.day;
if (tif === 'GTC') return `${on ? 'Working now,' : S + ', then'} day and night, weekends too, until it fills or you cancel it.`;
return on ? `Working now${s === 'weekend' ? ', through the weekend' : ''}. Ends ${E}.${s !== 'weekend' && wknd(T, 1200) ? ' GTC goes on through the weekend.' : ''}` : `${S}.`;
}
if (k === 'extended' && RTHX.test(tif)) return HX.rth;
if (RTH.test(tif)) {
if (tif === 'OPG') {const [od] = seek(d, m, (x, b) => b === 570 && isTD(x)); return `Waits for the opening auction ${ph(d, m, od, 570, 'at ')}.`;}
return on ? (tif === 'IOC' ? 'Works now: fills what it can at once and cancels the rest.' : 'Works now: fills in full at once or is cancelled.') : 'Outside its hours now: IB would cancel it at once.';
}
const sp = `every trading day ${k === 'regular' ? repeatSpan(0, 570, 0, 960, {tz: true}) : repeatSpan(-1, 1260, 0, 1200, {tz: true})}${tif === 'GTD' ? ' until its date' : ''}.`;
return tif === 'DAY' ? (on ? `Working now. Ends ${E}.` : `${S}.`) : on ? `Working now, and ${sp}` : `${S}, then ${sp}`;
};
// coverage(hoursKey, day, nowDay, nowMinute): the coverage bar of one trade date, 8:00 PM the evening before (Sunday 6:00 PM) to 8:00 PM:
// an array of segments [{key, label, from, to (0..1), start, end (minutes), startLabel, endLabel, hoursLong, covered}] with nowAt (0..1 or null), ticks, totalHours, day, hours, label
// The weekend (49 hours) is drawn as wide as seven hours. The bar of a Friday goes on with the weekend that follows: tif says whether the order does too.
const coverage = (hoursKey = 'regular', day, nowDay = 0, nowMinute = NOWM, tif = 'DAY') => {
const T = day == null ? tradeDate(nowDay, nowMinute) : day | 0, own = tdSegs(T), next = own.length > 0 && wknd(T, 1200), S = next ? own.concat([['weekend', T, 1200, T + 2, 1260]]) : own, cov = (HT[hoursKey] || HT.regular).covers;
const ab = (d, m) => d * 1440 + m, wide = z => (z[0] === 'weekend' ? 420 : ab(z[3], z[4]) - ab(z[1], z[2])), spanW = S.reduce((t, z) => t + wide(z), 0), at = []; S.reduce((t, z) => (at.push(t), t + wide(z)), 0);
const tl = (d, m, p) => {const [ld, lm] = toZ(d, m); return (p ? w3(ld) + ' ' : '') + rc(lm, c24, null, 0, 1);}, [nd, nm] = norm(nowDay, nowMinute), x = ab(nd, nm), i = S.findIndex(z => x >= ab(z[1], z[2]) && x < ab(z[3], z[4]));
const out = S.map((z, j) => {const g = segOf(z), far = z[3] - z[1] > 1, [l0, m0] = toZ(z[1], z[2]), [l1, m1] = toZ(z[3], z[4]); return {key: g.key, label: g.label, from: rd(at[j] / spanW, 6), to: rd((at[j] + wide(z)) / spanW, 6), start: z[2], end: z[4], startLabel: (far ? w3(l0) + ' ' : '') + rc(m0, c24), endLabel: (far ? w3(l1) + ' ' : '') + rc(m1, c24), hoursLong: g.hoursLong, covered: cov.includes(g.key) && !(next && j === S.length - 1 && !/^(GTC|GTD)$/.test(tif))};});
const endZ = S[S.length - 1];
return fz(Object.assign(out, {day: T, hours: HT[hoursKey] ? hoursKey : 'regular', label: dayLabel(T), totalHours: own.reduce((t, z) => t + segOf(z).hoursLong, 0), nowAt: i < 0 ? null : rd((at[i] + ((x - ab(S[i][1], S[i][2])) / (ab(S[i][3], S[i][4]) - ab(S[i][1], S[i][2]))) * wide(S[i])) / spanW, 6),
ticks: out.map((g, j) => ({at: g.from, label: tl(S[j][1], S[j][2], g.key === 'weekend' && !next)})).concat(spanW ? [{at: 1, label: tl(endZ[3], endZ[4], next)}] : [])}));
};
const TYPEW = Object.fromEntries(ORDER_TYPES.map(t => [t.id, t.word]));
const sideWord = s => (s === 'BUY' ? 'Buy' : 'Sell');
const ordWords = (o, p = o.px) => `${sideWord(o.side)} ${TYPEW[o.type] || o.type}${p == null ? '' : ' ' + fx(p)}`;
const FILL_LIST = Object.keys(FILLS).map(Number).sort((a, b) => b - a).flatMap(d => FILLS[d]);
const AFTER = FILL_LIST.filter(f => f.day * 1440 + f.minute > TD[1] * 1440 + closeOf(TD[1])); // the fills after the previous close: Thursday's after-hours count until 8:00 PM
const heldAt = (day, minute) => {
const M = new Map(POSITIONS.map(p => [p.id, {p, qty: p.qty, cost: p.qty * p.avg}]));
FILL_LIST.forEach(f => {const h = M.get(f.posId || f.sym); if (!h || f.day < day || (f.day === day && f.minute <= minute)) return; if (f.side === 'BOT' || f.opens) {const q = f.side === 'BOT' ? f.qty : -f.qty; h.cost -= q * f.px; h.qty -= q;} else {h.cost += f.qty * (h.cost / h.qty); h.qty += f.qty;}});
return [...M.values()].filter(h => h.qty).map(h => ({...h.p, qty: h.qty, avg: rd(h.cost / h.qty, 4)}));
};
const valAt = (p, d, m) => (p.kind === 'OPT' ? optMarkAt(d, m) : px(p.sym, d, m));
// a day's P&L by position: each follows its own price path (from its opening fill when it is new that day); the rest is spread over the session clock
const PLAN = memo(500);
const plan = d => PLAN(d, () => {
if (!d) return {rows: POSITIONS.map(x => ({id: x.id, x, today: true})), rest: 0}; // today: dayPnlOf at the moment's price, nothing spread
const p = prevTD(d), pc = closeOf(p), e = endOf(d), before = d ? heldAt(p, 1440) : null;
const rows = (d ? heldAt(d, 1440) : POSITIONS).map(x => {
const opt = x.kind === 'OPT', old = !d || before.some(b => b.id === x.id), ref = d ? (old ? valAt(x, p, pc) : x.avg) : opt ? x.mark : INST[x.sym].prev, en = x.qty * x.mult * (valAt(x, d, e) - ref);
return {id: x.id, x, ref, e: en, c: d ? 0.21 : opt ? 0 : x.dayPnl / en, w: d ? abs(x.qty * x.mult * ref) : opt ? 1 : 0, t: old ? -1e9 : d * 1440 + FILL_LIST.find(f => f.day === d && (f.posId || f.sym) === x.id).minute};
});
const W = sum(rows, r => r.w) || 1; rows.forEach(r => {r.w /= W;});
return {rows, rest: dayPnl(d) - sum(rows, r => r.c * r.e)};
});
const NLE = [ACCOUNT.netLiq]; for (let i = 1; i <= TDN + 1; i++) NLE[i] = NLE[i - 1] - dayPnl(TD[i - 1]); // net liquidation at each close
// day P&L by position id at a moment: a day's count runs from the previous close, moves on after its own close and restarts at 8:00 PM (as IB's does)
const pnlAt = (d, m) => {
const N = isTD(d) && m <= endOf(d) ? d : nextTD(d), L = plan(N), p = prevTD(N), a = tau(p, closeOf(p)), k = clamp((tau(d, m) - a) / (tau(N, endOf(N)) - a), 0, 1), M = new Map(), Y = N !== d && isTD(d) && m < 1200 ? plan(d) : null;
if (Y) Y.rows.forEach(r => M.set(r.id, r.c * r.e + r.w * Y.rest));
L.rows.forEach(r => M.set(r.id, (M.get(r.id) || 0) + (r.today ? dayPnlOf(r.x, valAt(r.x, d, m), Y ? AFTER : FILLS[0] || [], d * 1440 + m) : (d * 1440 + m < r.t ? 0 : r.c * r.x.qty * r.x.mult * (valAt(r.x, d, m) - r.ref)) + r.w * L.rest * k)));
M.base = NLE[TDI.get(N) + 1] - (Y ? dayPnl(d) : 0);
return M;
};
const moment = (day, minute) => {const [d, m] = norm(day, minute); return isNow(d, m) ? [0, NOWM] : [max(d, TD[TDN]), m];}; // nothing lies after now
// positionsAt(day, minute): the positions as they were then, valued at that moment
const positionsAt = (day = 0, minute = NOWM) => {
const [d, m] = moment(day, minute), M = pnlAt(d, m);
return heldAt(d, m).map(p => {
const last = valAt(p, d, m), un = (last - p.avg) * p.qty * p.mult;
return {...p, ...(p.mark && {mark: last}), last, marketValue: r2(p.qty * last * p.mult), unrealized: r2(un), unrealizedPct: rd((un / abs(p.avg * p.qty * p.mult)) * 100, 2), dayPnl: r2(M.get(p.id) || 0)};
});
};
// accountAt(day, minute): net liquidation, day P&L and realized P&L at that moment; day P&L and realized belong to the trade date (from 8:00 PM the next one)
const accountAt = (day = 0, minute = NOWM) => {
const [d, m] = moment(day, minute), M = pnlAt(d, m), pnl = sum([...M.values()], v => v), T = tradeDate(d, m);
return {day: d, minute: m, netLiq: r2(M.base + pnl), dayPnl: r2(pnl), realized: r2(sum(FILL_LIST, f => (f.tradeDay === T && (f.day < d || (f.day === d && f.minute <= m)) ? f.realized || 0 : 0))), trading: isTD(d)};
};
// events(day): the timeline of a trade date (8:00 PM the evening before to 8:00 PM), oldest first: [{day, minute, kind, sym, text, ref}]
const EVS = memo(700);
const events = (day = 0) => EVS(day, () => {
const E = [], add = (d, minute, kind, sym, text, ref) => {if (tradeDate(d, minute) === day) E.push({day: d, minute, kind, sym: sym || null, text, ref});};
FILL_LIST.forEach(f => add(f.day, f.minute, 'fill', f.und, `${f.side === 'BOT' ? 'Bought' : 'Sold'} ${f.qty} ${f.sym} @ ${fx(f.px)}`, f.id));
ORDERS.forEach(o => add(o.day, o.minute, 'order', o.sym, `Placed · ${ordWords(o)} × ${o.qty} ${o.sym} · ${o.tif}`, o.id));
Object.keys(CANCELLED).forEach(k => CANCELLED[k].forEach(c => add(c.day, c.minute, 'cancel', c.sym, `${c.reason} · ${ordWords(c)} × ${c.qty} ${c.sym}`, c.id)));
NOTIFS.forEach(n => {const k = {reject: 'order', price: 'alert', opt: 'alert', conn: 'connection', sys: 'connection'}[n.kind]; if (k) add(n.day, n.minute, k, n.sym, n.title, n.id);});
NEWS.forEach(h => add(h.day, h.minute, 'news', h.syms[0], h.headline, h.id));
return fz(E.sort((a, b) => a.day - b.day || a.minute - b.minute));
});
// dayInfo(offset): a trade date: the kind of day, where its fills come from, its sessions and what happened on it
const dayInfo = (offset = 0) => {const t = isTD(offset), sl = t ? toZ(offset - 1, eve(offset - 1)) : null; return {offset, label: dayLabel(offset), short: dayShort(offset), trading: t, half: !!HALF[offset], holiday: HOL[offset] || null, closeMinute: t ? closeOf(offset) : null,
pnl: dayPnl(offset), fills: (FILLS[offset] || []).length, events: events(offset).length, source: srcOf(offset), startsLabel: sl ? `${w3(sl[0])} ${rc(sl[1], c24)}` : null, sessions: tdSegs(offset).filter(z => z[0] !== 'closed').map(segOf)};};
// news(sym, limit): headlines that mention the symbol, newest first, then market-wide ones
const PROV = {BRFG: 'Briefing.com', BRFUPDN: 'Briefing.com Analyst Actions', DJNL: 'Dow Jones'}, byNew = (a, b) => b.day - a.day || b.minute - a.minute;
const news = (sym, limit = 5) => {const u = String(sym || '').toUpperCase(), mine = NEWS.filter(h => h.syms.includes(u)).sort(byNew); return mine.concat(NEWS.filter(h => !h.syms.length).sort(byNew)).slice(0, max(0, limit)).map(h => ({...h, providerName: PROV[h.provider], time: hmIn(h.day, h.minute), mentions: h.syms.includes(u)}));};
// article(id): a headline with two or three sentences of market colour built from the kit's own numbers (article body stays in NY 12h as published)
const article = id => {
const h = NEWS.find(x => x.id === id); if (!h) return null;
const d = h.day, c = closeOf(d), m = min(h.minute, c), open = m >= 570, b = prevTD(d), chg = s => fpct((px(s, d, m) / px(s, b, closeOf(b)) - 1) * 100), lv = s => `${fx(px(s, d, m))} (${chg(s)})`, P = [];
P.push(open ? `${h.minute >= c ? 'At the close' : `At ${rc(m, false)} ET`} the S&P 500 stood at ${lv('SPX')}, the Nasdaq 100 at ${lv('NDX')} and the Russell 2000 at ${lv('RUT')}.` : `At ${rc(m, false)} ET, before the open, SPY traded at ${lv('SPY')} and QQQ at ${lv('QQQ')} against their previous closes.`);
h.syms.slice(0, 2).forEach(s => {const st = open && dstat(s, d, m); P.push(open ? `${INST[s].name} (${s}) was at ${lv(s)}, in a range of ${fx(st.l)} to ${fx(st.h)} on ${fmt.vol(st.v)} shares.` : `${INST[s].name} (${s}) traded at ${lv(s)} before the open.`);});
if (P.length < 2) P.push(h.provider === 'BRFUPDN' ? 'The summary lists rating and price-target changes as the provider sent them; Keel shows the text without comment.' : open ? `The VIX volatility index read ${lv('VIX')}.` : `The VIX volatility index last closed at ${fx(px('VIX', d, m))}.`);
return fz({id: h.id, headline: h.headline, provider: h.provider, providerName: PROV[h.provider], time: hmIn(d, h.minute), day: d, minute: h.minute, syms: h.syms, paragraphs: P});
};// calendar(year, month): weeks (Sunday first) of day cells; month is 0-based
const calendar = (year = 2026, month = 11) => {
const first = offOf(year, month, 1), end = offOf(year, month + 1, 1), weeks = [];
for (let o = first - dow(first); o < end; o += 7) weeks.push([0, 1, 2, 3, 4, 5, 6].map(i => {const d = o + i; return {date: dateOf(d).getUTCDate(), offset: d, trading: isTD(d), half: !!HALF[d], holiday: HOL[d] || null, pnl: dayPnl(d), inMonth: d >= first && d < end};}));
return weeks;
};

// market scanners, built on first use
const SCANNER_NAMES = fz({TOP_PERC_GAIN: 'Top % gainers', TOP_PERC_LOSE: 'Top % losers', MOST_ACTIVE: 'Most active', HOT_BY_VOLUME: 'Hot by volume', TOP_OPEN_PERC_GAIN: 'Gap up at the open', HIGH_OPT_IMP_VOLAT: 'Highest option IV'});
let SCAN;
const scanners = () => {
if (SCAN) return SCAN;
const rows = STOCKS.map(s => {const I = INST[s], q = quote(s); return [s, I.name, I.last, I.chg, q.volume, I.vol, rd((q.open / I.prev - 1) * 100, 2), rd(q.volume / (I.avgVol * USUAL), 2)];}); // volume so far against a usual day's volume by now
const mk = (i, dir, extra) => rows.slice().sort((a, b) => dir * (b[i] - a[i])).slice(0, 8).map((r, n) => ({rank: n + 1, sym: r[0], name: r[1], last: r[2], chg: r[3], volume: r[4], extra: extra(r), value: r[i]}));
const move = r => fsg(r[2] - INST[r[0]].prev);
return (SCAN = fz({TOP_PERC_GAIN: mk(3, 1, move), TOP_PERC_LOSE: mk(3, -1, move), MOST_ACTIVE: mk(4, 1, r => '$' + fk(r[4] * r[2])), HOT_BY_VOLUME: mk(7, 1, r => fx(r[7], 1) + '× usual volume'),
TOP_OPEN_PERC_GAIN: mk(6, 1, r => 'Opened ' + fpct(r[6])), HIGH_OPT_IMP_VOLAT: mk(5, 1, r => 'IV ' + round(r[5] * 100) + '%')}));
};

const EXPS = fz([0, 7, 14, 20, 27, 42, 77, 105].map(dte => {const x = dateOf(dte), y = x.getUTCFullYear(), dd = x.getUTCDate(); return {id: `${y}${String(x.getUTCMonth() + 1).padStart(2, '0')}${String(dd).padStart(2, '0')}`, label: dayShort(dte), long: `${dayShort(dte)} ${y}`, dte, kind: dow(dte) === 5 && dd > 14 && dd < 22 ? 'monthly' : 'weekly'};}));
const expOf = id => EXPS.find(e => e.id === id) || EXPS[2];
const spotOf = (sym, tick) => lastAt(INST[sym], tk(tick));
const ivAt = (sym, K, S) => {const L = log(K / S); return INST[sym].vol * (1 + 2.2 * L * L - 0.12 * L);}; // mild skew
const ivRank = sym => {const h = volHistory(sym, 252).map(x => x.iv), lo = min(...h), hi = max(...h); return hi > lo ? round(((h[h.length - 1] - lo) / (hi - lo)) * 100) : 50;};
// expiries(sym, tick): 8 expiries from today (0 DTE) with the move the options imply
const expiries = (sym, tick = 0) => {
if (!tradable(sym)) return []; const S = spotOf(sym, tick), v = INST[sym].vol, E = SY[sym].earnings;
return EXPS.map(e => {const em = S * v * sqrt(OPT_T(e.dte)); return {...e, expectedMove: r2(em), expectedMovePct: rd((em / S) * 100, 2), spansEarnings: !!E && (e.dte > E.dte || (e.dte === E.dte && E.when === 'before open'))};});
};
const heldOpt = (sym, id, K, right) => POSITIONS.find(p => p.kind === 'OPT' && p.sym === sym && p.expiryId === id && p.strike === K && (!right || p.right === right)) || null;
const CHAINS = memo(160);
// chain(sym, expiryId, tick): strikes around the spot; one model for calls and puts
const chain = (sym, expiryId, tick = 0) => {
const I = INST[sym], e = expOf(expiryId), k = tk(tick); if (!tradable(sym)) return null;
return CHAINS([sym, e.id, k].join('|'), () => {
const S = spotOf(sym, k), T = OPT_T(e.dte), step = stepOf(I.last), em = S * I.vol * sqrt(T), c0 = round(S / step) * step, NK = clamp(Math.ceil(em / step) + 2, 7, 10), seed = seedOf(sym) + e.dte * 13, rows = [];
const base = (I.avgVol / 2500) * (e.kind === 'monthly' ? 1.6 : 1) * (e.dte > 60 ? 0.5 : 1);
const side = (K, i, call) => {
const h = heldOpt(sym, e.id, K, call ? 'C' : 'P'), iv = heldOpt(sym, e.id, K) ? OPT_IV : ivAt(sym, K, S), g = bs(S, K, T, iv, call), mid = h ? optMarkLive(h, S) : g.px, sp = clamp(r2(mid * 0.02), 0.01, 0.3), j = i * 2 + (call ? 1 : 0);
const bid = max(0, r2(mid - sp / 2)), ask = max(r2(mid + sp / 2), r2(bid + 0.01)), w = exp(-(((1.7 * i) / NK) ** 2)) * (abs(K / (step * 2) - round(K / (step * 2))) < 1e-9 ? 1.5 : 1);
const oi = round(base * w * (0.5 + hs(seed + (call ? 1 : 2), i)) * (call === K >= S ? 1.3 : 0.6)), G = h || {delta: rd(g.delta, 3), gamma: rd(g.gamma, 4), theta: rd(g.theta, 3), vega: rd(g.vega, 3)};
return {bid, ask, mid: r2(mid), last: clamp(r2(mid + sp * (hs(seed + 3, j) - 0.5) * 0.8), bid, ask), iv: rd(iv, 4), delta: G.delta, gamma: G.gamma, theta: G.theta, vega: G.vega, oi, volume: round(oi * (e.dte ? 0.22 : 1.1) * (0.3 + hs(seed + 4, j))), held: h ? h.qty : 0};
};
for (let i = -NK; i <= NK; i++) {const K = rd(c0 + i * step, 2); if (K > 0) rows.push({strike: K, call: side(K, i, true), put: side(K, i, false), itmCall: K < S, itmPut: K > S});}
let atmIdx = 0; rows.forEach((r, i) => {if (abs(r.strike - S) < abs(rows[atmIdx].strike - S)) atmIdx = i;});
return fz({sym, expiryId: e.id, expiry: e.label, dte: e.dte, spot: S, iv: I.vol, ivRank: ivRank(sym), expectedMove: r2(em), step, rows, atmIdx});
});
};
// optionQuote(sym, {expiryId, strike, right}, tick): one contract's quote from the chain, with IB's price increment (0.01 under 3.00, 0.05 from 3.00; SPY, QQQ and IWM 0.01): {bid, ask, mid, last, iv, delta, oi, volume, tick, label, longLabel} or null
const PENNY = ['SPY', 'QQQ', 'IWM'];
const optionQuote = (sym, c, tick = 0) => {
const k = c || {}, e = EXPS.find(x => x.id === k.expiryId), ch = e && /^[CP]$/.test(k.right) ? chain(sym, e.id, tick) : null, r = ch && ch.rows.find(x => abs(x.strike - k.strike) < 1e-9), x = r && r[k.right === 'C' ? 'call' : 'put'];
if (!x) return null;
const nm = `${sym} ${e.label} ${fx(+k.strike, +k.strike % 1 ? 2 : 0)} ${k.right === 'C' ? 'Call' : 'Put'}`;
return {...x, spot: ch.spot, tick: PENNY.includes(sym) || x.last < 3 ? 0.01 : 0.05, label: nm, longLabel: `${sym} ${e.long} ${fx(+k.strike, +k.strike % 1 ? 2 : 0)} ${k.right === 'C' ? 'Call' : 'Put'}`, expiry: e.label, dte: e.dte};
};
const legT = l => OPT_T(expOf(l.expiryId).dte);
const legIv = (l, sym, S0) => l.iv || (heldOpt(sym, l.expiryId, l.strike) ? OPT_IV : ivAt(sym, l.strike, S0));
const legBs = (l, sym, S0, x, T) => bs(x, l.strike, T, legIv(l, sym, S0), l.right === 'C');
const legsCtx = (legs, sym, tick) => {const s = sym || (legs[0] && legs[0].sym) || 'NVDA', S0 = spotOf(s, tick), T0 = min(1e9, ...legs.filter(l => l.kind !== 'stk').map(legT)); return {s, S0, T0: T0 < 1e9 ? T0 : 0, L: legs.map(l => ({...l, price: l.price != null ? l.price : l.kind === 'stk' ? S0 : legBs(l, s, S0, S0, legT(l)).px, mult: l.kind === 'stk' ? 1 : 100}))};};
const plAt = (C, x, atExp) => sum(C.L, l => l.qty * l.mult * ((l.kind === 'stk' ? x : legBs(l, C.s, C.S0, x, legT(l) - (atExp ? C.T0 : 0)).px) - l.price));
// payoff(legs, lo, hi, n, sym): P&L across prices, at the nearest expiry and today
const PAY = memo(60), SST = memo(120);
const payoff = (legs, lo, hi, n = 80, sym) => PAY(JSON.stringify([legs, lo, hi, n, sym]), () => {
const C = legsCtx(legs || [], sym, 0), a = lo == null ? C.S0 * 0.8 : lo, b = hi == null ? C.S0 * 1.2 : hi, out = [];
for (let i = 0; i < n; i++) {const x = rd(a + ((b - a) * i) / max(1, n - 1), 2); out.push({px: x, atExpiry: r2(plAt(C, x, true)), today: r2(plAt(C, x, false))});}
return fz(out);
});
// strategyStats(legs, sym, tick): cost, extremes, breakevens, greeks; an unlimited side is null
const strategyStats = (legs, sym, tick = 0) => SST(JSON.stringify([legs, sym, tick]), () => {
const C = legsCtx(legs || [], sym, tick), S0 = C.S0, opts = C.L.filter(l => l.kind !== 'stk'), warnings = [];
const net = r2(sum(C.L, l => (l.held ? 0 : l.qty * l.mult * l.price)));
const top = max(S0, ...opts.map(l => l.strike)) * 2.5, xs = [0, ...opts.map(l => l.strike)]; for (let i = 1; i <= 400; i++) xs.push((top * i) / 400);
xs.sort((a, b) => a - b); const ys = xs.map(x => plAt(C, x, true));
const slope = sum(C.L, l => (l.kind === 'stk' || l.right === 'C' ? l.qty * l.mult : 0)), unlimitedProfit = slope > 1e-9, unlimitedLoss = slope < -1e-9, breakevens = [];
for (let i = 1; i < xs.length; i++) if (ys[i - 1] !== 0 && ys[i - 1] < 0 !== ys[i] < 0) breakevens.push(r2(xs[i - 1] + ((xs[i] - xs[i - 1]) * -ys[i - 1]) / (ys[i] - ys[i - 1])));
const maxL = min(...ys), sdT = INST[C.s].vol * sqrt(C.T0 || OPT_T(0)); let win = 0, tot = 0;
for (let i = 0; i <= 200; i++) {const z = -4 + i / 25, w = exp(-z * z / 2); tot += w; if (plAt(C, S0 * exp(z * sdT - sdT * sdT / 2), true) > 0) win += w;}
const g = f => sum(C.L, l => (l.kind === 'stk' ? (f === 'delta' ? l.qty : 0) : l.qty * 100 * (heldOpt(C.s, l.expiryId, l.strike, l.right) || legBs(l, C.s, S0, S0, legT(l)))[f]));
const stk = sum(C.L, l => (l.kind === 'stk' ? l.qty : 0)), calls = s => sum(opts, l => (l.right === 'C' && l.qty * s > 0 ? abs(l.qty) : 0)), soon = min(99, ...opts.map(l => expOf(l.expiryId).dte));
if (calls(-1) > calls(1) + max(0, floor(stk / 100))) warnings.push('Naked short call: the loss has no limit if the stock keeps rising.');
opts.forEach(l => {if (l.qty < 0 && (l.right === 'C' ? l.strike < S0 : l.strike > S0)) warnings.push(`Short ${fx(l.strike, l.strike % 1 ? 1 : 0)} ${l.right === 'C' ? 'call' : 'put'} is in the money: early assignment is possible.`);});
if (soon <= 8) warnings.push(`Expires ${soon ? `in ${soon} days` : 'today'}: time decay and gamma are steep.`);
return fz({net, netLabel: net > 0 ? 'debit' : net < 0 ? 'credit' : 'even', maxProfit: unlimitedProfit ? null : r2(max(...ys)), maxLoss: unlimitedLoss ? null : r2(maxL), unlimitedProfit, unlimitedLoss, breakevens, pop: rd(win / tot, 3),
buyingPower: unlimitedLoss ? r2(calls(-1) * 20 * S0 + max(0, -net)) : C.L.some(l => l.held) ? max(0, net) : r2(max(net, -maxL, 0)), delta: rd(g('delta'), 1), theta: r2(g('theta')), vega: r2(g('vega')), warnings});
});
// templates(sym, expiryId, tick): ready-made legs; covered call and protective put use the held shares in round lots (else 100 new ones)
const templates = (sym, expiryId = '20261218', tick = 0) => {
if (!tradable(sym)) return [];
const e = expOf(expiryId), S0 = spotOf(sym, tick), step = stepOf(INST[sym].last), em = S0 * INST[sym].vol * sqrt(OPT_T(e.dte)), near = x => rd(round(x / step) * step, 2), K0 = near(S0), p = posOf(sym), held = p && p.qty > 0 ? p.qty : 0, lots = max(1, floor(held / 100));
const far = clamp(Math.ceil(em / step), 5, 8) * step, up = x => rd(clamp(near(x), K0 + step, K0 + far), 2), dn = x => rd(clamp(near(x), K0 - far, K0 - step), 2), cu = up(S0 + em), pd = dn(S0 - em); // inside the chain
const o = (right, strike, qty) => {const l = {kind: 'opt', sym, right, strike, expiryId: e.id, qty}; return {...l, price: r2(legBs(l, sym, S0, S0, legT(l)).px)};}, stk = {kind: 'stk', sym, qty: lots * 100, price: S0, held: held >= 100};
return [['Long call', [o('C', K0, 1)]], ['Covered call', [stk, o('C', up(S0 + em * 0.8), -lots)]], ['Protective put', [stk, o('P', dn(S0 - em * 0.8), lots)]], ['Bull call spread', [o('C', K0, 1), o('C', rd(K0 + 2 * step, 2), -1)]],
['Iron condor', [o('P', rd(pd - 2 * step, 2), 1), o('P', pd, -1), o('C', cu, -1), o('C', rd(cu + 2 * step, 2), 1)]], ['Straddle', [o('C', K0, 1), o('P', K0, 1)]]].map(([name, legs]) => ({id: name.toLowerCase().replace(/ /g, '-'), name, legs}));
};

const NL = ACCOUNT.netLiq, BLOCK = 'block', T_MKT = 'Market order: it fills at whatever price is there.', T_REG = 'Market orders only fill in the regular session: use a limit order.', T_IDX = 'An index cannot be traded. Trade its ETF or its options.',
T_ALGO = 'IB Adaptive works on limit and market orders in regular hours only.', T_TRAIL = 'Enter a trailing amount or percentage.',
T_SIDE = 'The stop is on the wrong side of the entry.', T_RISK = 'Risk sizing needs a stop away from the entry.', T_ZERO = 'Quantity is zero.', big = pct => `Large order: ${fx(pct, 1)}% of net liquidation.`;
const tradable = s => !!INST[s] && /STK|ETF/.test(INST[s].type);
const blockOf = s => (tradable(s) ? null : INST[s] ? T_IDX : `Unknown symbol ${s || ''}.`.replace(' .', '.')); // why an order for s cannot be sent
const commOf = (qty, p) => r2(min(max(qty * 0.0035, 0.35), 0.01 * qty * p)); // IB tiered pricing
const heldQty = sym => {const p = posOf(sym); return p ? p.qty : 0;};
// initial margin: 25% of the exposure added (TSLA 40%, ETFs 15%); exposure removed is released
const marginChange = (sym, side, qty, p) => {const h = heldQty(sym), n = side === 'BUY' ? h + qty : h - qty; return (sym === 'TSLA' ? 0.4 : INST[sym].type === 'ETF' ? 0.15 : 0.25) * (abs(n) - abs(h)) * p;};
const num = w => {const m = /^\$?([\d,]*\.?\d+)(k?)\$?$/.exec(w); return m ? parseFloat(m[1].replace(/,/g, '')) * (m[2] ? 1000 : 1) : NaN;};
const W = (level, text) => ({level, text});
const orderChecks = (o, q, minute) => {
const out = [], {sym, side, type, qty, px: lim, stop} = o, held = heldQty(sym), sell = side === 'SELL', pct = ((qty * o.ref) / NL) * 100;
if (sell && qty > max(0, held) && !o.close) out.push(W('warn', held > 0 ? `Sells ${fx(qty, 0)} but you hold ${fx(held, 0)}: ${fx(qty - held, 0)} shares would open a short position.` : `You hold no ${sym}: this opens a short position.`));
if (type === 'STP' || type === 'STP LMT') {if (sell ? stop >= q.last : stop <= q.last) out.push(W(BLOCK, `A ${sell ? 'sell' : 'buy'} stop must sit ${sell ? 'below' : 'above'} the market (${fx(q.last)}), or IBKR rejects it.`));}
else if (stop != null && lim != null && (sell ? stop <= lim : stop >= lim)) out.push(W(BLOCK, T_SIDE));
if (type === 'MKT') out.push(sessionAt(minute) === 'regular' ? W('info', T_MKT) : W(BLOCK, T_REG));
if (type === 'LMT' && lim != null) {const thru = sell ? 1 - lim / q.bid : lim / q.ask - 1; if (thru > 0.03) out.push(W('warn', `Limit is ${fx(thru * 100, 1)}% through the market: it would fill at once near ${fx(sell ? q.bid : q.ask)}.`));}
if (pct > 25) out.push(W('warn', big(pct)));
return out;
};
const VERBS = new Map(Object.entries({buy: 'BUY', b: 'BUY', long: 'BUY', sell: 'SELL', s: 'SELL', short: 'SELL', close: 'CLOSE', flatten: 'CLOSE'}));
const WDAY = new Map(WD.map((w, i) => [w.toLowerCase(), i])), OPS = new Map(Object.entries({'<': 'below', below: 'below', under: 'below', '>': 'above', above: 'above', over: 'above'}));
const HWORD = new Map(Object.entries({rth: 'regular', ext: 'extended', extended: 'extended', eth: 'extended', '24/7': 'always'}));
const HGONE = /^(early|overnight|early\+day|overnight\+day)$/, T_GONE = w => `“${w}” is no order choice at IBKR any more. Type 24/7 for day and night, weekends too, or ext for extended hours.`;
// a GTD date after "gtd": a weekday (the next one after today) or a month and a day (a date of this month that has passed stays in the past); [day offset, words used]
const gtdOf = (a = '', b = '') => {
const w = WDAY.get(a.slice(0, 3)), mo = MON.findIndex(x => x.toLowerCase() === a.slice(0, 3));
if (w != null && /^[a-z]{3,9}$/.test(a)) {let d = 1; while (dow(d) !== w) d++; return [d, 1];}
if (mo >= 0 && /^\d{1,2}$/.test(b)) {const d = offOf(2026, mo, +b), e = d >= 0 || mo === 11 ? d : offOf(2027, mo, +b); return [dateOf(e).getUTCDate() === +b ? e : null, 2];}
return [null, 0];
};
const gtdLabel = d => {const y = dateOf(d).getUTCFullYear(); return dayLabel(d) + (y === 2026 ? '' : ' ' + y);};
const T_NEG = 'A quantity cannot be negative: buy or sell gives the direction.', T_OPT = 'Options are not typed here: pick the contract in the option chain.', T_CLOSE = 'MOC and LOC orders take part in the closing auction only: they work as DAY orders in regular hours.';
// parseOrder(text, {tick, minute}): a typed line as an order draft; null when it is not an order. Whatever was typed and not used gives a warning.
const parseOrder = (text, opts) => {
const t = String(text == null ? '' : text).toLowerCase().replace(/@/g, ' @ ').replace(/[<>]/g, ' $& ').trim().split(/\s+/), o = opts || {}, verb = VERBS.get(t[0]), bare = [], skip = [], tifs = [], hrs = [], ifs = [];
if (!verb || t.length < 2) return null;
let sym, qty = null, usd = null, risk = null, lmt = null, stp = null, kind = null, trail = null, gtd = null, algo = null, prio = null, cond = null, neg = false, gone = '';
let trg = null, off = null, offPct = false, cap = null, tlo = null, offIgn = false; const kinds = [], need = []; // the words of the order window's types (r13/ORDER-WINDOW-TYPES.md 6)
const amtPct = j => {const v = t[j] || ''; if (!/^\d*\.?\d+%?$/.test(v)) return null; const pc = v.endsWith('%') || t[j + 1] === '%'; return {v: parseFloat(v), pc, n: t[j + 1] === '%' ? 2 : 1};};
for (let i = 1; i < t.length; i++) {
const w = t[i], nx = num(t[i + 1] || ''), ok = !isNaN(nx), u = w.toUpperCase();
if (w === 'mtl') {kind = 'MTL'; kinds.push(w);}
else if (w === 'midprice') {kind = 'MIDPRICE'; kinds.push(w); if (ok) {cap = nx; i++;}}
else if (w === 'mit' || w === 'lit') {kind = u; kinds.push(w); if (ok) {trg = nx; i++;} else need.push(w);}
else if (w === 'moo') {kind = 'MOO'; kinds.push(w);}
else if (w === 'loo') {kinds.push(w); if (ok) {kind = 'LOO'; lmt = nx; i++;} else need.push(w);}
else if (w === 'rel') {kind = 'REL'; kinds.push(w); const a = amtPct(i + 1); if (a) {off = a.v; offPct = a.pc; i += a.n;} else need.push(w);}
else if (w === 'cap' && ok) {cap = nx; i++;}
else if (w === 'snap' && /^(mid|mkt)$/.test(t[i + 1] || '')) {const m = t[++i]; kind = m === 'mid' ? 'SNAP MID' : 'SNAP MKT'; kinds.push('snap ' + m); if (!isNaN(num(t[i + 1] || ''))) {off = num(t[i + 1]); i++;}}
else if (w === 'trail' && t[i + 1] === 'mit') {i++; kinds.push('trail mit'); const a = amtPct(i + 1); if (a) {kind = 'TRAIL MIT'; trail = a.pc ? {pct: a.v} : {amt: a.v}; i += a.n;} else need.push('trail mit');}
else if (w === 'offset') {if (ok) {tlo = nx; i++;} else offIgn = true;}
else if (['@', 'at', 'lmt', 'limit'].includes(w)) {if (ok) {if (lmt != null) bare.push(String(lmt)); lmt = nx; i++;}} else if (w === 'stp' || w === 'stop') {if (ok) {stp = nx; i++;}} else if (w === 'risk') {if (ok) {risk = nx; i++;}}
else if (w === 'mkt' || w === 'market') {kind = 'MKT'; kinds.push('mkt');} else if (w === 'moc') {kind = 'MOC'; kinds.push(w);} else if (w === 'loc' && ok) {kind = 'LOC'; kinds.push(w); lmt = nx; i++;} else if (w === 'loc') {kinds.push(w); need.push(w);}
else if (w === 'trail' && /^\d*\.?\d+%?$/.test(t[i + 1] || '')) {const v = t[++i], pc = v.endsWith('%') || t[i + 1] === '%'; if (t[i + 1] === '%') i++; trail = pc ? {pct: parseFloat(v)} : {amt: parseFloat(v)}; kind = 'TRAIL'; kinds.push('trail');}
else if (w === 'trail') {kinds.push(w); need.push(w);}
else if (/^(gtc|day|ioc|opg|fok)$/.test(w)) tifs.push(u); else if (w === 'gtd') {const [d, n] = gtdOf(t[i + 1], t[i + 2]); tifs.push('GTD'); gtd = d; i += n;}
else if (w === 'adaptive') {algo = 'Adaptive'; if (/^(patient|normal|urgent)$/.test(t[i + 1] || '')) {const p = t[++i]; prio = p[0].toUpperCase() + p.slice(1);}}
else if (w === 'if') {const c = t.slice(i + 1, i + 4), S = (c[0] || '').toUpperCase(), txt = ['if', ...c].join(' '); if (INST[S] && OPS.get(c[1]) && !isNaN(num(c[2] || ''))) {if (cond) ifs.push(txt); else cond = {kind: 'price', sym: S, op: OPS.get(c[1]), px: num(c[2])};} else skip.push(txt); i += c.length;}
else if (HGONE.test(w)) {if (t[i + 1] === '+' && t[i + 2] === 'day') i += 2; gone = w;}
else if (HWORD.has(w)) hrs.push(HWORD.get(w));
else if (/^[-−]\d/.test(w) && !isNaN(num(w.slice(1)))) {neg = true; bare.push(w.slice(1));}
else if (w[0] === '$' && !isNaN(num(w))) usd = num(w); else if (!isNaN(num(w))) bare.push(w);
else if (!sym && tradable(u)) sym = u; else if (!/^(sh(are)?s?|of)$/.test(w)) skip.push(w);
}
const unknown = (skip.find(x => /^[a-z.]{1,6}$/.test(x)) || '').toUpperCase(), extra = [];
if (!sym && !unknown) return null;
// the bare numbers: the first is the quantity, the second the limit (a lone number with decimals is a price); more are not used
if (bare.length > 1) {qty = num(bare[0]); if (lmt == null) lmt = num(bare[1]); else extra.push(bare[1]); extra.push(...bare.slice(2));} else if (bare.length) {if (/\.\d*$/.test(bare[0]) && lmt == null && usd == null && !neg) lmt = num(bare[0]); else qty = num(bare[0]);}
if (kind === 'TRAIL' && tlo != null) kind = 'TRAIL LIMIT';
const NK = /^(MTL|MIDPRICE|MIT|LIT|MOO|LOO|REL|SNAP MID|SNAP MKT|TRAIL MIT|TRAIL LIMIT)$/.test(kind || ''), opg = kind === 'MOO' || kind === 'LOO';
const tif = opg ? 'OPG' : tifs.length ? tifs[tifs.length - 1] : 'DAY', hours = hrs.length ? hrs[hrs.length - 1] : 'regular', frac = qty != null && qty % 1 !== 0;
if (tif !== 'GTD') gtd = null;
const out = {side: verb === 'SELL' ? 'SELL' : 'BUY', sym: sym || unknown, qty: 0, qtyMode: usd != null ? 'usd' : risk != null ? 'risk' : 'shares', type: 'LMT', px: null, stop: null, close: verb === 'CLOSE', tif, gtd: gtd == null ? null : gtdLabel(gtd), gtdDay: gtd,
trail: null, algo, priority: algo ? prio || 'Normal' : null, conditions: cond ? [cond] : [], hours, notional: 0, pctNetLiq: 0, defaults: [], warnings: [], summary: '', ok: false};
const fail = (text, summary) => {out.warnings.push(W(BLOCK, text)); out.summary = summary; return out;};
if (!sym) {out.qty = max(0, floor(qty || 0)); out.px = lmt; return fail(INST[unknown] ? T_IDX : `Unknown symbol ${unknown}.`, `${sideWord(out.side)}${out.qty ? ' ' + fx(out.qty, 0) : ''} ${unknown}${lmt != null ? ' limit ' + fx(lmt) : ''}`);}
const q = quote(sym, o.tick), held = heldQty(sym);
if (out.close) {if (!held) return fail(`You hold no ${sym} shares to close${POSITIONS.some((p) => p.sym === sym) ? ': close the option from the chain' : ''}.`, `Close ${sym}`); out.side = held > 0 ? 'SELL' : 'BUY'; if (qty == null && usd == null) qty = abs(held);}
if (neg) out.warnings.push(W(BLOCK, T_NEG));
if (skip.some(x => /^(c|p|calls?|puts?)$/.test(x)) || (skip.some(x => /^(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)/.test(x)) && bare.length > 2)) out.warnings.push(W(BLOCK, T_OPT));
const buy = out.side === 'BUY', tv = trail ? trail.amt || (q.last * trail.pct) / 100 : 0;
let nref = null;
if (NK) { // a type of the order window's menu: its own fields, its reference price from orderLevels
out.type = kind === 'MOO' ? 'MKT' : kind === 'LOO' ? 'LMT' : kind;
const E = OMI[entryOf(out.type, tif)];
if (kind === 'MIT' || kind === 'LIT') {out.stop = trg; out.trigger = trg; if (kind === 'LIT') out.px = lmt != null ? lmt : trg;}
if (kind === 'LOO') out.px = lmt;
if (kind === 'MIDPRICE' || kind === 'REL') {out.cap = cap; out.px = cap;}
if (kind === 'REL') {out.offset = off; out.offsetMode = offPct ? 'pct' : 'amt';}
if (/^SNAP/.test(kind)) {out.offset = off == null ? 0 : off; out.offsetMode = 'amt';}
if (/^TRAIL/.test(kind)) {out.trail = trail; if (kind === 'TRAIL LIMIT') out.lmtOffset = tlo;}
const LV = orderLevels({sym, side: out.side, type: out.type, tif, entry: out.px, trigger: trg, trail, lmtOffset: tlo, offset: out.offset, offsetMode: out.offsetMode, cap}, o.tick);
nref = LV.ref;
if (/^TRAIL/.test(kind) && LV.start != null) out.defaults.push(`The ${kind === 'TRAIL MIT' ? 'trigger' : 'trailing stop'} starts at ${fx(LV.start)} and follows the price`);
if (kind === 'LIT' && lmt == null && trg != null) out.defaults.push(`No limit given: the limit is the trigger ${fx(trg)}`);
LV.fieldProblems.filter(p => p.field !== 'sym' && !need.length && !(kind === 'TRAIL LIMIT' && p.field === 'lmtOffset' && tlo == null)).forEach(p => out.warnings.push(W(BLOCK, p.text)));
if (lmt != null && E && !E.fields.some(f => f.id === 'lmt')) out.warnings.push(W('warn', `Ignored the price ${fx(lmt)}: ${E.phrase} takes no limit price.`));
}
else if (kind === 'MKT' || kind === 'MOC') out.type = kind;
else if (kind === 'TRAIL') {out.type = 'TRAIL'; out.trail = trail; if (tv > 0 && !(trail.pct >= 100)) {out.stop = r2(buy ? q.last + tv : q.last - tv); out.defaults.push(`The trailing stop starts at ${fx(out.stop)}, ${trail.pct != null ? `${+trail.pct} %` : fx(trail.amt)} ${buy ? 'above' : 'under'} the last price ${fx(q.last)}`);} else out.warnings.push(W(BLOCK, T_TRAIL));}
else if (kind === 'LOC') {out.type = 'LOC'; out.px = lmt;}
else if (stp != null && lmt != null && (buy ? stp > q.last && lmt >= stp : stp < q.last && lmt <= stp)) {out.type = 'STP LMT'; out.px = lmt; out.stop = stp;}
else if (stp != null && lmt == null && risk == null) {out.type = 'STP'; out.stop = stp;}
else {out.px = lmt != null ? lmt : buy ? q.ask : q.bid; out.stop = stp; if (lmt == null) out.defaults.push(`No price given: limit at the ${buy ? 'ask' : 'bid'} ${fx(out.px)}`);}
if (algo && !prio) out.defaults.push('IB Adaptive priority: Normal');
const ref = nref != null ? nref : /MKT|MOC/.test(out.type) ? (buy ? q.ask : q.bid) : out.type === 'STP' ? stp : out.type === 'TRAIL' ? out.stop || q.last : out.px;
if (usd != null) qty = floor(usd / ref);
else if (risk != null) {if (stp == null || abs(ref - stp) < 0.005) out.warnings.push(W(BLOCK, T_RISK)); else qty = floor(risk / abs(ref - stp));}
else if (qty == null) {qty = 100; out.defaults.push('No quantity given: 100 shares');}
out.qty = max(0, floor(qty || 0)); out.notional = r2(out.qty * ref); out.pctNetLiq = rd((out.notional / NL) * 100, 2);
if (frac && usd == null && risk == null) out.warnings.push(out.qty ? W('warn', `Whole shares only: ${fx(out.qty, 0)}, not ${qty}.`) : W(BLOCK, `Whole shares only: ${qty} is less than one share.`));
if (!out.qty && !out.warnings.length) out.warnings.push(W(BLOCK, T_ZERO));
const op2 = opg || (tif === 'OPG' && /^(MKT|LMT)$/.test(out.type)); // the stored pair, typed as moo / loo or as mkt opg / a limit with opg
out.warnings.push(...orderChecks({...out, ref, ...(NK ? {stop: null} : null)}, q, o.minute == null ? NOWM : o.minute).filter(x => !(op2 && x.text === T_REG)).map(x => (op2 && out.type === 'MKT' && x.text === T_MKT ? {...x, text: 'Market on Open: it fills at the opening price, whatever it is.'} : x))); // a menu type's trigger is not an attached stop
const hc = NK || /^(MOC|LOC)$/.test(out.type) ? orderCheck({sym, type: out.type, tif, hours, condition: !!cond, bracket: false}) : hoursCheck({sym, type: out.type, tif, hours, condition: !!cond, bracket: out.type === 'LMT' && out.stop != null}); // a stop typed after a limit is an attached stop; a menu type: the menu's rules (1.5, 2.4)
hc.problems.forEach(p => out.warnings.push(W(BLOCK, p.text))); hc.warnings.forEach(x => out.warnings.push(W('warn', typeof x === 'string' ? x : x.text)));
const EX = {mit: 'mit needs a trigger price, for example buy 100 nvda mit 180.', lit: 'lit needs a trigger price, for example buy 100 nvda lit 180 @ 180.5.', loc: 'loc needs a limit price, for example sell 100 nvda loc 186.', loo: 'loo needs a limit price, for example buy 100 nvda loo 183.',
trail: 'trail needs an amount or a percentage, for example sell 100 nvda trail 2%.', 'trail mit': 'trail mit needs an amount or a percentage, for example buy 100 nvda trail mit 1.5.', rel: 'rel needs an offset, for example buy 100 nvda rel 0.02.'};
uniq(need).forEach(x => out.warnings.push(W(BLOCK, EX[x])));
if (offIgn) out.warnings.push(W('warn', 'Ignored “offset”: it needs an amount, for example offset 0.10.'));
if (algo && (hours !== 'regular' || !/^(LMT|MKT)$/.test(out.type))) out.warnings.push(W(BLOCK, T_ALGO));
if (tif === 'GTD') {
if (gtd == null) out.warnings.push(W(BLOCK, 'GTD needs a date in the future, for example gtd fri or gtd dec 18.'));
else if (gtd < 0) out.warnings.push(W(BLOCK, `GTD needs a date in the future: ${out.gtd} has passed.`));
else {if (gtd <= DMAX && !isTD(gtd)) out.warnings.push(W('warn', `${out.gtd} is not a trading day${HOL[gtd] ? ` (${HOL[gtd]})` : ''}: the order’s last trading day would be ${dayLabel(prevTD(gtd))}.`)); if (gtd > 180) out.warnings.push(W('warn', `${out.gtd} is ${gtd} days away.`));}
}
if (opg && uniq(tifs).some(x => x !== 'OPG')) out.warnings.push(W('warn', `Ignored ${uniq(tifs).filter(x => x !== 'OPG').join(', ')}: ${kind === 'MOO' ? 'market on open' : 'limit on open'} is sent at the open (OPG).`)); // MOC and LOC outside DAY or regular hours: orderCheck's blocks above (spec 6)
if (cond) out.warnings.push(W('info', 'Conditional: IBKR holds the order until its condition is met.'));
const T = trail ? (trail.pct != null ? `${+trail.pct} %` : fx(trail.amt)) : '', OF = off == null ? fx(0) : offPct ? `${+off} %` : fx(off), body = NK ? {MTL: 'market to limit', MIDPRICE: 'midprice' + (cap != null ? ' cap ' + fx(cap) : ''), MIT: 'market if touched ' + fx(trg), LIT: `limit if touched ${fx(trg)} limit ${fx(out.px)}`, MOO: 'market on open', LOO: 'limit on open ' + fx(out.px),
REL: `relative ${out.side === 'BUY' ? '+' : '−'} ${OF}` + (cap != null ? ' cap ' + fx(cap) : ''), 'SNAP MID': `snap to midpoint ${out.side === 'BUY' ? '−' : '+'} ${OF}`, 'SNAP MKT': `snap to market ${out.side === 'BUY' ? '−' : '+'} ${OF}`, 'TRAIL MIT': 'trailing market if touched ' + T, 'TRAIL LIMIT': `trailing stop ${T}, limit offset ${fx(tlo)}`}[kind] : op2 ? (out.type === 'MKT' ? 'market on open' : 'limit on open ' + fx(out.px)) : {MKT: 'market', MOC: 'market on close', LOC: 'limit on close ' + fx(out.px), TRAIL: 'trailing stop ' + T, STP: 'stop ' + fx(stp), 'STP LMT': `stop ${fx(stp)} limit ${fx(lmt)}`}[out.type];
out.summary = `${sideWord(out.side)} ${fx(out.qty, 0)} ${sym} ${body || 'limit ' + fx(out.px) + (stp != null ? ` · stop ${fx(stp)}` : '')}${tif === 'DAY' || op2 ? '' : ` · ${tif}${out.gtd ? ' ' + out.gtd : ''}`}${hours === 'regular' ? '' : ' · ' + HT[hours].words}${algo ? ` · IB Adaptive (${out.priority})` : ''}${cond ? ` · only if ${cond.sym} is ${cond.op} ${fx(cond.px)} (held at IB)` : ''}`;
const two = (a, f) => {const u = uniq(a); return u.length > 1 ? `(${u.map(f).join(', ')}): the last one, ${f(u[u.length - 1])}, is used.` : '';};
if (two(kinds.filter(x => !(x === 'trail' && kind === 'TRAIL LIMIT')), x => x)) out.warnings.push(W('warn', 'Two order types typed ' + two(kinds, x => x)));
if (two(tifs, x => x)) out.warnings.push(W('warn', 'Two times in force typed ' + two(tifs, x => x)));
if (two(hrs, x => HT[x].label)) out.warnings.push(W('warn', 'Two trading hours typed ' + two(hrs, x => HT[x].label)));
if (lmt != null && /^(MKT|MOC|TRAIL)$/.test(out.type)) out.warnings.push(W('warn', `Ignored the price ${fx(lmt)}: a ${TYPEW[out.type]} order takes no limit price.`));
if (extra.length) out.warnings.push(W('warn', `Ignored “${extra.join(' ')}”: one quantity and one price only.`));
if (ifs.length) out.warnings.push(W('warn', `One condition only: ignored “${ifs.join(' ')}”.`));
if (gone) out.warnings.push(W(BLOCK, T_GONE(gone)));
if (skip.length) out.warnings.push(W('warn', `Ignored “${skip.join(' ')}”: not understood.`));
out.ok = !out.warnings.some(w => w.level === BLOCK);
return out;
};
// ticket(draft, tick): the numbers of an order ticket; entry is the order's own price, stop and target protect it
const ticket = (draft, tick = 0) => {
const d = draft || {}, sym = d.sym, problems = [], buy = d.side !== 'SELL', side = buy ? 'BUY' : 'SELL', type = d.type || 'LMT', mode = d.qtyMode || 'shares', A = ACCOUNT;
if (!INST[sym]) return {...ticket({sym: 'AMZN'}), price: 0, problems: [`Unknown symbol ${sym || ''}`.trim()]};
const idx = !tradable(sym), hours = HT[d.hours] ? d.hours : 'regular', hc = hoursCheck({...d, type});
const q = quote(sym, tick), tr = d.trail ? +d.trail.amt || (q.last * (+d.trail.pct || 0)) / 100 : 0, E = OMI[entryOf(type, d.tif)], nu = !!E && !ORDER_TYPES.some(t => t.id === type), LV = orderLevels({...d, type}, tick), own = type === 'TRAIL' || (nu && E.group === 'trailing');
const ref = nu ? LV.ref : own ? (d.initStop > 0 ? +d.initStop : r2(q.last + (buy ? tr : -tr))) : type === 'MOC' ? q.last : type === 'MKT' || !(d.entry > 0) ? (buy ? q.ask : q.bid) : +d.entry; // a new menu type: orderLevels; Market on Close: the last price
const stop = own ? 0 : tr ? r2(ref + (buy ? -tr : tr)) : (d.bracket || mode === 'risk') && d.stop > 0 ? +d.stop : 0, target = d.bracket && d.target > 0 ? +d.target : 0, gap = abs(ref - stop);
const shares = max(0, floor(mode === 'usd' ? (d.usd || 0) / ref : mode === 'risk' ? (stop && gap >= 0.005 ? (d.risk || 0) / gap : 0) : d.qty || 0));
const notional = r2(shares * ref), p = posOf(sym), held = p ? p.qty : 0, after = buy ? held + shares : held - shares;
const avg = !after ? 0 : held && sign(after) === sign(held) ? (abs(after) > abs(held) ? (p.avg * abs(held) + ref * shares) / abs(after) : p.avg) : ref;
const riskUsd = stop ? r2(shares * gap) : null, rewardUsd = target ? r2(shares * abs(target - ref)) : null, bpAfter = idx ? A.buyingPower : r2(A.buyingPower - 4 * marginChange(sym, side, shares, ref)); // an index changes nothing
if (nu) LV.fieldProblems.forEach(x => problems.push(x.text)); else if (own ? !tr : !/^(MKT|MOC)$/.test(type) && !(d.entry > 0)) problems.push(own ? 'Enter a trailing amount or percentage.' : type === 'STP' ? 'Enter a stop price.' : 'Enter a limit price.');
if (!shares) problems.push(mode === 'risk' ? T_RISK : T_ZERO);
if (idx) problems.unshift(T_IDX);
hc.problems.forEach(x => problems.push(x.text));
const oc = orderCheck({...d, type}); oc.problems.forEach(x => {if (x.field !== 'algo' && !problems.includes(x.text) && !hc.problems.some(h => h.field === x.field)) problems.push(x.text);}); // the menu rules (r13/ORDER-WINDOW-TYPES.md 1.5, 2.4)
if (d.algo && (hours !== 'regular' || !/^(LMT|MKT)$/.test(type))) problems.push(T_ALGO);
if (stop && (buy ? stop >= ref : stop <= ref)) problems.push(T_SIDE);
if (target && (buy ? target <= ref : target >= ref)) problems.push('The target is on the wrong side of the entry.');
if (bpAfter < 0) problems.push('Not enough buying power for this size.');
const checks = orderChecks({sym, side, type, qty: shares, px: nu ? LV.limit : /LMT/.test(type) ? ref : null, stop: nu ? null : type === 'STP' ? ref : type === 'STP LMT' ? +d.trigger || ref : null, ref, close: !!d.close}, q, NOWM);
checks.forEach(w => {if (w.level === BLOCK) problems.push(w.text);});
if ((d.conditions || []).length) checks.push(W('info', 'Conditional: IBKR holds the order until its conditions are met.'));
hc.warnings.forEach(x => checks.push(W('warn', x)));
return {shares, price: ref, notional, pctNetLiq: rd((notional / NL) * 100, 2), positionAfter: {qty: after, avg: rd(avg, 4)}, buyingPowerAfter: bpAfter, stop: stop || null, riskUsd, rewardUsd, rMultiple: riskUsd && target ? rd(rewardUsd / riskUsd, 2) : null,
distanceToStopPct: stop ? rd((stop / ref - 1) * 100, 2) : null, estCommission: shares && !idx ? commOf(shares, ref) : 0, valid: !problems.length, problems, warnings: (idx ? [W(BLOCK, T_IDX)] : []).concat(checks.filter(w => w.level !== BLOCK)), hours, hoursProblems: hc.problems,
entry: E ? E.id : null, levels: LV, fieldProblems: LV.fieldProblems};
};
// whatIf(order): margin and commission as IB's what-if order returns them
const whatIf = order => {
const o = order || {}, q = tradable(o.sym) ? quote(o.sym) : null, sell = o.side === 'SELL', qty = q ? o.qty || o.shares || 0 : 0, p = !q ? 0 : (o.type !== 'MKT' && (o.px || o.entry || o.stop)) || (sell ? q.bid : q.ask), A = ACCOUNT;
const di = q ? r2(marginChange(o.sym, sell ? 'SELL' : 'BUY', qty, p)) : 0, dm = r2(di * 0.8), cMin = qty ? commOf(qty, p) : 0, cMax = r2(cMin + qty * 0.003), no = q ? null : blockOf(o.sym); // an index or an unknown symbol is refused
return {initMarginBefore: A.initMargin, initMarginChange: di, initMarginAfter: r2(A.initMargin + di), maintMarginBefore: A.maintMargin, maintMarginChange: dm, maintMarginAfter: r2(A.maintMargin + dm), equityWithLoanBefore: A.equityWithLoan,
equityWithLoanAfter: r2(A.equityWithLoan - cMax), commissionMin: cMin, commissionMax: cMax, warningText: no || (A.initMargin + di > A.equityWithLoan ? 'Initial margin would exceed equity with loan: IBKR would reject this order.' : ''), hoursProblems: hoursCheck(o).problems,
refusal: no ? {code: null, text: no, choices: []} : null}; // IB takes 24/7 orders since December 2026; it refuses a stock that is not traded around the clock with 10378 (HX.refused)
};
// IB's order status in Keel's words
const ORDER_STATES = fz(Object.fromEntries([['PendingSubmit', 'Sending', 'Sent to IB; waiting for its answer.'], ['PreSubmitted', 'Held at IB', 'IB holds it and releases it when the trigger price trades.'], ['Submitted', 'Working', 'Working at the exchange.'],
['PendingCancel', 'Cancelling', 'It may still fill until IB confirms the cancel.'], ['Cancelled', 'Cancelled', 'IB confirmed the cancel.'], ['Filled', 'Filled', 'Filled in full.'], ['Inactive', 'Rejected', 'IB did not accept it: its reason is in the notification.']].map(([k, label, note]) => [k, {label, note}])));
// IB's limits that a board shows (market data lines, depth books, tick-by-tick streams, scanners and their rows, history requests, account refresh minutes)
const BUDGET = fz({lines: 100, depth: 3, ticks: 3, scanners: 10, scannerRows: 50, historyPer10Min: 60, accountRefreshMin: 3});
const TIFW = {DAY: 'day order', GTC: 'good till cancelled', IOC: 'immediate or cancel', FOK: 'fill or kill', GTD: 'good till date', OPG: 'at the open'};
// describeOrder(o, tick): an order in words (trail, GTD date, Adaptive and condition included), its distance from the market, its state and its trading hours; a conditional order without a status is held at IB
const condWords = c => (c.kind === 'price' ? `${c.sym} is ${c.op} ${fx(c.px)}` : c.kind === 'time' && c.minute != null ? `${c.op || 'after'} ${hmIn(c.day || 0, c.minute, {tz: true})}` : c.text || c.kind);
const untilOf = (o, h) => {if (o.kind !== 'OPT' && !o.opt && !/\s/.test(String(o.sym || '').trim())) return h.until; const x = optionHours(o.sym); return h.key === 'extended' ? x.until : x.close;};
const fromAt = (o, h) => (h.key !== 'extended' ? [0, 570] : o.kind !== 'OPT' && !o.opt && !/\s/.test(String(o.sym || '').trim()) ? [-1, 1260] : [0, 450]);
const describeOrder = (o, tick = 0) => {
const p = o.type === 'MKT' ? null : /^(MIT|LIT)$/.test(o.type) ? o.stop : /STP|TRAIL/.test(o.type) && o.type !== 'STP LMT' && o.stop != null ? o.stop : o.px, q = quote(o.sym, tick), dist = p == null || !q ? 0 : rd((p / q.last - 1) * 100, 2), h = HT[o.hours] || HT.regular;
const tr = o.type === 'TRAIL' && o.trail ? (o.trail.pct != null ? `${+o.trail.pct} %` : fx(o.trail.amt)) : null, cs = (o.conditions || []).map(condWords), status = o.status || (cs.length ? 'PreSubmitted' : 'Submitted'), st = ORDER_STATES[status] || ORDER_STATES.Submitted;
const mw = menuWhat(o, o.opt && INST[o.sym] ? optionQuote(o.sym, o.opt, tick) || q : q), AE = OMI[entryOf(o.type, o.tif)], auc = AE && AE.auction ? auctionWords(AE) : null, what = mw || (tr ? `trailing stop ${tr}` : `${TYPEW[o.type] || o.type}${p == null ? '' : ' ' + fx(p)}`), gd = o.tif === 'GTD' && o.gtd ? ' ' + o.gtd : '', al = o.algo ? `IB Adaptive (${o.priority || 'Normal'})` : '', iff = cs.length ? `only if ${cs.join(' and ')}` : '';
const [fd, fm0] = fromAt(o, h), um = untilOf(o, h), spanW = /^GT/.test(o.tif || '') ? repeatSpan(fd, fm0, 0, um, {tz: true, bare: true, noBefore: true}) : `until ${hmIn(0, um, {tz: true})}`;
return {title: `${sideWord(o.side)} ${what}`, detail: `${fx(o.qty, 0)} ${o.sym} · ${o.tif || 'DAY'}${gd}${h.mark ? ' · ' + h.words : ''}${al ? ' · ' + al : ''}${iff ? ' · ' + iff : ''}`, distancePct: dist, distanceText: abs(dist) < 0.05 ? 'at the market' : `${fx(abs(dist), 1)}% ${dist < 0 ? 'below' : 'above'} the market`,
state: st.label, stateNote: status === 'PreSubmitted' && cs.length ? `Held at IB until ${cs.join(' and ')}` : status === 'PreSubmitted' && p != null ? `Working · held at IB until ${fx(p)} trades` : status === 'PendingCancel' ? 'Cancelling: may still fill' : st.label, hours: h.key, hoursMark: h.mark, hoursText: h.label,
sentence: `${sideWord(o.side)} ${fx(o.qty, 0)} ${o.sym}, ${what}, ${auc || `${gd ? 'good till' + gd : TIFW[o.tif || 'DAY'] || o.tif}, ${h.words}${h.key === 'always' && o.tif === 'GTC' ? '' : ` (${spanW})`}`}${al ? ', ' + al : ''}${iff ? ', ' + iff : ''}`};
};// reviewWarnings(order): what the review sheet lists before Confirm
const reviewWarnings = order => {
const o = order || {}, out = [], q = quote(o.sym), qty = o.qty || 0, pct = ((qty * (o.px || o.entry || (q ? q.last : 0))) / NL) * 100, held = heldQty(o.sym), add = (id, text, mustTick = true) => out.push({id, text, mustTick});
if (o.sym != null && blockOf(o.sym)) add(INST[o.sym] ? 'index' : 'unknown', blockOf(o.sym), false); // a block: Confirm stays off
if (o.type === 'MKT' && o.tif !== 'OPG') add('market', T_MKT);
if (o.hours && o.hours !== 'regular') add('hours', o.hours === 'always' && o.tif === 'GTC' ? 'Can fill at any hour, weekends too, when few trade and spreads are wide.' : 'Can fill outside regular hours, when prices jump and spreads are wide.', false);
if (o.close) (o.orders || ORDERS).forEach(w => {if (w.sym === o.sym) add('cancel-' + w.id, `Closing cancels your ${describeOrder(w).title} × ${fx(w.qty, 0)} on ${w.sym}.`);});
if (o.side === 'SELL' && !o.close && qty > max(0, held)) add('short', held > 0 ? `Sells ${fx(qty - held, 0)} more than you hold: that part is a short sale.` : `You hold no ${o.sym}: this is a short sale.`);
if (pct > 25) add('size', big(pct));
if ((o.mode || ACCOUNT.mode) === 'LIVE') add('live', 'LIVE account: this order trades real money.');
menuWarnings(o).forEach(x => out.push(x)); // W2 to W10 of r13/ORDER-WINDOW-TYPES.md 4.3
return out;
};

// ---- the order window's type menu (r13/ORDER-WINDOW-TYPES.md, from r13/ORDER-TYPES.md): 18 entries in six groups, one layout for the stock and the option ticket.
// KD.ORDER_TYPES (the seven types the other boards read) and KD.hoursCheck stay as they are; the window reads ORDER_MENU, entryOf, orderCheck and orderLevels.
const ORDER_GROUPS = fz([['basic', 'Basic'], ['stops', 'Stops'], ['trailing', 'Trailing'], ['touched', 'If Touched'], ['auction', 'Open and Close'], ['pegged', 'Pegged']].map(([id, label]) => ({id, label})));
const ORDER_FIELDS = fz({lmt: {label: 'Limit price', api: 'lmtPrice'}, stp: {label: 'Stop price', api: 'auxPrice'}, trg: {label: 'Trigger price', api: 'auxPrice'}, trail: {label: 'Trailing amount', api: 'auxPrice or trailingPercent'},
start: {label: 'Starts at', api: 'trailStopPrice'}, lmtOffset: {label: 'Limit offset', api: 'lmtPriceOffset'}, offset: {label: 'Offset', api: 'auxPrice, or percentOffset (Relative)'}, cap: {label: 'Price cap', api: 'lmtPrice'}});
const OM_NOTYET = 'Not for options yet: IB has accepted it for stocks only. It waits for a test on an option.', OM_OPTTRIG = 'Triggers on the bid and ask (IBKR\'s default for options).';
const OM_PAPER = 'Not in IB\'s API documentation. IB accepted it on a paper account; the IB preview checks it before anything is sent.';
const OM_WORK = 'A working order keeps its order type: cancel it and place a new order to change it.';
const OM_OPTWHY = {MIDPRICE: 'MidPrice is for stocks and ETFs only.', 'TRAIL MIT': OM_NOTYET, 'SNAP MID': OM_NOTYET, 'SNAP MKT': OM_NOTYET, MOC: 'Options cannot use Market on Close.', LOC: 'Options cannot use Limit on Close.',
'MKT+OPG': 'Options cannot use Market on Open: IB refuses opening-auction orders for options routed SMART.', 'LMT+OPG': 'Options cannot use Limit on Open: IB refuses opening-auction orders for options routed SMART.'};
const sides = (b, s) => ({BUY: b, SELL: s});
// [id, group, label, typed word, phrase, chip, api type, api tif, fields (id:draft key), options (1 yes, 0 no, 'later'), hours ('ext' Regular and Extended, 'note' Extended with the N1 note, 'rth' regular only), evidence, row of ORDER-TYPES 5.1, note]
const OM_DEF = [
['LMT', 'basic', 'Limit', 'lmt', 'a limit order', 'LMT', 'LMT', null, 'lmt:entry', 1, 'ext', 'documented', 'LMT', 'Fills at your price or better.'],
['MKT', 'basic', 'Market', 'mkt', 'a market order', 'MKT', 'MKT', null, '', 1, 'ext', 'documented', 'MKT', 'Fills at once at whatever price is there.'],
['MTL', 'basic', 'Market to Limit', 'mtl', 'a market-to-limit order', 'MTL', 'MTL', null, '', 1, 'rth', 'documented', 'MTL', 'Fills at the best price there is; what is left waits as a limit at that price.'],
['MIDPRICE', 'basic', 'MidPrice', 'midprice', 'a MidPrice order', 'MID', 'MIDPRICE', null, 'cap:cap', 0, 'rth', 'documented', 'MIDPRICE', 'IB works it at the midpoint of the bid and ask, or better. Price cap optional.'],
['STP', 'stops', 'Stop', 'stp', 'a stop', 'STP', 'STP', null, 'stp:entry', 1, 'note', 'documented', 'STP', 'Becomes a market order when the stop price trades.'],
['STP LMT', 'stops', 'Stop Limit', 'stp lmt', 'a stop limit', 'STP LMT', 'STP LMT', null, 'stp:trigger lmt:entry', 1, 'ext', 'documented', 'STP LMT', 'Becomes a limit order when the stop price trades.'],
['TRAIL', 'trailing', 'Trailing Stop', 'trail', 'a trailing stop', 'TRAIL', 'TRAIL', null, 'trail:trail start:initStop', 1, 'note', 'documented', 'TRAIL', 'A stop that follows the price by an amount or a percentage.'],
['TRAIL LIMIT', 'trailing', 'Trailing Stop Limit', 'trail offset', 'a trailing stop limit', 'TRAIL LMT', 'TRAIL LIMIT', null, 'trail:trail start:initStop lmtOffset:lmtOffset', 1, 'note', 'documented', 'TRAIL LIMIT', 'A trailing stop that becomes a limit order, a set amount past the stop.'],
['TRAIL MIT', 'trailing', 'Trailing Market if Touched', 'trail mit', 'a trailing market-if-touched order', 'TRAIL MIT', 'TRAIL MIT', null, 'trail:trail start:initStop', 'later', 'rth', 'paper', 'TRAIL MIT',
sides('Buys on a dip: the trigger follows the price up and sends a market order when the price falls back by your amount.', 'Sells on a bounce: the trigger follows the price down and sends a market order when the price rises back by your amount.')],
['MIT', 'touched', 'Market if Touched', 'mit', 'a market-if-touched order', 'MIT', 'MIT', null, 'trg:trigger', 1, 'rth', 'documented', 'MIT', sides('Becomes a market order when the price falls to your trigger.', 'Becomes a market order when the price rises to your trigger.')],
['LIT', 'touched', 'Limit if Touched', 'lit', 'a limit-if-touched order', 'LIT', 'LIT', null, 'trg:trigger lmt:entry', 1, 'note', 'documented', 'LIT', sides('Becomes a limit order when the price falls to your trigger.', 'Becomes a limit order when the price rises to your trigger.')],
['MKT+OPG', 'auction', 'Market on Open', 'moo', 'a market-on-open order', 'MOO', 'MKT', 'OPG', '', 0, 'rth', 'documented', 'MKT + tif OPG', 'Fills in the opening auction at the opening price.'],
['LMT+OPG', 'auction', 'Limit on Open', 'loo', 'a limit-on-open order', 'LOO', 'LMT', 'OPG', 'lmt:entry', 0, 'rth', 'documented', 'LMT + tif OPG', 'Fills in the opening auction at your price or better.'],
['MOC', 'auction', 'Market on Close', 'moc', 'a market-on-close order', 'MOC', 'MOC', null, '', 0, 'rth', 'documented', 'MOC', 'Fills in the closing auction at the closing price.'],
['LOC', 'auction', 'Limit on Close', 'loc', 'a limit-on-close order', 'LOC', 'LOC', null, 'lmt:entry', 0, 'rth', 'documented', 'LOC', 'Fills in the closing auction at your price or better.'],
['REL', 'pegged', 'Relative', 'rel', 'a relative order', 'REL', 'REL', null, 'offset:offset cap:cap', 1, 'note', 'documented', 'REL', sides('A limit that follows the bid, plus your offset. Price cap optional.', 'A limit that follows the ask, less your offset. Price cap optional.')],
['SNAP MID', 'pegged', 'Snap to Midpoint', 'snap mid', 'a snap-to-midpoint order', 'SNAP MID', 'SNAP MID', null, 'offset:offset', 'later', 'note', 'paper', 'SNAP MID', sides('A limit set once at the midpoint, less your offset, when IB receives it.', 'A limit set once at the midpoint, plus your offset, when IB receives it.')],
['SNAP MKT', 'pegged', 'Snap to Market', 'snap mkt', 'a snap-to-market order', 'SNAP MKT', 'SNAP MKT', null, 'offset:offset', 'later', 'rth', 'paper', 'SNAP MKT', sides('A limit set once at the ask, less your offset, when IB receives it.', 'A limit set once at the bid, plus your offset, when IB receives it.')]];
const OM_COND = ['LMT', 'MKT', 'MIDPRICE', 'REL', 'SNAP MID', 'SNAP MKT'], OM_CONDOPT = ['LMT', 'MKT', 'REL'], OM_ADJ = ['STP', 'STP LMT', 'TRAIL', 'TRAIL LIMIT'], OM_TRIG = ['STP', 'STP LMT', 'TRAIL', 'TRAIL LIMIT', 'MIT', 'LIT'];
const ORDER_MENU = fz(OM_DEF.map(([id, group, label, word, phrase, chip, type, tif, fl, opt, hrs, evidence, ref, note]) => {
const fields = fl ? fl.split(' ').map(x => {const [f, key] = x.split(':'); return {id: f, key, label: ORDER_FIELDS[f].label, api: ORDER_FIELDS[f].api};}) : [], o = opt === 1, auc = group === 'auction';
const tifs = {stk: tif === 'OPG' ? ['OPG'] : /^(MOC|LOC)$/.test(id) ? ['DAY'] : ['DAY', 'GTC', 'IOC', 'GTD'], opt: !o ? [] : /^(LMT|MKT)$/.test(id) ? ['DAY', 'GTC', 'IOC', 'GTD', 'FOK'] : ['DAY', 'GTC', 'IOC', 'GTD']};
return {id, group, label, word, phrase, chip, api: {type, tif}, note, optNote: o && OM_TRIG.includes(id) ? OM_OPTTRIG : null, paperNote: evidence === 'paper' ? OM_PAPER : null, fields, stk: true, opt: o ? true : opt === 0 ? 'no' : 'later', optWhy: o ? null : OM_OPTWHY[id],
rthOnly: hrs === 'rth', extNote: hrs === 'note', tifs, bracket: group === 'trailing' ? 'A trailing order is already an exit: attach a stop and target to an entry order.' : tif === 'OPG' ? 'A stop and target cannot be attached to an opening-auction order.' : true,
cond: {send: OM_COND.includes(id), sendOpt: OM_CONDOPT.includes(id), cancel: /^(LMT|MIDPRICE)$/.test(id), cancelOpt: id === 'LMT'}, algo: /^(LMT|MKT)$/.test(id), iceberg: id === 'LMT', adjust: OM_ADJ.includes(id), auction: auc ? (tif === 'OPG' ? 'open' : 'close') : null,
noPrice: !fields.some(f => /^(lmt|stp|trg|start)$/.test(f.id)), evidence, ref};
}));
const OMI = Object.fromEntries(ORDER_MENU.map(e => [e.id, e]));
// entryOf(type, tif): the menu entry of a stored order (Market on Open and Limit on Open are MKT or LMT with tif OPG); null for a type the menu does not have
const entryOf = (type, tif) => (tif === 'OPG' && (type === 'MKT' || type === 'LMT') ? type + '+OPG' : OMI[type] ? type : null);
const T_MORE = ' Remove it or choose another type.';
// orderCheck(order): hoursCheck, then the menu rules R1 to R8 and the mirror of r13/ORDER-WINDOW-TYPES.md 1.5 and 2.4. order as hoursCheck takes it, plus algo, cancelIf, adjust, tifBefore, offered (IB's orderTypes)
// → {ok, problems [{field, text}], warnings [{id, text, mustTick}], inert {type: {menu id: text | null}, hours, tif, bracket, algo, cond, cancelIf, iceberg, adjust}, entry, hours, locked}
const orderCheck = order => {
const o = order || {}, hc = hoursCheck(o), type = o.type || 'LMT', tif = o.tif || 'DAY', hours = hc.hours, always = hours === 'always', lab = HT[hours].label, entry = entryOf(type, tif), M = OMI[entry];
const opt = o.kind === 'OPT' || o.kind === 'opt' || o.option === true || /\s/.test(String(o.sym || '').trim()), tifX = tif === 'OPG' ? 'DAY' : tif; // leaving Market or Limit on Open for Market or Limit on Close gives DAY (the window says so)
const why = E => (o.working ? (E.id === entry ? null : OM_WORK) : opt && E.opt !== true ? E.optWhy : Array.isArray(o.offered) && !o.offered.includes(E.api.type) ? 'Not offered by IBKR for this contract.'
: always && E.id !== 'LMT' ? (E.id === 'LMT+OPG' ? `${HX.day} Choose Regular hours for ${E.phrase}.` : `${lab} takes limit orders only. Choose Regular${E.rthOnly ? '' : ' or Extended'} hours for ${E.phrase}.`)
: hours === 'extended' && E.rthOnly ? `${E.label} works in regular hours only. Choose Regular hours first.` : /^(MOC|LOC)$/.test(E.id) && /^(GTC|IOC|GTD)$/.test(tifX) ? `${E.label} is a DAY order only. Choose DAY first.`
: opt && tif === 'FOK' && !/^(LMT|MKT)$/.test(E.id) ? 'Fill or kill takes Limit and Market orders only. Choose another time in force first.'
: o.bracket && E.bracket !== true ? (E.group === 'trailing' ? 'Turn off Stop and target first: a trailing order is already an exit.' : 'Turn off Stop and target first: it cannot be attached to an opening-auction order.') : null);
const TY = Object.fromEntries(ORDER_MENU.map(E => [E.id, why(E)])), H = {...hc.inert.hours}, TF = {...hc.inert.tif}, problems = hc.problems.map(p => ({...p}));
let BR = hc.inert.bracket;
if (M && !o.working) {
if (M.rthOnly && (!opt || optionHours(o.sym).ext)) ['extended', 'always'].forEach(k => {H[k] = `${M.label} works in regular hours only.`;});
if (/^(MOC|LOC)$/.test(M.id)) ['GTC', 'IOC', 'GTD'].forEach(t => {TF[t] = `${M.label} is a DAY order only.`;});
if (opt && !/^(LMT|MKT)$/.test(M.id)) TF.FOK = 'Fill or kill takes Limit and Market orders only.';
if (M.bracket !== true && !(always && BR)) BR = M.bracket;
}
const fits = (ok, sent) => (ok ? null : sent), cond = always ? HX.cond : fits(M && (opt ? M.cond.sendOpt : M.cond.send), opt ? 'IB takes conditions on Limit, Market and Relative orders only.' : 'IB takes conditions on Limit, Market, MidPrice, Relative and Snap orders only.');
const more = {algo: hours !== 'regular' || !(M && M.algo) ? T_ALGO : null, cond, cancelIf: always ? HX.cond : fits(M && (opt ? M.cond.cancelOpt : M.cond.cancel), opt ? 'Cancel if works on limit orders only.' : 'Cancel if works on limit and midprice orders only.'),
iceberg: always ? HX.ice : fits(M && M.iceberg, 'IB takes a display size on Limit orders only.'), adjust: fits(M && M.adjust, 'One-time stop adjustment: for stop orders only.')};
const add = (field, text) => {if (text && !problems.some(p => p.field === field)) problems.push({field, text});};
if (!M) add('type', `Unknown order type ${type}.`);
else if (!o.working) {
if (opt && M.opt !== true) add('type', M.optWhy);
if (Array.isArray(o.offered) && !o.offered.includes(M.api.type)) add('type', 'Not offered by IBKR for this contract.');
if (M.rthOnly && hours !== 'regular' && (!opt || optionHours(o.sym).ext)) add('hours', `${M.label} works in regular hours only.`);
if (TF[tif] && /^(MOC|LOC)$/.test(M.id) || (opt && tif === 'FOK' && TF.FOK)) add('tif', TF[tif]);
if (o.bracket && M.bracket !== true) add('bracket', M.bracket);
const set = {algo: !!o.algo, cond: !!(o.condition || (o.conditions && o.conditions.length)), cancelIf: !!o.cancelIf, iceberg: !!(o.iceberg || o.displaySize > 0), adjust: !!(o.adjust && (o.adjust.at || o.adjust.to))};
Object.keys(set).forEach(k => {if (set[k] && more[k] && !(k === 'cond' && always) && !(k === 'iceberg' && always)) add(k, more[k] + T_MORE);});
}
const warnings = hc.warnings.map(text => ({id: 'hours', text, mustTick: false}));
if (M && M.extNote && hours === 'extended' && !opt) warnings.push({id: 'W10', text: `No IB answer is on record for ${M.phrase} outside regular hours. The IB preview checks it.`, mustTick: false});
return {ok: !problems.length, problems, warnings, inert: {type: TY, hours: H, tif: TF, bracket: BR, ...more}, entry, hours, locked: hc.locked};
};
// orderLevels(draft, tick): the prices of an order of any menu type, from the draft's fields and the quote: {entry, ref, limit, stop, trigger, start, trail, mid, peg, base, fieldProblems [{field, text}]}
// ref is the price the amount is worked out at (r13/ORDER-WINDOW-TYPES.md 2.2); start follows the quote while draft.initStop is null
const omGrid = (v, t) => r2(Math.round(v / t) * t);
const orderLevels = (draft, tick = 0) => {
const d = draft || {}, sym = d.sym, oq = d.opt && INST[sym] ? optionQuote(sym, d.opt, tick) : null, q = oq || (INST[sym] && !d.opt ? quote(sym, tick) : null), F = [], buy = d.side !== 'SELL', E = OMI[entryOf(d.type || 'LMT', d.tif)] || OMI.LMT, t = oq ? oq.tick : (INST[sym] && INST[sym].minTick) || 0.01; // an option draft (d.opt) is priced from its contract
if (!q) return {entry: E.id, ref: 0, limit: null, stop: null, trigger: null, start: null, trail: null, mid: null, peg: null, base: null, cap: null, fieldProblems: [{field: 'sym', text: `Unknown symbol ${sym || ''}`.trim()}]};
const f = (field, text) => {if (!F.some(x => x.field === field)) F.push({field, text});}, last = q.last, near = buy ? q.ask : q.bid, mid = rd((q.bid + q.ask) / 2, 3), has = id => E.fields.find(x => x.id === id);
const val = k => (+d[k] > 0 ? +d[k] : null), L = {entry: E.id, limit: null, stop: null, trigger: null, start: null, trail: null, mid, peg: null, base: null, cap: val('cap')};
if (has('lmt')) {L.limit = val('entry'); if (L.limit == null) f('entry', 'Enter a limit price.');}
if (has('stp')) {const k = has('stp').key; L.stop = val(k); if (L.stop == null) f(k, 'Enter a stop price.'); else if (buy ? L.stop <= last : L.stop >= last) f(k, `A ${buy ? 'buy' : 'sell'} stop must sit ${buy ? 'above' : 'below'} the market (${fx(last)}), or IBKR rejects it.`);}
if (has('trg')) {L.trigger = val('trigger'); if (L.trigger == null) f('trigger', 'Enter a trigger price.');}
if (has('trail')) {
const tr = d.trail || {}, pct = tr.pct != null && !(+tr.amt > 0), v = pct ? +tr.pct : +tr.amt, mit = E.id === 'TRAIL MIT';
if (!(v > 0)) f('trail', 'Enter a trailing amount above zero.'); else if (pct && v >= 100) f('trail', 'Enter a percentage above 0 and under 100.'); else if (!pct && v >= last) f('trail', `The trail must be smaller than the last price (${fx(last)}).`);
const amt = v > 0 && !(pct && v >= 100) && !(!pct && v >= last) ? (pct ? (last * v) / 100 : v) : 0, up = mit ? !buy : buy; // a trailing stop sits above the price for a buy, a trailing trigger above it for a sell
L.trail = amt ? rd(amt, 4) : null; L.start = val('initStop') || (amt ? omGrid(last + (up ? amt : -amt), t) : null);
if (val('initStop')) {const s = L.start; if (mit ? (buy ? s >= last : s <= last) : buy ? s <= last : s >= last) f('initStop', mit ? `A ${buy ? 'buy' : 'sell'} trigger must start ${buy ? 'below' : 'above'} the market (${fx(last)}).` : `A ${buy ? 'buy' : 'sell'} trailing stop must start ${buy ? 'above' : 'below'} the market (${fx(last)}).`);}
if (mit) L.trigger = L.start; else L.stop = L.start;
}
if (has('lmtOffset')) {const v = d.lmtOffset; if (v == null || v === '' || !(+v >= 0)) f('lmtOffset', 'Enter a limit offset of 0 or more.'); else if (L.stop != null) L.limit = r2(L.stop + (buy ? +v : -v));}
let off = 0;
if (has('offset')) {const v = d.offset, pc = E.id === 'REL' && d.offsetMode === 'pct'; if (v == null || v === '' || !(+v >= 0)) f('offset', 'Enter an offset of 0 or more.'); else if (pc && !(+v > 0 && +v < 100)) f('offset', 'Enter a percentage above 0 and under 100.'); else off = pc ? null : +v;
if (pc && +v > 0 && +v < 100) off = ((buy ? q.bid : q.ask) * +v) / 100;}
const capd = p => (L.cap == null ? p : buy ? Math.min(p, L.cap) : Math.max(p, L.cap));
if (E.id === 'REL') {L.base = buy ? q.bid : q.ask; L.peg = omGrid(L.base + (buy ? off : -off), t);}
if (E.id === 'SNAP MID') {L.base = mid; L.peg = omGrid(mid + (buy ? -off : off), t);}
if (E.id === 'SNAP MKT') {L.base = buy ? q.ask : q.bid; L.peg = omGrid(L.base + (buy ? -off : off), t);}
const R = {LMT: L.limit, 'LMT+OPG': L.limit, LOC: L.limit, 'STP LMT': L.limit, LIT: L.limit, STP: L.stop, TRAIL: L.start, 'TRAIL LIMIT': L.start, 'TRAIL MIT': L.start, MIT: L.trigger, MOC: last, MIDPRICE: capd(mid), REL: L.peg != null ? capd(L.peg) : null, 'SNAP MID': L.peg, 'SNAP MKT': L.peg}[E.id];
return {...L, ref: R > 0 ? R : near, fieldProblems: F};
};
// the words of a menu type's order (r13/ORDER-WINDOW-TYPES.md 4.1) for describeOrder: [what, the time-in-force and hours words or null]
const nextOpen = (d, m) => seek(d, m, (x, b) => b === 570 && isTD(x))[0];
const auctionWords = (E, d = 0, m = NOWM) => {
if (E.auction === 'open') {const od = m < 570 && isTD(d) ? d : nextOpen(d, m), [ld] = toZ(od, 570); return `in the opening auction at ${hmIn(od, 570, {tz: true})} on ${dayLabel(ld)}`;}
const today = isTD(d) && m < closeOf(d), cd = today ? d : nextOpen(d, m), cm = closeOf(cd), [l0] = toZ(d, m), [l1] = toZ(cd, cm);
return today && l0 === l1 && l1 === cd ? `in today's closing auction at ${hmIn(cd, cm, {tz: true})}` : `in the closing auction at ${hmIn(cd, cm, {tz: true})} on ${dayLabel(l1)}`;
};
// auctionAt(menu id, day, minute): when Market or Limit on Open / Close takes part: {auction: 'open' | 'close', time, today, day, words}
const auctionAt = (id, day = 0, minute = NOWM) => {const E = OMI[id]; if (!E || !E.auction) return null; const op = E.auction === 'open', today = isTD(day) && minute < (op ? 570 : closeOf(day)), d = today ? day : nextOpen(day, minute), tm = op ? 570 : closeOf(d), [ld] = toZ(d, tm);
return {auction: E.auction, time: hmIn(d, tm), today: today && ld === d && toZ(day, minute)[0] === day, day: dayLabel(ld), words: auctionWords(E, day, minute)};};
const menuWhat = (o, q) => {
const E = OMI[entryOf(o.type, o.tif)], buy = o.side !== 'SELL';
if (!E || ORDER_TYPES.some(t => t.id === o.type) && !E.auction) return null; // the seven present types keep their words (TRAIL included)
const tr = o.trail ? (o.trail.pct != null && !(o.trail.amt > 0) ? `${+o.trail.pct} %` : fx(o.trail.amt)) : '', amt = o.trail ? (o.trail.amt > 0 ? +o.trail.amt : q ? (q.last * (+o.trail.pct || 0)) / 100 : 0) : 0;
const st = o.initStop > 0 ? +o.initStop : q && amt ? r2(q.last + ((E.id === 'TRAIL MIT' ? !buy : buy) ? amt : -amt)) : null, most = o.cap > 0 ? `, at ${buy ? 'most' : 'least'} ${fx(o.cap)}` : '';
const off = o.offset != null ? (o.offsetMode === 'pct' && E.id === 'REL' ? `${+o.offset} %` : fx(+o.offset)) : fx(0), pm = buy ? '−' : '+';
return {MTL: 'market to limit', MIDPRICE: 'at the midpoint' + most, 'TRAIL LIMIT': `trailing stop ${tr} behind${st ? ` (now ${fx(st)})` : ''}, then limit ${fx(+o.lmtOffset || 0)} past the stop`,
'TRAIL MIT': `trailing market if touched ${tr}${st ? ` (trigger now ${fx(st)})` : ''}`, MIT: `market if touched ${fx(o.stop)}`, LIT: `limit if touched ${fx(o.stop)}, then limit ${fx(o.px)}`,
'MKT+OPG': 'market on open', 'LMT+OPG': `limit on open ${fx(o.px)}`, MOC: 'market on close', LOC: `limit on close ${fx(o.px)}`, REL: `relative, the ${buy ? 'bid +' : 'ask −'} ${off}${most}`, 'SNAP MID': +o.offset > 0 ? `snap to midpoint ${pm} ${off}` : 'snap to midpoint', 'SNAP MKT': +o.offset > 0 ? `snap to market, the ${buy ? 'ask' : 'bid'} ${pm} ${off}` : `snap to market, the ${buy ? 'ask' : 'bid'}`}[E.id]; // a zero offset is not said (no '− 0.00')
};
// the review warnings a menu type adds (r13/ORDER-WINDOW-TYPES.md 4.3, W2 to W10; W1 is the present 'market')
const tCut = () => `IBKR must pass it on before the exchange's closing-auction cut-off: Nasdaq ${hmIn(0, 955, {tz: true})}; NYSE ${hmIn(0, 950, {tz: true})}, which IBKR passes on at ${hmIn(0, 945, {tz: true})}. On a half day the cut-off is earlier; the IB preview checks it.`;
const menuWarnings = o => {
const E = OMI[entryOf(o.type, o.tif)], out = [], buy = o.side !== 'SELL', qt = +o.qTick || 0, q = INST[o.sym] && (o.opt ? optionQuote(o.sym, o.opt, qt) : quote(o.sym, qt)), add = (id, text, mustTick) => out.push({id, text, mustTick});
if (!E) return out;
if (E.id === 'MKT+OPG') add('W2', 'Market on Open: it fills at the opening price, whatever it is.', true);
if (E.id === 'MOC') add('W2', 'Market on Close: it fills at the closing price, whatever it is.', true);
if (E.id === 'MTL') add('W3', 'Market to limit: the part that does not fill at once waits as a limit at its first price.', false);
if (q && /^(MIT|LIT)$/.test(E.id) && o.stop > 0 && (buy ? o.stop >= q.last : o.stop <= q.last)) add('W4', `The trigger ${fx(o.stop)} is already reached (last ${fx(q.last)}): this becomes a ${E.id === 'MIT' ? 'market' : 'limit'} order at once.`, E.id === 'MIT');
if (/^(STP LMT|LIT)$/.test(E.id) && o.px > 0 && o.stop > 0 && (buy ? o.px < o.stop : o.px > o.stop)) add('W5', `The limit ${fx(o.px)} is ${buy ? 'under' : 'above'} the ${E.id === 'LIT' ? 'trigger' : 'stop'} ${fx(o.stop)}: after the trigger it fills only if the price comes back to ${fx(o.px)}.`, false);
if (/^(MOC|LOC)$/.test(E.id)) add('W6', tCut(), false);
if (q && /^(MIDPRICE|REL)$/.test(E.id) && o.cap > 0) {const b = E.id === 'REL' ? (buy ? q.bid : q.ask) : rd((q.bid + q.ask) / 2, 3), w = E.id === 'REL' ? (buy ? 'the bid' : 'the ask') : 'the midpoint';
if (buy ? o.cap < b : o.cap > b) add('W8', `The price cap ${fx(o.cap)} is ${buy ? 'under' : 'above'} ${w} (${fx(b, E.id === 'MIDPRICE' ? 3 : 2)}): it waits until ${w} ${buy ? 'falls' : 'rises'} to it.`, false);}
if ((o.kind === 'opt' || o.kind === 'OPT') && OM_TRIG.includes(E.id)) add('W9', 'Option stops trigger on the bid and ask (double bid/ask), IBKR\'s default for options.', false);
if (E.extNote && o.hours === 'extended') add('W10', `No IB answer is on record for ${E.phrase} outside regular hours. The IB preview checks it.`, false);
return out;
};

const isOpt = r => r.kind === 'OPT';
// positionRows(tick): positions with live values and their working orders
const ROWSM = memo(300);
const positionRows = (tick = 0) => ROWSM(tk(tick) + '|' + timeKey(), () => {
const k = tk(tick), spy = lastAt(INST.SPY, k), rows = POSITIONS.map(p => {
const I = INST[p.sym], S = SY[p.sym], u = lastAt(I, k), opt = isOpt(p), last = opt ? optMarkLive(p, u) : u, un = (last - p.avg) * p.qty * p.mult, day = p.dayPnl + p.qty * p.mult * (last - (opt ? p.mark : I.last));
return {...p, name: opt ? p.longLabel : S.name, label: opt ? p.label : p.sym, last, underlyingLast: u, chgPct: opt ? rd((day / (p.qty * p.mult * last - day)) * 100, 2) : quote(p.sym, k).chgPct, marketValue: r2(p.qty * last * p.mult), dayPnl: r2(day), unrealized: r2(un),
unrealizedPct: rd((un / abs(p.avg * p.qty * p.mult)) * 100, 2), beta: S.beta, betaWeightedDelta: rd(((opt ? p.qty * 100 * p.delta : p.qty) * u * S.beta) / spy, 1), orders: opt ? [] : ORDERS.filter(o => o.sym === p.sym).map(o => ({...o, ...describeOrder(o, k)}))};
});
const nl = NL + sum(rows, r => r.dayPnl) - ACCOUNT.dayPnl; rows.forEach(r => {r.pctNetLiq = rd((r.marketValue / nl) * 100, 2);});
return fz(rows);
});
// totals(rows): sums for a totals row (any subset of positionRows)
const totals = rows => {const R = rows || positionRows(), s = f => r2(sum(R, f)), mv = r => r.marketValue; return {count: R.length, marketValue: s(mv), stockValue: s(r => (isOpt(r) ? 0 : mv(r))), optionValue: s(r => (isOpt(r) ? mv(r) : 0)), dayPnl: s(r => r.dayPnl), unrealized: s(r => r.unrealized), pctNetLiq: s(r => r.pctNetLiq), betaWeightedDelta: rd(sum(R, r => r.betaWeightedDelta), 1)};};
// account(tick): the P&L is live (reqPnL) and moves with the prices; the account values stay as of 1:50 PM (IB refreshes them every 3 minutes); tick 0 is exactly ACCOUNT
const account = (tick = 0) => {
const T = totals(positionRows(tick)), A = ACCOUNT, d = r2(T.dayPnl - A.dayPnl);
return d ? {...A, dayPnl: T.dayPnl, unrealized: r2(A.unrealized + d)} : A;
};
// stress(movePct, {iv, days}): a market move on each position (by beta; options by delta and gamma, never past the curve's turning point) and the account
const stress = (movePct = -5, opts) => {
const o = opts || {}, R = positionRows(), A = ACCOUNT, one = (r, m) => {let dU = r.underlyingLast * r.beta * (m / 100); if (!isOpt(r)) return r.qty * dU; const v = -r.delta / r.gamma; if (dU / v > 1) dU = v; return r.qty * 100 * max(-r.last, r.delta * dU + 0.5 * r.gamma * dU * dU + r.vega * (o.iv || 0) + r.theta * (o.days || 0));};
const tot = m => r2(sum(R, r => one(r, m))), total = tot(movePct), dStk = sum(R, r => (isOpt(r) ? 0 : one(r, movePct))), curve = [];
for (let m = -10; m <= 10; m += 0.5) curve.push({move: m, pnl: tot(m)});
return {movePct, rows: R.map(r => ({id: r.id, sym: r.sym, kind: r.kind, label: r.label, beta: r.beta, pnl: r2(one(r, movePct)), pct: rd((one(r, movePct) / abs(r.marketValue)) * 100, 2)})), total, netLiqAfter: r2(NL + total),
excessLiquidityAfter: r2(A.excessLiquidity + total - 0.2 * dStk), buyingPowerAfter: r2(A.buyingPower + 4 * (total - 0.25 * dStk)), curve};
};

return fz({
VERSION: 1.1, optionHours, optionStatus, NOW, ACCOUNT, ACCOUNT_HELP, SY, UNIVERSE, STRIP, LISTS, POSITIONS, ORDERS, ORDER_STATES, FILLS, CANCELLED, SOURCES, ALERTS, ALERT_NOTE, NOTIFS, NOTIF_KINDS, NEWS, BULLETINS, get SCANNERS() {return scanners();}, SCANNER_NAMES, BUDGET,
HOURS, TRADING_HOURS, ORDER_TYPES, ORDER_GROUPS, ORDER_MENU, ORDER_FIELDS, TIFS, ALGOS, CONDITIONS, EXPIRIES: EXPS, fmt, setTime, getTime, timeZones, parseTimeInput, chartTime, entryOf, orderCheck, orderLevels, auctionAt, optionQuote,
px, quote, bars, ma, hiLo, spark, dayStats, volumeProfile, volHistory, depth, prints, strip, sessionAt, sessionInfo, tradeDate, hoursCheck, hoursStatus, coverage, dayInfo, calendar, events, accountAt, positionsAt, search, news, article,
expiries, chain, payoff, strategyStats, templates, parseOrder, ticket, whatIf, reviewWarnings, describeOrder, positionRows, totals, account, stress
});})();
/* KEEL-DATA-KIT:END */
