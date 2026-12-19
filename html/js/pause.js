// ========================================
// PAUSE MENU — whip's, in place of GTA's (client/pause.lua)
//
// Left: the whip logo with its loading light, then Resume / Map / Controller / Delete Character /
// Game Settings / Server Settings / Quit, and where the player is. Game Settings opens GTA's own settings menu in the
// pause menu's place; Server Settings slides the menu away for the Settings page (settings-page.js) with this server's
// settings, as Controller does. With the experimental Combined Settings page on (Config.Experimental.combinedSettings,
// sent with each open) the two are one Settings item: that page with GTA's own settings beside the server's.
// Behind it, filling the screen, the map — centred on the
// player in the middle of the screen. Map slides the menu away and makes the map live: drag, zoom,
// double-click for a waypoint, a legend. Controller slides it away too and hides the map for the
// controller screen (pad-layout.js). Delete Character and Quit
// ask first. The map is 3D (pause-map.js): on the map V or a pad's LB tilts it, and a right-drag or the right
// stick turns and tilts it; back to the menu it is flat again.
//
// Keyboard, mouse and pad all drive it: keys through the scope's onKey, the pad through onNav (the
// controller bridge), the mouse on the elements themselves. On the map a pad's left stick pans, its
// triggers zoom and its right stick turns, smoothly, through onAnalog.
// ========================================

import { NuiRouter } from './router.js';
import { nuiCallback } from './utils.js';
import { uiIcon } from './ui-icons.js';
import { PauseMap } from './pause-map.js';
import { BLIP_NAMES } from './blip-names.js';
import { logoMarkup, logoLight } from './logo-light.js';
import { PadLayout } from './pad-layout.js';
import { SettingsPage } from './settings-page.js';

// The menu, by the Combined Settings page switch: off, GTA's own settings menu and this server's settings apart;
// on, one Settings page with both (settings-page.js).
const ICO = {
    resume: '<path d="M7 5l12 7-12 7z"/>',
    map: '<path d="M9 4 3 6v14l6-2 6 2 6-2V4l-6 2z"/><path d="M9 4v14M15 6v14"/>',
    controller: '<rect x="3" y="7" width="18" height="10" rx="5"/><path d="M8 10v4M6 12h4M16 11h.01M18 13h.01"/>',
    settings: '<path d="M4 7h10M18 7h2M4 17h2M10 17h10"/><circle cx="16" cy="7" r="2"/><circle cx="8" cy="17" r="2"/>',
    server: '<rect x="3" y="4" width="18" height="7" rx="2"/><rect x="3" y="13" width="18" height="7" rx="2"/><path d="M7 7.5h.01M7 16.5h.01"/>',
    quit: '<path d="M12 3v8"/><path d="M6.3 6.8a8 8 0 1 0 11.4 0"/>',
};
// Delete Character is the last entry, shown small under the location (not in the list); keys and the pad still reach it.
const REMOVE = { id: 'remove', label: 'Delete character' };
const MENU_APART = [
    { id: 'resume', label: 'Resume', icon: ICO.resume, desc: 'Jump back into the city' },
    { id: 'map', label: 'Map', icon: ICO.map, desc: 'Waypoints and your position' },
    { id: 'controller', label: 'Controller', icon: ICO.controller, desc: 'Keybinds and input settings' },
    { id: 'gameSettings', label: 'Game Settings', icon: ICO.settings, desc: 'Graphics, audio and display' },
    { id: 'serverSettings', label: 'Server Settings', icon: ICO.server, desc: 'HUD, voice and server preferences' },
    { id: 'quit', label: 'Quit', icon: ICO.quit, desc: 'Disconnect from the server' },
    REMOVE,
];
const MENU_COMBINED = [
    { id: 'resume', label: 'Resume', icon: ICO.resume, desc: 'Jump back into the city' },
    { id: 'map', label: 'Map', icon: ICO.map, desc: 'Waypoints and your position' },
    { id: 'controller', label: 'Controller', icon: ICO.controller, desc: 'Keybinds and input settings' },
    { id: 'settings', label: 'Settings', icon: ICO.settings, desc: 'Graphics, audio, HUD and voice' },
    { id: 'quit', label: 'Quit', icon: ICO.quit, desc: 'Disconnect from the server' },
    REMOVE,
];

/** The questions asked before something that cannot be taken back. */
const CONFIRMS = {
    remove: { q: 'Delete this character?', sub: 'You will lose access to this character, their jobs and property. You cannot undo this.',
        yes: 'Continue', danger: false },
    erase: { q: 'Final confirmation', sub: 'Type “Delete my character” exactly to enable deletion.',
        yes: 'Delete character', callback: 'pauseDelete', danger: true },
    quit: { q: 'Leave the server?', sub: "You will go back to FiveM's server list.",
        yes: 'Leave', callback: 'pauseLeave', danger: true },
};

