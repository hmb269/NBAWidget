// Cloudflare 免费额度用量（cfyl）
// 网页：打开 Worker 地址；小组件 / 快捷指令：/api/usage?k=访问密码
// 需要的变量（Worker → 设置 → 变量和机密）：
//   ACCOUNTS  机密。每行一个账号：名字 账号ID Token（账号ID可省略，Token 能看到的账号会自动列出来）
//   KEY       机密。访问密码，自己随便定，网页和小组件都要用
//   CFYL      （建议）KV 命名空间绑定。配合「触发事件 → Cron */15 * * * *」，后台每 15 分钟查一次，网页直接读，不容易被限流
const VER = '1.2';

// 免费额度（Workers Free 计划）。每天的额度在 UTC 0 点 = 北京时间 8 点清零
const LIM = {
  wreq: 100000,          // Worker 请求（含 Pages Functions）/天
  kvr: 100000,           // KV 读 /天
  kvw: 1000,             // KV 写 /天
  kvd: 1000,             // KV 删 /天
  kvl: 1000,             // KV 列 /天
  kvs: 1e9,              // KV 存储 1 GB
  d1r: 5e6,              // D1 读行 /天
  d1w: 1e5,              // D1 写行 /天
  d1s: 5e9,              // D1 存储 5 GB
  dor: 1e5,              // Durable Objects 请求 /天
  r2a: 1e6,              // R2 A 类操作 /月
  r2b: 1e7,              // R2 B 类操作 /月
  r2s: 1e10,             // R2 存储 10 GB
};
const LEVEL_RANK = { over: 3, risk: 2, warn: 1, ok: 0 };
const R2A = new Set(['ListBuckets', 'PutBucket', 'ListObjects', 'PutObject', 'CopyObject', 'CompleteMultipartUpload', 'CreateMultipartUpload',
  'ListMultipartUploads', 'UploadPart', 'UploadPartCopy', 'ListParts', 'PutBucketEncryption', 'PutBucketCors', 'PutBucketLifecycleConfiguration', 'LifecycleStorageTierTransition']);
const R2B = new Set(['HeadBucket', 'HeadObject', 'GetObject', 'UsageSummary', 'GetBucketEncryption', 'GetBucketLocation', 'GetBucketCors', 'GetBucketLifecycleConfiguration']);

let MEM = null; // 同一个实例里的缓存 { key, at, data }
const CACHE_SEC = 300;

