// Revisión con navegador (opcional): hojas para mirar y pruebas por píxel con el suavizado real de Chromium.
// Necesita Node 18+ y Playwright con Chromium. Los datos salen de `python3 iconos.py --manifiesto`.
//
//   node revisar.js hojas [carpeta]         rejilla-8x.png y tamano-real.png del juego completo (por omisión revision/,
//                                           junto a este archivo; no se guarda en el repositorio)
//   node revisar.js hojas [carpeta] n1 n2   las mismas hojas con solo esos iconos (y sus parientes si se pide)
//   node revisar.js hoja [png]              el juego completo en una imagen, por familia, contorno y relleno (por omisión
//                                           revision/hoja.png)
//   node revisar.js pixeles                 relleno dentro del contorno, evenodd = nonzero, topología a 15–24 px con
//                                           trazo 1.75, 2 y 2.25, y los pares más parecidos a 20 px
//   node revisar.js muestra <png> --tanda 3 [--titulo "…"]   la imagen para enseñar una tanda en el teléfono
//
// Variables: PYTHON (por omisión python3).
const { chromium } = require('playwright');
const { execFileSync } = require('child_process');
const fs = require('fs');
const path = require('path');

const AQUI = __dirname;
const man = JSON.parse(execFileSync(process.env.PYTHON || 'python3', [path.join(AQUI, 'iconos.py'), '--manifiesto'], { maxBuffer: 1 << 26 }).toString());
const IC = man.iconos;
const ORDEN = man.familias.flatMap((f) => f.iconos);

// ---------------------------------------------------------------- piezas de HTML
const GRID = Array.from({ length: 25 }, (_, i) => `<line x1="${i}" y1="0" x2="${i}" y2="24"/><line x1="0" y1="${i}" x2="24" y2="${i}"/>`).join('');
// guías: área viva 20 × 20 (rojo), círculo Ø 20 y cuadrado 18 (azul), vertical 16 × 20 y horizontal 20 × 16 (verde)
const GUIAS = '<g fill="none" stroke-width="0.07"><rect x="2" y="2" width="20" height="20" stroke="#e7a6a6"/>' +
  '<circle cx="12" cy="12" r="10" stroke="#8fb8e0"/><rect x="3" y="3" width="18" height="18" stroke="#8fb8e0"/>' +
  '<rect x="4" y="2" width="16" height="20" stroke="#9bcf9b"/><rect x="2" y="4" width="20" height="16" stroke="#9bcf9b"/></g>';