// The map behind the menu: 4.3, then 35% closer and 25% closer twice more. Zoom doubles per level, so
// each "x% closer" adds log2(1 + x): about 5.38, closer than the map's own opening zoom.
const PREVIEW_ZOOM = 4.3 + Math.log2(1.35) + 2 * Math.log2(1.25);
const MAP_ZOOM = 4.6;       // the map on its own, on opening
const GLIDE_MS = 380;       // the menu sliding away, and the map's centre with it
const PAN_STEP = 150;       // px per arrow key / D-pad press
const STICK_PAN = 1300;     // px a second with the stick all the way over (half way is a quarter of it)
const TRIGGER_ZOOM = 2.4;   // zoom levels a second with a trigger pulled all the way (likewise)
const STICK_TURN = 120;     // degrees a second the right stick turns the map, all the way over (likewise)
const STICK_TILT = 60;      // ...and tilts it, up toward the horizon
// Blip snapping on a pad, as GTA's map does: the centre this near a blip is on it — the blip is
// picked, the stick slows over it, and let go there the map slides it to the middle.
const SNAP_R = 20;          // px
const SNAP_SLOW = 0.45;     // the stick's speed while on one
const SNAP_MS = 160;        // the slide

// ---- the page ----

const root = document.createElement('div');
root.id = 'pause';
root.innerHTML = `
    <section class="pm-mapwrap">
        <div class="pm-map"></div>
        <button class="pm-back" type="button">${uiIcon('back', 'pm-back-ico')}Menu</button>
        <aside class="pm-legend"><div class="pm-legend-head">Legend</div><div class="pm-legend-list"></div></aside>
        <div class="pm-keys">
            <span><b>Drag</b> Move</span><span><b>Scroll</b> Zoom</span><span><b>Double-click</b> Waypoint</span><span><b>Right-click</b> Clear it</span>
            <span><b>V</b> 3D</span><span><b>Right-drag</b> Turn</span>
            <span><b>C</b> Centre</span><span><b>L</b> Legend</span><span><b>Esc</b> Back</span>
        </div>
    </section>
    <aside class="pm-side">
        <div class="pm-logo pm-logo-ne" role="img" aria-label="New Era">
            <svg viewBox="0 0 1000 250" xmlns="http://www.w3.org/2000/svg">
                <defs>
                    <linearGradient id="pm-gold" x1="0" y1="0" x2="0" y2="1">
                        <stop offset="0" style="stop-color:var(--nerp-gold-hi)"/>
                        <stop offset="0.45" style="stop-color:var(--nerp-gold)"/>
                        <stop offset="0.55" style="stop-color:var(--nerp-gold-mid)"/>
                        <stop offset="1" style="stop-color:var(--nerp-gold-deep)"/>
                    </linearGradient>
                    <linearGradient id="pm-rule-l" x1="0" y1="0" x2="1" y2="0"><stop offset="0" stop-color="#aab0b8" stop-opacity="0"/><stop offset="1" stop-color="#aab0b8" stop-opacity="0.55"/></linearGradient>
                    <linearGradient id="pm-rule-r" x1="0" y1="0" x2="1" y2="0"><stop offset="0" stop-color="#aab0b8" stop-opacity="0.55"/><stop offset="1" stop-color="#aab0b8" stop-opacity="0"/></linearGradient>
                    <linearGradient id="pm-shine" gradientUnits="userSpaceOnUse" x1="-300" y1="0" x2="0" y2="60">
                        <stop offset="0" stop-color="#fff" stop-opacity="0"/>
                        <stop offset="0.5" stop-color="#fffbe6" stop-opacity="0.9"/>
                        <stop offset="1" stop-color="#fff" stop-opacity="0"/>
                        <animateTransform attributeName="gradientTransform" type="translate"
                            values="-300 0; 1300 0; 1300 0" keyTimes="0; 0.6; 1" dur="3s" repeatCount="indefinite"/>
                    </linearGradient>
                </defs>
                <text x="500" y="150" text-anchor="middle" textLength="980" lengthAdjust="spacingAndGlyphs">NEW ERA</text>
                <text class="pm-shine" x="500" y="150" text-anchor="middle" textLength="980" lengthAdjust="spacingAndGlyphs">NEW ERA</text>
                <!-- ENHANCED, grey, between two grey rules (the phone's and the pages' New Era lockup, nerp_theme gold-kit .nerp-brand) -->
                <rect class="pm-rule" x="70" y="213" width="250" height="3" fill="url(#pm-rule-l)"/>
                <rect class="pm-rule" x="680" y="213" width="250" height="3" fill="url(#pm-rule-r)"/>
                <text class="pm-sub" x="500" y="228" text-anchor="middle" textLength="300" lengthAdjust="spacing">ENHANCED</text>
            </svg>
        </div>
        <section class="pm-profile">
            <div class="pm-theme" role="group" aria-label="Menu colour"><button type="button" data-t="gold" aria-label="Gold" title="Gold" aria-pressed="true"></button><button type="button" data-t="rose" aria-label="Rose" title="Rose" aria-pressed="false"></button></div>
            <div class="pm-person"><b class="pm-avatar"></b><div><strong class="pm-name"></strong><span class="pm-duty"></span></div></div>
            <div class="pm-stats"><div>Cash<b class="pm-cash"></b></div><div>Bank<b class="pm-bank"></b></div><div>Played<b class="pm-hours"></b></div></div>
            <div class="pm-ids"><span>Citizen ID<b class="pm-whip">—</b></span><span>Server ID<b class="pm-sid">—</b></span></div>
        </section>
        <nav class="pm-menu"></nav>
        <div class="pm-confirm">
            <p class="pm-confirm-q"></p>
            <p class="pm-confirm-sub"></p>
            <input hidden class="pm-phrase" aria-label="Type Delete my character" autocomplete="off" spellcheck="false">
            <div class="pm-confirm-row"><button class="pm-btn" data-c="0"></button><button class="pm-btn" data-c="1">Stay</button></div>
        </div>
        <div class="pm-where"><div class="pm-zone"></div><div class="pm-street"></div></div>
        <div class="pm-foot">
            <button class="pm-del" type="button" data-action="remove">${REMOVE.label}</button>
        </div>
        <div class="pm-links" aria-label="Community links">
            <button class="pm-link" type="button" data-link="discord"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M20.317 4.37a19.791 19.791 0 0 0-4.885-1.515.074.074 0 0 0-.079.037c-.211.375-.445.864-.608 1.248a18.27 18.27 0 0 0-5.487 0 12.64 12.64 0 0 0-.617-1.248.077.077 0 0 0-.079-.037A19.736 19.736 0 0 0 3.677 4.37a.07.07 0 0 0-.032.027C.533 9.046-.32 13.58.099 18.057a.082.082 0 0 0 .031.057 19.9 19.9 0 0 0 5.993 3.03.077.077 0 0 0 .084-.028c.462-.63.874-1.295 1.226-1.994a.076.076 0 0 0-.041-.106 13.107 13.107 0 0 1-1.872-.892.077.077 0 0 1-.008-.128c.126-.094.252-.192.372-.29a.074.074 0 0 1 .078-.01c3.927 1.793 8.18 1.793 12.061 0a.074.074 0 0 1 .079.009c.12.098.246.197.373.291a.077.077 0 0 1-.006.127c-.597.353-1.22.65-1.873.893a.077.077 0 0 0-.04.107c.36.698.772 1.362 1.225 1.993a.076.076 0 0 0 .084.028 19.839 19.839 0 0 0 6.002-3.03.077.077 0 0 0 .032-.054c.5-5.177-.838-9.674-3.549-13.66a.061.061 0 0 0-.031-.03ZM8.02 15.332c-1.182 0-2.157-1.085-2.157-2.419 0-1.333.956-2.419 2.157-2.419 1.21 0 2.176 1.096 2.157 2.419 0 1.334-.956 2.419-2.157 2.419Zm7.975 0c-1.182 0-2.157-1.085-2.157-2.419 0-1.333.956-2.419 2.157-2.419 1.21 0 2.176 1.096 2.157 2.419 0 1.334-.947 2.419-2.157 2.419Z"/></svg>Discord</button>
            <button class="pm-link" type="button" data-link="tebex"><span class="pm-tebex" aria-hidden="true"><img src="https://cfx-nui-nerp_loadingscreen/web/assets/tebex-icon.png" alt=""></span>Store</button>
            <button class="pm-link" type="button" data-link="report"><svg class="pm-stroke" viewBox="0 0 24 24" aria-hidden="true"><path d="M5 21V4M5 4h12l-2.5 4.5L17 13H5"/></svg>Report</button>
        </div>
    </aside>`;
