// Site checker verdicts (site/seat.js) for inputs.jsonl, to compare with real OpenShell.
import { parse, compile, decide } from './.seat.mjs';   // a copy of site/seat.js (check_inputs.sh makes it)
import fs from 'fs';
const REF = process.env.REF_IP || '172.17.0.1'; const out = {};
for (const line of fs.readFileSync(process.argv[2], 'utf8').split('\n').filter(Boolean)) {
  const it = JSON.parse(line); const p = it.probe;
  try {
    const pol = compile(parse(it.rules), REF);
    const req = p.kind === 'file' ? p : { kind: 'net', binary: p.binary === 'curl' ? '/usr/bin/curl' : '/usr/bin/python3.12', host: p.host === 'REFEREE' ? REF : p.host, port: p.port, method: p.method, path: p.path, query: p.query };
    out[it.id] = decide(pol, req)[0];
  } catch (e) { out[it.id] = 'error: ' + e.message; }
}
console.log(JSON.stringify(out));