export default {
  async fetch(req, env) {
    const url = new URL(req.url);
    if (url.pathname === '/api/usage') return api(req, env, url);
    if (url.pathname === '/favicon.ico') return new Response(null, { status: 204 });
    return new Response(PAGE, { headers: { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store' } });
  },
  // 定时任务（Cron）：后台定时查一次存进 KV，网页和小组件直接读，不用每次都去问 Cloudflare
  async scheduled(evt, env, ctx) {
    ctx.waitUntil(cronRun(env));
  },
};

async function cronRun(env) {
  const accts = parseAccounts(env);
  if (!accts.length) return;
  const ck = 'v' + VER + ':' + (await sha(JSON.stringify(accts)));
  const data = await collect(accts, env, ck);
  data.src = 'cron';
  await saveSnap(env, ck, data, true);
}

// ---------- KV 快照（绑定了名叫 CFYL 的 KV 才用） ----------
const SNAP_FRESH = 20 * 60e3;
let SNAPW = 0;
async function getSnap(env, ck) {
  if (!env.CFYL) return null;
  try { return await env.CFYL.get('snap:' + ck, 'json'); } catch (e) { return null; }
}
async function saveSnap(env, ck, data, force) {
  if (!env.CFYL) return;
  // 网页触发的最多 10 分钟写一次，省 KV 写额度
  if (!force && Date.now() - SNAPW < 10 * 60e3) return;
  if (!data.accounts.some(a => a.ok && !a.stale)) return;
  SNAPW = Date.now();
  try { await env.CFYL.put('snap:' + ck, JSON.stringify(data), { expirationTtl: 3 * 86400 }); } catch (e) {}
}

function json(o, status = 200) {
  return new Response(JSON.stringify(o), {
    status,
    headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store', 'access-control-allow-origin': '*' },
  });
}

async function api(req, env, url) {
  const key = (env.KEY || '').trim();
  if (!key) return json({ error: '还没设置访问密码：在 Worker 的「变量和机密」里加一个机密 KEY' }, 500);
  const k = url.searchParams.get('k') || req.headers.get('x-key') || '';
  if (k !== key) return json({ error: '访问密码不对' }, 401);
  const accts = parseAccounts(env);
  if (!accts.length) return json({ error: '还没填账号：在 Worker 的「变量和机密」里加一个机密 ACCOUNTS，每行：名字 账号ID Token' }, 500);

  const ck = 'v' + VER + ':' + (await sha(JSON.stringify(accts)));
  const fresh = url.searchParams.get('fresh') === '1';
  const now = Date.now();
  let data = null;
  if (MEM && MEM.key === ck && now - MEM.at < (fresh ? 60e3 : CACHE_SEC * 1e3)) data = MEM.data;
  const cacheReq = new Request('https://cfyl.cache/usage/' + ck);
  if (!data && !fresh) {
    try {
      const hit = await caches.default.match(cacheReq);
      if (hit) data = await hit.json();
    } catch (e) {}
  }
  if (!data && !fresh) {
    const sn = await getSnap(env, ck);
    if (sn && now - Date.parse(sn.at) < SNAP_FRESH) data = sn;
  }
  if (!data) {
    data = await collect(accts, env, ck, req.cf && req.cf.colo);
    MEM = { key: ck, at: now, data };
    await saveSnap(env, ck, data, false);
    try {
      await caches.default.put(cacheReq, new Response(JSON.stringify(data), { headers: { 'content-type': 'application/json', 'cache-control': 'max-age=' + CACHE_SEC } }));
    } catch (e) {}
  }
  if (url.searchParams.get('w') === '1') return json(lean(data));
  return json(data);
}

async function sha(s) {
  const b = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(s));
  return [...new Uint8Array(b)].slice(0, 8).map(x => x.toString(16).padStart(2, '0')).join('');
}

// ---------- 账号配置 ----------
function parseAccounts(env) {
  const out = [];
  let lastToken = '';
  const raw = String(env.ACCOUNTS || '').trim();
  for (const line of raw.split(/\r?\n/)) {
    const s = line.trim();
    if (!s || s.startsWith('#')) continue;
    let name = '', id = '', token = '';
    for (const p of s.split(/[\s,，|]+/).filter(Boolean)) {
      if (!id && /^[0-9a-f]{32}$/i.test(p)) id = p.toLowerCase();
      else if (!token && p.length >= 36 && /^[A-Za-z0-9_\-]+$/.test(p)) token = p;
      else name += (name ? ' ' : '') + p;
    }
    if (!token) token = lastToken;
    if (!token) continue;
    lastToken = token;
    out.push({ name, id, token });
  }
  if (!out.length && env.CF_API_TOKEN) out.push({ name: '', id: String(env.CF_ACCOUNT_ID || '').trim().toLowerCase(), token: String(env.CF_API_TOKEN).trim() });
  return out;
}

async function cfApi(token, path) {
  const r = await fetch('https://api.cloudflare.com/client/v4' + path, { headers: { authorization: 'Bearer ' + token } });
  const j = await r.json().catch(() => null);
  if (!j || !j.success) throw new Error((j && j.errors && j.errors[0] && j.errors[0].message) || 'HTTP ' + r.status);
  return j.result;
}

// 没写账号 ID 的，用 Token 自己能看到的账号
async function expand(accts) {
  const list = [];
  for (const a of accts) {
    if (a.id) { list.push(a); continue; }
    try {
      const rs = await cfApi(a.token, '/accounts?per_page=50');
      if (!rs.length) throw new Error('这个 Token 看不到任何账号');
      for (const r of rs) list.push({ name: rs.length > 1 || !a.name ? (a.name ? a.name + '·' : '') + r.name : a.name, id: r.id, token: a.token });
    } catch (e) {
      list.push({ name: a.name || '账号', id: '', token: a.token, err: '列不出账号（' + e.message + '），请在这一行加上账号 ID' });
    }
  }
  return list;
}

// ---------- GraphQL ----------
let ACCT_RL = true; // 按账号算限额（Cloudflare 支持的话），不和你别的工具共用一份
async function gql(token, acct, body) {
  const query = `{viewer{accounts(filter:{accountTag:"${acct}"}){${body}}}}`;
  const headers = { authorization: 'Bearer ' + token, 'content-type': 'application/json' };
  if (ACCT_RL) headers['x-rate-limit-type'] = 'account-based';
  const r = await fetch('https://api.cloudflare.com/client/v4/graphql', { method: 'POST', headers, body: JSON.stringify({ query }) });
  const j = await r.json().catch(() => null);
  const ray = r.headers.get('cf-ray') || '';
  if (!j) {
    if (ACCT_RL && r.status === 400) { ACCT_RL = false; try { return await gql(token, acct, body); } catch (e2) { ACCT_RL = true; throw e2; } }
    const e = new Error('HTTP ' + r.status); e.status = r.status; e.ray = ray; throw e;
  }
  if (j.errors && j.errors.length) {
    // 按账号限额的请求头万一不被接受：去掉再试一次，成功就以后都不带
    const em = JSON.stringify(j.errors);
    if (ACCT_RL && !/rate.?limit|throttl|budget|unknown|cannot query|does not exist|not found|undefined field|argument/i.test(em) || ACCT_RL && /rate.?limit.?type|account.?based/i.test(em)) {
      ACCT_RL = false;
      try { return await gql(token, acct, body); } catch (e2) { ACCT_RL = true; throw e2; }
    }
    const err = new Error(j.errors.map(e => e.message).join('；'));
    err.status = r.status; err.ray = ray;
    err.code = j.errors.map(e => e.code || (e.extensions && e.extensions.code)).filter(Boolean).join(',');
    err.retryAfter = +r.headers.get('retry-after') || 0;
    // 出错的是哪个别名（viewer.accounts.0.<别名>）
    err.aliases = j.errors.map(e => Array.isArray(e.path) ? e.path[3] : null).filter(Boolean);
    throw err;
  }
  const a = j.data && j.data.viewer && j.data.viewer.accounts && j.data.viewer.accounts[0];
  if (!a) throw new Error('没有这个账号的权限');
  return a;
}

// 依次试几种写法，第一种成功的就用
async function tryQ(token, acct, bodies) {
  let last;
  for (const b of bodies) {
    try { return await gql(token, acct, b); } catch (e) { last = e; }
  }
  throw last;
}

// 每个账号上次读到的数据（限流时先拿来显示，只用今天的）
const LASTMEM = {};
async function saveLast(id, r, at) {
  LASTMEM[id] = { at, r };
  try { await caches.default.put(new Request('https://cfyl.cache/last/' + id), new Response(JSON.stringify({ at, r }), { headers: { 'cache-control': 'max-age=86400' } })); } catch (e) {}
}
// 先找本机的，再找 KV 快照里同一个账号的（快照是后台定时任务存的，换机房也读得到）
async function loadLast(env, ck, id, t0) {
  let v = LASTMEM[id];
  if (!v) { try { const h = await caches.default.match(new Request('https://cfyl.cache/last/' + id)); if (h) v = await h.json(); } catch (e) {} }
  if ((!v || v.at < t0) && ck) {
    const sn = await getSnap(env, ck);
    const x = sn && sn.accounts.find(a => a.id === id && a.ok && !a.stale);
    const at = sn ? Date.parse(sn.at) : 0;
    if (x && (!v || at > v.at)) v = { at, r: x };
  }
  return v && v.at >= t0 ? JSON.parse(JSON.stringify(v)) : null;
}
const bjTime = t => new Date(t + 8 * 36e5).toISOString().slice(11, 16);

const ymd = t => new Date(t).toISOString().slice(0, 10);
const iso = t => new Date(t).toISOString().slice(0, 19) + 'Z';

async function collect(accts0, env, ck, colo) {
  const now = Date.now();
  const t0 = Math.floor(now / 864e5) * 864e5;          // 今天 UTC 0 点（北京时间 8 点）
  const t7 = t0 - 6 * 864e5;
  const d = new Date(now);
  const tm = Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), 1);
  const tmNext = Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + 1, 1);
  const T = { now, t0, t7, tm, tmNext, D0: ymd(t0), D1: ymd(t0 - 864e5), D7: ymd(t7), T0: iso(t0), T7: iso(t7), TM: iso(tm), T2: iso(t0 - 864e5) };
  const accts = await expand(accts0);
  // 一个账号一个账号地查，别同时发太多
  const results = [];
  for (const a of accts.slice(0, 5)) {
    if (a.err) { results.push({ name: a.name, ok: false, err: a.err, items: [] }); continue; }
    let r;
    try { r = await oneAccount(a, T); } catch (e) { r = { name: a.name, ok: false, err: '出错了：' + e.message, rate: isRate(e), items: [] }; }
    r.id = a.id;
    if (r.ok) await saveLast(a.id, r, T.now);
    else if (r.rate) {
      r.err = rateText(r.rateErr, env, colo);
      const old = await loadLast(env, ck, a.id, T.t0);
      if (old) { old.r.stale = old.at; old.r.warn = ['刚才去查被 Cloudflare 限流，先显示 ' + bjTime(old.at) + ' 读到的数据']; r = old.r; }
    }
    delete r.rateErr;
    results.push(r);
  }
  if (accts.length > 5) results.push({ name: '其余账号', ok: false, err: '一次最多看 5 个账号，多的请再部署一个', items: [] });

  let worst = null;
  for (const a of results) for (const it of a.items || []) {
    const score = LEVEL_RANK[it.level] * 10 + Math.max(it.pct, it.ppct);
    if (!worst || score > worst.score) worst = { score, level: it.level, label: it.label, pct: it.pct, ppct: it.ppct, account: a.name };
  }
  return { v: VER, kv: !!(env && env.CFYL), at: new Date(now).toISOString(), reset: new Date(t0 + 864e5).toISOString(), dayStart: new Date(t0).toISOString(), accounts: results, worst };
}

