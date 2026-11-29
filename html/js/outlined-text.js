/* ========================================
   OUTLINED TEXT — the 3D words' type, drawn on a canvas

   The world prompts' words (html/interact3d/label.html) and the world builder's marks (marks.html) are painted into a
   texture the game draws in the world, so all their legibility is in the paint: white words, a hard black edge, a soft
   drop under them. This draws that, one way, for both.

   A REAL STROKE, NOT EIGHT SHADOWS. The edge was eight text-shadows offset round the glyph. That only approximates an
   outline: it is thicker on the diagonals than on the straights, a slanted stroke (an R's leg, an ×) comes out stepped
   and scalloped, a curve shows the copies as a second contour, and at a fractional size the copies above and below
   round to different pixels, so one side is heavier. CSS can put a real stroke behind HTML text only from Chrome 123
   (paint-order on HTML text), and FiveM's Legacy browser is Chromium 103. A canvas strokes the glyphs' own outline at
   any version: strokeText at twice the edge's width with round joins (no spikes at sharp corners), then fillText on it,
   so the edge is the same width all round, outside the letter. The drop is one blurred pass of that whole shape.

   Sizes are device pixels: the caller sizes its canvas to the texture, so nothing is scaled after.

   A CLASSIC SCRIPT, NOT A MODULE: the DUI pages load it with a plain <script> tag. It only sets
   window.WhipOutlinedText.
   ======================================== */

(function () {
    'use strict';

    var FAMILY = '"Barlow", "Segoe UI", sans-serif';   // css/fonts.css, which both pages load

    function setFont(ctx, size, weight, spacing) {
        ctx.font = (weight || 700) + ' ' + size + 'px ' + FAMILY;
        // (Chromium 99 and up; none before that is near enough for words this short.)
        if ('letterSpacing' in ctx) ctx.letterSpacing = (spacing || 0) + 'px';
    }

    /** How wide `text` is at `size` (device pixels), with its letter-spacing (`o.spacing` is a share of the size). */
    function measure(ctx, text, size, o) {
        setFont(ctx, size, o.weight, (o.spacing || 0) * size);
        return ctx.measureText(text).width;
    }

    /** The words as they fit `max` pixels: set smaller first, never under 70% of `o.size` (past that the ellipsis is the
     *  honest answer), then cut with one. Answers { text, size }. */
    function fit(ctx, text, o, max) {
        var size = o.size;
        var floor = Math.round(o.size * 0.7);
        while (size > floor && measure(ctx, text, size, o) > max) size -= 1;
        if (measure(ctx, text, size, o) <= max) return { text: text, size: size };
        var t = text;
        while (t.length > 1 && measure(ctx, t + '…', size, o) > max) t = t.slice(0, -1);
        return { text: t.replace(/\s+$/, '') + '…', size: size };
    }

    /** Draw `text` with its left edge at x and the middle of its line at y. `o`: { size, weight, spacing (a share of the
     *  size), colour, outline (the edge's width, px), outlineColour, soft (the drop under it), drop: { y, blur } (shares
     *  of the size; the label's own by default) }. */
    function draw(ctx, text, x, y, o) {
        if (!text) return;
        ctx.save();
        setFont(ctx, o.size, o.weight, (o.spacing || 0) * o.size);
        ctx.textAlign = 'left';
        ctx.textBaseline = 'middle';
        ctx.lineJoin = 'round';
        ctx.lineCap = 'round';
        var edge = o.outline > 0 ? o.outline : 0;
        if (o.soft) {
            // The drop: the whole outlined shape, blurred and set down a little, before anything is drawn over it.
            var drop = o.drop || { y: 0.075, blur: 0.26 };
            ctx.shadowColor = 'rgba(0, 0, 0, 0.9)';
            ctx.shadowBlur = o.size * drop.blur;
            ctx.shadowOffsetX = 0;
            ctx.shadowOffsetY = o.size * drop.y;
            ctx.fillStyle = '#000';
            ctx.strokeStyle = '#000';
            if (edge > 0) {
                ctx.lineWidth = edge * 2;
                ctx.strokeText(text, x, y);
            }
            ctx.fillText(text, x, y);
            ctx.shadowColor = 'rgba(0, 0, 0, 0)';
            ctx.shadowBlur = 0;
            ctx.shadowOffsetY = 0;
        }
        if (edge > 0) {
            // Twice the width, centred on the glyph's own outline: the inner half lies under the fill.
            ctx.strokeStyle = o.outlineColour || '#000';
            ctx.lineWidth = edge * 2;
            ctx.strokeText(text, x, y);
        }
        ctx.fillStyle = o.colour || '#fff';
        ctx.fillText(text, x, y);
        ctx.restore();
    }

    // A canvas draws in whatever face is there when it is asked: each weight is its own file, fetched only when asked
    // for. [weight] = true once asked.
    var asked = {};

    /** Fetch this weight of the face once; `then` runs when it is in (to paint again what was drawn before it). */
    function ready(weight, then) {
        var w = weight || 700;
        if (asked[w] || !document.fonts || !document.fonts.load) return;
        asked[w] = true;
        document.fonts.load(w + ' 54px "Barlow"').then(function () { if (then) then(); }, function () {});
    }

    window.WhipOutlinedText = { draw: draw, fit: fit, measure: measure, ready: ready };
})();
