-- ============================================
-- SEAT RULES — the words both halves of the seat engine share
-- ============================================
--
-- The server decides what a seat job asks (server/seats.lua) and the game that runs the ped does it (client/
-- seat_kit.lua). Both read the choices a job takes and the codes a job that did not happen ends with from here, so the
-- two never disagree on a word. client/seat_kit.lua's header says what each choice does.

SeatRules = {
    -- A get in, when someone sits in its seat: failed / another seat / another, then over to its own / pull them out.
    IF_TAKEN   = { refuse = true, other = true, wait = true, jack = true },
    -- A get in by its door, or at once; while the vehicle goes faster than a walk, it waits or is put in at once.
    HOW_IN     = { walk = true, warp = true },
    MOVING_IN  = { wait = true, warp = true },
    -- Out by its door, or at once; while the vehicle moves, it waits for a stop, bails out, or is out at once.
    HOW_OUT    = { walk = true, now = true },
    MOVING_OUT = { wait = true, jump = true, now = true },
    -- A job that did not happen, by its code, in words (a refusal a player can meet is said).
    WHY = {
        taken     = 'That seat is taken',
        full      = 'There is no free seat',
        gone      = 'The vehicle is gone',
        wrecked   = 'The vehicle is wrecked',
        down      = 'They are down',
        lost      = 'They are gone',
        noSeat    = 'It has no such seat',
        cancelled = 'They walked away',
        slow      = 'It took too long',
    },
}

--- The codes, as a list (a SecureEvent's enum).
SeatRules.CODES = {}
for code in pairs(SeatRules.WHY) do SeatRules.CODES[#SeatRules.CODES + 1] = code end
table.sort(SeatRules.CODES)
