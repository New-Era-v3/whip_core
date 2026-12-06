-- ============================================
-- WORLD VIEW — is it on screen this frame?
-- ============================================
--
-- A loop that draws many things in the world asks this before drawing each. What is behind the camera or off to the
-- side costs the same draw calls and Lua as what is seen, and the GPU then throws it away: the world builder drew every
-- mark and spot marker in a scenario every frame, wherever the camera pointed.
--
--   WorldView.frame()          once at the top of the loop's frame: reads the camera (the one drawn, a free camera's
--                              too). A second call in the same frame asks only the frame count.
--   WorldView.sees(x, y, z, r) a ball of radius r there is in view; asks the game nothing.
--   WorldView.at               the frame it was read in (GetFrameCount): a frame number for the loop, asked of no one.
--
-- THE VIEW IS A CONE round the camera's forward, out to the screen's corners and widened by MARGIN: a cone stays right
-- however the camera rolls, and the camera read is the last drawn frame's, so a fast turn would otherwise show a thing
-- at the edge a frame late. It is a little more than the screen (above and below it), never less. Nothing is cut for
-- being far: each caller has its own range.

WorldView = {}

--- The frame the camera was read in, or -1 before the first.
WorldView.at = -1

local MARGIN = 1.15   -- the cone's width over the screen's corners

local cx, cy, cz = 0.0, 0.0, 0.0
local fx, fy, fz = 0.0, 1.0, 0.0
local cosT, sinT = 0.0, 1.0   -- the cone's half-angle: every direction while the camera is not read yet

--- Read the camera for this frame (cheap when it was read already).
function WorldView.frame()
    local f = GetFrameCount()
    if f == WorldView.at then return end
    WorldView.at = f
    local c = GetFinalRenderedCamCoord()
    local rot = GetFinalRenderedCamRot(2)
    cx, cy, cz = c.x, c.y, c.z
    -- Forward from pitch (x) and yaw (z), as client/furnish_view.lua has it
    local p, h = math.rad(rot.x), math.rad(rot.z)
    local cp = math.cos(p)
    fx, fy, fz = -math.sin(h) * cp, math.cos(h) * cp, math.sin(p)
    -- The screen's corner: GTA's field of view is the height's
    local fov = GetFinalRenderedCamFov()
    local ty = math.tan(math.rad((fov and fov > 0) and fov or 50.0) * 0.5)
    local tx = ty * (GetAspectRatio(false) or (16 / 9))
    local t = math.sqrt(tx * tx + ty * ty) * MARGIN
    local n = math.sqrt(1.0 + t * t)
    cosT, sinT = 1.0 / n, t / n
end

--- Is a ball of radius `r` at x, y, z in view? (After WorldView.frame() this frame.) Also how far its middle is from the
--- camera, squared, for a caller that keeps what is near whether it is seen or not.
---@param x number @param y number @param z number
---@param r number  metres round it that count as it
---@return boolean seen, number d2
function WorldView.sees(x, y, z, r)
    local dx, dy, dz = x - cx, y - cy, z - cz
    local d2 = dx * dx + dy * dy + dz * dz
    local a = dx * fx + dy * fy + dz * fz   -- along the view
    if a < -r then return false, d2 end     -- all of it behind the camera
    local b = math.sqrt(math.max(0.0, d2 - a * a))   -- off the view's middle
    -- How far its middle is outside the cone's side: in view when that is less than its radius
    return b * cosT - a * sinT <= r, d2
end