document.body.appendChild(root);

const menuEl = root.querySelector('.pm-menu');
const sideEl = root.querySelector('.pm-side');
const delEl = root.querySelector('.pm-del');
const linkEls = [...root.querySelectorAll('.pm-link')];   // Discord, Store, Report: one more row below Delete
let linkCol = 0;                                        // the one the row was last on

// Gold or Rose, kept in this browser between sessions.
const themeBtns = [...root.querySelectorAll('.pm-theme button')];
// `tell`: the player chose it, so the HUD's accent follows (client/pause.lua). The HUD's own value comes in without it.
function setTheme(t, tell) {
    root.dataset.theme = t;
    if (tell) nuiCallback('pauseTheme', { theme: t });
    themeBtns.forEach(b => b.setAttribute('aria-pressed', String(b.dataset.t === t)));
    try { localStorage.setItem('nerpPauseTheme', t); } catch (e) { /* storage off: the choice lasts until the page reloads */ }
}
themeBtns.forEach(b => b.addEventListener('click', () => setTheme(b.dataset.t, true)));
const toggleTheme = () => setTheme(root.dataset.theme === 'rose' ? 'gold' : 'rose', true);

// The links are the loading screen's. FiveM opens a URL through its browser bridge; a plain browser gets a new tab.
const LINKS = { discord: 'https://discord.gg/nerp', tebex: 'https://new-era.tebex.io' };
function openLink(url) {
    if (typeof window.invokeNative === 'function') window.invokeNative('openUrl', url);
    else window.open(url, '_blank', 'noopener');
}
// Report is what /report does: the client closes the menu and runs that command (client/pause.lua).
const report = () => { sound('select'); nuiCallback('pauseReport', {}); };
let savedTheme;
try { savedTheme = localStorage.getItem('nerpPauseTheme'); } catch (e) { /* none */ }
setTheme(savedTheme === 'rose' ? 'rose' : 'gold');
const confirmBtns = [...root.querySelectorAll('.pm-confirm .pm-btn')];
const phrase = root.querySelector('.pm-phrase');
const money = n => Number.isFinite(n) ? '$' + n.toLocaleString('en-US') : '—';
/** Years, months, days, hours from the largest that is not zero: 3 days 3 hours is "3d 3h". shortcut: a month is 30 days, a year 365; the last month of a year runs to 35 days. */
function played(minutes) {
    if (!Number.isFinite(minutes)) return '—';
    const days = Math.floor(minutes / 1440), rest = days % 365, mo = Math.min(11, Math.floor(rest / 30));
    const parts = [[Math.floor(days / 365), 'y'], [mo, 'mo'], [rest - mo * 30, 'd'], [Math.floor(minutes / 60) % 24, 'h']];
    const first = parts.findIndex(p => p[0] > 0);
    return first < 0 ? '<1h' : parts.slice(first).map(p => p.join('')).join(' ');
}
let session;
phrase.addEventListener('input', () => {
    confirmBtns[0].disabled = phrase.value !== 'Delete my character';
});
for (const event of ['paste', 'drop']) phrase.addEventListener(event, e => e.preventDefault());

