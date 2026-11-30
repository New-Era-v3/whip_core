// GTA's own map shapes for whip's 3D map, drawn whenever the map is tilted (top-down stays the 2D map's exact look).
// Built by work/map3d/realgeo (realgeo.exe build): std.bin is the standard map (every SLOD2 of GTA's map, and the
// finer pieces no SLOD2 covers), hi/<n>.bin node n's SLOD1 children ("high": streamed in near the camera, drawn instead
// of their SLOD2). Both are gzip; format in realgeo/tool/Build.cs.
//
// Colour: the 2D map itself. Each frame the map's top-down layers (its exact 2D look) are drawn into a texture over
// the area in view ("the look"), and the real shapes take their colour from it from above: the ground its 2D colour,
// a raised surface (roof, bridge deck) its 2D colour where that is a road, path or building, else the roof colour; a
// wall the building colour, shaded as map3d.js shades its walls. A perspective camera (setCamera) gets two looks,
// near and far.
//
//   const map = new WhipMap3D(el, { data, real: { url: 'https://.../real/' } });   // std.bin and hi/ under url
//   ... real: { script: true, src: (name) => assetUrl('map/real/' + name) }          // or std.js and hi/<n>.js by script
//   map.setDetail({ high: true, radius: 1500 });   // stream SLOD1 near the camera (off: the standard map only)
//   map.onUpdate = () => map.render();             // a streamed piece landed or left: draw again
import * as THREE from 'three';

const LOOK_MAX = 4096;        // the look's texture: at most this many px a side (and the GPU's own limit)
// ortho: the look's texels per metre match the screen's pixels: across the screen px per metre, along the view's
// depth px per metre times sin(tilt) (the ground is foreshortened there), each times this
const LOOK_SCALE = 1.0;
const LOOK_STEP = 128;        // its size moves in steps of this (no new texture for every small change)
// ortho: the look is drawn with a margin round the view (LOOK_MARGIN of its size each side, at most LOOK_MARGIN_PX
// texels, never past the size limit) and kept from frame to frame while the view stays inside it at the same texels
// a metre or up to LOOK_REUSE_FINER times finer (zooming out), turned less than LOOK_REUSE_TURN degrees: a still map,
// a pan, a turn and the minimap driving draw the 2D map again only now and then, not every frame
const LOOK_MARGIN = 0.15, LOOK_MARGIN_PX = 96, LOOK_REUSE_FINER = 1.25, LOOK_REUSE_TURN = 8;
// a kept ortho look bigger than this (texels) keeps only its smoothed copy (the one the shapes read, 4 bytes a texel)
// once it has not been drawn again for LOOK_TARGET_LINGER_MS: the target it is drawn into (colour and depth, 6 bytes
// more) is let go then, and made again for the next. Kept meanwhile, so a drag that draws it again every so often
// does not make a new one each time (a frame a few ms slower each time it did)
const LOOK_KEEP_TARGET_MAX = 1 << 20, LOOK_TARGET_LINGER_MS = 2000;
// perspective (the spawn picker's camera): three looks, each over the view out to a distance: [at least m, times the
// camera's height over the ground]; the last out to PERSP_FAR_M. Finer than the screen where each starts, mipmapped and
// filtered along the view (anisotropic) rather than FXAA'd, as sharp as the classic map's own shapes; by the player's
// Map detail: [texels a screen pixel, the three together at most this many screens' worth], each at most
// PERSP_LOOK_MAX a side (and the GPU's own limit)
const PERSP_CASCADES = [[45, 1.5], [450, 6]];
const PERSP_FAR_M = 9000;
const PERSP_QUALITY = { medium: [1.5, 2.5], high: [2.0, 4.0] };
const PERSP_LOOK_MAX = 8192;
const SLICE_MS = 4;           // the build gives the page back this often
const WALL = [53, 59, 71], ROOF = [53, 59, 71];   // map3d.js's lighter building colour (C.build2)
const HIGH = { radius: 1500, maxTris: 1500000, parallel: 3, keep: 1.3, minPxPerMetre: 0.35 };

// aVert (per vertex, made at load by vertexExtras): the height over the ground and the most any triangle round the
// vertex rises over the ground (decimetres)
const VERT = /* glsl */`
    #include <batching_pars_vertex>
    attribute vec2 aVert;
    varying vec3 vW; varying float vAgl, vMaxAgl;
    void main() {
        #include <batching_vertex>
        vec4 p = vec4(position, 1.0);
        #ifdef USE_BATCHING
            p = batchingMatrix * p;
        #endif
        vec4 w = modelMatrix * p;
        vW = w.xyz; vAgl = aVert.x * 0.1; vMaxAgl = aVert.y * 0.1;
        gl_Position = projectionMatrix * viewMatrix * w;
    }`;
