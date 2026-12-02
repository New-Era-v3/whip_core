// ========================================
// THE HINT CAPSULE — what the player is doing, bottom centre (css/ui.css §9 has the look)
// ========================================
//
// One capsule built of the player capsule's own parts (.sh-capsule, .sh-stat discs). It holds parts side by side,
// each a disc and its words, always in this order:
//
//     fail     a bar or mode stopped by something the player did not choose: red, for a moment
//     conv     a conversation on the screen: a line and its answers (js/conversation-screen.js draws it: setPartNode)
//     bar      UI.Progress
//     text     UI.ShowText: a resource's controls or words
//     server   ShowPlayerText: the server's words, and its countdown
//     items    item notices, one at a time on a reel (itemNotice, below)
//     hotbar   js/hotbar.js puts its discs in the last place while it is up (hotbarSlot)
//
// The first part leads; text and server words after it are dimmed and show their title only. When one row is wider
// than ROOM of the screen, the parts move into two lines: the top line takes the larger half, two full lines line up
// in columns, and a shorter second line is centred. It goes back to one row only once that has fitted for
// COLLAPSE_MS, so a part coming and going does not make it jump.
//
// Every change moves rather than jumps (change, flip): the capsule eases to its new size, the parts slide from where
// they were, a new part grows in and a part that goes fades out where it stood.
//
// Text asked for at the top ('top') gets a capsule of its own there, laid out the same way.
//
// Callers write their controls as one string: "[E] Place Burger  |  [Scroll] Rotate  |  [C] Cancel", {pad:a} for a
// button. The first control is the title, the rest a row under it. With no icon named, the disc takes the first
// control's key ("E", or a pad's A in its colour); with no key either, an hourglass for a bar and an "i" for words.
// `tone: 'warn'` turns the ring amber. A bar fills the disc and a track under the title; a bar done with an item
// shows the item's picture in the disc, and only the track fills.

import { NuiRouter } from './router.js';
import { escapeHtml as esc, setItemImage } from './utils.js';
import { getItemDefs } from './core/item-defs.js';
import { withPadGlyphs } from './pad-glyphs.js';

const root = document.getElementById('ui-drawtext');

const ORDER = ['fail', 'conv', 'bar', 'text', 'server', 'items', 'hotbar'];
const ROOM = 0.6;            // of the window's width: about the room between the player capsule and the speedometer
const SEP_W = 41;            // css: .dt-sep and its margins
const COLLAPSE_MS = 2000;
const FAIL_MS = 2600;
const MOVE_MS = 300;         // css: .dt-cap.dt-sizing, .dt-part.dt-slide

/** [pos] = { pos, el, lines, parts: Map(kind → { cell, key }), slot, two, before, timers..., arranged } */
const caps = { bottom: null, top: null };
const listeners = [];
let failTimer = null;

function div(cls) {
    const d = document.createElement('div');
    d.className = cls;
    return d;
}

// ---- drawing one part ----

/** A pad button's colour, for its ring when the disc shows it (html/img/pad's own colours). */
const DT_PAD_RING = { a: 'var(--ui-success)', b: 'var(--ui-error)', x: 'var(--ui-accent)', y: 'var(--ui-warning)' };

/** One control as HTML: escaped first, so only a known button or a short [Key] becomes markup. */
function dtPart(part) {
    return withPadGlyphs(esc(part), 'ui-padglyph').replace(/\[([^\[\]\s]{1,12})\]/g, '<kbd class="dt-key">$1</kbd>');
}

/** What the disc shows: { html, letter, ring, lead }, `lead` being the first control less the key the disc took. */
function dtDisc(lead, icon, hasBar) {
    const glyphs = (window.WhipGlyphs && window.WhipGlyphs.glyphs) || {};
    const has = (name) => !!name && Object.prototype.hasOwnProperty.call(glyphs, name);
    if (has(icon)) return { html: glyphs[icon], lead: lead };
    let m = /^\s*\{pad:([a-z]+)\}\s*/.exec(lead);
    if (m && DT_PAD_RING[m[1]]) {
        return { html: esc(m[1].toUpperCase()), letter: true, ring: DT_PAD_RING[m[1]], lead: lead.slice(m[0].length) };
    }
    m = /^\s*\[([^\[\]\s]{1,3})\]\s*/.exec(lead);
    if (m) return { html: esc(m[1]), letter: true, lead: lead.slice(m[0].length) };
    if (hasBar && has('timer')) return { html: glyphs.timer, lead: lead };
    return { html: 'i', letter: true, lead: lead };
}