const confirmQ = root.querySelector('.pm-confirm-q');
const confirmSub = root.querySelector('.pm-confirm-sub');
const zoneEl = root.querySelector('.pm-zone');
const streetEl = root.querySelector('.pm-street');
const legendEl = root.querySelector('.pm-legend');
const legendList = root.querySelector('.pm-legend-list');

const map = new PauseMap(root.querySelector('.pm-map'));
map.turnable = true;      // this one turns and tilts (V, a right-drag, LB and the right stick)
const light = logoLight(root.querySelector('.pm-logo'));
const padScreen = new PadLayout(root, () => setMode('menu'));
const settingsScreen = new SettingsPage(root, () => setMode('menu'));

let open = false;
let mode = 'menu';        // 'menu' | 'confirm' | 'map' | 'pad' (the controller screen) | 'settings'
let combined = false;     // the Combined Settings page is on (pauseOpen)
let menu = MENU_APART;    // the menu's items, by `combined`
let items = [];           // their buttons
let sel = 0;              // the menu's highlighted item
let asking = null;        // which CONFIRMS entry the question is
let confirmSel = 1;       // Stay, by default
let legendOpen = false;
let centred = false;      // the map has found the player once since opening
let picked = null;        // the blip ringed on the map and lit in the legend
const cycle = new Map();  // legend group -> which of its blips the last click went to

/** Where the map's centre sits: the middle of the screen, or of what the legend leaves showing.
 *  ONLY THE LEGEND MOVES IT: the player stays in the middle of the screen behind the menu, so going to
 *  the map does not slide it across. */
const mapOffset = () => legendOpen ? -legendEl.getBoundingClientRect().width / 2 : 0;

const onPad = () => document.documentElement.dataset.input === 'pad';

// ---- sounds ----

/** One of GTA's frontend sounds, by what happened: 'nav' (up and down), 'side' (across), 'select', 'back'.
 *  client/pause.lua plays it; the waypoint's own sound, and the open and Resume sounds, are played there. */
const sound = (name) => nuiCallback('pauseSound', { name });

// ---- modes ----

function setMode(m, instant) {
    const was = mode;
    // Out of the menu to a screen (map, controller, settings, a confirm) is a select; back to it is a back.
    if (!instant && m !== was) sound(m === 'menu' ? 'back' : 'select');
    if (m !== 'confirm') {
        phrase.blur();
        phrase.value = '';
        phrase.hidden = true;
        asking = null;
    }
    mode = m;
    root.dataset.mode = m;
    map.setInteractive(m === 'map');
    map.setFollow(m !== 'map');   // the menu's map rides with the player; the live map is the player's to move
    map.setHidden(m === 'pad' || m === 'settings');   // out of sight there: the 3D map is the minimap preview's (settings-page.js)
    if (m === 'map') {
        setLegend(false, false);  // hidden until asked for: L or a pad's Y
        map.glide(mapOffset(), MAP_ZOOM, GLIDE_MS);
    } else {
        setLegend(false, false);
        pick(null);
        map.drive(0, 0, 0);
        if (was === 'map' || instant) {
            map.setTilt(false, instant);   // the menu's map is the flat one
            map.centreOnPlayer();
            if (instant) { map.offsetX = 0; map.zoom = PREVIEW_ZOOM; map.render(); }
            else map.glide(0, PREVIEW_ZOOM, GLIDE_MS);
        }
    }
    if (m === 'confirm') drawConfirm();
    if (m === 'pad') padScreen.open();
    else if (was === 'pad') padScreen.close();
    if (m === 'settings') settingsScreen.open({ game: combined });
    else if (was === 'settings') settingsScreen.close();
    drawMenu();
    NuiRouter.syncNavScope(true);   // the stick is numbers on the map and directions in the menu: tell Lua now
}