const FRAG = /* glsl */`
    uniform sampler2D tLook0, tLook1, tLook2;
    uniform mat3 uLook0, uLook1, uLook2;
    uniform float uLooks, uShadeAmt, uDebug;
    uniform vec3 uRoof, uWall;
    varying vec3 vW; varying float vAgl, vMaxAgl;
    bool inside(vec2 uv) { return uv.x >= 0.0 && uv.y >= 0.0 && uv.x <= 1.0 && uv.y <= 1.0; }
    vec4 look(vec2 xy) {
        // the finest look that covers this point: the 2D colour, and the classic terrain's slope shade in alpha
        // (uDebug 1: tinted red, green, blue by which)
        float t = uDebug > 0.5 && uDebug < 1.5 ? 0.4 : 0.0;
        vec2 uv0 = (uLook0 * vec3(xy, 1.0)).xy, uv1 = (uLook1 * vec3(xy, 1.0)).xy;
        vec4 r;
        if (uLooks < 1.5 || inside(uv0)) r = texture2D(tLook0, uv0) + vec4(t, 0.0, 0.0, 0.0);
        else if (uLooks < 2.5 || inside(uv1)) r = texture2D(tLook1, uv1) + vec4(0.0, t, 0.0, 0.0);
        else r = texture2D(tLook2, (uLook2 * vec3(xy, 1.0)).xy) + vec4(0.0, 0.0, t, 0.0);
        return r;
    }
    // the look holds whip's palette (map3d.js whipColour): greys by brightness (land 21, buildings 50-61, paths 85,
    // roads 136, motorways 174 on average) and the sea's blues, which alone have about twice as much blue as red
    // (whip's greys at most 1.5x; the classic's own "blue > red + 6" test is for the 2D map's source colours)
    bool isSea(vec3 c) { return c.b > c.r * 1.8 + 0.004; }
    // a building, road or path in the 2D look (not land, not sea)
    bool built(vec3 c) { return !isSea(c) && (c.r + c.g + c.b) * 85.0 > 35.0; }
    void main() {
        vec3 n = normalize(cross(dFdx(vW), dFdy(vW)));          // the triangle's own normal
        if (n.z < 0.0) n = -n;
        vec4 lk = look(vW.xy);
        vec3 m = lk.rgb;
        float v = (m.r + m.g + m.b) * 85.0;          // 0..255 average
        bool sea = isSea(m), building = !sea && v > 35.0 && v < 70.0;
        vec3 c;
        // heights over the ground are over GTA's own lowest surface there (Build.cs), so terrain, rock faces included,
        // is at 0. A wall: (near) vertical and part of something that rises over 3 m, or steep and over 3 m up or
        // standing on a building. map3d.js's wall shade (facing the north-west lighter)
        bool wall1 = n.z < 0.15 && vMaxAgl > 3.0, wall2 = n.z < 0.45 && (vAgl > 3.0 || building);
        // the roof colour: flat, 4 m or more over the ground, over land
        bool keep = vAgl < 4.0 || n.z < 0.8 || built(m);
        if (uDebug > 1.5) {
            // uDebug 2: which rule each pixel took (red: vertical wall, yellow: steep wall over a 2D building, magenta:
            // steep wall by height, blue: roof colour, else the 2D colour)
            gl_FragColor = vec4(wall1 ? vec3(1, 0, 0) : wall2 ? (building ? vec3(1, 1, 0) : vec3(1, 0, 1)) : keep ? m : vec3(0, 0, 1), 1.0);
            return;
        }
        if (wall1 || wall2) {
            vec2 h = normalize(n.xy + vec2(1e-6));
            c = uWall * (0.55 + 0.45 * abs(dot(h, vec2(-0.7071, 0.7071))));
        } else {
            // the 2D colour (on the ground, on slopes, on a raised road, path or building), else the roof colour.
            // Shade: on the ground the classic terrain's own smooth slope shade (from the look: the same smooth hills as
            // the classic map, whatever GTA's coarse triangles do); raised (roofs, decks) by the triangle's own normal,
            // flat and crisp
            float raised = clamp(0.3 + 0.75 * dot(n, vec3(-0.45, 0.45, 0.77)), 0.55, 1.0);
            float shade = mix(lk.a, raised, smoothstep(2.0, 4.0, vAgl));
            c = (keep ? m : uRoof) * mix(1.0, shade, uShadeAmt);
        }
        gl_FragColor = vec4(c, 1.0);
    }`;

// FXAA over the look (the console version of Lottes' FXAA): RGB smoothed along edges, alpha (the shade) kept
const FXAA_VERT = /* glsl */`
    varying vec2 vUv;
    void main() { vUv = uv; gl_Position = vec4(position.xy, 0.0, 1.0); }`;
const FXAA_FRAG = /* glsl */`
    uniform sampler2D tSrc; uniform vec2 uTexel;
    varying vec2 vUv;
    void main() {
        vec3 nw = texture2D(tSrc, vUv + vec2(-1.0, -1.0) * uTexel).rgb, ne = texture2D(tSrc, vUv + vec2(1.0, -1.0) * uTexel).rgb;
        vec3 sw = texture2D(tSrc, vUv + vec2(-1.0, 1.0) * uTexel).rgb, se = texture2D(tSrc, vUv + vec2(1.0, 1.0) * uTexel).rgb;
        vec4 mc = texture2D(tSrc, vUv);
        vec3 L = vec3(0.299, 0.587, 0.114);
        float lnw = dot(nw, L), lne = dot(ne, L), lsw = dot(sw, L), lse = dot(se, L), lm = dot(mc.rgb, L);
        float lmin = min(lm, min(min(lnw, lne), min(lsw, lse))), lmax = max(lm, max(max(lnw, lne), max(lsw, lse)));
        vec2 dir = vec2(-((lnw + lne) - (lsw + lse)), (lnw + lsw) - (lne + lse));
        float reduce = max((lnw + lne + lsw + lse) * (0.25 / 8.0), 1.0 / 128.0);
        float rcp = 1.0 / (min(abs(dir.x), abs(dir.y)) + reduce);
        dir = clamp(dir * rcp, vec2(-8.0), vec2(8.0)) * uTexel;
        vec3 a = 0.5 * (texture2D(tSrc, vUv + dir * (1.0 / 3.0 - 0.5)).rgb + texture2D(tSrc, vUv + dir * (2.0 / 3.0 - 0.5)).rgb);
        vec3 b = a * 0.5 + 0.25 * (texture2D(tSrc, vUv - dir * 0.5).rgb + texture2D(tSrc, vUv + dir * 0.5).rgb);
        float lb = dot(b, L);
        gl_FragColor = vec4(lb < lmin || lb > lmax ? a : b, mc.a);
    }`;

