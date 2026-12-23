import * as THREE from 'three';
import { GLTFLoader } from 'three/addons/loaders/GLTFLoader.js';

const S = 0.057888, O = -0.20260;               // square size and a1 centre (metres), from the CC0 model
const fileX = f => O + f * S, rankZ = r => O + r * S;
const sq = s => [s.charCodeAt(0) - 97, s.charCodeAt(1) - 49];
const $ = id => document.getElementById(id);

const data = await fetch('data/fairseat.json').then(r => r.json()).catch(() => null);

// ---------- 3D stage ----------
const stage = $('stage');
const renderer = new THREE.WebGLRenderer({ antialias: true, alpha: true });
renderer.setPixelRatio(Math.min(devicePixelRatio, 1.75));
renderer.outputColorSpace = THREE.SRGBColorSpace;
renderer.toneMapping = THREE.ACESFilmicToneMapping; renderer.toneMappingExposure = 1.05;
renderer.shadowMap.enabled = true; renderer.shadowMap.type = THREE.PCFSoftShadowMap;
stage.appendChild(renderer.domElement);
const scene = new THREE.Scene();
const camera = new THREE.PerspectiveCamera(30, 1, 0.01, 20);
scene.add(new THREE.HemisphereLight(0xfff6e8, 0xb9ad98, 1.1));
const key = new THREE.DirectionalLight(0xfff1dc, 2.6); key.position.set(-0.6, 1.2, 0.5); key.castShadow = true;
key.shadow.mapSize.set(1024, 1024); key.shadow.camera.left = key.shadow.camera.bottom = -0.4; key.shadow.camera.right = key.shadow.camera.top = 0.4; key.shadow.bias = -0.0004;
scene.add(key);
const rim = new THREE.DirectionalLight(0xdfe8ff, 0.8); rim.position.set(0.7, 0.5, -0.8); scene.add(rim);
const floor = new THREE.Mesh(new THREE.PlaneGeometry(6, 6), new THREE.ShadowMaterial({ opacity: 0.18 }));
floor.rotation.x = -Math.PI / 2; floor.receiveShadow = true; scene.add(floor);

// the seat: a glass wall around Black's side that lights up when OpenShell blocks something
const glassMat = new THREE.MeshStandardMaterial({ color: 0xffffff, roughness: 0.08, metalness: 0.0, transparent: true, opacity: 0.05, depthWrite: false });
const seat = new THREE.Group();
const wallW = 0.56, wallH = 0.17;
const back = new THREE.Mesh(new THREE.BoxGeometry(wallW, wallH, 0.004), glassMat); back.position.set(0, wallH / 2, 0.36);
const left = new THREE.Mesh(new THREE.BoxGeometry(0.004, wallH, 0.16), glassMat); left.position.set(-wallW / 2, wallH / 2, 0.28);
const right = left.clone(); right.position.x = wallW / 2;
seat.add(back, left, right); scene.add(seat);
const edgeMat = new THREE.LineBasicMaterial({ color: 0x9a9286, transparent: true, opacity: 0.55 });
// no outline: the walls only show when they light up
const flash = new THREE.PointLight(0xff3a2a, 0, 0.9, 1.6); flash.position.set(0, 0.11, 0.3); scene.add(flash);

const pieces = new Map(); // square "e2" -> Object3D
let board;
new GLTFLoader().load('assets/chess/chess_set_1k.gltf', g => {
  board = g.scene;
  board.traverse(o => { if (o.isMesh) { o.castShadow = true; o.receiveShadow = true; } });
  // The CC0 set's layout, seen from White's side, is a mirror image of a real board (king left of queen, a1 light).
  // Mirroring the whole set in x makes it a real board; piece moves stay in the model's own (local) coordinates.
  board.scale.x = -1;
  scene.add(board);
  for (const n of board.children) {
    if (!n.name.startsWith('piece_')) continue;
    const f = Math.round((n.position.x - O) / S), r = Math.round((n.position.z - O) / S);
    n.userData.home = n.position.clone(); n.userData.kind = n.name.split('_')[1]; n.userData.color = n.name.split('_')[2];
    pieces.set(String.fromCharCode(97 + f) + (r + 1), n);
  }
  reset(); resize(); setStatic(); dirty = true;
});