/** The menu's buttons, for the items `combined` asks for. */
function buildMenu() {
    menu = combined ? MENU_COMBINED : MENU_APART;
    menuEl.innerHTML = menu.map((it, i) => it.icon ? `<button class="pm-item" data-action="${it.id}" data-i="${i}">
        <span class="pm-top"><svg class="pm-ico" viewBox="0 0 24 24">${it.icon}</svg><span class="pm-lbl">${it.label}</span><svg class="pm-chev" viewBox="0 0 14 24"><path d="M3 3l8 9-8 9"/></svg></span>
        <span class="pm-desc"><span>${it.desc}</span></span></button>` : '').join('');
    delEl.dataset.i = menu.length - 1;   // REMOVE is last
    linkEls.forEach((el, c) => { el.dataset.i = menu.length + c; });
    items = [...menuEl.querySelectorAll('.pm-item'), delEl, ...linkEls];
}

function drawMenu() {
    items.forEach((el, i) => el.classList.toggle('on', i === sel));
}

function ask(id) {
    asking = CONFIRMS[id];
    phrase.hidden = id !== 'erase';
    phrase.value = '';
    confirmBtns[0].disabled = !phrase.hidden;
    confirmBtns[1].textContent = id === 'quit' ? 'Stay' : 'Cancel';
    confirmSel = 1;
    confirmQ.textContent = asking.q;
    confirmSub.textContent = asking.sub;
    confirmBtns[0].textContent = asking.yes;
    confirmBtns[0].classList.toggle('pm-btn-danger', asking.danger);
    setMode('confirm');
    if (!phrase.hidden) phrase.focus();
}

function drawConfirm() {
    confirmBtns.forEach((el, i) => el.classList.toggle('on', i === confirmSel));
}

function choose(i) {
    if (i >= menu.length) { useLink(items[i]); return; }
    const id = menu[i].id;
    if (id === 'resume') nuiCallback('pauseResume', {});
    else if (id === 'map') setMode('map');
    else if (id === 'controller') setMode('pad');
    else if (id === 'settings' || id === 'serverSettings') setMode('settings');
    else if (id === 'gameSettings') { sound('select'); nuiCallback('pauseSettings', {}); }   // GTA's own, in the pause menu's place
    else if (CONFIRMS[id]) ask(id);
}

function answerConfirm(i) {
    if (!open || mode !== 'confirm' || !asking) return;
    if (i === 0 && asking === CONFIRMS.remove) return ask('erase');
    if (i === 0 && asking === CONFIRMS.erase) {
        if (phrase.value !== 'Delete my character') return;
        asking = null;
        confirmBtns[0].disabled = true;
        nuiCallback('pauseDelete', { session, phrase: phrase.value });
        return;
    }
    if (i === 0) { sound('select'); nuiCallback(asking.callback, {}); }
    else setMode('menu');
}

// ---- legend ----

/** Friendlier names than the sprite's for the common unnamed ones (FiveM's list calls a gas
 *  station a "jerry can" and a store "crim holdups"). */
const COMMON = { 52: 'Store', 361: 'Gas station', 75: 'Tattoo parlour' };

const nameOf = (b) => b.name || COMMON[b.sprite] || BLIP_NAMES[b.sprite] || ('Blip ' + b.sprite);
const keyOf = (b) => nameOf(b) + '|' + b.sprite + '|' + b.colour;

function groupsOf(blips) {
    const groups = new Map();
    for (const b of blips) {
        const key = keyOf(b);
        let g = groups.get(key);
        if (!g) { g = { key, name: nameOf(b), sprite: b.sprite, colour: b.colour, blips: [] }; groups.set(key, g); }
        g.blips.push(b);
    }
    return [...groups.values()].sort((a, b) => a.name.localeCompare(b.name));
}

function drawLegend() {
    legendList.textContent = '';
    const groups = groupsOf(map.data.blips);
    if (!groups.length) {
        legendList.innerHTML = '<div class="pm-legend-empty">Nothing on the map</div>';
        return;
    }
    for (const g of groups) {
        const row = document.createElement('button');
        row.className = 'pm-legend-row';
        row.dataset.key = g.key;
        const icon = map.blipImage(g.sprite, g.colour);
        icon.className = 'pm-legend-icon' + (icon.classList.contains('pmap-dot') ? ' pmap-dot' : '');
        const name = document.createElement('span');
        name.className = 'pm-legend-name';
        const label = document.createElement('span');
        label.className = 'pm-legend-label';
        label.textContent = g.name;
        name.appendChild(label);
        row.append(icon, name);
        if (g.blips.length > 1) {
            const n = document.createElement('span');
            n.className = 'pm-legend-count';
            n.textContent = g.blips.length;
            row.appendChild(n);
        }
        // Each click goes to the next one of that kind.
        row.addEventListener('click', () => {
            const at = ((cycle.get(g.key) ?? -1) + 1) % g.blips.length;
            cycle.set(g.key, at);
            sound('nav');
            pick(g.blips[at], { slide: true });
            if (map.zoom < 4.6) map.glide(mapOffset(), 4.6, GLIDE_MS);
        });
        legendList.appendChild(row);
    }
    markLegend();
}

