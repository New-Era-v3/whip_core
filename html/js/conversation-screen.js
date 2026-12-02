// ========================================
// A CONVERSATION ON THE SCREEN — a line and up to four answers, bottom centre (css/ui.css §9 has the look)
// ========================================
//
// A conversation with no speaker (server/conversations.lua `screen`: the Director's Multiple Choice), drawn as the NPC
// dialog capsule laid flat, a part of the bottom hint capsule (hint.js `conv`) so the hotbar and bars sit beside it.
// It takes no keys: client/conversations.lua's prompt does, and says where the selection is (convScreenSel).

import { NuiRouter } from './router.js';
import { setPartNode, removePart } from './hint.js';

const MAX_OPTIONS = 4;
const LONG_LINE = 160;   // letters: a longer line is set a size smaller, so the box stays a box and not a page

const box = document.createElement('div');
box.className = 'cs-box';
let shown = false;

function el(tag, cls, text) {
    const e = document.createElement(tag);
    e.className = cls;
    if (text != null) e.textContent = text;   // text only, never markup
    return e;
}

/** Light answer `sel` (1-4); 0 lights none (an answer waiting for the server). */
function select(sel) {
    box.querySelectorAll('.cs-opt').forEach((o, i) => o.classList.toggle('cs-sel', i + 1 === sel));
}

/** d = { speaker, line, options: [label], waiting, sel } */
function show(d) {
    if (!d || typeof d !== 'object') return;
    const options = Array.isArray(d.options) ? d.options.slice(0, MAX_OPTIONS).map((s) => String(s)) : [];
    if (!options.length) { hide(); return; }
    const speaker = typeof d.speaker === 'string' ? d.speaker : '';
    const line = typeof d.line === 'string' ? d.line : '';
    setPartNode('conv', box, () => {
        box.textContent = '';
        box.classList.toggle('cs-waiting', d.waiting === true);
        if (speaker) box.appendChild(el('div', 'cs-speaker', speaker));
        box.appendChild(el('div', 'cs-line' + (line.length > LONG_LINE ? ' cs-long' : ''), line));
        const opts = el('div', 'cs-opts' + (options.length > 1 ? ' cs-grid' : ''));
        options.forEach((label, i) => {
            const o = el('div', 'cs-opt');
            o.appendChild(el('span', 'cs-n', String(i + 1)));
            o.appendChild(el('span', 'cs-t', label));
            opts.appendChild(o);
        });
        box.appendChild(opts);
        select(Number(d.sel) || 0);
    });
    shown = true;
}

function hide() {
    if (!shown) return;
    shown = false;
    removePart('conv');
}

NuiRouter.register('convScreen', show);
NuiRouter.register('convScreenSel', (d) => select(Number(d && d.sel) || 0));
NuiRouter.register('convScreenHide', hide);