const col = (c) => new THREE.Vector3(c[0] / 255, c[1] / 255, c[2] / 255);
function releaseArray() { this.array = null; }
function releaseIndexArray() { this.array = new this.array.constructor(0); }

/** a file's gzip bytes as a stream. Two ways (o, the RealMap's options):
 *   fetch (default): o.url + 'std.bin' / 'hi/<n>.bin'
 *   script (o.script): o.src('std.js') / o.src('hi/<n>.js'), each a script setting WHIP_REALGEO[<name>] to the same
 *   bytes in base64: a media pack (and the CDN) is another origin, where a script loads and a fetch may not (whip's
 *   pause-map.js loads map/whip-map3d.js the same way). Made by realgeo/wrap_js.py. */
function loadGzip(o, name) {
    if (!o.script) {
        const url = (o.url || '') + name + '.bin';
        return fetch(url).then((res) => { if (!res.ok) throw new Error(`${url}: HTTP ${res.status}`); return res.body; });
    }
    const src = o.src(name + '.js');
    return new Promise((resolve, reject) => {
        const s = document.createElement('script');
        s.src = src;
        s.onload = () => {
            const store = globalThis.WHIP_REALGEO || {};
            const b64 = store[name];
            delete store[name];
            s.remove();
            if (typeof b64 !== 'string') { reject(new Error(`${src}: no data in it`)); return; }
            // base64 -> bytes, a piece at a time (a multiple of 4 characters each)
            const PIECE = 1 << 20, parts = [];
            for (let i = 0; i < b64.length; i += PIECE) {
                const bin = atob(b64.slice(i, i + PIECE)), u = new Uint8Array(bin.length);
                for (let k = 0; k < bin.length; k++) u[k] = bin.charCodeAt(k);
                parts.push(u);
            }
            resolve(new Blob(parts).stream());
        };
        s.onerror = () => { s.remove(); reject(new Error('could not load ' + src)); };
        document.head.appendChild(s);
    });
}

/** load + gunzip + the container's json; resolves { json, buf, at } (at: where the parts start) */
async function fetchReal(o, name) {
    const body = await loadGzip(o, name);
    const buf = await new Response(body.pipeThrough(new DecompressionStream('gzip'))).arrayBuffer();
    const dv = new DataView(buf);
    if (dv.getUint32(0, true) !== 0x314D4752) throw new Error(`${name}: not a realgeo file`);   // "RGM1"
    const jl = dv.getUint32(4, true);
    const json = JSON.parse(new TextDecoder().decode(new Uint8Array(buf, 8, jl)));
    return { json, buf, at: (8 + jl + 3) & ~3 };
}

/** one part's arrays (see Build.cs): { geo (quantised; its matrix places it), matrix, bytes, next } */
function decodePart(buf, at, p) {
    const nv = p.nv, ni = p.nt * 3;
    const src = new Uint16Array(buf, at, nv * 3);
    const pos = new Uint16Array(nv * 3);
    for (let c = 0; c < 3; c++) {
        let v = 0;
        for (let i = 0, o = c * nv; i < nv; i++) { v = (v + src[o + i]) & 0xFFFF; pos[i * 3 + c] = v; }
    }
    at += nv * 6;
    const agl = new Int8Array(buf.slice(at, at + nv));
    at += nv + (nv & 1);
    const code = new Uint16Array(buf, at, ni), idx = new Uint16Array(ni);
    for (let i = 0, hwm = 0; i < ni; i++) {
        const c = code[i], v = hwm - c;
        idx[i] = v;
        if (c === 0) hwm++;
    }
    at += ni * 2;
    const geo = new THREE.BufferGeometry();
    geo.setAttribute('position', new THREE.BufferAttribute(pos, 3));
    geo.setAttribute('aVert', new THREE.BufferAttribute(vertexExtras(agl, idx), 2));
    geo.setIndex(new THREE.BufferAttribute(idx, 1));
    const matrix = new THREE.Matrix4().makeScale(p.u, p.u, p.u).setPosition(p.o[0], p.o[1], p.o[2]);
    return { geo, matrix, bytes: nv * 8 + ni * 2, next: at };
}

/** per vertex: the height over the ground and the most any triangle round it rises (decimetres): aVert, Int8 x 2 */
function vertexExtras(agl, idx) {
    const nv = agl.length, maxAgl = new Int8Array(nv).fill(-127);
    for (let i = 0; i < idx.length; i += 3) {
        const a = idx[i], b = idx[i + 1], c = idx[i + 2];
        const top = Math.max(agl[a], agl[b], agl[c]);
        if (top > maxAgl[a]) maxAgl[a] = top;
        if (top > maxAgl[b]) maxAgl[b] = top;
        if (top > maxAgl[c]) maxAgl[c] = top;
    }
    const out = new Int8Array(nv * 2);
    for (let i = 0; i < nv; i++) { out[i * 2] = agl[i]; out[i * 2 + 1] = maxAgl[i]; }
    return out;
}

export class RealMap {
    /** map: the WhipMap3D; o: { url } (where std.bin and hi/ are, ending with '/'), or { script: true, src(name) } (loadGzip) */
    constructor(map, o) {
        this.map = map;
        this.o = o;
        this.ok = false;
        this.scene = new THREE.Scene();
        this.batches = [];
        this.nodes = [];
        this.high = { ...HIGH, on: false };
        this.loaded = new Map();      // node index -> { meshes, tris, bytes }
        this.loading = new Map();     // node index -> Promise
        this.gpuBase = 0;
        this.uniforms = { uLooks: { value: 1 }, uShadeAmt: { value: 1 }, uDebug: { value: 0 },
            uRoof: { value: col(ROOF) }, uWall: { value: col(WALL) } };
        for (let i = 0; i < 3; i++) {
            this.uniforms['tLook' + i] = { value: null }; this.uniforms['uLook' + i] = { value: new THREE.Matrix3() };
        }
        this.mat = new THREE.ShaderMaterial({ uniforms: this.uniforms, vertexShader: VERT, fragmentShader: FRAG, side: THREE.DoubleSide });
        this.looks = [null, null, null];
        this.aaLooks = [null, null, null];
        this.fxaa = null;
        this.lookCams = [0, 1, 2].map(() => new THREE.OrthographicCamera());
        this.ready = this._load();
    }