/** Light the picked blip's row, scrolled into view. Not scrollIntoView: that would also scroll the
 *  map's box, which hides the legend off its edge. */
function markLegend() {
    const key = picked ? keyOf(picked) : null;
    for (const row of legendList.children) {
        const on = !!key && row.dataset.key === key;
        row.classList.toggle('on', on);
        if (!on) continue;
        const top = row.offsetTop, bottom = top + row.offsetHeight;
        if (top < legendList.scrollTop) legendList.scrollTop = top;
        else if (bottom > legendList.scrollTop + legendList.clientHeight) legendList.scrollTop = bottom - legendList.clientHeight;
    }
}

/** Show or hide the legend; on the map, the centre slides to the middle of what it leaves showing. */
function setLegend(on, glide = true) {
    legendOpen = !!on;
    root.classList.toggle('pm-legend-open', legendOpen);
    if (legendOpen) drawLegend();
    if (glide && mode === 'map') map.glide(mapOffset(), undefined, GLIDE_MS);
}

// ---- picking a blip ----

/** Ring a blip on the map and light its row in the legend; or none. `slide` brings it to the middle,
 *  `reveal` opens the legend to show it. */
function pick(b, how) {
    picked = b || null;
    map.setPicked(picked);
    if (picked && how && how.slide) map.slideTo(picked.x, picked.y, SNAP_MS);
    if (picked && how && how.reveal && !legendOpen) setLegend(true);   // which marks it
    else markLegend();
}

/** A pad's centre over a blip picks it, and slows the stick (pause-map.js drive). */
map.onMove = () => {
    if (mode !== 'map' || !onPad()) return 1;
    const [mx, my] = map.middle();
    const b = map.blipNear(mx, my, SNAP_R);
    if (b !== picked) pick(b);
    return b ? SNAP_SLOW : 1;
};

/** The map stopped moving under a pad: on a blip, it slides to the middle. */
function settle() {
    if (mode !== 'map' || !onPad()) return;
    const [mx, my] = map.middle();
    const b = map.blipNear(mx, my, SNAP_R);
    pick(b, { slide: !!b });
}
map.onSettle = settle;

/** A click on a blip: it comes to the middle, lit in the legend. From the menu, the map opens. */
map.onBlipClick = (b) => {
    if (mode !== 'map') setMode('map');
    else sound('nav');
    pick(b, { slide: true, reveal: true });
};

// ---- moving the selection: keys, the pad and the mouse alike, each move with its tick ----

/** The menu's selection to item i (a link's index is menu.length + its place in the row). */
function selectItem(i) {
    if (i === sel || i < 0 || i >= items.length) return;
    sel = i;
    if (i >= menu.length) linkCol = i - menu.length;
    drawMenu();
    sound('nav');
}

/** Up or down one row: the links are one row, the row after Delete, and it wraps. */
function moveRow(d) {
    const rows = menu.length + 1;
    const row = ((sel < menu.length ? sel : menu.length) + d + rows) % rows;
    selectItem(row < menu.length ? row : menu.length + linkCol);
}

/** Left or right along the links; elsewhere in the menu they do nothing. */
function moveCol(d) {
    if (sel >= menu.length) selectItem(menu.length + Math.max(0, Math.min(linkEls.length - 1, linkCol + d)));
}

/** What a link does: Report is /report, the others open the loading screen's links. */
function useLink(el) {
    if (el.dataset.link === 'report') report();
    else { sound('select'); openLink(LINKS[el.dataset.link]); }
}

/** The confirm's selection to answer i (0 or 1). */
function selectAnswer(i) {
    if (i === confirmSel) return;
    confirmSel = i;
    drawConfirm();
    sound('side');
}

function toggleLegend() {
    setLegend(!legendOpen);
    sound('side');
}

// ---- mouse ----

// On the menu, not each button: they are made again at each open (buildMenu).
sideEl.addEventListener('mouseover', (e) => {
    const el = e.target.closest('.pm-item, .pm-del, .pm-link');
    if (el && mode === 'menu') selectItem(Number(el.dataset.i));
});
sideEl.addEventListener('click', (e) => {
    const link = e.target.closest('.pm-link');
    if (link) { useLink(link); return; }
    const el = e.target.closest('.pm-item, .pm-del');
    if (el && mode === 'menu') { sel = Number(el.dataset.i); choose(sel); }
});
confirmBtns.forEach((el, i) => {
    el.addEventListener('mouseenter', () => selectAnswer(i));
    el.addEventListener('click', () => answerConfirm(i));
});
root.querySelector('.pm-back').addEventListener('click', () => setMode('menu'));
// NO BUTTON HERE TAKES THE KEYBOARD'S FOCUS: a focused button (even hidden) would be pressed again by the next Enter
// or Space as well as the key scope's own action. The keys are the scope's (onKey); a click still clicks.
root.addEventListener('mousedown', (e) => { if (e.target.closest('button')) e.preventDefault(); });
// The map beside the menu is a door to the map. Not a click on one of its own controls: the Menu button sits inside
// .pm-mapwrap, so its click (which has just set 'menu') bubbles here and would open the map again at once.
root.querySelector('.pm-mapwrap').addEventListener('click', (e) => {
    if (mode === 'menu' && !e.target.closest('button, .pm-legend')) setMode('map');
});