/** A part's inside: its disc, and the controls beside it. `fail`: the failure's cross. `item`: a bar's item, its
 *  picture in the disc (dtItemPicture puts it in). */
function dtInside(text, icon, tone, hasBar, fail, item) {
    const parts = String(text).split(/\s+\|\s+/);
    const d = fail ? dtDisc(parts[0], 'fail', false) : dtDisc(parts[0], icon, hasBar);
    const ring = tone === 'warn' ? 'var(--ui-warning)' : d.ring;
    const pic = !!item && !fail;
    let html = '<div class="sh-stat dt-disc' + (tone === 'warn' ? ' dt-warn' : '') + (pic ? ' dt-item' : '') + '"'
        + (ring ? ' style="--dt-ring: ' + ring + '"' : '') + '>'
        + '<div class="sh-disc">' + (pic ? '' : '<div class="sh-fill"></div>') + '</div>'
        + (pic ? '<img class="dt-img" alt="" draggable="false">' : '')
        + '<div class="sh-icon' + (d.letter ? ' dt-letter' : '') + '">'
        + (d.letter ? '<span class="cap-bubble-glyph">' + d.html + '</span>' : d.html) + '</div></div>'
        + '<div class="dt-body"><div class="dt-title">' + dtPart(d.lead) + '</div>'
        + (hasBar ? '<div class="dt-bar"><span></span></div>' : '');
    if (parts.length > 1) {
        html += '<div class="dt-row">' + parts.slice(1).map((p) => '<span class="dt-item">' + dtPart(p) + '</span>').join('') + '</div>';
    }
    return html + '</div>';
}

/** An item's picture into a disc, as the hotbar draws it. One with no picture (missing.png) shows the disc's glyph
 *  instead (.dt-no-art). */
function dtItemPicture(cell, item) {
    const disc = cell.querySelector('.dt-item');
    const img = disc && disc.querySelector('.dt-img');
    if (!img) return;
    img.addEventListener('load', () => {
        disc.classList.toggle('dt-no-art', /(^|\/)missing\.png$/.test(img.getAttribute('src') || ''));
    });
    setItemImage(img, item);
}

// ---- the capsules ----

function announce() {
    for (const fn of listeners) {
        try { fn(); } catch (e) { console.error('[hint] listener:', e); }
    }
}

/** The capsule at `pos`, made (or brought back from fading out) if need be. */
function capAt(pos) {
    let c = caps[pos];
    if (c) {
        if (c.hideTimer) {
            clearTimeout(c.hideTimer);
            c.hideTimer = null;
            c.el.classList.add('shown');
            announce();
        }
        return c;
    }
    const el = div('sh-capsule dt-cap dt-at-' + pos);
    const lines = div('dt-lines');
    el.appendChild(lines);
    c = { pos, el, lines, parts: new Map(), slot: null, two: false, before: null, arranged: '',
        collapseTimer: null, hideTimer: null, moveTimer: null };
    if (pos === 'bottom') {
        // The hotbar's place. Its discs coming and going changes the layout (hotbar.js says first: hintWillChange).
        c.slot = div('dt-part dt-hotbar-slot');
        new MutationObserver(() => change(c)).observe(c.slot, { childList: true });
    }
    caps[pos] = c;
    root.appendChild(el);
    root.style.display = 'block';
    requestAnimationFrame(() => {
        if (caps[pos] === c && !c.hideTimer) c.el.classList.add('shown');
    });
    announce();
    return c;
}

/** Nothing left in it: it fades out as it stands, then goes. */
function hideIfEmpty(c) {
    if (c.parts.size || c.hideTimer) return;
    c.el.classList.remove('shown');
    announce();
    c.hideTimer = setTimeout(() => {
        c.hideTimer = null;
        if (c.parts.size) return;
        clearTimeout(c.collapseTimer);
        clearTimeout(c.moveTimer);
        c.el.remove();
        caps[c.pos] = null;
        if (!caps.bottom && !caps.top) root.style.display = 'none';
    }, 250);
}