// 哪些写法这个账号不支持（记住，下次合并查询时跳过）。键：账号ID/数据集
const BAD = new Set();
const isRate = e => /rate.?limit|too many|throttl/i.test(String(e && e.message || e));
const sleep = ms => new Promise(r => setTimeout(r, ms));

// 两种限流：
//  - 「Rate limited… throttling your request speed」（代码 971）：Cloudflare 接口按出口 IP 限速，
//    Worker 出去的 IP 是很多人共用的，别人用得多你也会被拦，等几秒常常就好 → 多试几次
//  - 「rate limiter budget depleted」：你这个账号 5 分钟内查太多了，要等 5 分钟 → 不重试
const isBudget = e => /budget/i.test(String(e && (e.message + ' ' + (e.code || ''))));
async function gqlRetry(token, id, body) {
  const waits = [1500, 3000, 5000]; // 加起来不到 10 秒，小组件等得起
  for (let i = 0; ; i++) {
    try { return await gql(token, id, body); } catch (e) {
      if (!isRate(e) || isBudget(e) || i >= waits.length) throw e;
      await sleep(Math.min(10000, Math.max(waits[i], (e.retryAfter || 0) * 1000)));
    }
  }
}
function rateText(e, env, colo) {
  const m = String(e && e.message || '');
  const ray = e && e.ray ? e.ray.split('-').pop() : (colo || '');
  if (isBudget(e)) return '这个账号 5 分钟内查得太多，Cloudflare 让等 5 分钟再查';
  return 'Cloudflare 接口暂时拦住了（' + (e && e.code ? '代码 ' + e.code + '，' : '') + (ray ? '机房 ' + ray + '，' : '') + '多次重试都没过）。这是 Cloudflare 按共用出口 IP 限速，不是你用超了。' +
    (env && env.CFYL ? '后台定时任务会自己再查，过一会儿再看。' : '按说明给 Worker 加上 KV 和定时任务，就由后台去查，基本不会再碰到。') + (m && !/rate limited/i.test(m) ? '（' + m + '）' : '');
}