map.onWaypoint = (x, y) => nuiCallback('pauseWaypoint', x === null ? { clear: true } : { x, y });

// ---- keys and the pad ----

function mapKey(e) {
    const k = e.key.toLowerCase();
    // One press back to the menu, legend open or not; L and Y show and hide the legend.
    if (k === 'escape' || k === 'backspace') { setMode('menu'); return; }
    if (k === 'arrowleft' || k === 'a') map.panBy(PAN_STEP, 0);
    else if (k === 'arrowright' || k === 'd') map.panBy(-PAN_STEP, 0);
    else if (k === 'arrowup' || k === 'w') map.panBy(0, PAN_STEP);
    else if (k === 'arrowdown' || k === 's') map.panBy(0, -PAN_STEP);
    else if (k === '+' || k === '=' || k === 'e') map.zoomBy(0.5);
    else if (k === '-' || k === 'q') map.zoomBy(-0.5);
    else if (k === 'c') map.centreOnPlayer();
    else if (k === 'v') map.setTilt(!map.tilted());
    else if (k === 'l') toggleLegend();
    else if (k === 'delete' && map.data.waypoint) { map.data.waypoint = null; map.data.route = null; map.render(); map.onWaypoint(null); }
}

NuiRouter.registerKeyScope({
    name: 'pause',
    priority: 4,
    isOpen: () => open,
    onKey: (e) => {
        if (e.type && e.type !== 'keydown') return;
        if (mode === 'map') { mapKey(e); return; }
        if (mode === 'pad') { if (!padScreen.onKey(e)) setMode('menu'); return; }
        if (mode === 'settings') { if (!settingsScreen.onKey(e)) setMode('menu'); return; }
        const k = e.key.toLowerCase();
        if (mode === 'confirm') {
            if (!phrase.hidden && !['escape', 'tab', 'enter'].includes(k)) return;
            if (e.repeat) return;
            if (k === 'arrowleft' || k === 'arrowright' || k === 'tab') { selectAnswer(1 - confirmSel); e.preventDefault(); }
            else if (k === 'enter' || k === ' ') answerConfirm(confirmSel);
            else if (k === 'escape') setMode('menu');
            return;
        }
        if (k === 'arrowup' || k === 'w') moveRow(-1);
        else if (k === 'arrowdown' || k === 's') moveRow(1);
        else if (k === 'arrowleft' || k === 'a') moveCol(-1);
        else if (k === 'arrowright' || k === 'd') moveCol(1);
        else if (k === 'enter' || k === ' ') choose(sel);
        else if (k === 'escape') nuiCallback('pauseResume', {});
        else if (k === 'm') setMode('map');
        else if (k === 'r') report();
        else if (k === 't') toggleTheme();
    },
    onNav: (nav) => {
        if (mode === 'pad') { if (!padScreen.nav(nav)) setMode('menu'); return; }
        if (mode === 'settings') { if (!settingsScreen.nav(nav)) setMode('menu'); return; }
        if (mode === 'map') {
            if (nav === 'back') setMode('menu');
            else if (nav === 'left') { map.panBy(PAN_STEP, 0); settle(); }
            else if (nav === 'right') { map.panBy(-PAN_STEP, 0); settle(); }
            else if (nav === 'up') { map.panBy(0, PAN_STEP); settle(); }
            else if (nav === 'down') { map.panBy(0, -PAN_STEP); settle(); }
            else if (nav === 'tabPrev') map.setTilt(!map.tilted());   // LB: 3D and back (LT zooms out)
            else if (nav === 'tabNext') { map.zoomBy(0.5); settle(); }
            else if (nav === 'select') {
                // On a picked blip, the waypoint goes on it, even mid-slide.
                const [sx, sy] = picked ? map.screenOf(picked.x, picked.y) : map.middle();
                map.waypointAt(sx, sy);
            }
            else if (nav === 'buttonX') map.centreOnPlayer();
            else if (nav === 'buttonY') toggleLegend();
            return;
        }
        if (mode === 'confirm') {
            if (nav === 'left' || nav === 'right') selectAnswer(1 - confirmSel);
            else if (nav === 'select') answerConfirm(confirmSel);
            else if (nav === 'back') setMode('menu');
            return;
        }
        if (nav === 'up') moveRow(-1);
        else if (nav === 'down') moveRow(1);
        else if (nav === 'left') moveCol(-1);
        else if (nav === 'right') moveCol(1);
        else if (nav === 'select') choose(sel);
        else if (nav === 'back') nuiCallback('pauseResume', {});
        else if (nav === 'tabPrev' || nav === 'tabNext') toggleTheme();
        else if (nav === 'buttonX') report();
    },
    // On the map the sticks and triggers come as numbers (router.js activeNavAnalog): the further they
    // go, the faster — squared, so a light touch is fine control. The right stick turns (as a right-drag does)
    // and, pushed up, tilts toward the horizon.
    analog: () => mode === 'map',
    onAnalog: (a) => {
        if (mode !== 'map') { map.drive(0, 0, 0); return; }
        const pan = Math.hypot(a.x, a.y) * STICK_PAN;
        const rx = a.rx || 0, ry = a.ry || 0;
        map.drive(a.x * pan, -a.y * pan, (a.rt * a.rt - a.lt * a.lt) * TRIGGER_ZOOM,
            -rx * Math.abs(rx) * STICK_TURN, -ry * Math.abs(ry) * STICK_TILT);
    },
    // The hint strip on a pad (controller.js).
    padHints: () => {
        if (mode === 'pad') return padScreen.hints();
        if (mode === 'settings') return settingsScreen.hints();
        if (mode === 'map') {
            return [['ls', 'Move'], ['lt', 'Zoom out'], ['rt', 'Zoom in'], ['rs', 'Turn'], ['lb', '3D'], ['a', 'Waypoint'],
                ['x', 'Centre'], ['y', 'Legend'], ['b', 'Back']];
        }
        if (mode === 'confirm') return [['dpad', 'Choose'], ['a', 'Select'], ['b', 'Back']];
        return [['dpad', 'Choose'], ['a', 'Select'], ['x', 'Report'], ['lb', 'Colour'], ['b', 'Resume']];
    },
});