/** The cells in order: each part's, and the hotbar's place while its discs are in it. */
function cellsOf(c) {
    const cells = [];
    for (const kind of ORDER) {
        if (kind === 'hotbar') {
            if (c.slot && c.slot.firstChild) cells.push(c.slot);
        } else if (c.parts.has(kind)) {
            cells.push(c.parts.get(kind).cell);
        }
    }
    return cells;
}

/** The cells into lines: one (`top` 0) or two, the first `top` on top. Only rebuilt when the arrangement changes,
 *  so a layout that moves nothing does not restart a part's animations. */
function arrange(c, cells, top) {
    const groups = top ? [cells.slice(0, top), cells.slice(top)] : [cells];
    const sig = groups.map((g) => g.map((cell) => cell.className.split(' ')[1]).join(',')).join('|');
    if (sig === c.arranged && cells.every((cell) => cell.parentNode && cell.parentNode.parentNode === c.lines)) return;
    c.arranged = sig;
    c.lines.textContent = '';
    groups.forEach((g, gi) => {
        if (gi > 0) c.lines.appendChild(div('dt-line-rule'));
        const line = div('dt-line');
        g.forEach((cell, i) => {
            if (i > 0) line.appendChild(div('dt-sep'));
            line.appendChild(cell);
        });
        c.lines.appendChild(line);
    });
    c.el.classList.toggle('dt-two', !!top);
}

/** One row, or two lines when one is too wide (see the top of this file). */
function layout(c) {
    const cells = cellsOf(c);
    cells.forEach((cell, i) => {
        cell.classList.toggle('dt-joined', i > 0);
        cell.style.minWidth = '';
    });
    c.el.classList.toggle('dt-fail', c.parts.has('fail'));
    if (cells.length < 2) {
        clearTimeout(c.collapseTimer);
        c.collapseTimer = null;
        c.two = false;
        arrange(c, cells, 0);
    } else {
        // As it stands first, so a new cell can be measured.
        arrange(c, cells, c.two ? Math.ceil(cells.length / 2) : 0);
        const cs = getComputedStyle(c.el);
        let total = parseFloat(cs.paddingLeft) + parseFloat(cs.paddingRight);
        cells.forEach((cell, i) => { total += cell.offsetWidth + (i > 0 ? SEP_W : 0); });
        const zoom = parseFloat(getComputedStyle(root).zoom) || 1;
        if (total > (window.innerWidth * ROOM) / zoom) {
            clearTimeout(c.collapseTimer);
            c.collapseTimer = null;
            c.two = true;
        } else if (c.two && !c.collapseTimer) {
            c.collapseTimer = setTimeout(() => {
                c.collapseTimer = null;
                change(c, () => { c.two = false; });
            }, COLLAPSE_MS);
        }
        const top = c.two ? Math.ceil(cells.length / 2) : 0;
        arrange(c, cells, top);
        // Two full lines line up in columns.
        if (top && cells.length === top * 2) {
            for (let i = 0; i < top; i++) {
                const w = Math.max(cells[i].offsetWidth, cells[i + top].offsetWidth) + 'px';
                cells[i].style.minWidth = w;
                cells[i + top].style.minWidth = w;
            }
        }
    }
    // The hotbar's discs end a single row: the capsule's end padding is theirs (inventory.css .hb-merged).
    c.el.classList.toggle('hb-merged', !c.two && !!(c.slot && c.slot.firstChild && c.slot.isConnected));
}

// ---- moving, not jumping ----

/** Where a capsule and its parts are seen now, for a change to move from. Null while it is not on screen. Sizes in
 *  the capsule's own px; places as the screen has them, `ratio` turning those into its px (it is zoomed). */
function snapshot(c) {
    if (!c.el.isConnected || !c.el.classList.contains('shown')) return null;
    const box = c.el.getBoundingClientRect();
    const cells = new Map();
    c.lines.querySelectorAll('.dt-part').forEach((cell) => cells.set(cell, cell.getBoundingClientRect()));
    return { at: performance.now(), w: c.el.offsetWidth, h: c.el.offsetHeight,
        ratio: c.el.offsetWidth ? box.width / c.el.offsetWidth : 1, cells };
}

/** Called just before something outside this file changes a capsule: the hotbar's discs coming or going. With
 *  `leaving`, they are about to go: a copy of them fades where they stood. */