async function oneAccount(a, T) {
  const { token, id } = a;
  const warn = [];
  const DS = [
    ['Worker', 'w', [
      `w:workersInvocationsAdaptive(limit:10000,filter:{datetime_geq:"${T.T7}"}){sum{requests errors}dimensions{datetimeHour scriptName}}`,
      `w:workersInvocationsAdaptive(limit:10000,filter:{datetime_geq:"${T.T0}"}){sum{requests errors}dimensions{datetimeHour scriptName}}`,
    ]],
    ['CPU', 'c', [`c:workersInvocationsAdaptive(limit:1000,filter:{datetime_geq:"${T.T0}"}){quantiles{cpuTimeP50 cpuTimeP99}dimensions{scriptName}}`]],
    ['Pages', 'p', [
      `p:pagesFunctionsInvocationsAdaptiveGroups(limit:10000,filter:{date_geq:"${T.D7}"}){sum{requests}dimensions{date}}`,
      `p:pagesFunctionsInvocationsAdaptiveGroups(limit:10000,filter:{datetime_geq:"${T.T7}"}){sum{requests}dimensions{date}}`,
    ]],
    ['KV', 'k', [`k:kvOperationsAdaptiveGroups(limit:10000,filter:{date_geq:"${T.D7}"}){sum{requests}dimensions{date actionType}}`]],
    ['KV存储', 's', [`s:kvStorageAdaptiveGroups(limit:10000,filter:{date_geq:"${T.D1}"}){max{byteCount keyCount}dimensions{date namespaceId}}`]],
    ['D1', 'd', [`d:d1AnalyticsAdaptiveGroups(limit:10000,filter:{date_geq:"${T.D7}"}){sum{rowsRead rowsWritten}dimensions{date}}`]],
    ['D1存储', 'e', [`e:d1StorageAdaptiveGroups(limit:10000,filter:{date_geq:"${T.D1}"}){max{databaseSizeBytes}dimensions{date databaseId}}`]],
    ['DO', 'o', [
      `o:durableObjectsInvocationsAdaptiveGroups(limit:10000,filter:{date_geq:"${T.D7}"}){sum{requests}dimensions{date}}`,
      `o:durableObjectsInvocationsAdaptiveGroups(limit:10000,filter:{datetime_geq:"${T.T7}"}){sum{requests}dimensions{date}}`,
    ]],
    ['R2', 'r', [`r:r2OperationsAdaptiveGroups(limit:10000,filter:{datetime_geq:"${T.TM}"}){sum{requests}dimensions{actionType}}`]],
    ['R2存储', 't', [
      `t:r2StorageAdaptiveGroups(limit:10000,filter:{datetime_geq:"${T.T2}"}){max{payloadSize metadataSize}dimensions{datetime bucketName}}`,
      `t:r2StorageAdaptiveGroups(limit:10000,filter:{date_geq:"${T.D1}"}){max{payloadSize metadataSize}dimensions{date bucketName}}`,
    ]],
  ];
  // 每个数据集选一种还没失败过的写法
  const pick = ds => ds[2].findIndex((_, i) => !BAD.has(id + '/' + ds[1] + i));
  const R = {};
  let rateErr = null;

  // 先合成一次查询（Cloudflare 对同时发很多查询会限流）
  let use = DS.filter(ds => pick(ds) >= 0);
  let lastErr = null;
  // 报错里点了名的数据集换下一种写法再合并查，最多 4 次
  for (let n = 0; n < 4 && use.length; n++) {
    try {
      const got = await gqlRetry(token, id, use.map(ds => ds[2][pick(ds)]).join(' '));
      for (const ds of use) R[ds[1]] = got;
      lastErr = null;
      break;
    } catch (e) {
      lastErr = e;
      if (isRate(e)) break;
      let named = use.filter(ds => (e.aliases || []).includes(ds[1]));
      if (!named.length) named = use.filter(ds => e.message.includes(ds[2][pick(ds)].split('(')[0].split(':')[1]));
      if (!named.length) break;
      for (const ds of named) BAD.add(id + '/' + ds[1] + pick(ds));
      use = DS.filter(ds => pick(ds) >= 0);
    }
  }
  if (lastErr) {
    const e = lastErr;
    if (isRate(e)) rateErr = e;
    else {
      // 有写法不支持：一个一个查，查出是哪个，记下来
      for (const ds of use) {
        for (let i = pick(ds); i >= 0 && i < ds[2].length; i++) {
          if (BAD.has(id + '/' + ds[1] + i)) continue;
          try { R[ds[1]] = await gqlRetry(token, id, ds[2][i]); break; } catch (e2) {
            if (isRate(e2)) { rateErr = e2; break; }
            if (/unknown|cannot query|does not exist|not found|undefined field|unknown argument/i.test(e2.message)) BAD.add(id + '/' + ds[1] + i);
            if (i === ds[2].length - 1) warn.push(ds[0] + '：' + e2.message);
          }
        }
        if (rateErr) break;
        await sleep(250);
      }
    }
  }
  if (rateErr && !R.w) {
    return { name: a.name, ok: false, err: '', rate: true, rateErr, items: [] };
  }
  if (rateErr) warn.push('有几项被限流没读到，过几分钟再刷新');
  const W = R.w, CPU = R.c, PG = R.p, KV = R.k, KVS = R.s, D1 = R.d, D1S = R.e, DO = R.o, R2 = R.r, R2S = R.t;
  if (!W && !warn.some(x => x.startsWith('Worker：'))) warn.push('Worker：没读到');

  if (!W) {
    const m = warn.find(x => x.startsWith('Worker：')) || '';
    let err = '读不到 Worker 用量：' + m.replace('Worker：', '');
    if (/auth|permission|权限|not authorized|access/i.test(m)) err = 'Token 没有「账户分析（Account Analytics）- 读取」权限，或账号 ID 不对';
    return { name: a.name, ok: false, err, items: [] };
  }

  const days = [];
  for (let i = 0; i < 7; i++) days.push(ymd(T.t7 + i * 864e5));
  const dayIdx = Object.fromEntries(days.map((x, i) => [x, i]));
  const wDay = new Array(7).fill(0), pDay = new Array(7).fill(0), hours = new Array(24).fill(0);
  const scripts = {};
  let errToday = 0;
  for (const r of W.w || []) {
    const h = r.dimensions.datetimeHour, n = r.sum.requests || 0;
    const di = dayIdx[h.slice(0, 10)];
    if (di === undefined) continue;
    wDay[di] += n;
    if (di === 6) {
      hours[+h.slice(11, 13)] += n;
      const s = scripts[r.dimensions.scriptName] || (scripts[r.dimensions.scriptName] = { name: r.dimensions.scriptName, req: 0, err: 0 });
      s.req += n; s.err += r.sum.errors || 0;
      errToday += r.sum.errors || 0;
    }
  }
  for (const r of (CPU && CPU.c) || []) {
    const s = scripts[r.dimensions.scriptName];
    if (s) { s.cpu50 = r.quantiles.cpuTimeP50 / 1000; s.cpu99 = r.quantiles.cpuTimeP99 / 1000; }
  }
  for (const r of (PG && PG.p) || []) { const di = dayIdx[r.dimensions.date]; if (di !== undefined) pDay[di] += r.sum.requests || 0; }

  const kv = { read: new Array(7).fill(0), write: new Array(7).fill(0), delete: new Array(7).fill(0), list: new Array(7).fill(0) };
  for (const r of (KV && KV.k) || []) {
    const di = dayIdx[r.dimensions.date], t = r.dimensions.actionType;
    if (di !== undefined && kv[t]) kv[t][di] += r.sum.requests || 0;
  }
  const latest = (rows, keyName, valFn) => {
    const m = {};
    for (const r of rows || []) {
      const k = r.dimensions[keyName], dt = r.dimensions.date || r.dimensions.datetime || '';
      if (!m[k] || dt > m[k].dt) m[k] = { dt, v: valFn(r) };
    }
    return Object.values(m).reduce((s, x) => s + x.v, 0);
  };
  const kvBytes = latest(KVS && KVS.s, 'namespaceId', r => r.max.byteCount || 0);
  const d1r = new Array(7).fill(0), d1w = new Array(7).fill(0);
  for (const r of (D1 && D1.d) || []) { const di = dayIdx[r.dimensions.date]; if (di !== undefined) { d1r[di] += r.sum.rowsRead || 0; d1w[di] += r.sum.rowsWritten || 0; } }
  const d1Bytes = latest(D1S && D1S.e, 'databaseId', r => r.max.databaseSizeBytes || 0);
  const doDay = new Array(7).fill(0);
  for (const r of (DO && DO.o) || []) { const di = dayIdx[r.dimensions.date]; if (di !== undefined) doDay[di] += r.sum.requests || 0; }
  let r2a = 0, r2b = 0;
  for (const r of (R2 && R2.r) || []) {
    if (R2A.has(r.dimensions.actionType)) r2a += r.sum.requests || 0;
    else if (R2B.has(r.dimensions.actionType)) r2b += r.sum.requests || 0;
  }
  const r2Bytes = latest(R2S && R2S.t, 'bucketName', r => (r.max.payloadSize || 0) + (r.max.metadataSize || 0));

  // ---- 预计今天会用到多少 ----
  const el = (T.now - T.t0) / 864e5;               // 今天过去的比例
  const hourNow = Math.floor((T.now - T.t0) / 36e5);
  const dayProj = (used, series) => {
    const yest = series ? series[5] : 0;
    if (el < 1 / 12) return Math.max(used, yest);        // 刚清零 2 小时内：参考昨天
    return Math.max(used, used / el);
  };
  const wUsed = wDay[6] + pDay[6];
  // Worker 请求按最近 3 小时的速度推算剩下的时间
  let wProj;
  {
    const from = Math.max(0, hourNow - 2);
    let s = 0;
    for (let h = from; h <= hourNow; h++) s += hours[h] || 0;
    const span = (hourNow - from) + ((T.now - T.t0) % 36e5) / 36e5;
    const rate = span > 0.25 ? s / span : 0;
    const left = 24 - (T.now - T.t0) / 36e5;
    wProj = el < 1 / 12 ? Math.max(wUsed, wDay[5] + pDay[5]) : Math.max(wUsed, (wUsed / el) * 0.5 + (wUsed + rate * left) * 0.5);
  }
  const mEl = (T.now - T.tm) / (T.tmNext - T.tm);

  const items = [];
  const add = (id, label, used, limit, proj, period, unit, always) => {
    if (!always && !used && !proj) return;
    const pct = used / limit, ppct = proj / limit;
    const level = used >= limit ? 'over' : ppct >= 1 ? 'risk' : (ppct >= 0.7 || pct >= 0.5) ? 'warn' : 'ok';
    items.push({ id, label, used: Math.round(used), limit, proj: Math.round(proj), pct: +pct.toFixed(4), ppct: +ppct.toFixed(4), level, period, unit: unit || '' });
  };
  add('wreq', 'Worker 请求', wUsed, LIM.wreq, wProj, 'day', '', true);
  add('kvr', 'KV 读', kv.read[6], LIM.kvr, dayProj(kv.read[6], kv.read), 'day', '', true);
  add('kvw', 'KV 写', kv.write[6], LIM.kvw, dayProj(kv.write[6], kv.write), 'day', '', true);
  if (kv.delete.some(Boolean)) add('kvd', 'KV 删', kv.delete[6], LIM.kvd, dayProj(kv.delete[6], kv.delete), 'day', '', true);
  if (kv.list.some(Boolean)) add('kvl', 'KV 列表', kv.list[6], LIM.kvl, dayProj(kv.list[6], kv.list), 'day', '', true);
  add('kvs', 'KV 存储', kvBytes, LIM.kvs, kvBytes, 'total', 'B');
  if (d1r.some(Boolean) || d1w.some(Boolean)) {
    add('d1r', 'D1 读行', d1r[6], LIM.d1r, dayProj(d1r[6], d1r), 'day', '', true);
    add('d1w', 'D1 写行', d1w[6], LIM.d1w, dayProj(d1w[6], d1w), 'day', '', true);
  }
  add('d1s', 'D1 存储', d1Bytes, LIM.d1s, d1Bytes, 'total', 'B');
  if (doDay.some(Boolean)) add('dor', 'DO 请求', doDay[6], LIM.dor, dayProj(doDay[6], doDay), 'day', '', true);
  add('r2a', 'R2 A类操作', r2a, LIM.r2a, mEl > 0.05 ? r2a / mEl : r2a, 'month');
  add('r2b', 'R2 B类操作', r2b, LIM.r2b, mEl > 0.05 ? r2b / mEl : r2b, 'month');
  add('r2s', 'R2 存储', r2Bytes, LIM.r2s, r2Bytes, 'total', 'B');

  return {
    name: a.name || '账号', ok: true, items,
    days: days.map((dd, i) => ({ d: dd, w: wDay[i] + pDay[i], kvr: kv.read[i], kvw: kv.write[i] })),
    hours: hours.slice(0, hourNow + 1),
    scripts: Object.values(scripts).sort((x, y) => y.req - x.req).slice(0, 30),
    errToday,
    warn: warn.filter(x => !/^(Pages|DO|R2|D1|R2存储|D1存储)：.*(unknown|does not exist|not found|Cannot query)/i.test(x)),
  };
}