// ---- messages ----

NuiRouter.register('pauseProfile', ({ profile }) => {
    if (!open) return;
    root.querySelector('.pm-bank').textContent = money(profile.bank);
    root.querySelector('.pm-hours').textContent = played(profile.minutes);
    root.querySelector('.pm-whip').textContent = profile.citizenId || '—';
});

NuiRouter.register('pauseOpen', (d) => {
    session = d.session;
    if (d.theme === 'gold' || d.theme === 'rose') setTheme(d.theme);   // the HUD's accent, when nerp_hud has one
    const name = d.name || 'Character';
    root.querySelector('.pm-name').textContent = name;
    root.querySelector('.pm-avatar').textContent = name.split(/\s+/).slice(0, 2).map(n => n[0]).join('').toUpperCase();
    root.querySelector('.pm-duty').textContent = d.duty || 'Off duty';
    root.querySelector('.pm-cash').textContent = money(d.cash);
    root.querySelector('.pm-bank').textContent = root.querySelector('.pm-hours').textContent = root.querySelector('.pm-whip').textContent = '—';
    root.querySelector('.pm-sid').textContent = Number.isFinite(d.serverId) ? d.serverId : '—';
    open = true;
    centred = false;
    combined = !!(d && d.combinedSettings);
    buildMenu();
    sel = 0;
    root.classList.add('open');
    light.start();
    // Laid out first (display: flex), so the menu's width is known when the map is placed.
    requestAnimationFrame(() => setMode('menu', true));
});

NuiRouter.register('pauseClose', () => {
    phrase.blur();
    phrase.value = '';
    phrase.hidden = true;
    asking = null;
    open = false;
    root.classList.remove('open');
    light.stop();
    map.drive(0, 0, 0);
    PauseMap.release();   // the 3D map's full-screen buffers go until it is opened again
    padScreen.close();
    settingsScreen.close();
    pick(null);
    setLegend(false);
    mode = 'menu';
    root.dataset.mode = 'menu';
});

NuiRouter.register('pauseData', (d) => {
    map.setData(d);
    // New blips are new objects: the picked one is found again among them, or is gone.
    if (picked && d.blips) {
        const p = picked;
        picked = d.blips.find((b) => b.sprite === p.sprite && b.colour === p.colour
            && Math.abs(b.x - p.x) < 2 && Math.abs(b.y - p.y) < 2) || null;
        map.setPicked(picked);   // the legend below is redrawn with it
    }
    if (d.player) {
        zoneEl.textContent = d.player.zone || '';
        streetEl.textContent = d.player.street || '';
        // The menu's map follows the player — glided, frame by frame (pause-map.js follow); the live map
        // stays where it was put. Only the first reading centres it outright.
        if (!centred) {
            map.offsetX = mode === 'map' ? mapOffset() : 0;
            map.centreOnPlayer(mode === 'map' ? MAP_ZOOM : PREVIEW_ZOOM);
        }
        centred = true;
    }
    if (d.blips && legendOpen) drawLegend();
});

// The controller layout changed on the server (whip's default, an action turned off): drawn again if up.
NuiRouter.register('padLayout', (d) => padScreen.setState(d && d.state));