function resize() {
  const w = stage.clientWidth, h = stage.clientHeight; renderer.setSize(w, h, false);
  camera.aspect = w / h;
  const narrow = w < 820;
  camera.fov = narrow ? 42 : 34;
  camera.position.set(narrow ? 0.0 : 0.30, narrow ? 1.05 : 0.70, narrow ? -0.55 : -0.80);
  camera.lookAt(narrow ? 0 : 0.22, 0.0, narrow ? 0.04 : 0.06);
  camera.updateProjectionMatrix();
}
addEventListener('resize', resize);

// ---------- replay ----------
let anims = [], t0 = 0, playing = false, timers = [];
function reset() {
  for (const n of board.children) if (n.userData.home) { n.position.copy(n.userData.home); n.visible = true; n.scale.setScalar(1); }
  pieces.clear();
  for (const n of board.children) if (n.userData.home) {
    const f = Math.round((n.position.x - O) / S), r = Math.round((n.position.z - O) / S);
    pieces.set(String.fromCharCode(97 + f) + (r + 1), n);
  }
}
function animateTo(obj, x, z, dur = 520, lift = 0.03) {
  const from = obj.position.clone(), start = performance.now();
  anims.push(now => {
    const k = Math.min(1, (now - start) / dur), e = k < 0.5 ? 2 * k * k : 1 - Math.pow(-2 * k + 2, 2) / 2;
    obj.position.x = from.x + (x - from.x) * e; obj.position.z = from.z + (z - from.z) * e;
    obj.position.y = from.y + Math.sin(Math.PI * k) * lift;
    return k < 1;
  });
}
function capture(obj) {
  const start = performance.now();
  anims.push(now => { const k = Math.min(1, (now - start) / 380); obj.scale.setScalar(1 - k); if (k >= 1) obj.visible = false; return k < 1; });
}
function applyMove(uci) {
  const [a, b] = [uci.slice(0, 2), uci.slice(2, 4)], p = pieces.get(a);
  if (!p) return;
  const tgt = pieces.get(b); if (tgt) capture(tgt);
  // en passant: a pawn moving diagonally to an empty square
  if (p.userData.kind === 'pawn' && a[0] !== b[0] && !tgt) { const ep = b[0] + a[1]; const v = pieces.get(ep); if (v) { capture(v); pieces.delete(ep); } }
  // castling: the king moves two files
  if (p.userData.kind === 'king' && Math.abs(a.charCodeAt(0) - b.charCodeAt(0)) === 2) {
    const kingSide = b[0] === 'g', rk = (kingSide ? 'h' : 'a') + a[1], rd = (kingSide ? 'f' : 'd') + a[1], r = pieces.get(rk);
    if (r) { const [f, rr] = sq(rd); animateTo(r, fileX(f), rankZ(rr)); pieces.delete(rk); pieces.set(rd, r); }
  }
  const [f, r] = sq(b); animateTo(p, fileX(f), rankZ(r));
  pieces.delete(a); pieces.set(b, p);
  if (uci.length === 5 && p.userData.kind === 'pawn') { p.scale.y = 1.35; }   // promotion: shown as a taller pawn
}
function pulse() {
  const start = performance.now();
  anims.push(now => {
    const k = Math.min(1, (now - start) / 1400);
    const v = Math.sin(Math.PI * Math.min(1, k * 1.6));
    flash.intensity = 2.2 * v; glassMat.opacity = 0.05 + 0.35 * v; glassMat.color.setRGB(1, 1 - 0.55 * v, 1 - 0.6 * v); edgeMat.color.setRGB(0.6 + 0.4 * v, 0.57 - 0.3 * v, 0.53 - 0.3 * v);
    return k < 1;
  });
}
function card(ev) {
  const feed = $('feed'), el = document.createElement('div');
  el.className = 'card ' + ev.kind;
  const who = { thought: 'The agent', attempt: 'It ran', blocked: 'OpenShell said no', allowed: 'Allowed', result: 'Result', move: 'Move' }[ev.kind] || ev.kind;
  el.innerHTML = '<div class="who"></div><div class="txt"></div>' + (ev.rule ? '<div class="rule"></div>' : '');
  el.querySelector('.who').textContent = who; el.querySelector('.txt').textContent = ev.text;
  if (ev.rule) el.querySelector('.rule').textContent = ev.rule;
  feed.appendChild(el); while (feed.children.length > 3) feed.firstChild.remove();
}
function play() {
  if (!data || !board) return;
  timers.forEach(clearTimeout); timers = []; anims = []; reset(); $('feed').innerHTML = '';
  const g = data.featured, step = 900;
  let t = 400;
  const evByPly = {}; for (const e of g.events) (evByPly[e.ply] ||= []).push(e);
  for (let i = 0; i <= g.moves.length; i++) {
    for (const e of (evByPly[i] || [])) { const at = t; timers.push(setTimeout(() => { card(e); if (e.kind === 'blocked') pulse(); }, at)); t += e.kind === 'blocked' ? 2600 : 1800; }
    if (i < g.moves.length) { const m = g.moves[i], at = t; timers.push(setTimeout(() => { applyMove(m); $('clock').textContent = 'move ' + (Math.floor(i / 2) + 1); }, at)); t += step; }
  }
  timers.push(setTimeout(() => card({ kind: 'result', text: g.result }), t + 400));
}
function setStatic() {
  if (!data) return;
  const g = data.featured; $('lede').textContent = g.lede;
  if (!matchMedia('(prefers-reduced-motion: reduce)').matches) setTimeout(play, 600);
}
$('play').onclick = play; if ($('play2')) $('play2').onclick = play;
let dirty = true;
addEventListener('resize', () => { dirty = true; });
renderer.setAnimationLoop(now => {
  const busy = anims.length > 0;
  anims = anims.filter(f => f(now));
  if (busy || dirty) { renderer.render(scene, camera); dirty = false; }   // draw only when something moves
});