// 小组件用的精简版
function lean(d) {
  return {
    v: d.v, at: d.at, reset: d.reset, worst: d.worst,
    accounts: d.accounts.map(a => ({
      name: a.name, ok: a.ok, err: a.err,
      items: (a.items || []).map(({ id, label, used, limit, proj, pct, ppct, level, period, unit }) => ({ id, label, used, limit, proj, pct, ppct, level, period, unit })),
      days: (a.days || []).map(x => x.w),
    })),
  };
}

// ---------- 网页 ----------
const PAGE = `<!doctype html><html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="apple-mobile-web-app-capable" content="yes"><meta name="apple-mobile-web-app-title" content="CF用量">
<meta name="theme-color" content="#0f1115"><title>Cloudflare 用量</title>
<style>
:root{--bg:#0f1115;--card:#181b22;--line:#262a33;--fg:#e9ecf1;--dim:#8b93a1;--ok:#34c77b;--warn:#f5b941;--risk:#ff8a3d;--over:#ff5b5b;--acc:#f6821f}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--fg);font:15px/1.5 -apple-system,BlinkMacSystemFont,"PingFang SC",sans-serif;padding:calc(env(safe-area-inset-top) + 14px) 14px calc(env(safe-area-inset-bottom) + 30px)}
.wrap{max-width:640px;margin:0 auto}
h1{font-size:22px;margin:0 0 2px;display:flex;align-items:center;gap:8px}h1 i{width:10px;height:10px;border-radius:50%;background:var(--acc);display:inline-block}
.sub{color:var(--dim);font-size:13px}
.top{display:flex;justify-content:space-between;align-items:flex-start;gap:10px;margin-bottom:12px}
button{background:#232833;color:var(--fg);border:1px solid var(--line);border-radius:10px;padding:7px 12px;font-size:14px}
button:active{opacity:.7}
.banner{border-radius:14px;padding:12px 14px;margin-bottom:12px;font-weight:600}
.banner small{display:block;font-weight:400;color:var(--dim);margin-top:2px}
.b-ok{background:rgba(52,199,123,.13);color:var(--ok)}.b-warn{background:rgba(245,185,65,.14);color:var(--warn)}.b-risk{background:rgba(255,138,61,.15);color:var(--risk)}.b-over{background:rgba(255,91,91,.15);color:var(--over)}
.card{background:var(--card);border:1px solid var(--line);border-radius:16px;padding:14px;margin-bottom:12px}
.card h2{font-size:17px;margin:0 0 10px;display:flex;justify-content:space-between;align-items:center}
.row{margin:10px 0 12px}.row .l{display:flex;justify-content:space-between;align-items:baseline;gap:8px;font-size:14px}
.row .n{font-variant-numeric:tabular-nums}.row .n b{font-size:15px}
.bar{position:relative;height:8px;border-radius:5px;background:#262b35;margin:6px 0 3px;overflow:hidden}
.bar .p{position:absolute;left:0;top:0;bottom:0;border-radius:5px;opacity:.28}.bar .u{position:absolute;left:0;top:0;bottom:0;border-radius:5px}
.row .h{font-size:12px;color:var(--dim);display:flex;justify-content:space-between}
.chip{font-size:12px;padding:1px 8px;border-radius:20px;font-weight:600}
.c-ok{color:var(--ok);background:rgba(52,199,123,.13)}.c-warn{color:var(--warn);background:rgba(245,185,65,.14)}.c-risk{color:var(--risk);background:rgba(255,138,61,.15)}.c-over{color:var(--over);background:rgba(255,91,91,.15)}
.chart{display:flex;align-items:flex-end;gap:4px;height:90px;position:relative;margin:8px 0 2px}
.chart .c{flex:1;background:#3a6df0;border-radius:4px 4px 0 0;min-height:2px;position:relative}
.chart .c.today{background:var(--acc)}
.chart .lim{position:absolute;left:0;right:0;border-top:1px dashed var(--over);opacity:.7}
.axis{display:flex;gap:4px;font-size:11px;color:var(--dim)}.axis span{flex:1;text-align:center}
.tbl{width:100%;border-collapse:collapse;font-size:13px}.tbl td,.tbl th{padding:5px 2px;border-bottom:1px solid var(--line);text-align:right;font-variant-numeric:tabular-nums}
.tbl th{color:var(--dim);font-weight:400}.tbl td:first-child,.tbl th:first-child{text-align:left;word-break:break-all}
.sec{font-size:13px;color:var(--dim);margin:14px 0 4px}
.err{color:var(--over)}.note{font-size:12px;color:var(--dim);margin-top:14px;line-height:1.7}
.login{max-width:360px;margin:60px auto;text-align:center}.login input{width:100%;padding:12px;border-radius:12px;border:1px solid var(--line);background:var(--card);color:var(--fg);font-size:16px;margin:14px 0}
.tip{position:fixed;left:50%;bottom:40px;transform:translateX(-50%);background:#2b3140;padding:8px 16px;border-radius:20px;font-size:14px;display:none}
</style></head><body><div class="wrap" id="app"></div><div class="tip" id="tip"></div>
<script>
const $=s=>document.querySelector(s);
let KEY=localStorage.getItem('cfyl_k')||new URLSearchParams(location.search).get('k')||'';
if(KEY)localStorage.setItem('cfyl_k',KEY);
if(location.search)history.replaceState(null,'',location.pathname);
const LV={ok:'安全',warn:'注意',risk:'可能会超',over:'已超'};
const COL={ok:'var(--ok)',warn:'var(--warn)',risk:'var(--risk)',over:'var(--over)'};
function fmt(n,unit){if(unit==='B'){const u=['B','KB','MB','GB'];let i=0;while(n>=1000&&i<3){n/=1000;i++}return (i?n.toFixed(n<10?2:1):n)+' '+u[i]}
 if(n>=1e8)return (n/1e8).toFixed(2).replace(/\\.?0+$/,'')+'亿';if(n>=1e4)return (n/1e4).toFixed(n>=1e5?1:2).replace(/\\.?0+$/,'')+'万';return String(Math.round(n))}
function pct(x){x*=100;return (x<1&&x>0?x.toFixed(2):x<10?x.toFixed(1):Math.round(x))+'%'}
function bj(iso){const d=new Date(iso);return d.toLocaleTimeString('zh-CN',{hour:'2-digit',minute:'2-digit',hour12:false,timeZone:'Asia/Shanghai'})}
function esc(s){return String(s==null?'':s).replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]))}
function tip(t){const e=$('#tip');e.textContent=t;e.style.display='block';clearTimeout(tip.t);tip.t=setTimeout(()=>e.style.display='none',1800)}
function login(msg){$('#app').innerHTML='<div class="login"><h1 style="justify-content:center"><i></i>Cloudflare 用量</h1>'+(msg?'<p class="err">'+esc(msg)+'</p>':'<p class="sub">输入你在 Worker 里设的访问密码 KEY</p>')+'<input id="k" type="password" placeholder="访问密码" autocomplete="current-password"><button id="go" style="width:100%;padding:12px">进入</button></div>';
 $('#go').onclick=()=>{KEY=$('#k').value.trim();localStorage.setItem('cfyl_k',KEY);load()};$('#k').onkeydown=e=>{if(e.key==='Enter')$('#go').click()}}
async function load(fresh){
 if(!KEY)return login();
 if(!fresh&&!$('#app').innerHTML)$('#app').innerHTML='<p class="sub">正在读 Cloudflare 用量…</p>';
 let d;try{const r=await fetch('/api/usage?k='+encodeURIComponent(KEY)+(fresh?'&fresh=1':''));d=await r.json();if(r.status===401){localStorage.removeItem('cfyl_k');KEY='';return login(d.error)}if(d.error)throw new Error(d.error)}
 catch(e){$('#app').innerHTML='<p class="err">'+esc(e.message)+'</p><button onclick="load(1)">重试</button>';return}
 render(d)}
function render(d){
 const reset=new Date(d.reset),left=Math.max(0,reset-Date.now()),lh=Math.floor(left/36e5),lm=Math.floor(left%36e5/6e4);
 let h='<div class="top"><div><h1><i></i>Cloudflare 用量</h1><div class="sub">'+bj(d.at)+' 更新 · 免费额度每天北京时间 8 点清零（还有 '+lh+' 小时 '+lm+' 分）</div></div><button onclick="load(1)">刷新</button></div>';
 const w=d.worst;
 if(w){const t=w.level==='ok'?'都在免费额度内，放心用':w.level==='warn'?(w.account+' 的 '+w.label+'用得有点多，注意一下'):w.level==='risk'?(w.account+' 的 '+w.label+'照现在的速度今天会超'):(w.account+' 的 '+w.label+'已经超了');
  h+='<div class="banner b-'+w.level+'">'+esc(t)+'<small>用得最多的是 '+esc(w.account)+' · '+esc(w.label)+'：已用 '+pct(w.pct)+'，预计 '+pct(w.ppct)+'</small></div>'}
 for(const a of d.accounts){
  h+='<div class="card"><h2><span>'+esc(a.name)+'</span>'+(a.ok&&a.errToday?'<span class="chip c-warn">今天出错 '+fmt(a.errToday)+' 次</span>':'')+'</h2>';
  if(!a.ok){h+='<p class="err">'+esc(a.err)+'</p></div>';continue}
  if(a.stale)h+='<p class="note" style="margin-top:0">'+esc((a.warn||[]).join('；'))+'</p>';
  for(const it of a.items){
   const per=it.period==='day'?'今天':it.period==='month'?'本月':'总共';
   const hint=it.period==='total'?'存储上限 '+fmt(it.limit,it.unit):('预计'+(it.period==='day'?'今天':'本月')+' '+fmt(it.proj,it.unit)+'（'+pct(it.ppct)+'）');
   h+='<div class="row"><div class="l"><span>'+esc(it.label)+' <span class="chip c-'+it.level+'">'+LV[it.level]+'</span></span><span class="n">'+per+' <b>'+fmt(it.used,it.unit)+'</b> / '+fmt(it.limit,it.unit)+'</span></div>'+
   '<div class="bar"><div class="p" style="width:'+Math.min(100,it.ppct*100)+'%;background:'+COL[it.level]+'"></div><div class="u" style="width:'+Math.min(100,Math.max(it.pct*100,it.used?1:0))+'%;background:'+COL[it.level]+'"></div></div>'+
   '<div class="h"><span>已用 '+pct(it.pct)+'</span><span>'+hint+'</span></div></div>'}
  // 7 天
  const mx=Math.max(100000,...a.days.map(x=>x.w));
  h+='<div class="sec">最近 7 天 Worker 请求（红虚线 = 每天 10 万）</div><div class="chart"><div class="lim" style="bottom:'+(100000/mx*100)+'%"></div>'+a.days.map((x,i)=>'<div class="c'+(i===6?' today':'')+'" style="height:'+Math.max(2,x.w/mx*100)+'%" title="'+x.w+'"></div>').join('')+'</div>';
  h+='<div class="axis">'+a.days.map((x,i)=>'<span>'+(i===6?'今天':x.d.slice(5).replace('-','/'))+'<br>'+fmt(x.w)+'</span>').join('')+'</div>';
  // 今天每小时
  if(a.hours&&a.hours.length){const hm=Math.max(1,...a.hours);
   h+='<div class="sec">今天每小时请求（从北京时间 8 点算起）</div><div class="chart" style="height:60px">'+Array.from({length:24},(_,i)=>'<div class="c'+(i===a.hours.length-1?' today':'')+'" style="height:'+(i<a.hours.length?Math.max(2,a.hours[i]/hm*100):0)+'%;opacity:'+(i<a.hours.length?1:.15)+'"></div>').join('')+'</div>'+
   '<div class="axis"><span style="text-align:left">8点</span><span>14点</span><span>20点</span><span>2点</span><span style="text-align:right">8点</span></div>'}
  if(a.scripts&&a.scripts.length){h+='<div class="sec">今天各个 Worker</div><table class="tbl"><tr><th>名字</th><th>请求</th><th>出错</th><th>CPU 中位/慢</th></tr>'+
   a.scripts.map(s=>'<tr><td>'+esc(s.name)+'</td><td>'+fmt(s.req)+'</td><td>'+(s.err?'<span class="err">'+fmt(s.err)+'</span>':'0')+'</td><td'+(s.cpu99>10?' class="err"':'')+'>'+(s.cpu50!=null?s.cpu50.toFixed(1)+' / '+s.cpu99.toFixed(1)+' ms':'-')+'</td></tr>').join('')+'</table>'}
  if(!a.stale&&a.warn&&a.warn.length)h+='<p class="note">'+esc(a.warn.join('；'))+'</p>';
  h+='</div>'}
 h+='<div class="card"><h2>放到「阿波」小组件</h2><p class="sub" style="margin:0 0 10px">点下面按钮复制小组件地址，再到「阿波」→ 设置 → Cloudflare 用量里粘贴，或者长按小组件 → 编辑小组件里粘贴。</p><button onclick="copyW()">复制小组件地址</button></div>';
 h+='<p class="note">数字来自 Cloudflare 的分析接口，一般晚几分钟，部分是抽样估算，和后台显示可能差一点。「预计」是按最近几小时的速度推算到北京时间明早 8 点。CPU「慢」= 最慢的 1% 请求用的时间，免费版每次限 10 毫秒左右，超过太多会报错。'+(d.kv?'后台每 15 分钟自动查一次。':'')+' · v'+d.v+'</p>';
 $('#app').innerHTML=h}
function copyW(){const u=location.origin+'/api/usage?w=1&k='+encodeURIComponent(KEY);navigator.clipboard.writeText(u).then(()=>tip('已复制'),()=>prompt('复制这个地址',u))}
load();setInterval(()=>{if(!document.hidden)load()},300000);
document.addEventListener('visibilitychange',()=>{if(!document.hidden&&KEY)load()});
</script></body></html>`;