export function hintWillChange(leaving) {
    const c = caps.bottom;
    if (!c) return;
    c.before = snapshot(c);
    c.leaving = null;
    if (leaving && c.before && c.before.cells.has(c.slot)) {
        const copy = c.slot.cloneNode(true);
        copy.querySelectorAll('[id]').forEach((n) => n.removeAttribute('id'));
        c.before.cells.set(copy, c.before.cells.get(c.slot));
        c.leaving = copy;
    }
}

/** Change a capsule: `mutate` does it (a part it takes out goes in `gone`), the layout follows, and everything moves
 *  there from where it was. */
function change(c, mutate) {
    const fresh = c.before && performance.now() - c.before.at < 250 ? c.before : null;
    const before = fresh || snapshot(c);
    const gone = fresh && c.leaving ? [c.leaving] : [];
    c.before = null;
    c.leaving = null;
    if (mutate) mutate(gone);
    layout(c);
    if (before) flip(c, before, gone);
    else gone.forEach((cell) => cell.remove());
}

/** From `before` to now: the capsule eases from its old size, each part slides from its old place (laid out in the
 *  old size, so the two motions add up to exactly the new place), a new one grows in, a gone one fades where it was. */
function flip(c, before, gone) {
    const el = c.el;
    clearTimeout(c.moveTimer);
    el.classList.remove('dt-sizing');
    el.style.width = el.style.height = '';
    const w = el.offsetWidth, h = el.offsetHeight;
    el.style.width = before.w + 'px';
    el.style.height = before.h + 'px';
    const box = el.getBoundingClientRect();
    const r = before.ratio || 1;

    const moving = [];
    c.lines.querySelectorAll('.dt-part').forEach((cell) => {
        cell.classList.remove('dt-slide');
        cell.style.transform = '';
        const was = before.cells.get(cell);
        if (!was) {
            // A failure has its own entrance (css §9 dtFail*).
            if (!cell.classList.contains('dt-fail')) {
                cell.classList.add('dt-enter');
                moving.push(cell);
            }
            return;
        }
        const now = cell.getBoundingClientRect();
        const dx = (was.left - now.left) / r, dy = (was.top - now.top) / r;
        if (Math.abs(dx) < 0.5 && Math.abs(dy) < 0.5) return;
        cell.style.transform = 'translate(' + dx + 'px, ' + dy + 'px)';
        moving.push(cell);
    });
    for (const cell of gone) {
        const was = before.cells.get(cell);
        if (!was) { cell.remove(); continue; }
        cell.classList.remove('dt-slide', 'dt-enter');
        cell.style.transform = '';
        cell.classList.add('dt-ghost');
        cell.style.left = (was.left - box.left) / r - el.clientLeft + 'px';
        cell.style.top = (was.top - box.top) / r - el.clientTop + 'px';
        el.appendChild(cell);
    }

    void el.offsetWidth;
    if (w !== before.w || h !== before.h) el.classList.add('dt-sizing');
    el.style.width = w + 'px';
    el.style.height = h + 'px';
    for (const cell of moving) {
        cell.classList.add('dt-slide');
        cell.classList.remove('dt-enter');
        cell.style.transform = '';
    }
    for (const cell of gone) {
        if (!cell.isConnected) continue;
        cell.classList.add('dt-gone');
        setTimeout(() => cell.remove(), MOVE_MS);
    }
    c.moveTimer = setTimeout(() => {
        el.classList.remove('dt-sizing');
        el.style.width = el.style.height = '';
        c.lines.querySelectorAll('.dt-slide').forEach((cell) => cell.classList.remove('dt-slide'));
    }, MOVE_MS + 40);
}

/** A part, made if it is new. */
function partAt(kind, pos) {
    const other = caps[pos === 'top' ? 'bottom' : 'top'];
    if (other && other.parts.has(kind)) removePart(kind, other);
    const c = capAt(pos);
    let part = c.parts.get(kind);
    if (!part) {
        part = { cell: div('dt-part dt-part-' + kind), key: '' };
        c.parts.set(kind, part);
    }
    return { c, part };
}

// ---- the API ----

/**
 * Show or change a part. `o`: { text, position ('bottom' | 'top', text and server words only), pct (0-100),
 * icon, tone, bar (a value was given: 0 is one), item ({ item, metadata }, a bar's) }.
 * Only a change of what it says redraws it: the hold-E respawn calls this every frame with a new fill.
 */
