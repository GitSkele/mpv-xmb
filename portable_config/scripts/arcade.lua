-- arcade.lua
-- Little games to play over whatever's on screen.
--   Ctrl+P   open the game picker (Up/Down + Enter, or press 1/2)
--   Esc      back out / quit
--
-- PONG    Up/Down move your paddle (left). First to 7 wins.
-- RUNNER  Space/Up jump, Down duck. Dodge crates and drones. Gets faster.

------------------------------------------------------------------------
-- SETTINGS
------------------------------------------------------------------------
local KEY = "ctrl+p"
local PAUSE_VIDEO = false        -- true = pause the video while you play
local ACCENT = "AD448E"          -- mpv purple (#8E44AD) in ASS BGR order

-- Pong
local PONG_WIN_SCORE = 7
local PONG_PLAYER_SPEED = 620
local PONG_CPU_SPEED = 400       -- lower = easier CPU
local PONG_BALL_START = 430
local PONG_BALL_MAX = 1050
local PONG_SPEEDUP = 1.06

-- Runner
local RUN_START_SPEED = 430
local RUN_MAX_SPEED = 1150
local RUN_ACCEL = 9              -- speed gained per second
------------------------------------------------------------------------

local overlay = mp.create_osd_overlay("ass-events")
local timer = nil
local W, H = 1280, 720
local mode = nil                 -- nil, "menu", "pong", "runner"
local keys = {}
local last_t = 0
local was_paused = false
local bindings = {}

------------------------------------------------------------------------
-- Drawing helpers
------------------------------------------------------------------------

local function rect(x, y, w, h, color, alpha)
    return string.format(
        "{\\an7\\pos(%d,%d)\\bord0\\shad0\\1c&H%s&\\1a&H%s&\\p1}m 0 0 l %d 0 %d %d 0 %d{\\p0}",
        x, y, color, alpha or "00", w, w, h, h)
end

local function text(x, y, an, size, str, color, bold)
    return string.format(
        "{\\an%d\\pos(%d,%d)\\bord2\\shad0\\3c&H000000&\\1c&H%s&\\fs%d\\b%d}%s",
        an, x, y, color or "FFFFFF", size, bold == false and 0 or 1, str)
end

local function update_size()
    local ow, oh = mp.get_osd_size()
    if ow and oh and oh > 0 then W = math.floor(H * ow / oh) end
end

local function show(ev)
    overlay.res_x = W
    overlay.res_y = H
    overlay.data = table.concat(ev, "\n")
    overlay:update()
end

local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

------------------------------------------------------------------------
-- Key handling
------------------------------------------------------------------------

local function bind(key, name, fn, complex)
    mp.add_forced_key_binding(key, "arcade-" .. name, fn, complex and { complex = true } or nil)
    bindings[#bindings + 1] = "arcade-" .. name
end

local function unbind_all()
    for _, n in ipairs(bindings) do mp.remove_key_binding(n) end
    bindings = {}
    keys = {}
end

local function hold(name)
    return function(e)
        if e.event == "down" or e.event == "repeat" then
            keys[name] = true
        elseif e.event == "up" then
            keys[name] = false
        elseif e.event == "press" then
            keys[name] = true
            mp.add_timeout(0.12, function() keys[name] = false end)
        end
    end
end

------------------------------------------------------------------------
-- PONG
------------------------------------------------------------------------

local pong = {}
local PW, PH, MARGIN, BALL = 14, 110, 36, 16

function pong.reset_ball(dir)
    local s = pong.s
    s.bx, s.by = W / 2 - BALL / 2, H / 2 - BALL / 2
    local a = math.random() * 0.8 - 0.4
    s.speed = PONG_BALL_START
    s.vx, s.vy = math.cos(a) * s.speed * dir, math.sin(a) * s.speed
    s.wait = 0.8
end

function pong.new()
    pong.s = { py = H / 2 - PH / 2, cy = H / 2 - PH / 2, ps = 0, cs = 0, over = false }
    pong.reset_ball(math.random() < 0.5 and -1 or 1)
end

function pong.bounce(paddle_y, dir)
    local s = pong.s
    local hit = clamp(((s.by + BALL / 2) - (paddle_y + PH / 2)) / (PH / 2), -1, 1)
    s.speed = math.min(PONG_BALL_MAX, s.speed * PONG_SPEEDUP)
    s.vx, s.vy = math.cos(hit) * s.speed * dir, math.sin(hit) * s.speed
end

function pong.step(dt)
    local s = pong.s
    local move = (keys.down and 1 or 0) - (keys.up and 1 or 0)
    s.py = clamp(s.py + move * PONG_PLAYER_SPEED * dt, 0, H - PH)
    if s.over then return end

    local target = (s.vx > 0) and (s.by + BALL / 2 - PH / 2) or (H / 2 - PH / 2)
    local diff, m = target - s.cy, PONG_CPU_SPEED * dt
    if math.abs(diff) > 6 then s.cy = clamp(s.cy + clamp(diff, -m, m), 0, H - PH) end

    if s.wait > 0 then s.wait = s.wait - dt return end
    s.flash = nil

    s.bx, s.by = s.bx + s.vx * dt, s.by + s.vy * dt
    if s.by <= 0 then s.by = 0; s.vy = math.abs(s.vy) end
    if s.by >= H - BALL then s.by = H - BALL; s.vy = -math.abs(s.vy) end

    if s.vx < 0 and s.bx <= MARGIN + PW and s.bx >= MARGIN - BALL
        and s.by + BALL >= s.py and s.by <= s.py + PH then
        s.bx = MARGIN + PW
        pong.bounce(s.py, 1)
    end
    if s.vx > 0 and s.bx + BALL >= W - MARGIN - PW and s.bx <= W - MARGIN
        and s.by + BALL >= s.cy and s.by <= s.cy + PH then
        s.bx = W - MARGIN - PW - BALL
        pong.bounce(s.cy, -1)
    end

    if s.bx < -BALL * 2 then
        s.cs = s.cs + 1; s.flash = "CPU scores"; pong.reset_ball(-1)
    elseif s.bx > W + BALL then
        s.ps = s.ps + 1; s.flash = "Point!"; pong.reset_ball(1)
    end
    if s.ps >= PONG_WIN_SCORE or s.cs >= PONG_WIN_SCORE then s.over = true end
end

function pong.draw()
    local s = pong.s
    local ev = { rect(0, 0, W, H, "000000", "90") }
    for y = 10, H - 10, 36 do ev[#ev + 1] = rect(W / 2 - 3, y, 6, 18, "FFFFFF", "80") end
    ev[#ev + 1] = text(W / 2 - 60, 24, 9, 64, tostring(s.ps))
    ev[#ev + 1] = text(W / 2 + 60, 24, 9, 64, tostring(s.cs))
    ev[#ev + 1] = rect(MARGIN, s.py, PW, PH, ACCENT)
    ev[#ev + 1] = rect(W - MARGIN - PW, s.cy, PW, PH, "FFFFFF")
    if s.over then
        ev[#ev + 1] = text(W / 2, H / 2 - 30, 5, 72, s.ps > s.cs and "YOU WIN" or "CPU WINS", ACCENT)
        ev[#ev + 1] = text(W / 2, H / 2 + 40, 5, 28, "Enter = play again    Esc = menu")
    else
        ev[#ev + 1] = rect(s.bx, s.by, BALL, BALL, "FFFFFF")
        if s.flash then ev[#ev + 1] = text(W / 2, H / 2 + 60, 5, 26, s.flash) end
    end
    ev[#ev + 1] = text(W / 2, H - 16, 2, 18, "Up/Down move   ·   Esc menu", "BBBBBB")
    show(ev)
end

function pong.keys()
    bind("UP", "up", hold("up"), true)
    bind("DOWN", "down", hold("down"), true)
    bind("ENTER", "enter", function() if pong.s.over then pong.new() end end)
end

------------------------------------------------------------------------
-- RUNNER
------------------------------------------------------------------------

local run = {}
local GROUND = 560
local GRAVITY = 2700
local JUMP_V = -980
local RW, RH = 44, 52            -- runner size standing
local DW, DH = 62, 32            -- runner size ducking
local RX = 140                   -- runner x position

local hiscore_file = mp.command_native({ "expand-path", "~~/arcade-runner-hiscore.txt" })

local function load_hi()
    local f = io.open(hiscore_file, "r")
    if not f then return 0 end
    local n = tonumber(f:read("*l") or "") or 0
    f:close()
    return n
end

local function save_hi(n)
    local f = io.open(hiscore_file, "w")
    if f then f:write(tostring(n)) f:close() end
end

function run.new()
    run.s = {
        y = GROUND - RH, vy = 0, ducking = false, on_ground = true,
        speed = RUN_START_SPEED, dist = 0, score = 0,
        obs = {}, next_gap = 600, over = false, started = false,
        hi = run.s and run.s.hi or load_hi(), anim = 0, dots = {},
    }
    for i = 1, 40 do
        run.s.dots[i] = { x = math.random() * W, y = GROUND + 8 + math.random() * 40, w = 2 + math.random() * 6 }
    end
end

function run.spawn()
    local s = run.s
    local o = {}
    local can_fly = s.score > 250
    if can_fly and math.random() < 0.3 then
        -- drone: low (jump it), mid (duck under), high (ignore)
        local lane = math.random(1, 3)
        o.kind = "drone"
        o.w, o.h = 46, 26
        o.y = ({ GROUND - 40, GROUND - 78, GROUND - 130 })[lane]
    else
        o.kind = "crate"
        local stack = math.random(1, (s.score > 500) and 3 or 2)
        o.w = 28 * stack + 6 * (stack - 1)
        o.h = math.random(38, 64)
        o.y = GROUND - o.h
    end
    o.x = W + 20
    s.obs[#s.obs + 1] = o
    local min_gap = 260 + s.speed * 0.45
    s.next_gap = min_gap + math.random() * (s.speed * 0.9)
end

function run.hitbox()
    local s = run.s
    if s.ducking and s.on_ground then
        return RX + 4, GROUND - DH + 4, DW - 8, DH - 6
    end
    return RX + 6, s.y + 4, RW - 12, RH - 8
end

function run.jump()
    local s = run.s
    if s.over then run.new() return end
    s.started = true
    if s.on_ground then
        s.vy = JUMP_V
        s.on_ground = false
    end
end

function run.step(dt)
    local s = run.s
    if s.over or not s.started then return end

    s.ducking = keys.down and true or false
    if keys.up and s.on_ground then run.jump() end

    -- physics
    local g = GRAVITY * ((s.ducking and not s.on_ground) and 2.6 or 1)
    if not s.on_ground then
        s.vy = s.vy + g * dt
        s.y = s.y + s.vy * dt
        if s.y >= GROUND - RH then
            s.y = GROUND - RH; s.vy = 0; s.on_ground = true
        end
    end

    s.speed = math.min(RUN_MAX_SPEED, s.speed + RUN_ACCEL * dt)
    local dx = s.speed * dt
    s.dist = s.dist + dx
    s.score = math.floor(s.dist / 40)
    s.anim = s.anim + dt * s.speed / 60

    for _, d in ipairs(s.dots) do
        d.x = d.x - dx
        if d.x < -10 then d.x = W + math.random() * 60 end
    end

    s.next_gap = s.next_gap - dx
    if s.next_gap <= 0 then run.spawn() end

    local hx, hy, hw, hh = run.hitbox()
    local keep = {}
    for _, o in ipairs(s.obs) do
        o.x = o.x - dx * (o.kind == "drone" and 1.08 or 1)
        if o.x + o.w > -20 then keep[#keep + 1] = o end
        local ox, oy, ow, oh = o.x + 3, o.y + 3, o.w - 6, o.h - 6
        if hx < ox + ow and hx + hw > ox and hy < oy + oh and hy + hh > oy then
            s.over = true
            if s.score > s.hi then s.hi = s.score; save_hi(s.hi) end
        end
    end
    s.obs = keep
end

function run.draw_runner(ev)
    local s = run.s
    if s.ducking and s.on_ground then
        local y = GROUND - DH
        ev[#ev + 1] = rect(RX, y, DW, DH, ACCENT)
        ev[#ev + 1] = rect(RX + DW - 16, y + 7, 8, 8, "FFFFFF")
        ev[#ev + 1] = rect(RX + DW - 13, y + 10, 4, 4, "000000")
        return
    end
    local y = s.y
    ev[#ev + 1] = rect(RX, y, RW, RH - 10, ACCENT)                 -- body
    ev[#ev + 1] = rect(RX + RW - 18, y + 9, 10, 10, "FFFFFF")      -- eye
    ev[#ev + 1] = rect(RX + RW - 14, y + 12, 5, 5, "000000")       -- pupil
    ev[#ev + 1] = rect(RX + 4, y - 8, 4, 8, ACCENT)                -- antenna
    ev[#ev + 1] = rect(RX + 1, y - 13, 10, 6, "FFFFFF")
    -- legs
    local step = (s.on_ground and s.started and not s.over) and (math.floor(s.anim) % 2) or 0
    local l1 = step == 0 and 10 or 5
    local l2 = step == 0 and 5 or 10
    ev[#ev + 1] = rect(RX + 8, y + RH - 10, 8, l1, ACCENT)
    ev[#ev + 1] = rect(RX + RW - 18, y + RH - 10, 8, l2, ACCENT)
end

function run.draw()
    local s = run.s
    local ev = { rect(0, 0, W, H, "000000", "90") }
    ev[#ev + 1] = rect(0, GROUND, W, 3, "FFFFFF", "30")
    for _, d in ipairs(s.dots) do ev[#ev + 1] = rect(d.x, d.y, d.w, 2, "FFFFFF", "70") end

    for _, o in ipairs(s.obs) do
        if o.kind == "crate" then
            ev[#ev + 1] = rect(o.x, o.y, o.w, o.h, "2E6AB8")       -- wooden crate (BGR)
            ev[#ev + 1] = rect(o.x + 4, o.y + 4, o.w - 8, o.h - 8, "3F86D9")
            ev[#ev + 1] = rect(o.x, o.y + o.h / 2 - 2, o.w, 4, "2E6AB8")
        else
            local flap = (math.floor(s.anim * 0.6) % 2 == 0) and -4 or 2
            ev[#ev + 1] = rect(o.x + 8, o.y + 8, o.w - 16, o.h - 12, "DDDDDD")
            ev[#ev + 1] = rect(o.x, o.y + flap, 18, 4, "FFFFFF")
            ev[#ev + 1] = rect(o.x + o.w - 18, o.y + flap, 18, 4, "FFFFFF")
            ev[#ev + 1] = rect(o.x + o.w / 2 - 3, o.y + 12, 6, 6, "3030FF")
        end
    end

    run.draw_runner(ev)

    ev[#ev + 1] = text(W - 30, 30, 9, 30, string.format("HI %05d   %05d", s.hi, s.score))

    if not s.started then
        ev[#ev + 1] = text(W / 2, H / 2 - 60, 5, 40, "Press Space to start")
    elseif s.over then
        ev[#ev + 1] = text(W / 2, H / 2 - 70, 5, 64, "GAME OVER", ACCENT)
        ev[#ev + 1] = text(W / 2, H / 2, 5, 28, "Space = try again    Esc = menu")
    end
    ev[#ev + 1] = text(W / 2, H - 16, 2, 18, "Space/Up jump   ·   Down duck   ·   Esc menu", "BBBBBB")
    show(ev)
end

function run.keys()
    bind("SPACE", "space", function() run.jump() end)
    bind("UP", "up", hold("up"), true)
    bind("DOWN", "down", hold("down"), true)
    bind("ENTER", "enter", function() if run.s.over then run.new() end end)
end

------------------------------------------------------------------------
-- MENU
------------------------------------------------------------------------

local games = {
    { name = "Pong", desc = "Classic bat and ball vs the CPU", mod = pong },
    { name = "Runner", desc = "Jump the crates, duck the drones", mod = run },
}
local sel = 1

local function menu_draw()
    local ev = { rect(0, 0, W, H, "000000", "70") }
    local bw, bh = 520, 140 + #games * 70
    local bx, by = W / 2 - bw / 2, H / 2 - bh / 2
    ev[#ev + 1] = rect(bx, by, bw, bh, "141414", "10")
    ev[#ev + 1] = text(W / 2, by + 28, 8, 40, "Pick a game", ACCENT)
    for i, g in ipairs(games) do
        local y = by + 90 + (i - 1) * 70
        if i == sel then ev[#ev + 1] = rect(bx + 20, y - 6, bw - 40, 62, ACCENT, "40") end
        ev[#ev + 1] = text(bx + 44, y, 7, 30, i .. "   " .. g.name)
        ev[#ev + 1] = text(bx + 86, y + 34, 7, 18, g.desc, "BBBBBB", false)
    end
    ev[#ev + 1] = text(W / 2, by + bh - 18, 2, 18, "Up/Down choose   ·   Enter play   ·   Esc close", "BBBBBB")
    show(ev)
end

------------------------------------------------------------------------
-- Mode switching
------------------------------------------------------------------------

local close_all, open_menu, start_game

local function tick()
    local now = mp.get_time()
    local dt = math.min(0.05, now - last_t)
    last_t = now
    update_size()
    if mode == "menu" then
        menu_draw()
    elseif mode then
        local g = (mode == "pong") and pong or run
        g.step(dt)
        g.draw()
    end
end

local function ensure_timer()
    if not timer then
        last_t = mp.get_time()
        timer = mp.add_periodic_timer(1 / 60, tick)
    end
end

start_game = function(i)
    unbind_all()
    local g = games[i]
    mode = (g.mod == pong) and "pong" or "runner"
    update_size()
    g.mod.new()
    g.mod.keys()
    bind("ESC", "esc", function() open_menu() end)
    ensure_timer()
end

open_menu = function()
    unbind_all()
    if not mode and PAUSE_VIDEO then
        was_paused = mp.get_property_bool("pause")
        mp.set_property_bool("pause", true)
    end
    mode = "menu"
    bind("UP", "up", function() sel = (sel - 2) % #games + 1 end)
    bind("DOWN", "down", function() sel = sel % #games + 1 end)
    bind("ENTER", "enter", function() start_game(sel) end)
    for i = 1, #games do bind(tostring(i), "num" .. i, function() start_game(i) end) end
    bind("ESC", "esc", function() close_all() end)
    ensure_timer()
end

close_all = function()
    unbind_all()
    mode = nil
    if timer then timer:kill() timer = nil end
    overlay:remove()
    if PAUSE_VIDEO and not was_paused then mp.set_property_bool("pause", false) end
end

math.randomseed(os.time())

mp.add_key_binding(KEY, "toggle", function()
    if mode then close_all() else open_menu() end
end)

-- for testing
mp.register_script_message("arcade-open", function() open_menu() end)
mp.register_script_message("arcade-start", function(i) start_game(tonumber(i) or 1) end)