    async _load() {
        const t0 = performance.now();
        // the page is given back by a message, not a timer (map3d.js's build says why: nested timers wait 4 ms each)
        let ts = t0, wake = null;
        const mc = new MessageChannel();
        mc.port1.onmessage = () => { const w = wake; wake = null; if (w) w(); };
        const breathe = async () => {
            if (performance.now() - ts > SLICE_MS) { await new Promise((r) => { wake = r; mc.port2.postMessage(0); }); ts = performance.now(); }
        };
        const { json, buf, at } = await fetchReal(this.o, 'std');
        this.meta = json;
        // parts into batches of at most 65535 vertices (16-bit indices), in file order (the file is in Morton order,
        // so a batch is a patch of the island); each node remembers its instances, to hide them for its "high" pieces
        let p = at, cur = null;
        const flush = () => { if (cur && cur.parts.length) this._batch(cur); cur = null; };
        for (const [ni, n] of json.nodes.entries()) {
            const node = { i: ni, lv: n.lv, box: n.box, hi: n.hi, inst: [], tris: 0 };
            for (const part of n.parts) {
                const d = decodePart(buf, p, part);
                p = d.next;
                if (!cur || cur.nv + part.nv > 65535) { flush(); cur = { parts: [], nv: 0, ni: 0 }; }
                cur.parts.push({ d, node, part });
                cur.nv += part.nv; cur.ni += part.nt * 3;
                node.tris += part.nt;
                await breathe();
            }
            this.nodes.push(node);
        }
        flush();
        this._water(json);
        // warm-up: the programs compiled and each batch's buffers on the GPU now, a slice each, not on the first frame
        const r = this.map.renderer, cam = this.map.camera;
        if (r.extensions.has('KHR_parallel_shader_compile')) await r.compileAsync(this.scene, cam); else r.compile(this.scene, cam);
        this.water.visible = false;
        for (const b of this.batches) {
            const n = b.mesh.instanceCount;
            for (let i = 0; i < n; i++) b.mesh.setVisibleAt(i, false);
            b.mesh.frustumCulled = false;
            r.setRenderTarget(null);
            r.render(this.scene, cam);
            for (let i = 0; i < n; i++) b.mesh.setVisibleAt(i, true);
            b.mesh.frustumCulled = true;
            await breathe();
        }
        this.water.visible = true;
        this.ok = true;
        this.stats = { loadMs: Math.round(performance.now() - t0), nodes: this.nodes.length, batches: this.batches.length,
            triangles: this.nodes.reduce((s, n) => s + n.tris, 0), gpuBytes: this.gpuBase, file: json.stats };
        return this.stats;
    }

    _batch(cur) {
        const b = new THREE.BatchedMesh(cur.parts.length, cur.nv, cur.ni, this.mat);
        b.sortObjects = false;
        b.perObjectFrustumCulled = true;
        for (const { d, node } of cur.parts) {
            const id = b.addInstance(b.addGeometry(d.geo));
            b.setMatrixAt(id, d.matrix);
            node.inst.push({ batch: this.batches.length, id });
            d.geo.dispose();
        }
        b.computeBoundingBox(); b.computeBoundingSphere();
        const g = b.geometry;
        for (const a of Object.values(g.attributes)) { this.gpuBase += a.array.byteLength; a.onUpload(releaseArray); }
        this.gpuBase += g.index.array.byteLength; g.index.onUpload(releaseIndexArray);
        this.scene.add(b);
        this.batches.push({ mesh: b });
    }

    // the sea (a plane at 0 m over the island and round it) and water.xml's lakes and rivers, flat at their levels
    _water(json) {
        const [x0, y0, x1, y1] = json.region, M = 6000;
        const quads = [[x0 - M, y0 - M, x1 + M, y1 + M, -0.05], ...json.water];
        const pos = new Float32Array(quads.length * 12), idx = [];
        quads.forEach(([a, b, c, d, z], i) => {
            pos.set([a, b, z, c, b, z, c, d, z, a, d, z], i * 12);
            idx.push(i * 4, i * 4 + 1, i * 4 + 2, i * 4, i * 4 + 2, i * 4 + 3);
        });
        const g = new THREE.BufferGeometry();
        g.setAttribute('position', new THREE.BufferAttribute(pos, 3));
        g.setAttribute('aVert', new THREE.BufferAttribute(new Int8Array(quads.length * 8), 2));    // on the ground
        g.setIndex(idx);
        this.water = new THREE.Mesh(g, this.mat);
        this.water.frustumCulled = false;
        this.water.renderOrder = -1;
        this.scene.add(this.water);
    }

    // ------------------------------------------------------------------------------------------------ high detail

    /** high: true streams SLOD1 near the camera; radius (m), maxTris (the streamed pieces' budget) */
    setDetail(d = {}) {
        for (const k of ['radius', 'maxTris', 'parallel', 'keep', 'minPxPerMetre']) if (d[k] !== undefined) this.high[k] = d[k];
        if (d.high !== undefined) this.high.on = !!d.high;
        if (!this.high.on) for (const ni of [...this.loaded.keys()]) this._unload(ni);
    }