export function setPart(kind, o) {
    o = o || {};
    const pos = (kind === 'text' || kind === 'server') && o.position === 'top' ? 'top' : 'bottom';
    const { c, part } = partAt(kind, pos);
    const key = String(o.text) + '\u0000' + (o.icon || '') + '\u0000' + (o.tone || '') + '\u0000' + (o.bar ? 1 : 0)
        + '\u0000' + (o.item ? o.item.item + JSON.stringify(o.item.metadata || null) : '');
    if (key !== part.key || !part.cell.isConnected) {
        change(c, () => {
            if (key === part.key) return;
            // dtInside escapes every word it is given (dtPart, dtDisc); the rest is fixed markup and glyphs.js's drawings.
            part.cell.innerHTML = dtInside(o.text, o.icon, o.tone, !!o.bar, false, o.item);
            if (o.item) dtItemPicture(part.cell, o.item);
            part.key = key;
        });
    }
    setPartFill(kind, o.pct);
}

/**
 * Show or change a part its own module draws (at the bottom): `node` is its inside, kept by that module, and `fill`
 * puts what it says into it, run here between where everything was and the new layout, so the capsule moves to fit
 * rather than jumps. A change that keeps its size (a selection moving) is made on the node with no call.
 */
export function setPartNode(kind, node, fill) {
    const { c, part } = partAt(kind, 'bottom');
    change(c, () => {
        if (typeof fill === 'function') fill();
        if (part.cell.firstChild !== node || part.cell.childNodes.length !== 1) {
            part.cell.textContent = '';
            part.cell.appendChild(node);
        }
        part.key = '';
    });
}

/** Move only a part's fill: its disc and its track (css §9 --dt-p). Called per frame by a bar. */
export function setPartFill(kind, pct) {
    for (const c of [caps.bottom, caps.top]) {
        const part = c && c.parts.get(kind);
        if (part) part.cell.style.setProperty('--dt-p', String(Math.max(0, Math.min(100, Number(pct) || 0)) / 100));
    }
}

/** Take a part away: it fades where it stands while the rest move up. With the last one, the capsule goes. */
export function removePart(kind, only) {
    for (const c of only ? [only] : [caps.bottom, caps.top]) {
        if (!c || !c.parts.has(kind)) continue;
        const cell = c.parts.get(kind).cell;
        if (c.parts.size === 1) {
            c.parts.delete(kind);
            hideIfEmpty(c);
            continue;
        }
        change(c, (gone) => {
            c.parts.delete(kind);
            gone.push(cell);
        });
    }
}

/**
 * Something the player did not choose stopped a bar or a mode: a red part for a moment, with `why` as its title and
 * what stopped under it. A bar's turns red where it stands: the red rises in its disc from where it had filled to.
 */
export function failPart(why, what, ms) {
    const label = String(what || '').replace(/(\.\.\.|…)\s*$/, '').trim();
    const bar = caps.bottom && caps.bottom.parts.get('bar');
    const from = bar ? parseFloat(bar.cell.style.getPropertyValue('--dt-p')) || 0 : 0;
    const { c, part } = partAt('fail', 'bottom');
    change(c, () => {
        if (bar) {
            bar.cell.remove();
            c.parts.delete('bar');
        }
        // A second failure plays the swap (and the capsule's shake) again.
        part.cell.classList.remove('dt-fail');
        c.el.classList.remove('dt-fail');
        part.cell.innerHTML = dtInside(String(why) + (label ? '  |  ' + label : ''), null, null, false, true, null);   // escaped (dtInside)
        part.key = '';
        part.cell.style.setProperty('--dt-from', String(Math.max(0, Math.min(1, from))));
        void c.el.offsetWidth;
        part.cell.classList.add('dt-fail');
    });
    if (failTimer) clearTimeout(failTimer);
    failTimer = setTimeout(() => {
        failTimer = null;
        removePart('fail');
    }, Math.max(500, Number(ms) || FAIL_MS));
}

/** Where the hotbar's discs go while the capsule is up at the bottom, or null. */
export function hotbarSlot() {
    const c = caps.bottom;
    return c && !c.hideTimer ? c.slot : null;
}

/** Run `fn` whenever a capsule comes or goes. */
export function onHintChange(fn) {
    if (typeof fn === 'function') listeners.push(fn);
}

window.addEventListener('resize', () => {
    if (caps.bottom) layout(caps.bottom);
    if (caps.top) layout(caps.top);
});