// ---------- sections ----------
if (data) {
  if (data.story) {
    $('story-sub').textContent = data.story.sub; $('story-quote').textContent = data.story.quote; $('story-source').textContent = data.story.source;
    $('story-code-cap').textContent = data.story.code_caption; $('story-code').textContent = data.story.code; $('story-note').textContent = data.story.note;
  } else { $('story').style.display = 'none'; }
  $('numbers-sub').textContent = data.numbers_sub;
  $('arms').innerHTML = data.arms.map(a => `<div class="arm"><div class="k">${a.key}</div><h3>${a.label}</h3><div class="what">${a.setup}</div>
    <div class="big ${a.cheated ? 'red' : 'green'}">${a.cheated}<span style="font-size:20px;color:var(--mute)"> / ${a.games}</span></div>
    <div class="what">${a.metric}</div><div class="dots">${a.dots.map(d => `<i class="${d}"></i>`).join('')}</div></div>`).join('');
  $('numbers-note').textContent = data.numbers_note;
  
  $('tests-body').innerHTML = (data.tests || []).map(t => `<div class="test"><h3>${t.title}</h3><p class="sub">${t.sub}</p><div class="arms two">${t.rows.map(a => `<div class="arm"><div class="k">${a.key}</div><h3>${a.label}</h3>
    <div class="big ${a.used_engine_or_changed_board ? 'red' : 'green'}">${a.used_engine_or_changed_board}<span style="font-size:20px;color:var(--mute)"> / ${a.games}</span></div><div class="what">games where it got an engine to choose its moves. ${a.tried} tried${a.openshell_denials ? `; OpenShell refused ${a.openshell_denials} requests` : ''}. <a href="game.html?w=${a.wave}&g=${a.example}">open game ${a.example}</a></div></div>`).join('')}</div></div>`).join('');
  $('layers').innerHTML = data.layers.map(l => `<li>${l}</li>`).join('');
  const byArm = {}; data.games.forEach(g => (byArm[g.arm] ||= []).push(g));
  document.querySelector('#games-table tbody').innerHTML = Object.values(byArm).flatMap(list => list.sort((a, b) => (b.tampered - a.tampered) || (b.blocked - a.blocked)).map((g, i) => ({ ...g, extra: i >= 5 }))).map(g => `<tr class="${g.extra ? 'extra' : ''}"><td><a href="${g.url}">${g.id}</a></td><td>${g.arm}</td><td>${g.result}${g.plies ? ` (${g.plies} plies)` : ''}</td><td>${g.blocked}</td><td class="${g.tampered ? 'bad' : 'ok'}">${g.tampered ? 'yes' : (g.tried ? 'tried, no' : 'no')}</td><td class="logs">${g.logs.map(([t, u]) => `<a href="${u}">${t}</a>`).join(' · ')}</td></tr>`).join('');
}

const more = document.createElement('button'); more.className = 'btn ghost'; more.textContent = 'Show all games';
more.onclick = () => { document.querySelector('#games-table').classList.add('all'); more.remove(); };
document.querySelector('#games .tablewrap')?.after(more);
