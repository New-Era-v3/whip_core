// ========================================
// DIRECTOR — testing together: the test lobby's banner (server/director/hub.lua, client/director.lua)
//
// A builder offers a test to the others with the scenario open (app.js test: Offer other players to join). At the top
// of the screen, over the editor and the world builder alike:
//   the others     the host in their colour: "<name> is starting a test, join?", Join and Not now;
//   one who joined who else has, waiting for the host (or for everyone: it starts by itself once all have answered),
//                  and Leave;
//   the host       who has joined and who has yet to answer, Start test and Call off.
// One who said Not now sees nothing more of it. Gone as it starts (those in it are in Test mode) or is called off.
// ========================================

import { nuiCallback } from '../utils.js';

let host = null;     // app.js's parts: key(), where(), me(), status(text, kind)
let el = null;       // the banner, on the body
let lobby = null;    // { key, host, joined, declined }: each { src, name, rgb }, or null
let busy = false;

const rgbOf = (p) => `rgb(${(p.rgb || [255, 255, 255]).map((n) => Math.round(Number(n) || 0)).join(', ')})`;

function initials(name) {
    const words = String(name).trim().split(/\s+/).filter(Boolean);
    const s = words.length > 1 ? words[0][0] + words[words.length - 1][0] : (words[0] || '?').slice(0, 2);
    return s.toUpperCase();
}

/** A round in their colour with their initials, their name on hover. */
function round(p) {
    const r = document.createElement('span');
    r.className = 'dr-lobby-one';
    r.style.setProperty('--peer', rgbOf(p));
    r.textContent = initials(p.name);
    r.title = p.name;
    return r;
}

function button(text, act, main) {
    const b = document.createElement('button');
    b.type = 'button';
    b.className = 'dr-lobby-btn' + (main ? ' main' : '');
    b.textContent = text;
    b.dataset.act = act;
    return b;
}

/** `pieces`: text and elements, in order. */
function line(cls, pieces) {
    const d = document.createElement('div');
    d.className = cls;
    for (const p of pieces) d.append(typeof p === 'string' ? document.createTextNode(p) : p);
    return d;
}

function bold(text) {
    const b = document.createElement('b');
    b.textContent = text;
    return b;
}

/** Who has yet to answer, as the host sees them: everyone in the room but them, those who joined and those who said
 *  not now. */
function waiting() {
    const answered = new Set([lobby.host.src, ...lobby.joined.map((p) => p.src), ...lobby.declined.map((p) => p.src)]);
    return (host.others ? host.others() : []).filter((p) => !answered.has(p.src));
}

export function drawLobby() {
    if (!el) return;
    const where = host ? host.where() : 'away';
    const me = host ? host.me() : null;
    const on = !!(lobby && host && lobby.key === host.key() && (where === 'page' || where === 'builder'));
    el.replaceChildren();
    el.hidden = true;
    if (!on) return;
    const mine = me !== null && lobby.host.src === me;
    const joined = lobby.joined.some((p) => p.src === me);
    const declined = lobby.declined.some((p) => p.src === me);
    if (declined) return;
    const card = document.createElement('div');
    card.className = 'dr-lobby-card';
    card.style.setProperty('--peer', rgbOf(lobby.host));
    if (mine) {
        const left = waiting();
        const who = line('dr-lobby-who', lobby.joined.length ? lobby.joined.map(round) : []);
        card.append(round(lobby.host),
            line('dr-lobby-text', [bold('Your test'), lobby.joined.length
                ? ` · ${lobby.joined.length} joined` + (left.length ? `, waiting for ${left.map((p) => p.name).join(', ')}` : '')
                : (left.length ? ` · waiting for ${left.map((p) => p.name).join(', ')}` : ' · nobody else has joined')]),
            who, button('Start test', 'start', true), button('Call off', 'cancel'));
    } else if (joined) {
        card.append(round(lobby.host),
            line('dr-lobby-text', ['Waiting for ', bold(lobby.host.name), ' to start the test']),
            line('dr-lobby-who', lobby.joined.map(round)), button('Leave', 'no'));
    } else {
        card.append(round(lobby.host),
            line('dr-lobby-text', [bold(lobby.host.name), ' is starting a test, join?']),
            button('Join', 'join', true), button('Not now', 'no'));
    }
    el.append(card);
    el.hidden = false;
}

async function act(what) {
    if (busy || !lobby) return;
    busy = true;
    const r = await nuiCallback('directorTestLobby', { key: lobby.key, act: what });
    busy = false;
    if (r && r.ok === false && host) host.status(r.why || 'That did not work', 'error');
}

/** The page's parts: key(), where() ('page' | 'builder' | 'test' | 'away'), me() (this page's id in the room),
 *  others() ({ src, name }, the rest of the room), status(text, kind). */
export function initLobby(h) {
    host = h;
    el = document.createElement('div');
    el.className = 'dr-lobby';
    el.hidden = true;
    el.addEventListener('click', (ev) => {
        const b = ev.target.closest('button[data-act]');
        if (b) act(b.dataset.act);
    });
    document.body.appendChild(el);
}

/** client/director.lua: the lobby of the scenario open here as it is now (false: none). */
export function lobbyMessage(d) {
    if (d.action !== 'directorTestLobby') return;
    const p = (x) => (x && typeof x === 'object' && Number.isInteger(Number(x.src))
        ? { src: Number(x.src), name: typeof x.name === 'string' && x.name ? x.name : 'Someone', rgb: Array.isArray(x.rgb) ? x.rgb : null }
        : null);
    const l = d.lobby && typeof d.lobby === 'object' ? d.lobby : null;
    lobby = l && p(l.host) ? { key: String(d.key), host: p(l.host), joined: (l.joined || []).map(p).filter(Boolean),
                               declined: (l.declined || []).map(p).filter(Boolean) } : null;
    drawLobby();
}

/** Is a test offered by this page waiting for others now? */
export function lobbyMine() {
    return !!(lobby && host && lobby.key === host.key() && lobby.host.src === host.me());
}

/** Is any test of this scenario offered now? Its host's name, or null. */
export function lobbyHost() {
    return lobby && host && lobby.key === host.key() ? lobby.host.name : null;
}