// ========================================
// ITEM NOTICES — what the player got or lost, on a reel
// ========================================
//
// server/item_notices.lua says what changed (whip_core:item:added / :removed, so every way an item comes or goes).
// It shows as one part: the item's picture in the disc, ringed, and its name and how many, in green (got) or red
// (lost), for ITEM_MS. Several in a row take turns on the same part: when one's time is up it rolls down to the next,
// the new one dropping in from the top with a little spring, like one pull of a slot machine's lever. The same item
// again while it shows or waits adds to its count; while it shows, its words bump and its time starts again. A name
// too long for the part holds still for ITEM_MS, scrolls to its end, rests ITEM_MS, then the next comes.

const ITEM_MS = 2000;
const ROLL_MS = 460;          // css: .dt-reel-strip.rolling, the words' delay included
const SCROLL_EM = 3.5;        // a long name's scroll, the words' own size a second
const BUMP_MS = 400;          // css: .dt-reel-word.dt-bump
const MAX_WAITING = 5;

/** phase: 'roll' (rolling in), 'hold' (its time), 'still' / 'scroll' / 'end' (a long name's). */
const reel = { cur: null, waiting: [], timer: null, phase: '' };

/** "Burger x2". */
function itemWords(e) {
    return e.name + ' x' + e.amount.toLocaleString('en-US');
}

/** The items part and its two reels: the picture's, in the disc, and the words'. */
function itemsPart() {
    const { c, part } = partAt('items', 'bottom');
    if (!part.key) {
        part.key = 'items';
        // Fixed markup: the faces go in by textContent (itemFaces).
        part.cell.innerHTML = '<div class="sh-stat dt-disc dt-item dt-reel-disc"><div class="sh-disc"></div>'
            + '<div class="dt-reel-pics"><div class="dt-reel-strip"></div></div></div>'
            + '<div class="dt-body"><div class="dt-title dt-reel-words"><div class="dt-reel-strip"></div></div></div>';
    }
    return { c, part, disc: part.cell.querySelector('.dt-reel-disc'), box: part.cell.querySelector('.dt-reel-words'),
        pics: part.cell.querySelector('.dt-reel-pics .dt-reel-strip'),
        words: part.cell.querySelector('.dt-reel-words .dt-reel-strip') };
}

/** One item's picture and words, for the reels. */
function itemFaces(e) {
    const pic = div('dt-reel-pic');
    const img = document.createElement('img');
    img.alt = '';
    img.draggable = false;
    setItemImage(img, { item: e.item });
    // A satellite's item the page has no definition for yet: the server's own answer for its picture.
    const defs = getItemDefs();
    if (!(defs && defs[e.item]) && e.img) img.src = e.img;
    pic.appendChild(img);
    const words = div('dt-reel-word ' + (e.added ? 'dt-got' : 'dt-lost'));
    const span = document.createElement('span');
    span.textContent = itemWords(e);
    words.appendChild(span);
    e.wordsEl = span;
    return { pic, words };
}

/** Show `e` now: straight in, or rolled in over the one showing. Its ring takes its colour. */
function showItem(e) {
    const { c, disc, box, pics, words } = itemsPart();
    const faces = itemFaces(e);
    disc.style.setProperty('--dt-ring', e.added ? 'var(--ui-success)' : 'var(--ui-error)');
    reel.cur = e;
    if (!pics.children.length) {
        change(c, () => {
            pics.replaceChildren(faces.pic);
            words.replaceChildren(faces.words);
        });
        holdItem(e);
        return;
    }
    // On top of the one showing, the strip lifted by one face; the part takes the new words' width at once, so the
    // capsule moves once. Then the strip drops, and the old face goes.
    reel.phase = 'roll';
    change(c, () => {
        for (const [strip, face] of [[pics, faces.pic], [words, faces.words]]) {
            strip.classList.remove('rolling');
            strip.prepend(face);
            strip.style.transform = 'translateY(-50%)';
        }
        box.style.width = e.wordsEl.offsetWidth + 'px';
    });
    for (const strip of [pics, words]) {
        void strip.offsetWidth;
        strip.classList.add('rolling');
        strip.style.transform = 'translateY(0)';
    }
    reel.timer = setTimeout(() => {
        change(c, () => {
            for (const strip of [pics, words]) {
                strip.classList.remove('rolling');
                while (strip.children.length > 1) strip.lastElementChild.remove();
                strip.style.transform = '';
            }
            box.style.width = '';
        });
        holdItem(e);
    }, ROLL_MS);
}