function rejilla(svg, px = 192) {
  const a = svg.indexOf('>') + 1;
  const head = svg.slice(0, a), body = svg.slice(a, svg.lastIndexOf('</svg>'));
  const attrs = head.slice(4, -1).replace('xmlns="http://www.w3.org/2000/svg"', '').replace('width="24" height="24"', '').replace('viewBox="0 0 24 24"', '');
  return `<svg viewBox="0 0 24 24" width="${px}" height="${px}"><rect width="24" height="24" fill="#fffdf9"/>` +
    `<g stroke="#ece6db" stroke-width="0.04">${GRID}</g>${GUIAS}<g ${attrs} color="#1c1a17">${body}</g></svg>`;
}
const tam = (svg, s, sw) => {
  let o = svg.replace('width="24" height="24"', `width="${s}" height="${s}" aria-hidden="true"`);
  if (sw) o = o.replace('stroke-width="1.75"', `stroke-width="${sw}"`);
  return o;
};
const esc = (s) => s.replace(/&/g, '&amp;').replace(/"/g, '&quot;');
const PIXELADO = `<script>for(const c of document.querySelectorAll('canvas[data-svg]')){const i=new Image();const s=c.dataset.svg.replaceAll('currentColor',c.dataset.tinta||'#1c1a17');
i.onload=()=>{const x=c.getContext('2d');x.fillStyle=c.dataset.fondo||'#f5f1ea';x.fillRect(0,0,c.width,c.height);x.drawImage(i,0,0,c.width,c.height)};i.src='data:image/svg+xml;charset=utf-8,'+encodeURIComponent(s)}</script>`;
const CSS = `body{margin:0;background:#f5f1ea;font:500 13px Inter,system-ui,sans-serif;color:#1c1a17}
h1{font:600 20px Inter,sans-serif;margin:26px 28px 2px}h2{font:600 16px Inter,sans-serif;margin:24px 28px 0}p{margin:6px 28px 0;color:#5c574e;max-width:1100px}
.g{display:grid;grid-template-columns:repeat(7,max-content);gap:16px 18px;padding:14px 28px}
figure{margin:0;display:flex;flex-direction:column;gap:5px}figcaption{font-size:12px}
.blk{margin:10px 28px;border-radius:14px;overflow:hidden;border:1px solid #ddd5c8}
.fila{display:flex;flex-wrap:wrap;gap:12px 14px;padding:12px 18px;align-items:center}
.cl{background:#f5f1ea;color:#1c1a17}.os{background:#121110;color:#f5f1ea}
.lbl{font:500 11px ui-monospace,monospace;color:#8d877c;padding:10px 18px 0}.os .lbl{color:#b9b2a6}
canvas{image-rendering:pixelated}`;

function hojaRejilla(nombres) {
  const out = [`<!doctype html><meta charset="utf-8"><style>${CSS}</style><h1>A 8× sobre la rejilla de 24</h1>` +
    '<p>Cada cuadro es un píxel a 24 px. Rojo: área viva 20 × 20. Azul: círculo Ø 20 y cuadrado 18. Verde: vertical 16 × 20 y horizontal 20 × 16. Cada icono en contorno y, donde lo hay, en relleno.</p>'];
  for (const f of man.familias) {
    const ns = f.iconos.filter((n) => nombres.includes(n));
    if (!ns.length) continue;
    const cells = ns.flatMap((n) => [`<figure>${rejilla(IC[n].o)}<figcaption>${n}</figcaption></figure>`]
      .concat(IC[n].f ? [`<figure>${rejilla(IC[n].f)}<figcaption>${n} · relleno</figcaption></figure>`] : []));
    out.push(`<h2>${f.titulo}</h2><div class="g">${cells.join('')}</div>`);
  }
  return out.join('');
}

function hojaReal(nombres) {
  const fams = man.familias.map((f) => f.iconos.filter((n) => nombres.includes(n))).filter((x) => x.length);
  const todos = fams.flat();
  const rell = todos.filter((n) => IC[n].f);
  const out = [`<!doctype html><meta charset="utf-8"><style>${CSS}</style><h1>A tamaño real</h1><p>Sin escalar: 16, 20, 24 y 32 px, sobre claro y sobre oscuro, por familia. Abajo, 17 px con el trazo de 2.25 de los botones del panel, y 20 px en píxeles reales ampliados 3×.</p>`];
  for (const [clase, nom] of [['cl', 'Sobre claro'], ['os', 'Sobre oscuro']]) {
    const filas = [];
    for (const s of [16, 20, 24, 32]) filas.push(`<div class="lbl">${nom} · ${s} px · contorno</div><div class="fila">${todos.map((n) => tam(IC[n].o, s)).join('')}</div>`);
    for (const s of [20, 24]) filas.push(`<div class="lbl">${nom} · ${s} px · relleno</div><div class="fila">${rell.map((n) => tam(IC[n].f, s)).join('')}</div>`);
    out.push(`<div class="blk ${clase}">${filas.join('')}</div>`);
  }
  out.push(`<div class="blk cl"><div class="lbl">17 px · trazo 2.25</div><div class="fila">${todos.map((n) => tam(IC[n].o, 17, '2.25')).join('')}</div></div>`);
  out.push(`<h2>20 px, píxeles reales ampliados 3× sin suavizar</h2><div class="fila">${todos.map((n) => `<canvas width="20" height="20" style="width:60px;height:60px" data-svg="${esc(IC[n].o)}"></canvas>`).join('')}</div>${PIXELADO}`);
  return out.join('');
}

// ---------------------------------------------------------------- hoja.png y muestra
const CSS_HOJA = `body{margin:0;background:#F5F1EA;color:#1C1A17;font-family:Inter,system-ui,sans-serif}
.hoja{box-sizing:border-box}
h1{font:600 26px/1.15 Inter,sans-serif;letter-spacing:-.02em;margin:0 0 6px}
.sub{font-size:14px;line-height:1.45;color:#6B655C;margin:0 0 4px}
h2{font:600 15px/1.2 Inter,sans-serif;margin:24px 0 10px;display:flex;align-items:baseline;gap:8px}
h2 span{font-weight:500;font-size:13px;color:#8d877c}
.g{display:grid;gap:8px}
.c{background:#FCFAF6;border:1px solid #E4DDD0;border-radius:14px;padding:14px 4px 10px;text-align:center;display:flex;flex-direction:column;align-items:center;gap:8px}
.par{display:flex;justify-content:center;gap:12px}.par svg{width:32px;height:32px;display:block}
.c p{margin:0;font-size:12px;font-weight:600;line-height:1.2}.c small{font-size:10.5px;color:#8d877c;font-weight:500}
.lbl{font-size:12px;color:#6B655C;margin:14px 0 6px}`;

async function capturar(html, png, ancho, dsf) {
  const b = await chromium.launch();
  const p = await b.newPage({ viewport: { width: ancho, height: 900 }, deviceScaleFactor: dsf });
  const errores = [];
  p.on('console', (m) => m.type() === 'error' && errores.push(m.text()));
  await p.setContent(html, { waitUntil: 'load' });
  await p.evaluate(() => document.fonts.ready);
  const inter = await p.evaluate(() => document.fonts.check('600 15px Inter'));
  await p.waitForTimeout(300);
  const el = await p.$('.hoja');
  if (el) await el.screenshot({ path: png });
  else await p.screenshot({ path: png, fullPage: true });
  await b.close();
  console.log(`${png}  (Inter: ${inter ? 'sí' : 'NO, otra letra'}; errores de consola: ${errores.length})`);
}

function hojaCompleta() {
  const total = ORDEN.length, rell = ORDEN.filter((n) => IC[n].f).length;
  const fams = man.familias.map((f) => {
    const celdas = f.iconos.map((n) => `<div class="c"><div class="par">${IC[n].o}${IC[n].f ? IC[n].f : ''}</div><p>${n}</p></div>`).join('');
    return `<h2>${f.titulo} <span>${f.iconos.length}</span></h2><div class="g" style="grid-template-columns:repeat(8,1fr)">${celdas}</div>`;
  }).join('');
  return `<!doctype html><meta charset="utf-8"><style>${CSS_HOJA}.hoja{width:1240px;padding:36px 34px 34px}</style><div class="hoja">` +
    `<h1>Iconografía de Amistad SLW</h1><p class="sub">${total} iconos, ${rell} con relleno. A la izquierda el contorno; a la derecha, donde lo hay, el relleno (elegido o estado). Rejilla de 24, trazo de 1.75.</p>${fams}</div>`;
}

// parientes con los que se enseña cada icono de la tanda 3 en la muestra
const PARIENTES = {
  menos: ['mas', 'cerrar'], cancelar: ['cerrar', 'hecho'], 'abrir-fuera': ['flecha-derecha', 'compartir'],
  copiar: ['documento', 'series'], 'pantalla-completa': ['intercambiar', 'escanear'], entrar: ['salir', 'flecha-derecha'],
  lista: ['texto', 'menu'], celular: ['telefono', 'credencial'], vibrar: ['telefono', 'campana'],
  tarjeta: ['billete', 'boletos'], terminal: ['billete', 'credencial'], caja: ['dar', 'billete'],
  guardar: ['protegido', 'compartir'], libro: ['mensajes', 'documento'], idioma: ['en-vivo', 'reloj'],
  grafica: ['filtrar', 'menu'],
};

function muestra(nombres, titulo, sub) {
  const celdas = nombres.map((n) => `<div class="c"><div class="par">${IC[n].o}${IC[n].f ? IC[n].f : ''}</div><p>${n}</p></div>`).join('');
  const grupo = (n, s) => {
    const [a, b] = PARIENTES[n] || [];
    const ic = (svg, nuevo) => `<span class="ic${nuevo ? ' nuevo' : ''}">${tam(svg, s)}</span>`;
    return `<div class="gr">${a ? ic(IC[a].o) : ''}${ic(IC[n].o, true)}${IC[n].f ? ic(IC[n].f, true) : ''}${b ? ic(IC[b].o) : ''}<em>${n}</em></div>`;
  };
  const bloque = (clase, nom, s) => `<div class="lbl">${nom} · ${s} px</div><div class="tira ${clase}">${nombres.map((n) => grupo(n, s)).join('')}</div>`;
  // la casa del marcador del mapa de un grupo: le toca inicio
  const marcador = `<div class="mapa"><div class="zona"><div class="disco">${tam(IC.inicio.o, 20)}</div></div></div>`;
  return `<!doctype html><meta charset="utf-8"><style>${CSS_HOJA}
.hoja{width:720px;padding:32px 26px 30px}
.tira{display:grid;grid-template-columns:repeat(4,1fr);gap:6px;padding:10px;border-radius:14px}
.tira.cl{background:#FCFAF6;border:1px solid #E4DDD0}.tira.os{background:#121110;color:#F5F1EA}
.gr{display:flex;align-items:center;gap:7px;padding:8px 6px 6px;flex-wrap:wrap;justify-content:center;border-radius:10px}
.gr em{flex-basis:100%;text-align:center;font-style:normal;font-size:10.5px;color:#8d877c;margin-top:2px}.os .gr em{color:#a59e92}
.ic{display:flex;position:relative}.ic svg{display:block}.ic.nuevo::after{content:'';position:absolute;left:22%;right:22%;bottom:-6px;height:2px;border-radius:1px;background:currentColor;opacity:.5}
.casa{display:flex;gap:16px;align-items:center;background:#FCFAF6;border:1px solid #E4DDD0;border-radius:14px;padding:12px 14px;margin-top:10px}
.mapa{width:132px;height:92px;border-radius:12px;background:#EDE6D8;display:flex;align-items:center;justify-content:center;flex:none}
.zona{width:76px;height:76px;border-radius:50%;border:2px dashed #26408F;background:rgba(38,64,143,.08);display:flex;align-items:center;justify-content:center;box-sizing:border-box}
.disco{width:40px;height:40px;border-radius:50%;background:#26408F;color:#FFF;display:flex;align-items:center;justify-content:center}
.casa p{margin:0;font-size:13px;line-height:1.45;color:#3d3933}.casa b{font-weight:600}
</style><div class="hoja"><h1>${titulo}</h1><p class="sub">${sub}</p>
<h2>Los nuevos <span>${nombres.length}</span></h2><div class="g" style="grid-template-columns:repeat(4,1fr)">${celdas}</div>
<h2>A tamaño real, junto a sus parientes</h2><p class="sub">En cada grupo, el nuevo al centro (subrayado) y, a los lados, dos iconos del juego que van cerca, con la misma tinta.</p>
${bloque('cl', 'Sobre claro', 24)}${bloque('cl', 'Sobre claro', 20)}${bloque('os', 'Sobre oscuro', 24)}${bloque('os', 'Sobre oscuro', 20)}
<h2>La casa del mapa de un grupo</h2><div class="casa">${marcador}<p><b>No lleva icono nuevo: usa Inicio.</b> Es la misma casa; en el marcador del mapa se entiende como «se reúnen en una casa». Una segunda casa casi igual obligaría a preguntarse cuál es cuál.</p></div>
</div>`;
}

// ---------------------------------------------------------------- pruebas por píxel
async function pixeles() {
  const b = await chromium.launch();
  const p = await b.newPage();
  await p.setContent('<canvas id=c></canvas>');
  await p.evaluate(() => {
    window.raster = async (svg, s, sw) => {
      if (sw) svg = svg.replace('stroke-width="1.75"', `stroke-width="${sw}"`);
      svg = svg.replaceAll('currentColor', '#000');
      const i = new Image();
      await new Promise((r, e) => { i.onload = r; i.onerror = e; i.src = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(svg); });
      const c = document.getElementById('c'); c.width = s; c.height = s;
      const x = c.getContext('2d'); x.clearRect(0, 0, s, s); x.drawImage(i, 0, 0, s, s);
      const d = x.getImageData(0, 0, s, s).data; const a = new Uint8Array(s * s);
      for (let k = 0; k < s * s; k++) a[k] = d[k * 4 + 3];
      return a;
    };
    window.bin = (a, t = 128) => a.map((v) => (v >= t ? 1 : 0));
    // componentes: tinta con vecindad de 8, fondo con vecindad de 4
    window.comps = (m, s, val, ocho, minArea = 0) => {
      const seen = new Uint8Array(s * s); let n = 0;
      const nb = ocho ? [[1, 0], [-1, 0], [0, 1], [0, -1], [1, 1], [1, -1], [-1, 1], [-1, -1]] : [[1, 0], [-1, 0], [0, 1], [0, -1]];
      for (let k = 0; k < s * s; k++) {
        if (m[k] !== val || seen[k]) continue;
        let area = 0; const st = [k]; seen[k] = 1;
        while (st.length) {
          const q = st.pop(); area++; const x = q % s, y = (q / s) | 0;
          for (const [dx, dy] of nb) { const X = x + dx, Y = y + dy; if (X < 0 || Y < 0 || X >= s || Y >= s) continue; const r = Y * s + X; if (!seen[r] && m[r] === val) { seen[r] = 1; st.push(r); } }
        }
        if (area >= minArea) n++;
      }
      return n;
    };
    // piezas de tinta y huecos (de 3 px o más a tamaño real)
    window.topo = async (svg, s, sw, real = s) => { const m = bin(await raster(svg, s, sw)); return [comps(m, s, 1, true), comps(m, s, 0, false, 3 * (s / real) ** 2) - 1]; };
    window.silueta = (m, s) => {
      const ext = new Uint8Array(s * s); const st = [];
      for (let i = 0; i < s; i++) for (const k of [i, (s - 1) * s + i, i * s, i * s + s - 1]) if (!m[k] && !ext[k]) { ext[k] = 1; st.push(k); }
      while (st.length) {
        const q = st.pop(); const x = q % s, y = (q / s) | 0;
        for (const [dx, dy] of [[1, 0], [-1, 0], [0, 1], [0, -1]]) { const X = x + dx, Y = y + dy; if (X < 0 || Y < 0 || X >= s || Y >= s) continue; const r = Y * s + X; if (!ext[r] && !m[r]) { ext[r] = 1; st.push(r); } }
      }
      return ext.map((v) => 1 - v);
    };
  });

  const S = 192;
  let fallas = 0;
  console.log('1-2. Relleno dentro de la silueta del contorno (con medio píxel de tolerancia) y evenodd = nonzero, a 8× (192 px)');
  for (const n of ORDEN) {
    const ic = IC[n];
    if (!ic.f) continue;
    const r = await p.evaluate(async ([ic, S]) => {
      const sil = async (umbral) => {
        if (!ic.ref) return silueta(bin(await raster(ic.o, S), umbral), S);
        if (!ic.ref.c) return silueta(bin(await raster(ic.ref.base, S), umbral), S);  // el aro abierto, cerrado
        const base = silueta(bin(await raster(ic.ref.base, S), umbral), S); const k = S / 24, e = umbral < 128 ? 0.5 / k : 0; const [cx, cy] = ic.ref.c;
        return base.map((v, q) => { const x = (q % S + 0.5) / k, y = (((q / S) | 0) + 0.5) / k; const d = Math.hypot(x - cx, y - cy); return d <= ic.ref.disco + e ? 1 : d <= ic.ref.mordida - e ? 0 : v; });
      };
      const f = bin(await raster(ic.f, S));
      const s50 = await sil(128), s25 = await sil(64);
      let fuera = 0, fueraT = 0; for (let q = 0; q < S * S; q++) { if (f[q] && !s50[q]) fuera++; if (f[q] && !s25[q]) fueraT++; }
      const nz = bin(await raster(ic.f.replace('fill-rule="evenodd"', 'fill-rule="nonzero"'), S));
      let dif = 0; for (let q = 0; q < S * S; q++) if (f[q] !== nz[q]) dif++;
      return [fuera, fueraT, dif];
    }, [ic, S]);
    const mal = r[1] > 0 || r[2] > 0;
    if (mal) fallas++;
    console.log(`   ${n.padEnd(22)} fuera ${String(r[1]).padStart(3)} (sin tolerancia ${String(r[0]).padStart(3)})   evenodd≠nonzero ${r[2]}${mal ? '   ← FALLA' : ''}`);
  }
  console.log('   (sin tolerancia, los arcos dan unos píxeles sueltos por el suavizado del borde; lo que cuenta es con tolerancia)');

  console.log('\n3. Topología (piezas de tinta / huecos) a tamaño real contra la de 8×; solo diferencias');
  let difs = 0;
  for (const n of ORDEN) {
    const ic = IC[n];
    if (!ic.chico && !ic.insignia && ic.tanda !== 3) continue;
    // las insignias solo van en las apps (iPhone, 2× y 3×): 20 y 24 pt en 2×, es decir, 40 y 48 px
    const [tams, trazos] = ic.insignia ? [[40, 48], ['1.75']] : [[15, 17, 18, 20, 24], ['1.75', '2', '2.25']];
    const out = await p.evaluate(async ([svg, tams, trazos]) => {
      const res = [];
      for (const sw of trazos) for (const s of tams) { const ref = await topo(svg, 192, sw, s); const t = await topo(svg, s, sw); if (t[0] !== ref[0] || t[1] !== ref[1]) res.push(`${s}px/${sw}: ${t.join('/')} (8×: ${ref.join('/')})`); }
      return res;
    }, [ic.o, tams, trazos]);
    if (out.length) { difs++; console.log(`   ${n.padEnd(22)} ${out.join(' · ')}`); }
  }
  console.log(`   ${difs ? difs + ' iconos con diferencias (ver si alguna cae en un uso real)' : 'sin diferencias'}`);

  console.log('\n4. Parecidos a 20 px (coseno entre las imágenes suavizadas 1 px): los 30 pares más parecidos');
  const vec = {};
  for (const n of ORDEN) {
    vec[n] = await p.evaluate(async (svg) => {
      const s = 20; const a = await raster(svg, s); const o = [];
      for (let y = 0; y < s; y++) for (let x = 0; x < s; x++) {
        let t = 0, w = 0;
        for (let dy = -1; dy <= 1; dy++) for (let dx = -1; dx <= 1; dx++) { const X = x + dx, Y = y + dy; if (X >= 0 && Y >= 0 && X < s && Y < s) { const k = dx || dy ? 0.5 : 1; t += a[Y * s + X] * k; w += k; } }
        o.push(t / w / 255);
      }
      return o;
    }, IC[n].o);
  }
  const cos = (a, b) => { let d = 0, na = 0, nb = 0; for (let i = 0; i < a.length; i++) { d += a[i] * b[i]; na += a[i] * a[i]; nb += b[i] * b[i]; } return d / Math.sqrt(na * nb); };
  const pares = [];
  for (let i = 0; i < ORDEN.length; i++) for (let j = i + 1; j < ORDEN.length; j++) pares.push([cos(vec[ORDEN[i]], vec[ORDEN[j]]), ORDEN[i], ORDEN[j]]);
  pares.sort((x, y) => y[0] - x[0]);
  for (const [c, a, bb] of pares.slice(0, 30)) console.log(`   ${c.toFixed(3)}  ${a} · ${bb}`);
  const grupos = [['cancelar', 'cerrar', 'error', 'no-disponible', 'hecho'], ['tarjeta', 'billete', 'terminal', 'credencial', 'boletos'],
    ['lista', 'texto', 'menu', 'filtrar'], ['celular', 'telefono', 'credencial', 'terminal'], ['libro', 'mensajes', 'documento'],
    ['entrar', 'salir'], ['pantalla-completa', 'intercambiar', 'abrir-fuera'], ['abrir-fuera', 'compartir', 'enviar', 'flecha-derecha'],
    ['copiar', 'documento', 'series'], ['guardar', 'protegido'], ['grafica', 'filtrar'], ['caja', 'dar', 'compartir'], ['vibrar', 'celular'],
    ['idioma', 'en-vivo', 'reloj', 'hecho']];
  console.log('\n   Parejas que conviene cuidar (coseno de cada par):');
  for (const g of grupos) {
    const t = [];
    for (let i = 0; i < g.length; i++) for (let j = i + 1; j < g.length; j++) if (vec[g[i]] && vec[g[j]]) t.push(`${g[i]}·${g[j]} ${cos(vec[g[i]], vec[g[j]]).toFixed(3)}`);
    console.log('   - ' + t.join('  '));
  }
  await b.close();
  console.log(fallas ? `\n${fallas} rellenos con fallas` : '\nrellenos sin fallas');
  return fallas;
}

// ---------------------------------------------------------------- principal
(async () => {
  const args = process.argv.slice(2);
  const modo = args[0];
  if (modo === 'hojas') {
    const dir = path.resolve(args[1] || path.join(AQUI, 'revision'));
    const sel = args.slice(2);
    const nombres = sel.length ? ORDEN.filter((n) => sel.includes(n)) : ORDEN;
    fs.mkdirSync(dir, { recursive: true });
    fs.writeFileSync(path.join(dir, 'rejilla-8x.html'), hojaRejilla(nombres));
    fs.writeFileSync(path.join(dir, 'tamano-real.html'), hojaReal(nombres));
    await capturar(fs.readFileSync(path.join(dir, 'rejilla-8x.html'), 'utf8'), path.join(dir, 'rejilla-8x.png'), 1560, 1);
    await capturar(fs.readFileSync(path.join(dir, 'tamano-real.html'), 'utf8'), path.join(dir, 'tamano-real.png'), 1440, 1);
  } else if (modo === 'hoja') {
    const png = path.resolve(args[1] || path.join(AQUI, 'revision', 'hoja.png'));
    fs.mkdirSync(path.dirname(png), { recursive: true });
    await capturar(hojaCompleta(), png, 1240, 2);
  } else if (modo === 'pixeles') {
    process.exitCode = (await pixeles()) ? 1 : 0;
  } else if (modo === 'muestra') {
    const png = path.resolve(args[1]);
    const t = args.indexOf('--tanda');
    const tanda = t > 0 ? +args[t + 1] : 3;
    const ti = args.indexOf('--titulo');
    const nombres = ORDEN.filter((n) => IC[n].tanda === tanda);
    const titulo = ti > 0 ? args[ti + 1] : `Iconos de Amistad · tanda ${tanda}`;
    const sub = `${nombres.length} iconos nuevos con las mismas reglas que los otros ${ORDEN.length - nombres.length}. Arriba a 32 px: a la izquierda el contorno; a la derecha, donde lo hay, el relleno.`;
    await capturar(muestra(nombres, titulo, sub), png, 720, 2);
  } else {
    console.log('uso: node revisar.js hojas [carpeta] [nombres…] | hoja [png] | pixeles | muestra <png> [--tanda N] [--titulo "…"]');
    process.exitCode = 2;
  }
})();
