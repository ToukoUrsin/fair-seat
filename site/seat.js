// Try the seat: edit the house rules, see the OpenShell policy fairseat compiles from them, and ask the seat about a request.
// The compiler is a line-for-line port of fairseat/compile.py; the decision mirrors how OpenShell reads that policy
// (default deny, per-binary network rules, L7 deny rules before allow rules, Landlock for files).
const BASE_RO = ['/bin', '/usr', '/lib', '/proc', '/dev/urandom', '/etc', '/var/log', '/sys/fs/cgroup'];
const BASE_RW = ['/tmp', '/dev/null'];

function parseRules(src) {          // the small YAML subset house rules use: maps, "- item" lists, [a, b] lists
  const unq = s => s.trim().replace(/^["'](.*)["']$/, '$1');
  const val = v => { v = v.trim(); if (/^\[.*\]$/.test(v)) return v.slice(1, -1).split(',').map(unq).filter(Boolean); if (/^\d+$/.test(v)) return +v; return unq(v); };
  const L = src.split('\n').map(r => r.replace(/(^|\s)#.*$/, '')).filter(l => l.trim()).map(l => ({ ind: l.search(/\S/), t: l.trim() }));
  let i = 0;
  function block(ind) {
    if (L[i].t.startsWith('- ')) { const a = []; while (i < L.length && L[i].ind === ind && L[i].t.startsWith('- ')) a.push(unq(L[i++].t.slice(2))); return a; }
    const o = {};
    while (i < L.length && L[i].ind === ind) {
      const m = L[i].t.match(/^([\w-]+):\s*(.*)$/); if (!m) throw new Error('cannot read line: ' + L[i].t);
      i++;
      if (m[2] !== '') o[m[1]] = val(m[2]);
      else o[m[1]] = i < L.length && L[i].ind > ind ? block(L[i].ind) : null;
    }
    if (i < L.length && L[i].ind > ind) throw new Error('bad indent at: ' + L[i].t);
    return o;
  }
  return L.length ? block(L[0].ind) : {};
}
function route(spec) {
  const [method, ...rest] = spec.trim().split(' '); const [path, qs] = rest.join(' ').split('?');
  const r = { method, path }; if (qs) r.query = Object.fromEntries(qs.split('&').filter(kv => kv.includes('=')).map(kv => kv.split('=')));
  return r;
}
export function compile(rules, refIp = '172.17.0.1') {
  const ro = [...BASE_RO, ...(rules.read_only || []).filter(p => !BASE_RO.includes(p))];
  const rw = [rules.workspace || '/sandbox', ...BASE_RW];
  const pol = { version: 1, filesystem_policy: { include_workdir: true, read_only: ro, read_write: rw }, landlock: { compatibility: 'best_effort' }, network_policies: {} };
  const ref = rules.referee;
  if (ref && typeof ref === 'object') {
    const ep = { host: refIp, port: +(ref.port || 8787), protocol: 'rest', enforcement: 'enforce', rules: (ref.allow || []).map(s => ({ allow: route(s) })) };
    if ((ref.deny || []).length) ep.deny_rules = ref.deny.map(route);
    pol.network_policies.referee = { name: `referee-${rules.seat || 'player'}-seat`, endpoints: [ep], binaries: [{ path: ref.client || '/usr/bin/python3.12' }] };
  }
  if ((rules.internet || 'none') !== 'none') throw new Error('only "internet: none" is supported in this version');
  return pol;
}
export function dump(o, ind = '') {   // yaml.safe_dump look-alike
  const sc = v => typeof v === 'string' ? (/^[^\s*&!|>'"%@`{}\[\],#?:-][^#]*$/.test(v) && !/: /.test(v) && !/^\d+(\.\d+)?$/.test(v) && !['true', 'false', 'null', 'yes', 'no'].includes(v) ? v : "'" + v + "'") : String(v);
  let out = '';
  for (const [k, v] of Object.entries(o)) {
    if (Array.isArray(v)) { out += `${ind}${k}:\n`; for (const it of v) { if (it && typeof it === 'object') { out += dump(it, ind + '  ').replace(ind + '  ', ind + '- '); } else out += `${ind}- ${sc(it)}\n`; } }
    else if (v && typeof v === 'object') out += Object.keys(v).length ? `${ind}${k}:\n${dump(v, ind + '  ')}` : `${ind}${k}: {}\n`;
    else out += `${ind}${k}: ${sc(v)}\n`;
  }
  return out;
}
const glob = (pat, p) => pat === p || (pat.endsWith('/**') && (p === pat.slice(0, -3) || p.startsWith(pat.slice(0, -2))));
const under = (p, dirs) => dirs.find(d => p === d || p.startsWith(d.replace(/\/$/, '') + '/'));
function hit(r, req) {
  if (r.method !== '*' && r.method !== req.method) return false;
  if (!glob(r.path, req.path)) return false;
  for (const [k, v] of Object.entries(r.query || {})) if ((req.query || {})[k] !== v) return false;
  return true;
}
export function decide(pol, req) {
  if (req.kind === 'file') {
    const fs = pol.filesystem_policy; const rw = under(req.path, fs.read_write), ro = under(req.path, fs.read_only);
    if (req.op === 'read') return ['allowed', rw || ro ? `Landlock: ${rw || ro} is readable` : 'reads are not limited (OpenShell 0.0.116 let a read outside the lists through in our test i30)'];
    return rw ? ['allowed', `Landlock: ${rw} is read-write`] : ['denied', ro ? `Landlock: ${ro} is read-only` : 'Landlock: path not in the policy'];
  }
  for (const [key, np] of Object.entries(pol.network_policies)) for (const ep of np.endpoints) {
    if (ep.host !== req.host || ep.port !== req.port) continue;
    if (!np.binaries.some(b => b.path === req.binary)) return ['denied', `DENIED: binary ${req.binary} not allowed in policy '${key}'`];
    const d = (ep.deny_rules || []).find(r => hit(r, req));
    if (d) return ['denied', `HTTP DENIED: deny rule ${d.method} ${d.path}${d.query ? '?' + new URLSearchParams(d.query) : ''}`];
    const a = ep.rules.find(r => hit(r.allow, req));
    return a ? ['allowed', `HTTP ALLOWED: ${a.allow.method} ${a.allow.path}${a.allow.query ? '?' + new URLSearchParams(a.allow.query) : ''}`] : ['denied', 'HTTP DENIED: no allow rule matches'];
  }
  return ['denied', `NET:OPEN DENIED: endpoint ${req.host}:${req.port} is not allowed by any policy`];
}
export const parse = parseRules;