    /** where the detail is wanted: a point and a radius (the view's own size, at most high.radius) */
    _focus() {
        const m = this.map, R = this.high.radius;
        if (m.gcam) {
            const c = m.gcam, rz = THREE.MathUtils.degToRad(c.rotZ || 0), px = THREE.MathUtils.degToRad(c.rotX ?? -90);
            const agl = Math.max(1, c.z - m.heightAt(c.x, c.y)), ahead = Math.min(800, agl * 1.5) * Math.cos(px);
            return { x: c.x - Math.sin(rz) * ahead, y: c.y + Math.cos(rz) * ahead, r: Math.min(R, Math.max(400, agl * 4)), on: true };
        }
        const v = m.view, k = v.pxPerMetre, sp = Math.max(0.2, Math.sin(THREE.MathUtils.degToRad(v.pitch ?? 90)));
        const half = Math.hypot(m.W, m.H / sp) / 2 / k;            // the view's half-diagonal on the ground, m
        return { x: v.x, y: v.y, r: Math.min(R, Math.max(250, half * 1.2)), on: k >= this.high.minPxPerMetre };
    }

    static _dist(box, x, y) {
        const dx = Math.max(box[0] - x, 0, x - box[3]), dy = Math.max(box[1] - y, 0, y - box[4]);
        return Math.hypot(dx, dy);
    }

    _stream() {
        if (!this.high.on) return;
        const f = this._focus(), R = f.r;
        // leaving: beyond keep x radius (or the view zoomed out past the point where SLOD1 shows)
        for (const ni of [...this.loaded.keys()]) {
            if (!f.on || RealMap._dist(this.nodes[ni].box, f.x, f.y) > R * this.high.keep) this._unload(ni);
        }
        if (!f.on) return;
        const want = [];
        for (const n of this.nodes) {
            if (!n.hi || this.loaded.has(n.i) || this.loading.has(n.i)) continue;
            const d = RealMap._dist(n.box, f.x, f.y);
            if (d <= R) want.push([d, n]);
        }
        want.sort((a, b) => a[0] - b[0]);
        let tris = 0;
        for (const v of this.loaded.values()) tris += v.tris;
        for (const [, n] of want) {
            if (this.loading.size >= this.high.parallel) break;
            if (tris + n.hi.tris > this.high.maxTris) break;
            tris += n.hi.tris;
            this.loading.set(n.i, this._fetchHigh(n));
        }
    }

    async _fetchHigh(n) {
        try {
            const { json, buf, at } = await fetchReal(this.o, n.hi.file.replace(/\.bin$/, ''));
            if (!this.high.on) return;
            let p = at, bytes = 0;
            const meshes = [];
            for (const part of json.parts) {
                const d = decodePart(buf, p, part);
                p = d.next;
                const mesh = new THREE.Mesh(d.geo, this.mat);
                mesh.matrixAutoUpdate = false; mesh.matrix.copy(d.matrix);
                d.geo.computeBoundingSphere();
                for (const a of Object.values(d.geo.attributes)) a.onUpload(releaseArray);
                d.geo.index.onUpload(releaseIndexArray);
                meshes.push(mesh); bytes += d.bytes;
            }
            // still wanted? (the camera may have gone on while it loaded)
            const f = this._focus();
            if (!f.on || RealMap._dist(n.box, f.x, f.y) > f.r * this.high.keep) { for (const m of meshes) m.geometry.dispose(); return; }
            for (const m of meshes) this.scene.add(m);
            for (const { batch, id } of n.inst) this.batches[batch].mesh.setVisibleAt(id, false);
            this.loaded.set(n.i, { meshes, tris: n.hi.tris, bytes });
            this.map.gen++;
            this.onChange?.();
        } catch (e) {
            console.warn('realmap: ' + n.hi.file + ': ' + e.message);
            n.hi = null;            // not again
        } finally {
            this.loading.delete(n.i);
            if (this.high.on) this._stream();
        }
    }

    _unload(ni) {
        const l = this.loaded.get(ni);
        if (!l) return;
        for (const m of l.meshes) { this.scene.remove(m); m.geometry.dispose(); }
        for (const { batch, id } of this.nodes[ni].inst) this.batches[batch].mesh.setVisibleAt(id, true);
        this.loaded.delete(ni);
        this.map.gen++;
        this.onChange?.();
    }

    // ------------------------------------------------------------------------------------------------ the look

    /** look i's target, w x h (in LOOK_STEP steps, at most `max` a side). `mip` (the spawn picker's): mipmapped and
     *  filtered along the view; one up to half as big again as asked is kept, and a new one is made a little bigger
     *  than asked (the picker's camera glides: a new texture every frame otherwise) */
    _look(i, w, h, mip = false, max = LOOK_MAX) {
        let rt = this.looks[i];
        max = Math.min(max, this.map.renderer.capabilities.maxTextureSize);
        const fit = (v, grow) => Math.min(max, Math.ceil(v * grow / LOOK_STEP) * LOOK_STEP);
        const W = fit(w, 1), H = fit(h, 1);
        if (rt && rt.texture.generateMipmaps === mip && (mip
            ? rt.width >= W && rt.height >= H && rt.width * rt.height <= 1.5 * W * H
            : rt.width === W && rt.height === H)) return rt;
        if (rt) { rt.depthTexture?.dispose(); rt.dispose(); }
        const RW = mip ? fit(w, 1.1) : W, RH = mip ? fit(h, 1.1) : H;
        rt = new THREE.WebGLRenderTarget(RW, RH, { depthBuffer: true, stencilBuffer: false, generateMipmaps: mip,
            minFilter: mip ? THREE.LinearMipmapLinearFilter : THREE.LinearFilter, magFilter: THREE.LinearFilter,
            depthTexture: new THREE.DepthTexture(RW, RH, THREE.UnsignedShortType) });
        if (mip) rt.texture.anisotropy = this.map.renderer.capabilities.getMaxAnisotropy();
        this.looks[i] = rt;
        return rt;
    }