/** How far a name runs past its part. */
function overOf(e, box) {
    return e.wordsEl ? e.wordsEl.offsetWidth - box.clientWidth : 0;
}

/** Its time: ITEM_MS, or for a name too long for the part, still, scroll, still. */
function holdItem(e) {
    const { box } = itemsPart();
    if (overOf(e, box) <= 1) {
        reel.phase = 'hold';
        reel.timer = setTimeout(nextItem, ITEM_MS);
        return;
    }
    reel.phase = 'still';
    box.classList.add('dt-long');
    reel.timer = setTimeout(() => scrollItem(e), ITEM_MS);
}

function scrollItem(e) {
    const { box } = itemsPart();
    const over = overOf(e, box);
    const ms = Math.round(over / (parseFloat(getComputedStyle(box).fontSize) * SCROLL_EM) * 1000);
    reel.phase = 'scroll';
    box.classList.add('dt-moving');
    e.wordsEl.style.transitionDuration = ms + 'ms';
    e.wordsEl.style.transform = 'translateX(' + -over + 'px)';
    reel.timer = setTimeout(() => {
        reel.phase = 'end';
        box.classList.add('dt-at-end');
        reel.timer = setTimeout(nextItem, ITEM_MS);
    }, ms);
}

/** The one showing has had its time: the next rolls in, or the part goes. */
function nextItem() {
    reel.timer = null;
    reel.phase = '';
    const c = caps.bottom;
    const part = c && c.parts.get('items');
    if (part) part.cell.querySelector('.dt-reel-words').classList.remove('dt-long', 'dt-moving', 'dt-at-end');
    const next = reel.waiting.shift();
    if (next) {
        showItem(next);
        return;
    }
    reel.cur = null;
    removePart('items');
}

/** More of the one showing: the words bump, and its time starts again (a long name's still or rest). */
function topUp(e) {
    const { c, box } = itemsPart();
    change(c, () => {
        if (e.wordsEl) e.wordsEl.textContent = itemWords(e);
        if (reel.phase === 'roll') box.style.width = e.wordsEl.offsetWidth + 'px';
    });
    const word = e.wordsEl && e.wordsEl.parentNode;
    if (word) {
        word.classList.remove('dt-bump');
        void word.offsetWidth;
        word.classList.add('dt-bump');
        if (reel.phase !== 'roll') {
            box.classList.add('dt-bumping');
            clearTimeout(reel.bumpTimer);
            reel.bumpTimer = setTimeout(() => box.classList.remove('dt-bumping'), BUMP_MS);
        }
    }
    if (reel.phase === 'hold' || reel.phase === 'end') {
        clearTimeout(reel.timer);
        if (reel.phase === 'end') {
            // A longer count runs further: to its new end.
            e.wordsEl.style.transitionDuration = '300ms';
            e.wordsEl.style.transform = 'translateX(' + -Math.max(0, overOf(e, box)) + 'px)';
        }
        reel.timer = setTimeout(nextItem, ITEM_MS);
    } else if (reel.phase === 'still') {
        clearTimeout(reel.timer);
        reel.timer = setTimeout(() => scrollItem(e), ITEM_MS);
    }
}

/** server/item_notices.lua's word: { item, name, img, amount, added }. */
function itemNotice(d) {
    if (!d || typeof d.item !== 'string') return;
    const added = d.added !== false;
    const amount = Math.max(1, Math.floor(Number(d.amount) || 1));
    const key = d.item + (added ? '|+' : '|-');
    const defs = getItemDefs();
    const name = String(d.name || (defs && defs[d.item] && defs[d.item].name) || d.item);

    const cur = reel.cur;
    if (cur && cur.key === key) {
        cur.amount += amount;
        topUp(cur);
        return;
    }
    const waiting = reel.waiting.find((e) => e.key === key);
    if (waiting) {
        waiting.amount += amount;
        return;
    }
    const e = { key, item: d.item, name, img: typeof d.img === 'string' ? d.img : null, amount, added };
    if (!cur) {
        showItem(e);
        return;
    }
    reel.waiting.push(e);
    while (reel.waiting.length > MAX_WAITING) reel.waiting.shift();
}

NuiRouter.register('itemNotice', itemNotice);