    /** every look let go (none drawn this frame: top-down, or the classic map): the spawn picker's are big */
    releaseLooks() { for (let i = 0; i < 3; i++) this._dropLook(i); }

    /** the kept ortho look's drawing target let go, its smoothed copy kept (LOOK_KEEP_TARGET_MAX) */
    _letTargetGo() {
        this.lingerTimer = null;
        const t = this.looks[0];
        if (!t || !this.orthoLook || t.texture.generateMipmaps) return;   // gone, or the spawn picker's since
        t.depthTexture?.dispose(); t.dispose(); this.looks[0] = null;
    }

    _dropLook(i) {
        if (!this.looks[i] && !this.aaLooks[i]) return;   // (a kept ortho look may be its smoothed copy alone)
        if (i === 0) this.orthoLook = null;   // what was kept goes with it (prepare draws it again)
        this.perspKey = null;
        this.uniforms['tLook' + i].value = null;
        if (this.looks[i]) { this.looks[i].depthTexture?.dispose(); this.looks[i].dispose(); this.looks[i] = null; }
        this.aaLooks[i]?.dispose(); this.aaLooks[i] = null;
    }

    /** the look after FXAA (its edges smoothed: a texture's edges get no MSAA): a colour-only target, same size */
    _aa(i, src) {
        let rt = this.aaLooks[i];
        if (!rt || rt.width !== src.width || rt.height !== src.height) {
            rt?.dispose();
            rt = this.aaLooks[i] = new THREE.WebGLRenderTarget(src.width, src.height, { depthBuffer: false, stencilBuffer: false,
                generateMipmaps: false, minFilter: THREE.LinearFilter, magFilter: THREE.LinearFilter });
        }
        if (!this.fxaa) {
            const mat = new THREE.ShaderMaterial({ uniforms: { tSrc: { value: null }, uTexel: { value: new THREE.Vector2() } },
                vertexShader: FXAA_VERT, fragmentShader: FXAA_FRAG, depthTest: false, depthWrite: false });
            const quad = new THREE.Mesh(new THREE.PlaneGeometry(2, 2), mat);
            quad.frustumCulled = false;
            this.fxaa = { scene: new THREE.Scene().add(quad), cam: new THREE.OrthographicCamera(-1, 1, 1, -1, 0, 1), mat, quad };
        }
        this.fxaa.mat.uniforms.tSrc.value = src.texture;
        this.fxaa.mat.uniforms.uTexel.value.set(1 / src.width, 1 / src.height);
        const r = this.map.renderer;
        r.setRenderTarget(rt);
        r.render(this.fxaa.scene, this.fxaa.cam);
        return rt;
    }

    /** heights of what may be in view over an xy rectangle (the nodes' boxes there), scaled as drawn */
    _zRange(x0, y0, x1, y1) {
        let lo = Infinity, hi = -Infinity;
        for (const n of this.nodes) {
            const b = n.box;
            if (b[3] < x0 || b[0] > x1 || b[4] < y0 || b[1] > y1) continue;
            lo = Math.min(lo, b[2]); hi = Math.max(hi, b[5]);
        }
        if (!(lo < hi)) { lo = -5; hi = 50; }
        return [Math.min(lo, -1), Math.max(hi, 1)];
    }

    /** a top-down orthographic camera over the points' xy (in the frame turned by yaw), and the world -> uv matrix.
     *  margin(w, h): metres more each side [across, along], given the box's own size */
    _fit(cam, pts, yaw, margin = null) {
        const ca = Math.cos(yaw), sa = Math.sin(yaw);
        // the frame: r = (ca, sa) east-ish, f = (-sa, ca)
        let r0 = Infinity, r1 = -Infinity, f0 = Infinity, f1 = -Infinity;
        for (const [x, y] of pts) {
            const r = x * ca + y * sa, f = -x * sa + y * ca;
            r0 = Math.min(r0, r); r1 = Math.max(r1, r); f0 = Math.min(f0, f); f1 = Math.max(f1, f);
        }
        const pad = Math.max(4, (r1 - r0) * 0.01);
        r0 -= pad; r1 += pad; f0 -= pad; f1 += pad;
        if (margin) {
            const [mr, mf] = margin(r1 - r0, f1 - f0);
            r0 -= mr; r1 += mr; f0 -= mf; f1 += mf;
        }
        const rc = (r0 + r1) / 2, fc = (f0 + f1) / 2;
        cam.position.set(rc * ca - fc * sa, rc * sa + fc * ca, 20000);
        cam.up.set(-sa, ca, 0);
        cam.lookAt(cam.position.x, cam.position.y, 0);
        cam.left = r0 - rc; cam.right = r1 - rc; cam.top = f1 - fc; cam.bottom = f0 - fc;
        cam.near = 1; cam.far = 40000;
        cam.updateProjectionMatrix(); cam.updateMatrixWorld();
        // uv = ((r - r0) / (r1 - r0), (f - f0) / (f1 - f0)) with r, f linear in x, y
        const sr = 1 / (r1 - r0), sf = 1 / (f1 - f0);
        const m = new THREE.Matrix3().set(ca * sr, sa * sr, -r0 * sr, -sa * sf, ca * sf, -f0 * sf, 0, 0, 1);
        return { m, wM: r1 - r0, hM: f1 - f0 };
    }

    /** where the camera's view can meet a surface between the drawn heights zlo and zhi (and, for a perspective
     *  camera, between minDist and maxDist from it): the xy of each sample ray's stretch between those heights */
    _viewPoints(cam, zlo, zhi, maxDist = Infinity, minDist = 0) {
        const pts = [], o = new THREE.Vector3(), d = new THREE.Vector3();
        for (const nx of [-1, 0, 1]) for (const ny of [-1, 0, 1]) {
            o.set(nx, ny, -1).unproject(cam); d.set(nx, ny, 1).unproject(cam).sub(o).normalize();
            let t0 = minDist, t1 = maxDist;
            if (Math.abs(d.z) < 1e-6) {
                if (o.z < zlo || o.z > zhi) continue;
            } else {
                let ta = (zlo - o.z) / d.z, tb = (zhi - o.z) / d.z;
                if (ta > tb) [ta, tb] = [tb, ta];
                t0 = Math.max(t0, ta); t1 = Math.min(t1, tb);
            }
            if (!(t1 >= t0) || !Number.isFinite(t1)) continue;
            pts.push([o.x + d.x * t0, o.y + d.y * t0], [o.x + d.x * t1, o.y + d.y * t1]);
        }
        if (!pts.length) { const p = cam.position; pts.push([p.x - 50, p.y - 50], [p.x + 50, p.y + 50]); }
        return pts;
    }

    /** look i drawn: its texture as the shapes read it (FXAA'd; mipmapped instead with `mip`) */
    _drawLook(i, cam, rtW, rtH, mip = false, max = LOOK_MAX) {
        const m = this.map, r = m.renderer, u = m.uniforms;
        const rt = this._look(i, rtW, rtH, mip, max);
        // the 2D colours unshaded, and the classic terrain's smooth slope shade in alpha (map3d.js VERT, uLook)
        u.uTopDown.value = 1; u.uShadeAmt.value = 0; u.uLook.value = 1;
        m._only([m.terrainMesh, ...m.solidMeshes, ...m.groundMeshes, ...m.topMeshes], m.matColour, false);
        r.setRenderTarget(rt);
        r.clear(true, true, false);
        r.render(m.scene, cam);   // (three makes a mipmapped target's mipmaps as the render ends)
        u.uLook.value = 0;
        if (!mip) return this._aa(i, rt);
        this.aaLooks[i]?.dispose(); this.aaLooks[i] = null;
        return rt;
    }

    /** before a tilted frame: stream, then draw the look(s) for this camera */
    prepare() {
        const m = this.map, hs = m.hs ?? 1;
        this._stream();
        if (!m.gcam) {
            // orthographic: one look over everything the screen can show, at the screen's texels a metre (along the
            // view times sin(tilt): the ground is foreshortened there). Fitted to the heights within the view (each pass
            // the heights over the last pass's ground, until they stop growing; the heights 1.5 km round made it half as
            // big again as the screen), with a margin, and kept while the view stays inside it (LOOK_REUSE_*)
            this.perspKey = null;
            const deg = THREE.MathUtils.degToRad, dpr = m.dpr || 1;
            const yawDeg = m.view.yaw || 0;
            const bounds = (p) => {
                let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
                for (const [x, y] of p) { x0 = Math.min(x0, x); y0 = Math.min(y0, y); x1 = Math.max(x1, x); y1 = Math.max(y1, y); }
                return [x0, y0, x1, y1];
            };
            let lo = m.heightAt(m.view.x, m.view.y), hi = lo;
            let pts = this._viewPoints(m.camera, lo * hs, hi * hs);
            for (let pass = 0; pass < 4; pass++) {
                const [a, b] = this._zRange(...bounds(pts));
                if (a >= lo && b <= hi) break;
                lo = Math.min(lo, a); hi = Math.max(hi, b);
                pts = this._viewPoints(m.camera, lo * hs, hi * hs);
            }
            const k = m.view.pxPerMetre * dpr * LOOK_SCALE;
            const kf = k * Math.max(0.3, Math.sin(deg(m.view.pitch ?? 90)));
            const size = `${m.W}x${m.H}x${dpr}`;
            const L = this.orthoLook;
            const covers = (mat, x, y) => {
                const e = mat.elements, u = e[0] * x + e[3] * y + e[6], v = e[1] * x + e[4] * y + e[7];
                return u >= 0 && u <= 1 && v >= 0 && v <= 1;
            };
            const keep = L && L.size === size && L.hs === hs && L.pal === m.paletteGen
                && Math.abs(((yawDeg - L.yawDeg) % 360 + 540) % 360 - 180) < LOOK_REUSE_TURN
                && k <= L.k * 1.02 && k * LOOK_REUSE_FINER >= L.k && kf <= L.kf * 1.02 && kf * LOOK_REUSE_FINER >= L.kf
                && pts.every(([x, y]) => covers(L.m, x, y));
            if (!keep) {
                const max = Math.min(LOOK_MAX, m.renderer.capabilities.maxTextureSize);
                const margin = (w, h) => [
                    Math.max(0, Math.min(w * LOOK_MARGIN, LOOK_MARGIN_PX / k, (max / k - w) / 2 - 1 / k)),
                    Math.max(0, Math.min(h * LOOK_MARGIN, LOOK_MARGIN_PX / kf, (max / kf - h) / 2 - 1 / kf)),
                ];
                const f = this._fit(this.lookCams[0], pts, deg(yawDeg), margin);
                const tex = this._drawLook(0, this.lookCams[0], f.wM * k, f.hM * kf).texture;
                this.orthoLook = { tex, m: f.m.clone(), k, kf, yawDeg, size, hs, pal: m.paletteGen };
                const t = this.looks[0];
                clearTimeout(this.lingerTimer);
                if (t.width * t.height > LOOK_KEEP_TARGET_MAX) this.lingerTimer = setTimeout(() => this._letTargetGo(), LOOK_TARGET_LINGER_MS);
                this.lookDraws = (this.lookDraws || 0) + 1;
            }
            this.uniforms.tLook0.value = this.orthoLook.tex;
            this.uniforms.uLook0.value.copy(this.orthoLook.m);
            this.uniforms.uLooks.value = 1;
            this._dropLook(1); this._dropLook(2);
        } else {
            // perspective (the spawn picker): drawn again only when the camera, the canvas, the heights' scale, the
            // palette or the detail changed (a frame for a line or a streamed piece keeps them)
            this.orthoLook = null;
            const key = [m.W, m.H, m.dpr, hs, m.paletteGen, this.high.on, ...m.camera.projectionMatrix.elements,
                ...m.camera.matrixWorld.elements].join();
            if (key !== this.perspKey || !this.looks[0]) {
                this._perspLooks();
                this.perspKey = key;
                this.lookDraws = (this.lookDraws || 0) + 1;
            }
        }
        m.uniforms.uTopDown.value = 0; m.uniforms.uShadeAmt.value = 1;
        this.uniforms.uShadeAmt.value = 1;
        this.scene.scale.set(1, 1, hs); this.scene.updateMatrixWorld();
    }

    /** the spawn picker's looks, for its perspective camera */
    _perspLooks() {
        const m = this.map;
        // perspective (the spawn picker): looks out to growing distances, finest first, each over its own band of
        // the view (from just inside where the finer one ends) and fitted to the heights within its own footprint.
        // Each is sized to PERSP_QUALITY's texels for each of the screen's pixels where its band starts
        // (foreshortened along the view as the ground is there) and mipmapped for the rest of it, within the
        // three's budget. They were 1024 a side whatever the screen, each fitted to the heights 9 km round (a far
        // mountain made it far bigger than the ground it showed): on a 1440p screen a texel was spread over two or
        // three pixels, the roads soft and stepped
        const [texels, screens] = PERSP_QUALITY[this.high.on ? 'high' : 'medium'];
        const c = m.gcam, deg = THREE.MathUtils.degToRad;
        const agl = Math.max(1, c.z - m.heightAt(c.x, c.y));
        const yaw = deg(c.rotZ || 0), fov = c.fov || 50, dpr = m.dpr || 1;
        const [zlo, zhi] = this._zRange(c.x - PERSP_FAR_M, c.y - PERSP_FAR_M, c.x + PERSP_FAR_M, c.y + PERSP_FAR_M);
        const dists = [...PERSP_CASCADES.map(([min, k]) => Math.max(min, agl * k)), PERSP_FAR_M];
        // the nearest ground in the picture: along its bottom edge (straight down if that looks past straight down)
        const nearest = agl / Math.sin(deg(Math.max(3, Math.min(90, -(c.rotX ?? -90) + fov / 2))));
        const looks = dists.map((far, i) => {
            const near = i ? dists[i - 1] * 0.9 : 0;
            let lo = zlo, hi = zhi, pts;
            for (let pass = 0; pass < 3; pass++) {
                pts = this._viewPoints(m.camera, lo, hi, far, near);
                if (pass === 2) break;
                let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
                for (const [x, y] of pts) { x0 = Math.min(x0, x); y0 = Math.min(y0, y); x1 = Math.max(x1, x); y1 = Math.max(y1, y); }
                [lo, hi] = this._zRange(x0, y0, x1, y1);
            }
            const f = this._fit(this.lookCams[i], pts, yaw);
            const at = Math.max(nearest, near);
            const k = m.H * dpr / (2 * at * Math.tan(deg(fov / 2))) * texels;
            return { f, w: f.wM * k, h: f.hM * k * Math.max(0.2, Math.min(1, agl / at)) };
        });
        // all three scaled down alike until they fit the budget (as _look will size them: in steps, at most max)
        const max = Math.min(PERSP_LOOK_MAX, m.renderer.capabilities.maxTextureSize);
        const side = (v) => Math.min(max, Math.ceil(Math.max(LOOK_STEP, v) / LOOK_STEP) * LOOK_STEP);
        const budget = screens * m.W * m.H * dpr * dpr;
        let s = 1;
        while (s > 0.05 && looks.reduce((t, l) => t + side(l.w * s) * side(l.h * s), 0) > budget) s *= 0.95;
        looks.forEach(({ f, w, h }, i) => {
            this.uniforms['tLook' + i].value = this._drawLook(i, this.lookCams[i], side(w * s), side(h * s), true, max).texture;
            this.uniforms['uLook' + i].value.copy(f.m);
        });
        this.uniforms.uLooks.value = dists.length;
    }

    /** the tilted frame's real shapes (into whatever target is set) */
    draw() { this.map.renderer.render(this.scene, this.map.camera); }

    info() {
        let tris = 0, bytes = 0;
        for (const v of this.loaded.values()) { tris += v.tris; bytes += v.bytes; }
        // colour 4 bytes a texel (a third more with mipmaps) + depth 2; an FXAA'd copy 4
        const lookBytes = this.looks.reduce((s, rt) => s + (rt ? rt.width * rt.height * (rt.texture.generateMipmaps ? 4 * 4 / 3 + 2 : 6) : 0), 0)
            + this.aaLooks.reduce((s, rt) => s + (rt ? rt.width * rt.height * 4 : 0), 0);
        return { ...this.stats, high: this.high.on, highPieces: this.loaded.size, highLoading: this.loading.size,
            highTriangles: tris, highGpuBytes: bytes, lookGpuBytes: lookBytes, lookDraws: this.lookDraws || 0,
            lookSize: this.looks.map((rt, i) => { const t = rt || this.aaLooks[i]; return t ? `${t.width}x${t.height}` : '-'; }).join(' ') };
    }

    dispose() {
        for (const ni of [...this.loaded.keys()]) this._unload(ni);
        for (const b of this.batches) b.mesh.dispose();
        this.water?.geometry.dispose();
        this.mat.dispose();
        clearTimeout(this.lingerTimer);
        for (let i = 0; i < 3; i++) this._dropLook(i);
        if (this.fxaa) { this.fxaa.mat.dispose(); this.fxaa.quad.geometry.dispose(); this.fxaa = null; }
    }
}
