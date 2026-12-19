-- xmb.lua  -  PS3 XMB-inspired controls for mpv (original design, no Sony assets)
-- Needs osc=no in mpv.conf and no other control-bar script (modernz.lua, aero.lua).
-- Works with thumbfast for seek previews.
--
-- Colour: in script-opts/xmb.conf, e.g. theme=purple  or  theme=#E3412A  (any hex colour)
--   presets: blue (default), purple, green, red, gold, or month (real PS3 month colours)

local utils = require "mp.utils"
local options = require "mp.options"

local opts = {
    theme = "blue",
    title = "${?demuxer-via-network==yes:${media-title}}${?demuxer-via-network==no:${filename/no-ext}}",
    font = "Segoe UI",
    font_light = "Segoe UI Light",
    hidetimeout = 1.5,
    fadetime = 0.2,
    showonpause = true,
    clock = true,
    ribbon = true,
    ribbon_speed = 0.12,
    title_scroll_delay = 1.5,
    title_scroll_speed = 70,
    jump = 10,
    layout = "top",          -- "top" = title up by the clock, seek bar just above the buttons
                             -- "wave" = title on the wave ribbon, "classic" = title above the progress line
    seekbar = "ps3",         -- "ps3" = the PS3 movie player's green bar, "line" = thin glowing line
    title_on_wave = true,    -- old setting, only used if layout isn't set: true = "wave", false = "classic"
}
options.read_options(opts, "xmb")

------------------------------------------------------------------------
-- Colour themes: wash top, wash bottom, glow, soft accent
------------------------------------------------------------------------

local THEMES = {
    blue   = { "#0A3466", "#020E1E", "#3F9BE8", "#BFE6FF" },
    purple = { "#3A1356", "#0E0418", "#8E44AD", "#D8A8F0" },
    green  = { "#0F4A2E", "#03140C", "#3FBF7F", "#C8F2DA" },
    red    = { "#5A1420", "#180408", "#D2455A", "#F6C3CB" },
    gold   = { "#5A4310", "#161004", "#D9A83A", "#F6E3B5" },
}

-- Real PS3 XMB month colours (approximate, from the PS3 developer wiki)
local PS3_MONTHS = { "#CBCBCB", "#D8BF1A", "#6DB217", "#E17E9A", "#178816", "#9A61C8",
                     "#02CDC7", "#0C76C0", "#B444C0", "#E5A708", "#875B1E", "#E3412A" }

-- build a full palette (wash top, wash bottom, glow, soft accent) from one colour
local function palette_from_hex(hex)
    hex = hex:gsub("#", "")
    if #hex ~= 6 or not hex:match("^%x+$") then return nil end
    local r, g, b = tonumber(hex:sub(1, 2), 16), tonumber(hex:sub(3, 4), 16), tonumber(hex:sub(5, 6), 16)
    local function mix(f, toward)
        toward = toward or 0
        return string.format("#%02X%02X%02X",
            math.floor(r + (toward - r) * f + 0.5), math.floor(g + (toward - g) * f + 0.5), math.floor(b + (toward - b) * f + 0.5))
    end
    return { mix(0.62), mix(0.9), mix(0.05), mix(0.7, 255) }
end

local function theme_colours()
    local name = opts.theme or "blue"
    if name == "month" then
        return palette_from_hex(PS3_MONTHS[tonumber(os.date("%m"))]) or THEMES.blue
    end
    if name:sub(1, 1) == "#" then
        return palette_from_hex(name) or THEMES.blue
    end
    return THEMES[name] or THEMES.blue
end

------------------------------------------------------------------------
-- Drawing helpers
------------------------------------------------------------------------

local K = 0.5523
local H = 720
local W = 1280
local vis = 0
local overlay = mp.create_osd_overlay("ass-events")
local measure = mp.create_osd_overlay("ass-events")
measure.hidden = true
measure.compute_bounds = true

local function bgr(hex)
    hex = hex:gsub("#", "")
    return hex:sub(5, 6) .. hex:sub(3, 4) .. hex:sub(1, 2)
end

local function lerp_hex(a, b, t)
    a = a:gsub("#", ""); b = b:gsub("#", "")
    local out = {}
    for i = 1, 5, 2 do
        local ca, cb = tonumber(a:sub(i, i + 1), 16), tonumber(b:sub(i, i + 1), 16)
        out[#out + 1] = string.format("%02X", math.floor(ca + (cb - ca) * t + 0.5))
    end
    return table.concat(out)
end

local function fa(a) return math.floor(255 - (255 - a) * vis + 0.5) end
local function f(n) return string.format("%.1f", n) end

local function rrect(x, y, w, h, r)
    r = math.min(r, w / 2, h / 2)
    local k = r * K
    return table.concat({
        "m", f(x + r), f(y), "l", f(x + w - r), f(y),
        "b", f(x + w - r + k), f(y), f(x + w), f(y + r - k), f(x + w), f(y + r),
        "l", f(x + w), f(y + h - r),
        "b", f(x + w), f(y + h - r + k), f(x + w - r + k), f(y + h), f(x + w - r), f(y + h),
        "l", f(x + r), f(y + h),
        "b", f(x + r - k), f(y + h), f(x), f(y + h - r + k), f(x), f(y + h - r),
        "l", f(x), f(y + r),
        "b", f(x), f(y + r - k), f(x + r - k), f(y), f(x + r), f(y),
    }, " ")
end

local function ellipse(cx, cy, rx, ry)
    local kx, ky = rx * K, ry * K
    return table.concat({
        "m", f(cx), f(cy - ry),
        "b", f(cx + kx), f(cy - ry), f(cx + rx), f(cy - ky), f(cx + rx), f(cy),
        "b", f(cx + rx), f(cy + ky), f(cx + kx), f(cy + ry), f(cx), f(cy + ry),
        "b", f(cx - kx), f(cy + ry), f(cx - rx), f(cy + ky), f(cx - rx), f(cy),
        "b", f(cx - rx), f(cy - ky), f(cx - kx), f(cy - ry), f(cx), f(cy - ry),
    }, " ")
end
local function circle(cx, cy, r) return ellipse(cx, cy, r, r) end

-- same shapes traced the opposite way round: used as holes
local function circle_hole(cx, cy, r)
    local k = r * K
    return table.concat({
        "m", f(cx), f(cy - r),
        "b", f(cx - k), f(cy - r), f(cx - r), f(cy - k), f(cx - r), f(cy),
        "b", f(cx - r), f(cy + k), f(cx - k), f(cy + r), f(cx), f(cy + r),
        "b", f(cx + k), f(cy + r), f(cx + r), f(cy + k), f(cx + r), f(cy),
        "b", f(cx + r), f(cy - k), f(cx + k), f(cy - r), f(cx), f(cy - r),
    }, " ")
end

local function rrect_hole(x, y, w, h, r)
    r = math.min(r, w / 2, h / 2)
    local k = r * K
    return table.concat({
        "m", f(x + r), f(y),
        "b", f(x + r - k), f(y), f(x), f(y + r - k), f(x), f(y + r),
        "l", f(x), f(y + h - r),
        "b", f(x), f(y + h - r + k), f(x + r - k), f(y + h), f(x + r), f(y + h),
        "l", f(x + w - r), f(y + h),
        "b", f(x + w - r + k), f(y + h), f(x + w), f(y + h - r + k), f(x + w), f(y + h - r),
        "l", f(x + w), f(y + r),
        "b", f(x + w), f(y + r - k), f(x + w - r + k), f(y), f(x + w - r), f(y),
        "l", f(x + r), f(y),
    }, " ")
end

local function poly(pts)
    local s = { "m", f(pts[1]), f(pts[2]), "l" }
    for i = 3, #pts, 2 do s[#s + 1] = f(pts[i]); s[#s + 1] = f(pts[i + 1]) end
    return table.concat(s, " ")
end

local function box(x, y, w, h) return poly({ x, y, x + w, y, x + w, y + h, x, y + h }) end

local ev = {}

local function shape(path, color, alpha, o)
    o = o or {}
    local t = { "{\\an7\\pos(0,", o.dy or 0, ")\\shad0\\bord", o.bord or 0,
        "\\1c&H", bgr(color), "&\\1a&H", string.format("%02X", fa(alpha or 0)), "&" }
    if o.bord and o.bord > 0 then
        t[#t + 1] = "\\3c&H" .. bgr(o.bcolor or "#FFFFFF") .. "&\\3a&H" .. string.format("%02X", fa(o.balpha or 0)) .. "&"
    end
    if o.blur then t[#t + 1] = "\\blur" .. o.blur end
    if o.clip then t[#t + 1] = "\\clip(" .. o.clip .. ")" end
    if o.iclip then t[#t + 1] = "\\iclip(" .. o.iclip .. ")" end
    t[#t + 1] = "\\p1}"
    t[#t + 1] = path
    t[#t + 1] = "{\\p0}"
    ev[#ev + 1] = table.concat(t)
end

local function vgrad(x, y, w, h, ctop, cbot, atop, abot, steps)
    steps = steps or math.max(4, math.floor(h / 4))
    for i = 0, steps - 1 do
        local t = (steps > 1) and i / (steps - 1) or 0
        local y0 = math.floor(y + h * i / steps + 0.5)
        local y1 = math.max(math.floor(y + h * (i + 1) / steps + 0.5), y0 + 1)
        shape(box(x, y0, w, y1 - y0), lerp_hex(ctop, cbot, t), math.floor(atop + (abot - atop) * t + 0.5))
    end
end

local function esc(s)
    return (s:gsub("\\", "\\\\"):gsub("{", "\\{"):gsub("}", "\\}"):gsub("\n", " "))
end

-- XMB-style text: crisp white with a faint drop shadow; optional soft glow behind
local function text(x, y, an, size, str, o)
    o = o or {}
    local font = o.light and opts.font_light or opts.font
    local base = { "{\\q2\\an", an, "\\pos(", f(x), ",", f(y), ")\\fn", font, "\\fs", size,
        "\\b", o.bold and 1 or 0 }
    local clip = o.clip and ("\\clip(" .. o.clip .. ")") or ""
    if o.glow then
        ev[#ev + 1] = table.concat(base) .. "\\bord" .. (o.glow_size or 5) .. "\\shad0\\blur" .. (o.glow_blur or 7)
            .. "\\3c&H" .. bgr(o.glow_color or "#FFFFFF") .. "&\\3a&H" .. string.format("%02X", fa(o.glow_alpha or 0xC8))
            .. "&\\1a&HFF&" .. clip .. "}" .. esc(str)
    end
    ev[#ev + 1] = table.concat(base) .. "\\bord0\\shad1.2\\4c&H000000&\\4a&H" .. string.format("%02X", fa(0xA8))
        .. "&\\1c&H" .. bgr(o.color or "#FFFFFF") .. "&\\1a&H" .. string.format("%02X", fa(o.alpha or 0)) .. "&"
        .. clip .. "}" .. esc(str)
end

local width_cache = {}
local function text_width(str, size, light)
    local key = str .. "|" .. size .. "|" .. tostring(light)
    if width_cache[key] then return width_cache[key] end
    measure.res_x, measure.res_y = W, H
    measure.data = "{\\q2\\an7\\pos(0,0)\\fn" .. (light and opts.font_light or opts.font) .. "\\fs" .. size .. "\\bord0}" .. esc(str)
    local b = measure:update()
    local w = (b and b.x1 and b.x0) and (b.x1 - b.x0) or (#str * size * 0.5)
    width_cache[key] = w
    return w
end

------------------------------------------------------------------------
-- Icons (simple original glyphs)
------------------------------------------------------------------------

-- polygon with every corner rounded off (radius r)
local function round_poly(pts, r)
    local n = #pts / 2
    local function P(i) i = (i - 1) % n + 1; return pts[2 * i - 1], pts[2 * i] end
    local out = {}
    for i = 1, n do
        local px, py = P(i)
        local ax, ay = P(i - 1)
        local bx, by = P(i + 1)
        local la = math.sqrt((ax - px) ^ 2 + (ay - py) ^ 2)
        local lb = math.sqrt((bx - px) ^ 2 + (by - py) ^ 2)
        local rr = math.min(r, la / 2, lb / 2)
        local x1, y1 = px + (ax - px) / la * rr, py + (ay - py) / la * rr
        local x2, y2 = px + (bx - px) / lb * rr, py + (by - py) / lb * rr
        out[#out + 1] = { x1, y1, px, py, x2, y2 }
    end
    local t = { "m", f(out[1][1]), f(out[1][2]) }
    for i = 1, n do
        local c = out[i]
        if i > 1 then t[#t + 1] = "l"; t[#t + 1] = f(c[1]); t[#t + 1] = f(c[2]) end
        t[#t + 1] = "b"
        t[#t + 1] = f(c[1] + (c[3] - c[1]) * 0.55); t[#t + 1] = f(c[2] + (c[4] - c[2]) * 0.55)
        t[#t + 1] = f(c[5] + (c[3] - c[5]) * 0.55); t[#t + 1] = f(c[6] + (c[4] - c[6]) * 0.55)
        t[#t + 1] = f(c[5]); t[#t + 1] = f(c[6])
    end
    t[#t + 1] = "l"; t[#t + 1] = f(out[1][1]); t[#t + 1] = f(out[1][2])
    return table.concat(t, " ")
end

local function tri(x, y, s, dir)
    local r = s * 0.16
    if dir > 0 then return round_poly({ x - s * 0.45, y - s * 0.6, x + s * 0.65, y, x - s * 0.45, y + s * 0.6 }, r) end
    return round_poly({ x + s * 0.45, y - s * 0.6, x - s * 0.65, y, x + s * 0.45, y + s * 0.6 }, r)
end

-- vertical extent of a drawing path
local function path_bounds_y(path)
    local y0, y1 = math.huge, -math.huge
    local nums = {}
    for n in path:gmatch("[%-%d%.]+") do nums[#nums + 1] = tonumber(n) end
    for i = 2, #nums, 2 do
        local yv = nums[i]
        if yv < y0 then y0 = yv end
        if yv > y1 then y1 = yv end
    end
    return y0, y1
end

local function icon(path, alpha)
    shape(path, "#000000", 0xB8, { blur = 2 })
    shape(path, "#FFFFFF", alpha)
end
local glyph = {}
function glyph.play(x, y, s, a) icon(tri(x + s * 0.08, y, s, 1), a) end
function glyph.pause(x, y, s, a)
    icon(rrect(x - s * 0.38, y - s * 0.5, s * 0.27, s, s * 0.08) .. " " .. rrect(x + s * 0.11, y - s * 0.5, s * 0.27, s, s * 0.08), a)
end
function glyph.rew(x, y, s, a) icon(tri(x - s * 0.3, y, s * 0.8, -1) .. " " .. tri(x + s * 0.3, y, s * 0.8, -1), a) end
function glyph.ff(x, y, s, a) icon(tri(x - s * 0.3, y, s * 0.8, 1) .. " " .. tri(x + s * 0.3, y, s * 0.8, 1), a) end
function glyph.power(x, y, s, a)
    -- classic power symbol: ring open at the top with a bar through the gap
    local r, t, cy = s * 0.36, s * 0.12, y + s * 0.06
    local a0, a1 = math.rad(-90 + 40), math.rad(270 - 40)
    local outer, inner = {}, {}
    for i = 0, 24 do
        local ang = a0 + (a1 - a0) * i / 24
        outer[#outer + 1] = f(x + (r + t / 2) * math.cos(ang)) .. " " .. f(cy + (r + t / 2) * math.sin(ang))
        table.insert(inner, 1, f(x + (r - t / 2) * math.cos(ang)) .. " " .. f(cy + (r - t / 2) * math.sin(ang)))
    end
    local ring = "m " .. outer[1] .. " l " .. table.concat(outer, " ", 2) .. " " .. table.concat(inner, " ")
    local caps = circle(x + r * math.cos(a0), cy + r * math.sin(a0), t / 2) .. " " .. circle(x + r * math.cos(a1), cy + r * math.sin(a1), t / 2)
    icon(ring .. " " .. caps .. " " .. rrect(x - t / 2, y - s * 0.5, t, s * 0.46, t / 2), a)
end
function glyph.quit(x, y, s, a)
    -- PS3 "quit": the ring split by a diagonal gap into two outlined halves
    local R, t, g = s * 0.5, s * 0.1, s * 0.07
    local U = { 0.7071, -0.7071 }    -- along the gap (bottom-left to top-right)
    local V = { 0.7071, 0.7071 }     -- across it
    local function half(sign, r, gap)
        local lim = math.acos(math.min(1, gap / r))
        local pts = {}
        for i = 0, 20 do
            local ph = -lim + 2 * lim * i / 20
            local u, v = r * math.sin(ph), sign * r * math.cos(ph)
            pts[#pts + 1] = f(x + u * U[1] + v * V[1]) .. " " .. f(y + u * U[2] + v * V[2])
        end
        return "m " .. pts[1] .. " l " .. table.concat(pts, " ", 2)
    end
    local outer = half(1, R, g) .. " " .. half(-1, R, g)
    local inner = half(1, R - t, g + t) .. " " .. half(-1, R - t, g + t)
    shape(outer, "#000000", 0xB8, { blur = 2, iclip = inner })
    shape(outer, "#FFFFFF", a, { iclip = inner })
end
function glyph.playlist(x, y, s, a)
    -- play arrow with a plus, two list lines underneath
    local p = { tri(x - s * 0.2, y - s * 0.24, s * 0.52, 1) }
    p[#p + 1] = rrect(x + s * 0.22, y - s * 0.3, s * 0.3, s * 0.1, s * 0.04)
    p[#p + 1] = rrect(x + s * 0.32, y - s * 0.4, s * 0.1, s * 0.3, s * 0.04)
    for _, ly in ipairs({ 0.2, 0.42 }) do
        p[#p + 1] = circle(x - s * 0.42, y + ly * s, s * 0.07)
        p[#p + 1] = rrect(x - s * 0.26, y + ly * s - s * 0.055, s * 0.62, s * 0.11, s * 0.05)
    end
    icon(table.concat(p, " "), a)
end
function glyph.remove(x, y, s, a)
    local function bar(ang)
        local c, sn = math.cos(ang), math.sin(ang)
        local l, t = s * 0.46, s * 0.08
        local pts = {}
        for _, v in ipairs({ { -l, -t }, { l, -t }, { l, t }, { -l, t } }) do
            pts[#pts + 1] = x + v[1] * c - v[2] * sn
            pts[#pts + 1] = y + v[1] * sn + v[2] * c
        end
        return round_poly(pts, t * 0.9)
    end
    icon(bar(math.pi / 4) .. " " .. bar(-math.pi / 4), a)
end
function glyph.prev(x, y, s, a) icon(rrect(x - s * 0.58, y - s * 0.46, s * 0.17, s * 0.92, s * 0.07) .. " " .. tri(x + s * 0.12, y, s * 0.82, -1), a) end
function glyph.camera(x, y, s, a)
    -- classic camera: rounded body, raised top, lens cut out as a ring with a dot
    local body = rrect(x - s * 0.52, y - s * 0.26, s * 1.04, s * 0.66, s * 0.13)
    local top = poly({ x - s * 0.24, y - s * 0.26, x - s * 0.16, y - s * 0.42,
                       x + s * 0.16, y - s * 0.42, x + s * 0.24, y - s * 0.26 })
    local ly = y + s * 0.07
    local hole = circle(x, ly, s * 0.25)
    shape(body .. " " .. top, "#000000", 0xB8, { blur = 2, iclip = hole })
    shape(body .. " " .. top, "#FFFFFF", a, { iclip = hole })
    shape(circle(x, ly, s * 0.13), "#000000", 0xB8, { blur = 1.5 })
    shape(circle(x, ly, s * 0.13), "#FFFFFF", a)
end
function glyph.fullscreen(x, y, s, a, on)
    -- four chunky rounded corner brackets (pointing in when already fullscreen)
    local d, l, t = s * 0.5, s * 0.36, s * 0.15
    local parts = {}
    for _, c in ipairs({ { -1, -1 }, { 1, -1 }, { -1, 1 }, { 1, 1 } }) do
        local cx, cy = x + c[1] * d, y + c[2] * d
        local sx, sy = c[1], c[2]
        if on then cx, cy, sx, sy = x + c[1] * d * 0.38, y + c[2] * d * 0.38, -c[1], -c[2] end
        parts[#parts + 1] = rrect((sx > 0) and cx - l or cx, (sy > 0) and cy - t or cy, l, t, t / 2)
        parts[#parts + 1] = rrect((sx > 0) and cx - t or cx, (sy > 0) and cy - l or cy, t, l, t / 2)
    end
    icon(table.concat(parts, " "), a)
end
function glyph.stopwatch(x, y, s, a, label)
    -- ring with a crown button and a little side nub, speed number inside.
    -- sized to sit between the same top/bottom lines as the other icons.
    local cy = y + s * 0.05
    local R, r = s * 0.38, s * 0.31
    local ring = circle(x, cy, R)
    local hole = circle(x, cy, r)
    local crown = rrect(x - s * 0.11, y - s * 0.45, s * 0.22, s * 0.08, s * 0.035) .. " " ..
                  rrect(x - s * 0.045, y - s * 0.39, s * 0.09, s * 0.08, s * 0.015)
    local nub = round_poly({ x + R * 0.62, cy - R * 0.86, x + R * 0.84, cy - R * 1.08,
                             x + R * 1.02, cy - R * 0.90, x + R * 0.80, cy - R * 0.68 }, s * 0.03)
    local parts = ring .. " " .. crown .. " " .. nub
    shape(parts, "#000000", 0xB8, { blur = 2, iclip = hole })
    shape(parts, "#FFFFFF", a, { iclip = hole })
    local fs = (#label > 3) and s * 0.28 or s * 0.37
    text(x, cy + s * 0.01, 5, fs, label, { alpha = a, bold = true })
end

function glyph.subs(x, y, s, a)
    -- rounded bubble with three dots cut out (no tail)
    local bubble = rrect(x - s * 0.54, y - s * 0.37, s * 1.08, s * 0.74, s * 0.37)
    local dots = circle(x - s * 0.25, y, s * 0.09) .. " " .. circle(x, y, s * 0.09) .. " " .. circle(x + s * 0.25, y, s * 0.09)
    shape(bubble, "#000000", 0xB8, { blur = 2, iclip = dots })
    shape(bubble, "#FFFFFF", a, { iclip = dots })
end
function glyph.audio(x, y, s, a)
    -- two beamed notes
    local h1 = ellipse(x - s * 0.27, y + s * 0.3, s * 0.18, s * 0.13)
    local h2 = ellipse(x + s * 0.27, y + s * 0.2, s * 0.18, s * 0.13)
    local st1 = rrect(x - s * 0.14, y - s * 0.3, s * 0.1, s * 0.62, s * 0.04)
    local st2 = rrect(x + s * 0.4, y - s * 0.42, s * 0.1, s * 0.64, s * 0.04)
    local beam = round_poly({ x - s * 0.14, y - s * 0.3, x + s * 0.5, y - s * 0.44,
                              x + s * 0.5, y - s * 0.26, x - s * 0.14, y - s * 0.12 }, s * 0.04)
    icon(table.concat({ h1, h2, st1, st2, beam }, " "), a)
end
function glyph.tv(x, y, s, a)
    -- film strip (measured off the reference): two sprocket strips with a notch
    -- in the top and bottom of each, joined by two thin bars, open in the middle
    local H2 = s * 0.38                         -- half height of the strips
    local parts, cuts = {}, {}
    for _, side in ipairs({ -1, 1 }) do
        local x0 = (side < 0) and (x - s * 0.56) or (x + s * 0.288)
        local sw = s * 0.272
        local cx = x0 + sw / 2
        parts[#parts + 1] = rrect(x0, y - H2, sw, H2 * 2, s * 0.012)
        -- notches in the top and bottom edge
        cuts[#cuts + 1] = rrect(cx - s * 0.045, y - H2 - s * 0.02, s * 0.09, s * 0.065, s * 0.01)
        cuts[#cuts + 1] = rrect(cx - s * 0.045, y + H2 - s * 0.045, s * 0.09, s * 0.065, s * 0.01)
        -- three sprocket holes
        for _, hy in ipairs({ -0.19, 0, 0.19 }) do
            cuts[#cuts + 1] = rrect(cx - s * 0.068, y + hy * s - s * 0.042, s * 0.136, s * 0.084, s * 0.012)
        end
    end
    -- the two bars across the middle, set in from the top and bottom
    parts[#parts + 1] = box(x - s * 0.3, y - s * 0.268, s * 0.6, s * 0.064)
    parts[#parts + 1] = box(x - s * 0.3, y + s * 0.204, s * 0.6, s * 0.064)
    local body, holes = table.concat(parts, " "), table.concat(cuts, " ")
    shape(body, "#000000", 0xB8, { blur = 2, iclip = holes })
    shape(body, "#FFFFFF", a, { iclip = holes })
end
local function arc(cx, cy, r, thick, deg)
    local outer, inner = {}, {}
    local steps = 10
    for i = 0, steps do
        local ang = math.rad(-deg + 2 * deg * i / steps)
        outer[#outer + 1] = f(cx + (r + thick / 2) * math.cos(ang)) .. " " .. f(cy + (r + thick / 2) * math.sin(ang))
        table.insert(inner, 1, f(cx + (r - thick / 2) * math.cos(ang)) .. " " .. f(cy + (r - thick / 2) * math.sin(ang)))
    end
    local ends = ""
    for _, sgn in ipairs({ -1, 1 }) do
        local ang = math.rad(sgn * deg)
        ends = ends .. " " .. circle(cx + r * math.cos(ang), cy + r * math.sin(ang), thick / 2)
    end
    return "m " .. outer[1] .. " l " .. table.concat(outer, " ", 2) .. " " .. table.concat(inner, " ") .. ends
end

function glyph.speaker(x, y, s, a, level, muted)
    -- solid speaker; two waves when loud, one when quiet, X when muted
    local body = round_poly({ x - s * 0.52, y - s * 0.17, x - s * 0.26, y - s * 0.17, x + s * 0.04, y - s * 0.45,
                              x + s * 0.04, y + s * 0.45, x - s * 0.26, y + s * 0.17, x - s * 0.52, y + s * 0.17 }, s * 0.06)
    local parts = { body }
    if muted then
        local cx, cy, l, t = x + s * 0.42, y, s * 0.22, s * 0.095
        parts[#parts + 1] = round_poly({ cx - l, cy - l + t, cx - l + t, cy - l, cx + l, cy + l - t, cx + l - t, cy + l }, t * 0.6)
        parts[#parts + 1] = round_poly({ cx + l - t, cy - l, cx + l, cy - l + t, cx - l + t, cy + l, cx - l, cy + l - t }, t * 0.6)
    else
        local t = s * 0.085
        if level > 0 then parts[#parts + 1] = arc(x + s * 0.06, y, s * 0.2, t, 48) end
        if level > 0.5 then parts[#parts + 1] = arc(x + s * 0.06, y, s * 0.42, t, 50) end
    end
    icon(table.concat(parts, " "), a)
end
function glyph.clock(x, y, s, a)
    -- clock face: ring + hands
    local ring = circle(x, y, s * 0.5)
    local hole = circle(x, y, s * 0.37)
    shape(ring, "#000000", 0xB8, { blur = 2, iclip = hole })
    shape(ring, "#FFFFFF", a, { iclip = hole })
    icon(rrect(x - s * 0.055, y - s * 0.27, s * 0.11, s * 0.32, s * 0.05) .. " " ..
         rrect(x - s * 0.055, y - s * 0.055, s * 0.25, s * 0.11, s * 0.05), a)
end
function glyph.list(x, y, s, a)
    local p = {}
    for i = -1, 1 do
        p[#p + 1] = circle(x - s * 0.38, y + i * s * 0.3, s * 0.08)
        p[#p + 1] = rrect(x - s * 0.22, y + i * s * 0.3 - s * 0.065, s * 0.7, s * 0.13, s * 0.06)
    end
    icon(table.concat(p, " "), a)
end
function glyph.bookmark(x, y, s, a)
    icon(round_poly({ x - s * 0.32, y - s * 0.48, x + s * 0.32, y - s * 0.48, x + s * 0.32, y + s * 0.5,
                      x, y + s * 0.22, x - s * 0.32, y + s * 0.5 }, s * 0.06), a)
end
function glyph.info(x, y, s, a)
    local ring = circle(x, y, s * 0.5)
    local hole = circle(x, y, s * 0.37)
    shape(ring, "#000000", 0xB8, { blur = 2, iclip = hole })
    shape(ring, "#FFFFFF", a, { iclip = hole })
    icon(circle(x, y - s * 0.19, s * 0.07) .. " " .. rrect(x - s * 0.055, y - s * 0.06, s * 0.11, s * 0.3, s * 0.05), a)
end
function glyph.chip(x, y, s, a)
    -- processor chip, for hardware decoding
    local body = rrect(x - s * 0.32, y - s * 0.32, s * 0.64, s * 0.64, s * 0.08)
    local core = rrect(x - s * 0.15, y - s * 0.15, s * 0.3, s * 0.3, s * 0.04)
    local pins = {}
    for i = -1, 1 do
        local o = i * s * 0.2
        pins[#pins + 1] = rrect(x + o - s * 0.04, y - s * 0.5, s * 0.08, s * 0.14, s * 0.03)
        pins[#pins + 1] = rrect(x + o - s * 0.04, y + s * 0.36, s * 0.08, s * 0.14, s * 0.03)
        pins[#pins + 1] = rrect(x - s * 0.5, y + o - s * 0.04, s * 0.14, s * 0.08, s * 0.03)
        pins[#pins + 1] = rrect(x + s * 0.36, y + o - s * 0.04, s * 0.14, s * 0.08, s * 0.03)
    end
    shape(body .. " " .. table.concat(pins, " "), "#000000", 0xB8, { blur = 2, iclip = core })
    shape(body .. " " .. table.concat(pins, " "), "#FFFFFF", a, { iclip = core })
end
function glyph.more(x, y, s, a)
    icon(circle(x - s * 0.34, y, s * 0.11) .. " " .. circle(x, y, s * 0.11) .. " " .. circle(x + s * 0.34, y, s * 0.11), a)
end
function glyph.next(x, y, s, a) icon(rrect(x + s * 0.41, y - s * 0.46, s * 0.17, s * 0.92, s * 0.07) .. " " .. tri(x - s * 0.12, y, s * 0.82, 1), a) end

------------------------------------------------------------------------
-- State
------------------------------------------------------------------------

local st = {
    mx = -1, my = -1, mouse_in = false, last_move = 0,
    pressed = nil, dragging = nil, remaining = false, title_hover = nil,
    thumb = { w = 0, h = 0, available = false }, hits = {},
}
local bindings_on = false
local notify          -- PS3-style pop-up, defined further down
local chapter_poke = 0  -- time of the last skip/menu chapter change
local menu = { open = false, closing = false, t0 = 0, sel = 1, sub = nil, subsel = 1, scroll = 0, hits = {} }
local timer
local L = {}

local function prop(name, def)
    local v = mp.get_property_native(name)
    if v == nil then return def end
    return v
end

local function fmt_time(t)
    if not t then return "--:--" end
    t = math.max(0, t)
    local h = math.floor(t / 3600)
    local m = math.floor((t % 3600) / 60)
    local s = math.floor(t % 60)
    if h > 0 then return string.format("%d:%02d:%02d", h, m, s) end
    return string.format("%d:%02d", m, s)
end

local function hit(name)
    local b = st.hits[name]
    return b and st.mx >= b[1] and st.mx <= b[3] and st.my >= b[2] and st.my <= b[4]
end
local function add_hit(name, x0, y0, x1, y1) st.hits[name] = { x0, y0, x1, y1 } end

local function compute_layout()
    local ow, oh = mp.get_osd_size()
    if ow and oh and oh > 0 then W = H * ow / oh end
    L.mx = 60
    L.sx, L.sw = L.mx, W - 2 * L.mx
    L.cx = W / 2
    L.cy = H - 52
    local layout = opts.layout
    if layout ~= "top" and layout ~= "wave" and layout ~= "classic" then
        layout = opts.title_on_wave and "wave" or "classic"
    end
    L.layout = layout
    if layout == "top" then
        -- title + info top left (level with the clock), seek bar with inline times above the buttons
        L.sy = H - 84
        L.title_y = 32
        L.title_size = 28
        L.info_y = 54
        L.ribbon_y = H - 58          -- wave runs level with the button row
        local tmw = text_width("00:00:00", 17, false)
        L.tw = tmw
        L.bx = L.sx + tmw + 18
        L.bw = L.sw - 2 * (tmw + 18)
        L.top = L.sy - 30
        return L
    elseif layout == "wave" then
        -- info line, then progress + times, then the title riding on the wave
        L.sy = H - 160
        L.info_y = L.sy - 16
        L.ribbon_y = H - 104
        L.title_y = H - 90
        L.title_size = 30
    else
        L.sy = H - 132
        L.info_y = L.sy - 16          -- "Stream · 1080p" sits just above the progress line
        L.title_y = L.info_y - 22
        L.ribbon_y = H - 98
        L.title_size = 34
    end
    L.top = math.min(L.title_y - L.title_size, L.info_y - 20) - 20
    L.bx, L.bw = L.sx, L.sw
    return L
end

local function in_bar()
    if not L.sy then return false end
    if L.layout == "top" and st.my >= 0 and st.my <= 72 then return true end   -- title / clock strip
    return st.my >= L.top and st.my <= H
end
local function window_controls_wanted() return (not prop("border", true)) or prop("fullscreen", false) end
local function in_top() return st.my >= 0 and st.my <= 50 and st.mx >= W - 330 end

------------------------------------------------------------------------
-- Thumbnails
------------------------------------------------------------------------

mp.register_script_message("thumbfast-info", function(json)
    local d = utils.parse_json(json)
    if type(d) == "table" then
        st.thumb.w, st.thumb.h = d.width or 0, d.height or 0
        st.thumb.available = d.available and not d.disabled
    end
end)

local thumb_shown = false
local function thumb_clear()
    if thumb_shown then
        mp.commandv("script-message-to", "thumbfast", "clear")
        thumb_shown = false
    end
end

------------------------------------------------------------------------
-- Ribbon
------------------------------------------------------------------------

local function wave_path(y0, amp, freq, phase, thick, step)
    step = step or 16
    local top, bot = {}, {}
    local x = -step
    while x <= W + step do
        local y = y0 + amp * math.sin(x * freq + phase) + amp * 0.35 * math.sin(x * freq * 2.3 + phase * 1.7)
        top[#top + 1] = f(x) .. " " .. f(y - thick / 2)
        table.insert(bot, 1, f(x) .. " " .. f(y + thick / 2))
        x = x + step
    end
    return "m " .. top[1] .. " l " .. table.concat(top, " ", 2) .. " " .. table.concat(bot, " ")
end

-- a thin line (or filled band) following any curve y = fy(x)
local function curve_line(fy, thick, step)
    step = step or 14
    local top, bot = {}, {}
    local x = -step
    while x <= W + step do
        local y = fy(x)
        top[#top + 1] = f(x) .. " " .. f(y - thick / 2)
        table.insert(bot, 1, f(x) .. " " .. f(y + thick / 2))
        x = x + step
    end
    return "m " .. top[1] .. " l " .. table.concat(top, " ", 2) .. " " .. table.concat(bot, " ")
end

local function curve_band(f1, f2, step)
    step = step or 14
    local top, bot = {}, {}
    local x = -step
    while x <= W + step do
        top[#top + 1] = f(x) .. " " .. f(f1(x))
        table.insert(bot, 1, f(x) .. " " .. f(f2(x)))
        x = x + step
    end
    return "m " .. top[1] .. " l " .. table.concat(top, " ", 2) .. " " .. table.concat(bot, " ")
end

-- cheap repeatable "random" numbers for the sparkles
local function rnd(i) local v = math.sin(i * 12.9898 + 78.233) * 43758.5453; return v - math.floor(v) end

-- PS3-style ribbon: two edges drifting at different rates so the band twists over
-- itself, fine strands fanning across it, a soft sheen where it folds, and a big
-- faint wave behind. Sparkles drift around it while paused.
local function draw_ribbon(col, t)
    local ph = t * opts.ribbon_speed * 2 * math.pi * 0.18
    local y0 = L.ribbon_y
    local fq = 0.0042 * 1280 / W
    local A = 19

    local function e1(x) return y0 + A * math.sin(x * fq + ph * 0.9 + 0.3) + A * 0.35 * math.sin(x * fq * 2.1 + ph * 1.3) end
    local function e2(x) return y0 + 3 + A * 1.15 * math.sin(x * fq * 0.82 - ph * 0.6 + 2.7) + A * 0.3 * math.sin(x * fq * 1.7 - ph * 1.1 + 1.0) end

    -- big faint wave behind
    local function b1(x) return y0 - 6 + 30 * math.sin(x * fq * 0.5 + ph * 0.45 + 1.2) end
    local function b2(x) return y0 + 10 + 26 * math.sin(x * fq * 0.46 - ph * 0.35 + 2.2) end
    shape(curve_band(b1, b2, 24), "#FFFFFF", 0xF2, { blur = 8 })
    shape(curve_line(b1, 1.0, 20), "#FFFFFF", 0xC8, { blur = 1 })

    -- coloured glow under the main ribbon
    shape(curve_band(e1, e2), col[3], 0xC4, { blur = 16 })
    -- translucent body
    shape(curve_band(e1, e2), "#FFFFFF", 0xE4, { blur = 1.5 })

    -- fine strands fanning across the band (pinch together where it twists)
    local N = 16
    for i = 0, N - 1 do
        local k = i / (N - 1)
        local wob = 1.3 * math.sin(i * 1.7 + ph * 0.8)
        local function fy(x) local a, b = e1(x), e2(x); return a + (b - a) * k + wob * math.sin(x * fq * 3 + i) end
        local edge = math.min(k, 1 - k)                   -- 0 at the edges, 0.5 in the middle
        local alpha = math.floor(0x48 + edge * 2 * 0x88)  -- edges brightest
        shape(curve_line(fy, (edge < 0.05) and 1.3 or 0.7, 16), "#FFFFFF", alpha, { blur = 0.4 })
    end

    -- sheen where the ribbon folds over (edges cross)
    local step = 6
    local prev = e1(-step) - e2(-step)
    local x = 0
    while x <= W do
        local d = e1(x) - e2(x)
        if (d > 0) ~= (prev > 0) then
            local yc = (e1(x) + e2(x)) / 2
            shape(ellipse(x, yc, 46, 7), "#FFFFFF", 0xA8, { blur = 10 })
            shape(ellipse(x, yc, 16, 2.2), "#FFFFFF", 0x60, { blur = 3 })
        end
        prev = d
        x = x + step
    end

    -- sparkles, only while paused, kept subtle
    if prop("pause", false) then
        for i = 1, 9 do
            local sp = 5 + rnd(i) * 9
            local sx = (rnd(i + 30) * (W + 80) + t * sp) % (W + 80) - 40
            local mid = (e1(sx) + e2(sx)) / 2
            local sy = mid + (rnd(i + 60) - 0.5) * 46 + 5 * math.sin(t * (0.4 + rnd(i + 90) * 0.4) + i)
            local tw = 0.5 + 0.5 * math.sin(t * (0.7 + rnd(i + 120) * 0.9) + i * 2.3)
            tw = tw * tw
            local r = 1.0 + rnd(i + 150) * 1.1
            shape(circle(sx, sy, r * 3.2), "#FFFFFF", math.floor(0xFF - 0x30 * tw), { blur = 4 })
            shape(circle(sx, sy, r), "#FFFFFF", math.floor(0xFF - 0xB8 * tw), { blur = 0.8 })
        end
    end
end

------------------------------------------------------------------------
-- Draw
------------------------------------------------------------------------

local function draw()
    ev = {}
    st.hits = {}
    compute_layout()
    if vis <= 0.001 then
        overlay:remove()
        thumb_clear()
        return
    end

    local col = theme_colours()
    local now = mp.get_time()
    local pos, dur = prop("time-pos"), prop("duration")
    local paused = prop("pause", false)
    local volume, muted = prop("volume", 100), prop("mute", false)
    local speed = prop("speed", 1)
    local pct = (pos and dur and dur > 0) and math.max(0, math.min(1, pos / dur)) or 0
    local chapters = prop("chapter-list", {})
    local pulse = 0.5 + 0.5 * math.sin(now * 3)

    -- colour wash
    local wash_top
    if L.layout == "top" then wash_top = L.sy - 42
    elseif L.layout == "wave" then wash_top = L.info_y - 30
    else wash_top = L.sy - 23 end
    vgrad(0, wash_top, W, H - wash_top, col[1], col[2], 0xFF, 0x0C, 40)   -- starts just above the progress line
    if L.layout == "top" then
        vgrad(0, 0, W, 110, col[2], col[1], 0x40, 0xFF, 24)                 -- a bit darker so the title reads
    elseif opts.clock or window_controls_wanted() then
        vgrad(0, 0, W, 90, col[2], col[1], 0x70, 0xFF, 20)
    end

    if opts.ribbon then draw_ribbon(col, now) end

    -- title + info line
    local title = mp.command_native({ "expand-text", opts.title }) or ""
    if title == "" then title = prop("filename", "") end
    local tsize, tx = L.title_size, L.mx
    local tmax = W - 2 * L.mx
    local tan = 1
    if L.layout == "top" then
        tan = 4                                              -- vertically centred on the clock's line
        tmax = W - L.mx - (window_controls_wanted() and 420 or 300) - 40
    end
    local tw = text_width(title, tsize, true)
    if tan == 4 then
        add_hit("title", tx, L.title_y - tsize / 2 - 4, tx + math.min(tw, tmax), L.title_y + tsize / 2 + 4)
    else
        add_hit("title", tx, L.title_y - tsize - 4, tx + math.min(tw, tmax), L.title_y + 4)
    end
    local shift = 0
    if tw > tmax and hit("title") then
        st.title_hover = st.title_hover or now
        local e = now - st.title_hover - opts.title_scroll_delay
        if e > 0 then
            local gap = "          "
            local cyc = text_width(title .. gap, tsize, true)
            local into = e % (cyc / opts.title_scroll_speed + 1.0) - 1.0
            shift = (into > 0) and into * opts.title_scroll_speed or 0
            title = title .. gap .. title
        end
    elseif not hit("title") then
        st.title_hover = nil
    end
    local tclip = string.format("%.0f,0,%.0f,%.0f", tx - 2, tx + tmax, H)
    text(tx - shift, L.title_y, tan, tsize, title, { light = true, glow = true, glow_color = col[2], glow_alpha = 0x88, glow_size = 6, glow_blur = 10, clip = tclip })

    local info = {}
    info[#info + 1] = prop("demuxer-via-network", false) and "Stream" or "Video"
    local hgt = prop("height")
    if hgt then info[#info + 1] = hgt .. "p" end
    local ci = prop("chapter", -1)
    if ci and ci >= 0 and chapters[ci + 1] then
        local ct = chapters[ci + 1].title
        info[#info + 1] = (ct and ct ~= "") and ct or ("Chapter " .. (ci + 1))
    end
    local pc = prop("playlist-count", 1)
    if pc and pc > 1 then info[#info + 1] = string.format("%d of %d", prop("playlist-pos-1", 1), pc) end
    text(tx + 2, L.info_y, (L.layout == "top") and 7 or 1, (L.layout == "top") and 15 or 17, table.concat(info, "    ·    "),
        { color = "#E8F2FC", alpha = 0x18, glow = true, glow_color = col[2], glow_alpha = 0x80, glow_size = 5, glow_blur = 8 })

    -- progress line
    add_hit("seek", L.bx - 6, L.sy - 12, L.bx + L.bw + 6, L.sy + 12)
    local px = L.bx + L.bw * pct
    if opts.seekbar == "ps3" then
        -- PS3 movie player: dark rounded trough, lime green fill, no knob
        local big = hit("seek") or st.dragging == "seek"
        local th = big and 9 or 7
        local ty = L.sy - th / 2
        local fw = math.max(0, px - L.bx)
        shape(rrect(L.bx - 1, ty - 1, L.bw + 2, th + 2, (th + 2) / 2), "#000000", 0x70, { blur = 1.5 })   -- soft outer edge
        shape(rrect(L.bx, ty, L.bw, th, th / 2), "#4A5058", 0x30)                                         -- trough
        shape(rrect(L.bx, ty, L.bw, th / 2, th / 4), "#6B727B", 0x60)                                      -- trough top sheen
        if dur and dur > 0 then
            for _, c in ipairs(chapters) do
                if c.time and c.time > 0 then
                    shape(box(L.bx + L.bw * c.time / dur - 0.75, ty + 1, 1.5, th - 2), "#000000", 0x60)
                end
            end
        end
        if fw > 0.5 then
            local fclip = string.format("%d,%d,%d,%d", math.floor(L.bx) - 2, math.floor(ty) - 6, math.ceil(px), math.ceil(ty + th) + 6)
            local full = rrect(L.bx, ty, L.bw, th, th / 2)
            shape(full, "#B8D82A", 0xA0, { blur = 5, clip = fclip })                     -- faint green glow
            shape(full, "#8DB800", 0, { clip = fclip })                                  -- fill
            shape(rrect(L.bx, ty, L.bw, th * 0.5, th / 4), "#C9E63C", 0x10, { clip = fclip })  -- bright top half
        end
    else
        local sh = (hit("seek") or st.dragging == "seek") and 4 or 2
        shape(box(L.bx, L.sy - sh / 2, L.bw, sh), "#FFFFFF", 0xB8)
        if dur and dur > 0 then
            for _, c in ipairs(chapters) do
                if c.time and c.time > 0 then
                    shape(box(L.bx + L.bw * c.time / dur - 1, L.sy - 4, 2, 8), "#FFFFFF", 0x70)
                end
            end
        end
        local px = L.bx + L.bw * pct
        shape(box(L.bx, L.sy - sh / 2 - 2, px - L.bx, sh + 4), col[4], 0x70, { blur = 4 })
        shape(box(L.bx, L.sy - sh / 2, px - L.bx, sh), "#FFFFFF", 0x08)
        shape(circle(px, L.sy, 9 + pulse * 2), col[4], 0x60, { blur = 6 })
        shape(circle(px, L.sy, (hit("seek") or st.dragging) and 5.5 or 4), "#FFFFFF", 0)
    end

    -- times
    local left = fmt_time(pos)
    local right = st.remaining and ("-" .. fmt_time(dur and pos and dur - pos or nil)) or fmt_time(dur)
    local rw = text_width(right, 17, false)
    if L.layout == "top" then
        -- PS3 style: times either side of the bar
        text(L.bx - 18, L.sy, 6, 17, left, {})
        text(L.sx + L.sw, L.sy, 6, 17, right, { color = col[4], alpha = 0x20 })
        add_hit("time", L.sx + L.sw - rw, L.sy - 11, L.sx + L.sw, L.sy + 11)
    else
        text(L.sx, L.sy + 12, 7, 17, left, {})
        text(L.sx + L.sw, L.sy + 12, 9, 17, right, { color = col[4], alpha = 0x20 })
        add_hit("time", L.sx + L.sw - rw, L.sy + 10, L.sx + L.sw, L.sy + 32)
    end

    -- centre controls with XMB selection box
    local btns = {
        { "prev", -170, glyph.prev, 18, (#chapters > 0 and (prop("chapter", -1) or -1) >= 0) and "Previous Chapter" or "Previous" },
        { "rew", -100, glyph.rew, 20, "Back " .. opts.jump .. "s" },
        { "play", 0, paused and glyph.play or glyph.pause, 28, paused and "Play" or "Pause" },
        { "ff", 100, glyph.ff, 20, "Forward " .. opts.jump .. "s" },
        { "next", 170, glyph.next, 18, (#chapters > 0 and (prop("chapter", -1) or -1) < #chapters - 1) and "Next Chapter" or "Next" },
    }
    local label
    for _, b in ipairs(btns) do
        local x = L.cx + b[2]
        local bw = (b[1] == "play") and 60 or 46
        local pw, ph = bw + 8, 54
        -- the clickable area is the whole highlight box (plus a hair of slack)
        add_hit(b[1], x - pw / 2 - 2, L.cy - ph / 2 - 2, x + pw / 2 + 2, L.cy + ph / 2 + 2)
        local h = hit(b[1])
        if h then
            shape(rrect(x - pw / 2 - 4, L.cy - ph / 2 - 4, pw + 8, ph + 8, 12), col[4], math.floor(0xB0 + 0x30 * pulse), { blur = 10 })
            shape(rrect(x - pw / 2, L.cy - ph / 2, pw, ph, 10), "#FFFFFF", st.pressed == b[1] and 0xD0 or 0xE6)
            shape(rrect(x - pw / 2, L.cy - ph / 2, pw, ph, 10), "#000000", 255, { bord = 1.2, bcolor = "#FFFFFF", balpha = 0x50 })
            label = { b[5], x }
        end
        b[3](x, L.cy, b[4], h and 0 or 0x28)
    end
    if label then text(label[2], L.cy + 34, 8, 16, label[1], { glow = true, glow_alpha = 0xD8 }) end

    -- volume (left)
    local vy = (L.layout == "top") and (L.cy - 3) or (L.cy - 12)   -- speaker row
    local vs = (L.layout == "top") and (L.cy + 15) or (L.cy + 8)    -- slider
    local is_muted = muted or volume <= 0
    local vtxt = is_muted and "Muted" or string.format("%d", math.floor(volume + 0.5))
    local vtw = 34 + text_width("100", 17, false)
    add_hit("mute", L.sx - 4, vy - 14, L.sx + vtw, vy + 12)
    local mh = hit("mute")
    if mh then shape(circle(L.sx + 11, vy, 15), col[4], 0xA8, { blur = 8 }) end
    glyph.speaker(L.sx + 11, vy, 22, mh and 0 or 0x40, math.min(1, volume / 100), is_muted)
    text(L.sx + 34, vy, 4, 17, vtxt, { alpha = mh and 0 or 0x40, glow = mh, glow_color = col[4] })
    local vbx, vbw = L.sx, 150
    add_hit("vol", vbx - 4, vs - 6, vbx + vbw + 4, vs + 10)
    local vh = hit("vol") or st.dragging == "vol"
    local lvl = (muted and 0) or math.min(1, volume / 100)
    shape(box(vbx, vs, vbw, vh and 3 or 2), "#FFFFFF", 0xB8)
    shape(box(vbx, vs, vbw * lvl, vh and 3 or 2), "#FFFFFF", 0x10)
    if vh then shape(circle(vbx + vbw * lvl, vs + 1, 4), "#FFFFFF", 0) end

    -- options (right), text only, XMB-like
    local sp = string.format("%.2f", speed):gsub("0+$", ""):gsub("%.$", ".0")
    local items = {
        { "fullscreen", prop("fullscreen", false) and "Windowed" or "Fullscreen",
          w = 18, icon = function(x, y, sz, a) glyph.fullscreen(x, y, sz * 0.9, a, prop("fullscreen", false)) end },
        { "shot", "Screenshot", w = 20.8, icon = glyph.camera },
        { "speed", sp, w = 18, dx = -0.25, icon = function(x, y, sz, a) glyph.stopwatch(x, y, sz * 1.15, a, sp) end },
    }
    if prop("demuxer-via-network", false) then
        items[#items + 1] = { "quality", "Quality", w = 21.6, icon = glyph.tv }
    end
    if (prop("playlist-count", 1) or 1) > 1 then items[#items + 1] = { "playlist", "Playlist", w = 21, icon = glyph.playlist } end
    items[#items + 1] = { "audio", "Audio", w = 19, dx = -0.5, icon = glyph.audio }
    items[#items + 1] = { "subs", "Subtitles", w = 21.6, icon = glyph.subs }
    local x = L.sx + L.sw
    for _, it in ipairs(items) do
        local w = it.w or (it.icon and 22) or text_width(it[2], 17, false)
        local x0 = x - w
        if x0 < L.cx + 205 then break end   -- keep clear of the skip-next button
        add_hit(it[1], x0 - 8, L.cy - 18, x + 8, L.cy + 18)
        local h = hit(it[1])
        if it.icon then
            if h then
                shape(circle(x0 + w / 2, L.cy, 16), col[4], 0xA0, { blur = 8 })
            end
            it.icon(x0 + w / 2 + (it.dx or 0), L.cy, 20, h and 0 or 0x50)
        else
            text(x, L.cy, 6, 17, it[2], { alpha = h and 0 or 0x50, glow = h, glow_color = col[4], glow_alpha = 0x90 })
        end
        if h and not it.icon then shape(box(x0, L.cy + 14, w, 1.5), col[4], 0x30, { blur = 1 }) end
        x = x0 - 26   -- same gap between every icon's edges
    end

    -- clock + window controls (top right)
    local cx = W - 40
    if window_controls_wanted() then
        for _, b in ipairs({ { "close", "✕" }, { "max", "▢" }, { "min", "—" } }) do
            local w = 30
            add_hit(b[1], cx - w, 18, cx, 46)
            local h = hit(b[1])
            text(cx - w / 2, 32, 5, 18, b[2], { alpha = h and 0 or 0x40, glow = h,
                glow_color = (b[1] == "close") and "#FF6A6A" or col[4] })
            cx = cx - w - 10
        end
        cx = cx - 16
    end
    if opts.clock then
        local hr = tonumber(os.date("%I"))           -- 12-hour clock, no leading zero
        text(cx, 32, 6, 20, os.date("%d/%m    ") .. hr .. os.date(":%M %p"), { alpha = 0x10 })
    end

    -- seek hover preview: time + chapter, thumbnail with a soft glow
    if (hit("seek") or st.dragging == "seek") and dur and dur > 0 then
        local frac = math.max(0, math.min(1, (st.mx - L.bx) / L.bw))
        local t = frac * dur
        local hx = L.bx + L.bw * frac
        local lbl = fmt_time(t)
        for i, c in ipairs(chapters) do
            if c.time and c.time <= t then
                lbl = fmt_time(t) .. "    " .. ((c.title and c.title ~= "") and c.title or ("Chapter " .. i))
            end
        end
        local lw = text_width(lbl, 17, false)
        local lx = math.max(L.bx + lw / 2, math.min(hx, L.bx + L.bw - lw / 2))
        text(lx, L.sy - 14, 2, 17, lbl, { glow = true, glow_color = col[4], glow_alpha = 0x90 })

        local ow, oh = mp.get_osd_size()
        if st.thumb.available and st.thumb.w > 0 and ow and ow > 0 then
            local sc = oh / H
            local tw_v, th_v = st.thumb.w / sc, st.thumb.h / sc
            local txv = math.max(L.bx, math.min(hx - tw_v / 2, L.bx + L.bw - tw_v))
            local tyv = L.sy - 44 - th_v
            local inner = string.format("%.0f,%.0f,%.0f,%.0f", txv, tyv, txv + tw_v, tyv + th_v)
            shape(rrect(txv - 8, tyv - 8, tw_v + 16, th_v + 16, 12), col[3], 0x70, { blur = 12, iclip = inner })
            shape(rrect(txv - 3, tyv - 3, tw_v + 6, th_v + 6, 6), "#FFFFFF", 0xA8, { blur = 3, iclip = inner })
            mp.commandv("script-message-to", "thumbfast", "thumb", tostring(t),
                tostring(math.floor(txv * sc + 0.5)), tostring(math.floor(tyv * sc + 0.5)))
            thumb_shown = true
        end
    else
        thumb_clear()
    end

    overlay.res_x = W
    overlay.res_y = H
    overlay.data = table.concat(ev, "\n")
    overlay:update()
end

------------------------------------------------------------------------
-- Visibility
------------------------------------------------------------------------

local target = 0
local function should_show()
    if menu.open then return false end
    if prop("idle-active", false) then return false end   -- home screen instead
    if st.dragging then return true end
    if mp.get_time() - (st.seek_shown or 0) < 1.5 then return true end   -- keyboard seeks
    if opts.showonpause and prop("pause", false) and prop("time-pos") then return true end
    if not st.mouse_in then return false end
    if in_bar() then return true end
    return (mp.get_time() - st.last_move) < opts.hidetimeout
end

local update_bindings

-- lift subtitles above the bar while it's showing, put them back when it hides
-- and push mpv's own messages ("No subtitles", "Volume" etc.) below the title strip
local subs_raised, subs_base, osd_base = false, nil, nil
local function update_sub_pos()
    local want = vis > 0.5 and L.top ~= nil
    if want and not subs_raised then
        subs_base = mp.get_property_number("sub-pos", 100)
        local top = math.max(50, math.min(100, (L.top - 4) / H * 100))
        if top < subs_base then mp.set_property_number("sub-pos", math.floor(top)) end
        if L.layout == "top" then
            osd_base = mp.get_property_number("osd-margin-y", 22)
            mp.set_property_number("osd-margin-y", math.max(osd_base, 88))
        end
        subs_raised = true
    elseif not want and subs_raised then
        if subs_base then mp.set_property_number("sub-pos", subs_base) end
        if osd_base then mp.set_property_number("osd-margin-y", osd_base); osd_base = nil end
        subs_raised = false
    end
end

local function tick()
    target = should_show() and 1 or 0
    local step = (1 / 30) / math.max(0.01, opts.fadetime)
    if vis < target then vis = math.min(target, vis + step)
    elseif vis > target then vis = math.max(target, vis - step) end
    update_bindings()
    draw()
    update_sub_pos()
    if vis <= 0 and target == 0 and timer then timer:kill(); timer = nil end
end

local function wake()
    if not timer then timer = mp.add_periodic_timer(1 / 30, tick) end
end

------------------------------------------------------------------------
-- Input
------------------------------------------------------------------------

local function seek_to_mouse(exact)
    local dur = prop("duration")
    if not dur or dur <= 0 then return end
    local frac = math.max(0, math.min(1, (st.mx - L.bx) / L.bw))
    mp.commandv("seek", tostring(frac * 100), exact and "absolute-percent+exact" or "absolute-percent+keyframes")
end

local function vol_to_mouse()
    local frac = math.max(0, math.min(1, (st.mx - L.sx) / 150))
    mp.set_property_number("volume", math.floor(frac * 100 + 0.5))
    if frac > 0 then mp.set_property_bool("mute", false) end
end

local actions = {
    play = function() mp.commandv("cycle", "pause") end,
    rew = function() mp.commandv("seek", tostring(-opts.jump), "relative", "exact") end,
    ff = function() mp.commandv("seek", tostring(opts.jump), "relative", "exact") end,
    -- skip buttons go through chapters first, then move to the next/previous file
    prev = function()
        local ch, n = prop("chapter", -1), #prop("chapter-list", {})
        if n > 0 and ch >= 0 then
            local start = (prop("chapter-list", {})[ch + 1] or {}).time or 0
            chapter_poke = mp.get_time()
            if (prop("time-pos", 0) - start) > 3 then
                mp.set_property_number("chapter", ch)            -- back to the start of this chapter
                return
            elseif ch > 0 then
                mp.set_property_number("chapter", ch - 1)
                return
            end
        end
        mp.commandv("playlist-prev")
    end,
    ["next"] = function()
        local ch, n = prop("chapter", -1), #prop("chapter-list", {})
        if n > 0 and ch < n - 1 then
            chapter_poke = mp.get_time()
            mp.set_property_number("chapter", ch + 1)
        else
            mp.commandv("playlist-next")
        end
    end,
    mute = function() mp.commandv("cycle", "mute") end,
    time = function() st.remaining = not st.remaining end,
    fullscreen = function() mp.commandv("cycle", "fullscreen") end,
    playlist = function() mp.commandv("script-binding", "select/select-playlist") end,
    quality = function() mp.commandv("script-binding", "quality_menu/video_formats_toggle") end,
    shot = function() mp.commandv("script-binding", "xmb/screenshot") end,
    audio = function()
        local n = 0
        for _, t in ipairs(prop("track-list", {})) do if t.type == "audio" then n = n + 1 end end
        if n <= 1 then
            local t = prop("current-tracks/audio")
            notify("Only one audio track", glyph.audio, t and ((t.lang and t.lang:upper()) or t.title) or nil)
        else mp.commandv("script-binding", "select/select-aid") end
    end,
    subs = function()
        local n = 0
        for _, t in ipairs(prop("track-list", {})) do if t.type == "sub" then n = n + 1 end end
        if n == 0 then notify("No subtitles", glyph.subs, "This video has no subtitle tracks")
        else mp.commandv("script-binding", "select/select-sid") end
    end,
    speed = function()
        local s = prop("speed", 1)
        local nxt = 1
        for _, v in ipairs({ 1, 1.25, 1.5, 1.75, 2 }) do if v > s + 0.01 then nxt = v; break end end
        mp.set_property_number("speed", nxt)
    end,
    close = function() mp.commandv("quit") end,
    max = function()
        if prop("fullscreen", false) then mp.commandv("set", "fullscreen", "no")
        else mp.commandv("cycle", "window-maximized") end
    end,
    min = function() mp.commandv("set", "window-minimized", "yes") end,
}

local right_actions = {
    rew = function() mp.commandv("add", "chapter", "-1") end,
    ff = function() mp.commandv("add", "chapter", "1") end,
    speed = function() mp.set_property_number("speed", 1) end,
    quality = function() mp.commandv("script-binding", "quality_menu/audio_formats_toggle") end,
    title = function() mp.commandv("script-binding", "memo-history") end,
}

local function element_under_mouse()
    for name in pairs(st.hits) do
        if name ~= "title" and hit(name) then return name end
    end
    if hit("title") then return "title" end
end

local function on_left(e)
    if e.event == "down" then
        local name = element_under_mouse()
        st.pressed = name
        if name == "seek" then st.dragging = "seek"; seek_to_mouse(false)
        elseif name == "vol" then st.dragging = "vol"; vol_to_mouse() end
        wake()
    elseif e.event == "up" then
        local name = element_under_mouse()
        if st.dragging == "seek" then seek_to_mouse(true)
        elseif not st.dragging and name and name == st.pressed and actions[name] then actions[name]() end
        st.pressed, st.dragging = nil, nil
        wake()
    end
end

local open_menu   -- defined with the menu below
local function on_right()
    local name = element_under_mouse()
    if name and right_actions[name] then right_actions[name]()
    elseif open_menu then open_menu() end
end

local function on_wheel(dir)
    return function() mp.commandv("add", "volume", tostring(dir * 5)); wake() end
end

update_bindings = function()
    local want = (not menu.open) and vis > 0.5 and st.mouse_in and (in_bar() or (window_controls_wanted() and in_top()))
    if want and not bindings_on then
        mp.add_forced_key_binding("MBTN_LEFT", "xmb-left", on_left, { complex = true })
        mp.add_forced_key_binding("MBTN_LEFT_DBL", "xmb-left-dbl", function() end)
        mp.add_forced_key_binding("MBTN_RIGHT", "xmb-right", on_right)
        mp.add_forced_key_binding("WHEEL_UP", "xmb-wheel-up", on_wheel(1))
        mp.add_forced_key_binding("WHEEL_DOWN", "xmb-wheel-down", on_wheel(-1))
        bindings_on = true
    elseif not want and bindings_on and not st.dragging then
        for _, n in ipairs({ "xmb-left", "xmb-left-dbl", "xmb-right", "xmb-wheel-up", "xmb-wheel-down" }) do
            mp.remove_key_binding(n)
        end
        bindings_on = false
    end
end

local menu_redraw
local home_mouse      -- home screen hover, defined further down
local function on_mouse(x, y, inside)
    local ow, oh = mp.get_osd_size()
    if not ow or ow == 0 then return end
    st.mx, st.my = x * W / ow, y * H / oh
    st.mouse_in = inside ~= false
    st.last_move = mp.get_time()
    if st.dragging == "seek" then seek_to_mouse(false)
    elseif st.dragging == "vol" then vol_to_mouse() end
    compute_layout()
    update_bindings()
    wake()
    if menu.open and menu_redraw then menu_redraw(true) end
    if home_mouse then home_mouse() end
end


------------------------------------------------------------------------
-- Rendering into other overlays (menu, spinner) with the same helpers
------------------------------------------------------------------------

local function render_to(alpha_vis, fn)
    local se, sv = ev, vis
    ev, vis = {}, alpha_vis
    fn()
    local out = table.concat(ev, "\n")
    ev, vis = se, sv
    return out
end

local function hgrad(x, y, w, h, c, a0, a1, steps)
    for i = 0, steps - 1 do
        local t = (steps > 1) and i / (steps - 1) or 0
        local x0 = math.floor(x + w * i / steps + 0.5)
        local x1 = math.max(math.floor(x + w * (i + 1) / steps + 0.5), x0 + 1)
        shape(box(x0, y, x1 - x0, h), c, math.floor(a0 + (a1 - a0) * t + 0.5))
    end
end

------------------------------------------------------------------------
-- Loading spinner (PS3 busy circle) while a stream buffers or a file opens
------------------------------------------------------------------------

local spin_ov = mp.create_osd_overlay("ass-events")
spin_ov.z = 5
local spin = { loading = false, since = nil, timer = nil, a = 0 }

local function spin_needed()
    return spin.loading or prop("paused-for-cache", false)
end

local function spin_tick()
    local now = mp.get_time()
    local need = spin_needed()
    if need then spin.since = spin.since or now else spin.since = nil end
    local show = need and (now - spin.since) > 0.35          -- don't flash on instant loads
    spin.a = math.max(0, math.min(1, spin.a + (show and 1 or -1) * (1 / 30) / 0.2))
    if spin.a <= 0 then
        spin_ov:remove()
        if not need and spin.timer then spin.timer:kill(); spin.timer = nil end
        return
    end
    compute_layout()
    local cx, cy
    if vis > 0.5 then cx, cy = W - 70, L.sy - 46 else cx, cy = W - 58, H - 58 end
    spin_ov.res_x, spin_ov.res_y = W, H
    spin_ov.data = render_to(spin.a, function()
        local col = theme_colours()
        local head = now * 2 * math.pi * 0.9
        shape(circle(cx, cy, 24), col[2], 0x90, { blur = 12 })
        local n = 12
        for i = 0, n - 1 do
            local ang = i / n * 2 * math.pi
            local behind = (head - ang) % (2 * math.pi) / (2 * math.pi)   -- 0 = head, 1 = just ahead of it
            local b = (1 - behind) ^ 2.2
            local x, y = cx + 15 * math.cos(ang), cy + 15 * math.sin(ang)
            shape(circle(x, y, 2.4 + b * 1.1), col[4], math.floor(0xFF - 0xC0 * b), { blur = 4 })
            shape(circle(x, y, 2.1 + b * 0.8), "#FFFFFF", math.floor(0xE8 - 0xE8 * b), { blur = 0.6 })
        end
    end)
    spin_ov:update()
end

local function spin_wake()
    if not spin.timer then spin.timer = mp.add_periodic_timer(1 / 30, spin_tick) end
end

mp.register_event("start-file", function() spin.loading = true; spin_wake() end)
mp.register_event("playback-restart", function() spin.loading = false; spin_wake() end)
mp.register_event("end-file", function() spin.loading = false; spin_wake() end)
mp.observe_property("paused-for-cache", "bool", function() spin_wake() end)

------------------------------------------------------------------------
-- Triangle menu: PS3-style options panel on the right (right-click)
------------------------------------------------------------------------

local menu_ov = mp.create_osd_overlay("ass-events")
menu_ov.z = 10
local menu_timer
local MENU_W, SUB_W, ROW = 330, 330, 44

local function speed_label()
    return (string.format("%.2f", prop("speed", 1)):gsub("0+$", ""):gsub("%.$", ".0"))
end

local home_menu_items   -- set by the home screen
local function main_items()
    if menu.home_item and home_menu_items then return home_menu_items(menu.home_item) end
    local items = {}
    local function add(t) items[#items + 1] = t end
    add({ label = "Audio", icon = glyph.audio, sub = "audio" })
    add({ label = "Subtitles", icon = glyph.subs, sub = "subs" })
    if prop("demuxer-via-network", false) then add({ label = "Quality", icon = glyph.tv, run = actions.quality }) end
    add({ label = "Speed", sub = "speed", icon = function(x, y, sz, a) glyph.stopwatch(x, y, sz * 1.15, a, speed_label()) end })
    if #prop("chapter-list", {}) > 0 then add({ label = "Chapters", icon = glyph.bookmark, sub = "chapters" }) end
    add({ label = "Screenshot", icon = glyph.camera, run = actions.shot })
    local fs = prop("fullscreen", false)
    add({ label = fs and "Windowed" or "Fullscreen", run = actions.fullscreen,
          icon = function(x, y, sz, a) glyph.fullscreen(x, y, sz * 0.9, a, fs) end })
    add({ label = "Last Played", icon = glyph.clock, run = function() mp.commandv("script-binding", "memo-last") end })
    add({ label = "History", icon = glyph.list, run = function() mp.commandv("script-binding", "memo-history") end })
    add({ label = "Information", icon = glyph.info, sub = "info" })
    add({ label = "Exit to Menu", icon = glyph.quit, run = function()
        mp.commandv("write-watch-later-config")   -- so Resume picks up from here
        mp.set_property("idle", "yes")            -- stay open on the home screen instead of closing
        mp.commandv("stop")
    end })
    add({ label = "Close Player", icon = glyph.power, run = function() mp.commandv("quit") end })
    return items
end

local SUB_TITLES = { audio = "Audio", subs = "Subtitles", speed = "Speed", chapters = "Chapters", info = "Information" }

local function human_size(b)
    if not b then return nil end
    if b >= 1024 ^ 3 then return string.format("%.2f GB", b / 1024 ^ 3) end
    return string.format("%.0f MB", b / 1024 ^ 2)
end

local function info_rows()
    local rows = {}
    local function add(k, v) if v and v ~= "" then rows[#rows + 1] = { label = k, value = v, info = true } end end
    local vp = prop("video-params", {}) or {}
    local w, h = vp.w or prop("width"), vp.h or prop("height")
    local vt = prop("current-tracks/video", {}) or {}
    local at = prop("current-tracks/audio", {}) or {}
    if w and h then
        local hdr = (vp.gamma == "pq") and "  ·  HDR10" or ((vp.gamma == "hlg") and "  ·  HLG" or "")
        if vt.title and vt.title:upper():find("DOLBY VISION") or (vt["dolby-vision-profile"]) then hdr = "  ·  Dolby Vision" end
        add("Resolution", string.format("%d × %d%s", w, h, hdr))
    end
    local vcodec = (vt.codec and vt.codec:upper()) or (prop("video-format") or ""):upper()
    if vt["codec-profile"] then vcodec = vcodec .. " " .. vt["codec-profile"] end
    add("Video", vcodec)
    local fps = prop("container-fps") or prop("estimated-vf-fps")
    if fps and fps > 0 then add("Frame rate", string.format("%.3f", fps):gsub("0+$", ""):gsub("%.$", "") .. " fps") end
    if at and at.codec then
        local ap = prop("audio-params", {}) or {}
        local ch = ap["channel-count"] or at["demux-channel-count"]
        local chs = ({ [1] = "Mono", [2] = "2.0", [6] = "5.1", [8] = "7.1" })[ch or 0] or (ch and (ch .. " ch")) or ""
        local name = (at["codec-desc"] and #at["codec-desc"] < 22) and at["codec-desc"] or at.codec:upper()
        if at["codec-profile"] then name = at["codec-profile"] end
        local extra = (at.title and at.title:lower():find("atmos") and not name:lower():find("atmos")) and "  Atmos" or ""
        add("Audio", name .. "  " .. chs .. extra .. ((at.lang and at.lang ~= "") and ("  ·  " .. at.lang:upper()) or ""))
    end
    local subs = 0
    for _, t in ipairs(prop("track-list", {})) do if t.type == "sub" then subs = subs + 1 end end
    add("Subtitles", (subs == 0) and "None" or (subs .. ((subs == 1) and " track" or " tracks")))
    local size, dur = prop("file-size"), prop("duration")
    if size and dur and dur > 0 then add("Bitrate", string.format("%.1f Mbps", size * 8 / dur / 1e6)) end
    add("File size", human_size(size))
    if dur then add("Length", fmt_time(dur)) end
    local ext = (prop("filename", "") or ""):match("%.([%w]+)$")
    local ff = prop("file-format")
    if ext and not prop("demuxer-via-network", false) then add("Format", ext:upper())
    elseif ff then add("Format", (ff:upper():gsub(",.*", ""))) end
    if prop("demuxer-via-network", false) then add("Source", "Stream") end
    return rows
end

local function sub_items(kind)
    local out = {}
    if kind == "info" then return info_rows() end
    if kind == "audio" or kind == "subs" then
        local tt = (kind == "audio") and "audio" or "sub"
        local pname = (kind == "audio") and "aid" or "sid"
        local any = false
        local tracks = {}
        for _, t in ipairs(prop("track-list", {})) do
            if t.type == tt then
                tracks[#tracks + 1] = t
                if t.selected then any = true end
            end
        end
        if kind == "subs" then
            out[#out + 1] = { label = "Off", on = not any, run = function() mp.set_property("sid", "no") end }
        end
        for _, t in ipairs(tracks) do
            local parts = {}
            if t.title and t.title ~= "" then parts[#parts + 1] = t.title end
            if t.lang and t.lang ~= "" then parts[#parts + 1] = t.lang:upper() end
            if t.codec then parts[#parts + 1] = t.codec end
            local lbl = (#parts > 0) and table.concat(parts, "  ·  ") or ("Track " .. t.id)
            out[#out + 1] = { label = lbl, on = t.selected, run = function() mp.set_property_number(pname, t.id) end }
        end
        if #tracks == 0 then out[#out + 1] = { label = (kind == "audio") and "No audio tracks" or "No subtitles", disabled = true } end
    elseif kind == "speed" then
        local cur = prop("speed", 1)
        for _, v in ipairs({ 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2 }) do
            local lbl = (v == 1) and "1.0x  (Normal)" or (string.format("%g", v) .. "x")
            out[#out + 1] = { label = lbl, on = math.abs(cur - v) < 0.01, run = function() mp.set_property_number("speed", v) end }
        end
    elseif kind == "chapters" then
        local cur = prop("chapter", -1)
        for i, c in ipairs(prop("chapter-list", {})) do
            local name = (c.title and c.title ~= "") and c.title or ("Chapter " .. i)
            out[#out + 1] = { label = fmt_time(c.time) .. "     " .. name, on = (cur == i - 1),
                run = function() chapter_poke = mp.get_time(); mp.set_property_number("chapter", i - 1) end }
        end
    end
    return out
end

local function menu_hit(name)
    local b = menu.hits[name]
    return b and st.mx >= b[1] and st.mx <= b[3] and st.my >= b[2] and st.my <= b[4]
end

local function rows_fit() return math.max(3, math.floor((H - 150) / ROW)) end

local function draw_row(x0, x1, y, item, selected, dim, with_icon)
    local col = theme_colours()
    if selected then
        shape(rrect(x0 - 4, y - ROW / 2 - 1, x1 - x0 + 8, ROW + 2, 12), col[4], 0xB8, { blur = 10 })
        shape(rrect(x0, y - ROW / 2 + 3, x1 - x0, ROW - 6, 10), "#FFFFFF", 0xE6)
        shape(rrect(x0, y - ROW / 2 + 3, x1 - x0, ROW - 6, 10), "#000000", 255, { bord = 1.2, bcolor = "#FFFFFF", balpha = 0x50 })
    end
    if item.info then
        text(x0 + 18, y, 4, 16, item.label, { alpha = 0x70, light = true })
        text(x0 + 118, y, 4, 18, item.value, { alpha = 0x10,
            clip = string.format("%d,0,%d,%d", math.floor(x0 + 116), math.ceil(x1 - 6), H) })
        return
    end
    local a = item.disabled and 0xA0 or (selected and 0 or (dim and 0x90 or 0x48))
    local tx = x0 + 18
    if with_icon then
        if item.icon then item.icon(x0 + 26, y, 20, a) end
        tx = x0 + 56
    else
        if item.on then text(x0 + 22, y, 5, 18, "✓", { alpha = a }) end
        tx = x0 + 42
    end
    text(tx, y, 4, selected and 21 or 20, item.label,
        { alpha = a,
          clip = string.format("%d,0,%d,%d", math.floor(tx) - 2, math.ceil(x1 - 10), H) })
end

menu_redraw = function()
    if not menu.open and not menu.closing then return end
    compute_layout()
    local now = mp.get_time()
    local k = math.min(1, (now - menu.t0) / 0.16)
    local ease = 1 - (1 - k) ^ 3
    local alpha = menu.closing and (1 - ease) or ease
    local slide = menu.closing and (ease * 30) or ((1 - ease) * 30)
    menu.hits = {}
    local items = main_items()
    if menu.sel > #items then menu.sel = #items end
    menu_ov.res_x, menu_ov.res_y = W, H
    menu_ov.data = render_to(alpha, function()
        local col = theme_colours()
        local px = W - MENU_W + slide
        -- dark wash fading in from the left edge of the panel(s)
        local left = menu.sub and (px - SUB_W) or px
        hgrad(left - 120, 0, 120, H, col[2], 0xFF, 0x60, 24)
        shape(box(left, 0, W - left + 40, H), col[2], 0x60)
        if menu.sub then shape(box(left, 0, SUB_W, H), "#000000", 0xB0) end
        shape(box(px, 0, 1.2, H), "#FFFFFF", 0xC8)

        -- main list, centred vertically
        local n = #items
        local y0 = H / 2 - (n - 1) * ROW / 2
        for i, it in ipairs(items) do
            local y = y0 + (i - 1) * ROW
            menu.hits["m" .. i] = { px + 14, y - ROW / 2, W - 10, y + ROW / 2 }
            local selected = (menu.sel == i) and not menu.sub
            local open_here = menu.sub and (menu.sel == i)
            draw_row(px + 18, W - 26, y, it, selected or open_here, menu.sub ~= nil and not open_here, true)
            if it.sub then
                text(W - 34, y, 6, 16, "›", { alpha = (selected or open_here) and 0x20 or 0x80 })
            end
        end

        -- submenu to the left of the main list
        if menu.sub then
            local sub = sub_items(menu.sub)
            if menu.subsel > #sub then menu.subsel = #sub end
            local sx = px - SUB_W
            local fit = rows_fit()
            if menu.subsel <= menu.scroll then menu.scroll = menu.subsel - 1 end
            if menu.subsel > menu.scroll + fit then menu.scroll = menu.subsel - fit end
            menu.scroll = math.max(0, math.min(menu.scroll, math.max(0, #sub - fit)))
            local shown = math.min(fit, #sub)
            local sy0 = H / 2 - (shown - 1) * ROW / 2
            text(sx + 24, sy0 - ROW, 1, 15, SUB_TITLES[menu.sub] or "", { alpha = 0x40, light = true })
            for j = 1, shown do
                local idx = j + menu.scroll
                local it = sub[idx]
                local y = sy0 + (j - 1) * ROW
                menu.hits["s" .. idx] = { sx + 10, y - ROW / 2, px - 6, y + ROW / 2 }
                draw_row(sx + 16, px - 16, y, it, menu.subsel == idx and not it.info, false, false)
            end
            if menu.scroll > 0 then text(sx + SUB_W / 2, sy0 - ROW / 2 - 6, 2, 14, "▲", { alpha = 0x70 }) end
            if menu.scroll + shown < #sub then text(sx + SUB_W / 2, sy0 + (shown - 1) * ROW + ROW / 2 + 4, 8, 14, "▼", { alpha = 0x70 }) end
        end
    end)
    menu_ov:update()
    if menu.closing and k >= 1 then
        menu.closing = false
        menu_ov:remove()
    end
end

local MENU_KEYS = { "UP", "DOWN", "LEFT", "RIGHT", "ENTER", "KP_ENTER", "ESC", "BS",
                    "MBTN_LEFT", "MBTN_RIGHT", "MBTN_LEFT_DBL", "WHEEL_UP", "WHEEL_DOWN" }

local close_menu

local function menu_move(d)
    if menu.sub == "info" then return end
    if menu.sub then
        local n = #sub_items(menu.sub)
        menu.subsel = ((menu.subsel - 1 + d) % math.max(1, n)) + 1
    else
        local n = #main_items()
        menu.sel = ((menu.sel - 1 + d) % n) + 1
    end
    menu_redraw()
end

local function menu_back()
    if menu.sub then menu.sub = nil; menu_redraw() else close_menu() end
end

local function run_and_close(fn)
    close_menu()
    if fn then fn() end
end

local function menu_select()
    if menu.sub then
        local it = sub_items(menu.sub)[menu.subsel]
        if it and not it.disabled and not it.info then run_and_close(it.run) end
    else
        local it = main_items()[menu.sel]
        if not it then return end
        if it.sub then
            menu.sub = it.sub
            menu.subsel, menu.scroll = 1, 0
            for i, s2 in ipairs(sub_items(it.sub)) do if s2.on then menu.subsel = i end end
            menu_redraw()
        else
            run_and_close(it.run)
        end
    end
end

local function menu_hover()
    for name in pairs(menu.hits) do
        if menu_hit(name) then
            local kind, idx = name:sub(1, 1), tonumber(name:sub(2))
            if kind == "m" and not menu.sub then menu.sel = idx; return "m", idx end
            if kind == "m" and menu.sub then return "m", idx end
            if kind == "s" then menu.subsel = idx; return "s", idx end
        end
    end
end

local function menu_click()
    local kind, idx = menu_hover()
    if kind == "s" then menu_select()
    elseif kind == "m" then
        if menu.sub and idx ~= menu.sel then menu.sub = nil end
        menu.sel = idx
        if menu.sub then menu.sub = nil; menu_redraw() else menu_select() end
    else
        close_menu()                                  -- clicked outside the panel
    end
end

local menu_handlers = {
    UP = function() menu_move(-1) end, DOWN = function() menu_move(1) end,
    WHEEL_UP = function() menu_move(-1) end, WHEEL_DOWN = function() menu_move(1) end,
    LEFT = menu_back, BS = menu_back,
    RIGHT = function() menu_select() end, ENTER = function() menu_select() end, KP_ENTER = function() menu_select() end,
    MBTN_LEFT = function() menu_click() end,
    MBTN_RIGHT = function()
        if mp.get_time() - menu.t0 < 0.4 then
            -- right-click twice: swap straight to mpv's own menu
            close_menu(true)
            mp.commandv("context-menu")
        else
            menu_back()
        end
    end,
    MBTN_LEFT_DBL = function() end,
}

close_menu = function(instant)
    if not menu.open then return end
    menu.open, menu.closing, menu.t0, menu.sub = false, true, mp.get_time(), nil
    for _, key in ipairs(MENU_KEYS) do mp.remove_key_binding("xmb-menu-" .. key) end
    if menu.after_close then menu.after_close() end       -- home screen takes its keys back
    if menu_timer then menu_timer:kill() end
    if instant == true then
        menu.closing = false
        menu_ov:remove()
        menu_timer = nil
        return
    end
    menu_timer = mp.add_periodic_timer(1 / 60, function()
        menu_redraw()
        if not menu.closing then menu_timer:kill(); menu_timer = nil end
    end)
    st.last_move = mp.get_time()
    wake()
end
menu_handlers.ESC = close_menu

open_menu = function(home_item)
    if menu.open then return end
    menu.open, menu.closing, menu.t0 = true, false, mp.get_time()
    menu.sel, menu.sub, menu.subsel, menu.scroll = 1, nil, 1, 0
    menu.home_item = (type(home_item) == "number") and home_item or nil
    update_bindings()                                     -- drops the bar's mouse bindings
    if menu.before_open then menu.before_open() end       -- home screen lets go of its keys
    for _, key in ipairs(MENU_KEYS) do
        mp.add_forced_key_binding(key, "xmb-menu-" .. key, menu_handlers[key], { repeatable = (key == "UP" or key == "DOWN") })
    end
    if menu_timer then menu_timer:kill() end
    -- animate in, then keep refreshing gently (track/speed changes, stopwatch number)
    menu_timer = mp.add_periodic_timer(1 / 60, function()
        menu_redraw()
        if menu.open and mp.get_time() - menu.t0 > 0.2 then
            menu_timer:kill()
            menu_timer = mp.add_periodic_timer(0.25, function() menu_redraw() end)
        end
    end)
    wake()
end

local _menu_draw_only = menu_redraw
menu_redraw = function(from_mouse)
    if from_mouse == true and menu.open then menu_hover() end   -- hover only follows real mouse movement
    _menu_draw_only()
end

mp.add_key_binding("MBTN_RIGHT", "menu", function()
    if menu.open then close_menu()
    elseif menu.home_right and menu.home_right() then return
    else open_menu() end
end)


------------------------------------------------------------------------
-- PS3-style notifications (top right): subtitles, audio, screenshots,
-- hardware decoding, speed and chapter changes
------------------------------------------------------------------------

local notif_ov = mp.create_osd_overlay("ass-events")
notif_ov.z = 8
local notif = { t0 = 0, dur = 2.6, timer = nil }
local loaded_at = 0

local function notif_tick()
    local now = mp.get_time()
    local e = now - notif.t0
    if not notif.text or e > notif.dur then
        notif_ov:remove()
        notif.text = nil
        if notif.timer then notif.timer:kill(); notif.timer = nil end
        return
    end
    compute_layout()
    local kin = math.min(1, e / 0.22)
    local ease = 1 - (1 - kin) ^ 3
    local a = ease
    if e > notif.dur - 0.35 then a = math.max(0, (notif.dur - e) / 0.35) end
    local slide = (1 - ease) * 40

    local tw = text_width(notif.text, 18, false)
    local sw = notif.sub and text_width(notif.sub, 14, false) or 0
    local bw = math.max(220, math.max(tw, sw) + 82)
    local bh = notif.sub and 62 or 50
    local x1 = W - 26 + slide
    local x0 = x1 - bw
    local y0 = ((vis > 0.5 and L.layout == "top") or prop("idle-active", false)) and 66 or 22
    local cy = y0 + bh / 2

    notif_ov.res_x, notif_ov.res_y = W, H
    notif_ov.data = render_to(a, function()
        local col = theme_colours()
        shape(rrect(x0 - 2, y0 + 3, bw + 4, bh + 4, 12), "#000000", 0x80, { blur = 10 })      -- drop shadow
        shape(rrect(x0, y0, bw, bh, 10), col[2], 0x28)                                         -- body
        shape(rrect(x0, y0, bw, bh / 2, 10), "#FFFFFF", 0xEE)                                  -- top sheen
        shape(rrect(x0, y0, bw, bh, 10), "#000000", 255, { bord = 1, bcolor = "#FFFFFF", balpha = 0x90 })
        shape(rrect(x0 + 6, y0 + bh - 2.5, bw - 12, 1.2, 0.6), col[4], 0x60, { blur = 2 })     -- glow line
        if notif.icon then notif.icon(x0 + 30, cy, 22, 0) end
        if notif.sub then
            text(x0 + 56, cy - 10, 4, 18, notif.text, {})
            text(x0 + 56, cy + 12, 4, 14, notif.sub, { alpha = 0x50, light = true })
        else
            text(x0 + 56, cy, 4, 18, notif.text, {})
        end
    end)
    notif_ov:update()
end

notify = function(textv, iconf, sub, dur)
    notif.text, notif.icon, notif.sub, notif.dur = textv, iconf, sub, dur or 2.6
    -- if one is already showing, swap the text without replaying the slide-in
    if notif.timer and mp.get_time() - notif.t0 < notif.dur - 0.35 then
        notif.t0 = mp.get_time() - 0.22
    else
        notif.t0 = mp.get_time()
    end
    if not notif.timer then notif.timer = mp.add_periodic_timer(1 / 60, notif_tick) end
end

local function track_desc(t)
    if not t then return nil end
    local parts = {}
    if t.title and t.title ~= "" then parts[#parts + 1] = t.title end
    if t.lang and t.lang ~= "" then parts[#parts + 1] = t.lang:upper() end
    if #parts == 0 then parts[1] = "Track " .. t.id end
    return table.concat(parts, "  ·  ")
end

local function settled() return mp.get_time() - loaded_at > 1.5 end
mp.register_event("file-loaded", function() loaded_at = mp.get_time() end)

mp.observe_property("sid", "native", function(_, v)
    if not settled() then return end
    if v == false or v == "no" or v == nil then notify("Subtitles off", glyph.subs)
    else notify("Subtitles", glyph.subs, track_desc(prop("current-tracks/sub"))) end
end)
mp.observe_property("aid", "native", function(_, v)
    if not settled() then return end
    if v == false or v == "no" or v == nil then notify("Audio off", glyph.audio)
    else notify("Audio", glyph.audio, track_desc(prop("current-tracks/audio"))) end
end)
mp.observe_property("sub-visibility", "bool", function(_, v)
    if not settled() then return end
    notify(v and "Subtitles shown" or "Subtitles hidden", glyph.subs)
end)
mp.observe_property("hwdec-current", "string", function(_, v)
    if not settled() then return end
    if v and v ~= "no" and v ~= "" then notify("Hardware decoding on", glyph.chip, v)
    else notify("Hardware decoding off", glyph.chip, "Using the CPU") end
end)
mp.observe_property("speed", "number", function(_, v)
    if not settled() or not v then return end
    local lbl = (string.format("%.2f", v):gsub("0+$", ""):gsub("%.$", ".0"))
    notify("Speed  " .. lbl .. "x", function(x, y, sz, a) glyph.stopwatch(x, y, sz * 1.15, a, lbl) end)
end)
local last_seek = 0
mp.register_event("seek", function() last_seek = mp.get_time() end)
mp.observe_property("chapter", "number", function(_, v)
    if not settled() or not v or v < 0 then return end
    local now = mp.get_time()
    if now - chapter_poke > 1.5 and now - last_seek > 1.0 then return end   -- normal playback rolling on
    local c = prop("chapter-list", {})[v + 1] or {}
    local name = (c.title and c.title ~= "") and c.title or nil
    notify("Chapter " .. (v + 1), glyph.bookmark, name)
end)

-- shortcuts that replace mpv's own text messages (bound in input.conf)
local function count_tracks(tt)
    local n = 0
    for _, t in ipairs(prop("track-list", {})) do if t.type == tt then n = n + 1 end end
    return n
end
mp.add_key_binding(nil, "cycle-sub", function()
    if count_tracks("sub") == 0 then notify("No subtitles", glyph.subs, "This video has no subtitle tracks"); return end
    mp.commandv("cycle", "sub")
end)
mp.add_key_binding(nil, "cycle-sub-back", function()
    if count_tracks("sub") == 0 then notify("No subtitles", glyph.subs, "This video has no subtitle tracks"); return end
    mp.commandv("cycle", "sub", "down")
end)
mp.add_key_binding(nil, "cycle-audio", function()
    if count_tracks("audio") <= 1 then notify("Only one audio track", glyph.audio, track_desc(prop("current-tracks/audio"))); return end
    mp.commandv("cycle", "audio")
end)
local function shot(mode)
    return function()
        local _, err = mp.command_native({ "screenshot", mode })
        if err then notify("Screenshot failed", glyph.camera, tostring(err))
        else notify("Screenshot saved", glyph.camera, "Saved to your screenshots folder") end
    end
end
mp.add_key_binding(nil, "screenshot", shot("video"))
mp.add_key_binding(nil, "screenshot-subs", shot("subtitles"))
mp.add_key_binding(nil, "screenshot-window", shot("window"))
mp.register_script_message("notify", function(t, sub) notify(t, glyph.info, sub) end)   -- for other scripts


------------------------------------------------------------------------
-- Home screen: when mpv is opened with nothing loaded, an XMB-style
-- "Recently Watched" row from the watch history (memo)
------------------------------------------------------------------------

local home_ov = mp.create_osd_overlay("ass-events")
home_ov.z = 2
local home = { on = false, items = {}, sel = 1, timer = nil, gen = 0, hits = {}, tw = 0, th = 0, shown = {} }
local HOME_MAX, TILE_W, TILE_H, TILE_GAP = 6, 224, 126, 26
local HOME_OV = 60     -- overlay ids 60-65 for the thumbnails
local IS_WIN = package.config:sub(1, 1) == "\\"
local home_tmp = os.getenv("TEMP") or os.getenv("TMP") or "/tmp"
local home_draw

local function read_history()
    local f = io.open(mp.command_native({ "expand-path", "~~/memo-history.log" }), "rb")
    if not f then return {} end
    local lines = {}
    for line in f:lines() do lines[#lines + 1] = line end
    f:close()
    local out, seen = {}, {}
    for i = #lines, 1, -1 do
        -- <timestamp>,<title length>,<title>,<path>,<entry length>
        local ts, tlen, rest = lines[i]:gsub("\r$", ""):match("^(%d+),(%d*),(.*)$")
        if ts then
            tlen = tonumber(tlen) or 0
            local title = rest:sub(1, tlen)
            local p = rest:sub(tlen + 2):match("^(.*),%d+$")
            if p then
                p = p:gsub(" %-%-opt=.*$", "")
                if not seen[p] then
                    seen[p] = true
                    local remote = p:find("://") ~= nil
                    local ok = remote
                    if not remote then local fh = io.open(p, "rb"); if fh then fh:close(); ok = true end end
                    if ok then
                        local name = (title ~= "") and title or ((p:match("([^/\\]+)$") or p):gsub("%.[%w]+$", ""))
                        out[#out + 1] = { path = p, name = name, remote = remote, ts = tonumber(ts) }
                        if #out >= HOME_MAX then break end
                    end
                end
            end
        end
    end
    return out
end

local function ago(ts)
    if not ts then return "" end
    local d = os.time() - ts
    if d < 3600 then return math.max(1, math.floor(d / 60)) .. " min ago" end
    if d < 86400 then local h = math.floor(d / 3600); return h .. (h == 1 and " hour ago" or " hours ago") end
    if d < 172800 then return "Yesterday" end
    if d < 7 * 86400 then return math.floor(d / 86400) .. " days ago" end
    return os.date("%d/%m/%Y", ts)
end

local function gen_thumbs(gen, i)
    if gen ~= home.gen or not home.on then return end
    local it = home.items[i]
    if not it then return end
    if it.remote then return gen_thumbs(gen, i + 1) end
    local file = utils.join_path(home_tmp, "mpv_xmb_home_" .. i .. ".bgra")
    os.remove(file)
    local exe = IS_WIN and mp.command_native({ "expand-path", "~~exe_dir/mpv.exe" }) or "mpv"
    local tw, th = home.tw, home.th
    local vf = string.format("lavfi=[scale=%d:%d:force_original_aspect_ratio=decrease,pad=%d:%d:(ow-iw)/2:(oh-ih)/2,format=bgra]", tw, th, tw, th)
    mp.command_native_async({
        name = "subprocess", playback_only = false,
        args = { exe, "--no-config", "--really-quiet", "--no-terminal", "--load-scripts=no", "--osc=no",
                 "--ytdl=no", "--keep-open=no", "--no-audio", "--no-sub", "--start=25%", "--frames=1",
                 "--hr-seek=no", "--vf=" .. vf, "--ovc=rawvideo", "--of=image2", "--ofopts=update=1",
                 "--o=" .. file, "--", it.path },
    }, function()
        if gen ~= home.gen then return end
        local f = io.open(file, "rb")
        if f then
            local size = f:seek("end")
            f:close()
            if size and size >= tw * th * 4 then it.thumb, it.tw, it.th = file, tw, th end
        end
        if home_draw then home_draw() end
        gen_thumbs(gen, i + 1)
    end)
end

local start_over = nil
local function play_item(i, from_start)
    local it = home.items[i]
    if not it then return end
    start_over = from_start and it.path or nil
    mp.commandv("loadfile", it.path, "replace")
end
mp.register_event("file-loaded", function()
    if start_over and prop("path") == start_over then mp.commandv("seek", "0", "absolute", "exact") end
    start_over = nil
end)

local function remove_from_history(path)
    local file = mp.command_native({ "expand-path", "~~/memo-history.log" })
    local f = io.open(file, "rb")
    if not f then return end
    local keep = {}
    for line in f:lines() do
        local _, tlen, rest = line:gsub("\r$", ""):match("^(%d+),(%d*),(.*)$")
        local p = rest and rest:sub((tonumber(tlen) or 0) + 2):match("^(.*),%d+$")
        if p then p = p:gsub(" %-%-opt=.*$", "") end
        if p ~= path then keep[#keep + 1] = line end
    end
    f:close()
    local out = io.open(file, "wb")
    if not out then notify("Couldn't remove it", glyph.remove, "The history file is locked"); return end
    if #keep > 0 then out:write(table.concat(keep, "\n"), "\n") end
    out:close()
end

home_menu_items = function(i)
    local it = home.items[i]
    if not it then return { { label = "Nothing here", disabled = true } } end
    local items = {}
    if it.remote then
        items[#items + 1] = { label = "Play", icon = glyph.play, run = function() play_item(i) end }
    else
        items[#items + 1] = { label = "Resume", icon = glyph.play, run = function() play_item(i) end }
        items[#items + 1] = { label = "Play from the Beginning", icon = glyph.prev, run = function() play_item(i, true) end }
    end
    items[#items + 1] = { label = "Remove from List", icon = glyph.remove, run = function()
        remove_from_history(it.path)
        notify("Removed", glyph.remove, it.name)
        home.items = read_history()
        home.sel = math.max(1, math.min(home.sel, #home.items))
        home.gen = home.gen + 1
        home.shown = {}
        for n = 1, HOME_MAX do mp.commandv("overlay-remove", HOME_OV + n - 1) end
        gen_thumbs(home.gen, 1)
    end }
    items[#items + 1] = { label = "Close Player", icon = glyph.power, run = function() mp.commandv("quit") end }
    return items
end

home_draw = function()
    if not home.on then return end
    compute_layout()
    local ow, oh = mp.get_osd_size()
    if not ow or not oh or oh == 0 then return end
    local sc = oh / H
    local now = mp.get_time()
    local x0, ty = L.mx, H * 0.36
    home.hits = {}
    for _, it in ipairs(home.items) do it.visible = false end

    home_ov.res_x, home_ov.res_y = W, H
    home_ov.data = render_to(1, function()
        local col = theme_colours()
        vgrad(0, 0, W, H, col[1], col[2], 0x00, 0x00, 48)                -- XMB background
        local keep = L.ribbon_y
        L.ribbon_y = H * 0.8
        draw_ribbon(col, now)
        L.ribbon_y = keep
        home.wins = {}
        local cx = W - 40
        if window_controls_wanted() then
            for _, b in ipairs({ { "close", "✕" }, { "max", "▢" }, { "min", "—" } }) do
                local w = 30
                home.wins[b[1]] = { cx - w, 18, cx, 46 }
                local h = st.mx >= cx - w and st.mx <= cx and st.my >= 18 and st.my <= 46 and not menu.open
                text(cx - w / 2, 32, 5, 18, b[2], { alpha = h and 0 or 0x40, glow = h,
                    glow_color = (b[1] == "close") and "#FF6A6A" or col[4] })
                cx = cx - w - 10
            end
            cx = cx - 16
        end
        local hr = tonumber(os.date("%I"))
        text(cx, 32, 6, 20, os.date("%d/%m    ") .. hr .. os.date(":%M %p"), { alpha = 0x10 })

        if #home.items == 0 then
            text(W / 2, H * 0.44, 5, 26, "Nothing watched yet", {})
            text(W / 2, H * 0.44 + 40, 5, 16, "Drag a video onto this window, or press Ctrl+V to paste a link", { alpha = 0x50, light = true })
            return
        end

        glyph.clock(x0 + 12, ty - 44, 20, 0x10)
        text(x0 + 34, ty - 44, 4, 22, "Recently Watched", { alpha = 0x10 })
        for i, it in ipairs(home.items) do
            local x = x0 + (i - 1) * (TILE_W + TILE_GAP)
            if x + TILE_W > W - L.mx + 1 then break end
            local sel = (i == home.sel)
            local y = ty - (sel and 8 or 0)
            it.vx, it.vy, it.visible = x, y, true
            home.hits[i] = { x - 6, y - 6, x + TILE_W + 6, y + TILE_H + 6 }
            if sel then
                shape(rrect(x - 12, y - 12, TILE_W + 24, TILE_H + 24, 16), col[4], 0x60, { blur = 16 })
                shape(rrect(x - 3, y - 3, TILE_W + 6, TILE_H + 6, 6), "#FFFFFF", 0x30, { blur = 2 })
            end
            shape(rrect(x, y, TILE_W, TILE_H, 4), "#000000", sel and 0x50 or 0x80)
            local hidden = (menu.open or menu.closing) and (x + TILE_W > W - MENU_W - 130)
            if not it.thumb or hidden then glyph.tv(x + TILE_W / 2, y + TILE_H / 2, 34, sel and 0x30 or 0x80) end
            if not sel then shape(rrect(x, y, TILE_W, TILE_H, 4), "#000000", 255, { bord = 1, bcolor = "#FFFFFF", balpha = 0xC0 }) end
        end
        local it = home.items[home.sel]
        if it then
            text(x0, ty + TILE_H + 34, 7, 26, it.name, { clip = string.format("0,0,%d,%d", math.floor(W - L.mx), H) })
            text(x0 + 1, ty + TILE_H + 70, 7, 15, ago(it.ts) .. (it.remote and "    ·    Link" or ""), { alpha = 0x50, light = true })
        end
        text(W / 2, H - 34, 5, 14, "←  →   Choose          Enter   Play          Ctrl+L   Last played          Ctrl+V   Paste a link",
            { alpha = 0x60, light = true })
    end)
    home_ov:update()

    -- thumbnails go on as images; only re-sent when something moves
    for i = 1, HOME_MAX do
        local it = home.items[i]
        local key = nil
        local covered = false
        if it and (menu.open or menu.closing) then
            local left = W - MENU_W - (menu.sub and SUB_W or 0) - 130     -- panel plus its fade
            covered = it.visible and (it.vx or 0) + TILE_W > left
        end
        if it and it.thumb and it.visible and not covered and it.tw == math.floor(TILE_W * sc) then
            key = string.format("%d,%d,%s", math.floor(it.vx * sc + 0.5), math.floor(it.vy * sc + 0.5), it.thumb)
        end
        if key ~= home.shown[i] then
            if key then
                mp.commandv("overlay-add", HOME_OV + i - 1, math.floor(it.vx * sc + 0.5), math.floor(it.vy * sc + 0.5),
                    it.thumb, 0, "bgra", it.tw, it.th, it.tw * 4)
            else
                mp.commandv("overlay-remove", HOME_OV + i - 1)
            end
            home.shown[i] = key
        end
    end
end

local function home_move(d)
    if #home.items == 0 then return end
    local visible = 0
    for _, it in ipairs(home.items) do if it.visible then visible = visible + 1 end end
    home.sel = math.max(1, math.min(math.max(1, visible), home.sel + d))
end

local home_click
local function home_target()
    for name, b in pairs(home.wins or {}) do
        if st.mx >= b[1] and st.mx <= b[3] and st.my >= b[2] and st.my <= b[4] then return nil, name end
    end
    for i, b in pairs(home.hits) do
        if st.mx >= b[1] and st.mx <= b[3] and st.my >= b[2] and st.my <= b[4] then return i end
    end
end

home_mouse = function()
    if not home.on or menu.open then return end
    local i, win = home_target()
    if i then home.sel = i end
    local want = (i or win) ~= nil
    if want and not home.lbound then
        mp.add_forced_key_binding("MBTN_LEFT", "xmb-home-click", function() home_click() end)
        home.lbound = true
    elseif not want and home.lbound then
        mp.remove_key_binding("xmb-home-click")
        home.lbound = false
    end
    return i
end

local HOME_KEYS = {
    LEFT = function() home_move(-1) end, RIGHT = function() home_move(1) end,
    WHEEL_UP = function() home_move(-1) end, WHEEL_DOWN = function() home_move(1) end,
    ENTER = function() play_item(home.sel) end, KP_ENTER = function() play_item(home.sel) end,
}

home_click = function()
    local i, win = home_target()
    if win then actions[win]() elseif i then play_item(i) end
end

menu.home_right = function()
    if not home.on then return false end
    local i = home_target() or home.sel
    if home.items[i] then home.sel = i; open_menu(i) end
    return true
end

local function home_bind()
    for key, fn in pairs(HOME_KEYS) do mp.add_forced_key_binding(key, "xmb-home-" .. key, fn) end
    home_mouse()
end
local function home_unbind()
    for key in pairs(HOME_KEYS) do mp.remove_key_binding("xmb-home-" .. key) end
    if home.lbound then mp.remove_key_binding("xmb-home-click"); home.lbound = false end
end
menu.before_open = function() if home.on then home_unbind() end end
menu.after_close = function() if home.on then home_bind() end end

local function home_sizes()
    local _, oh = mp.get_osd_size()
    local sc = (oh and oh > 0) and oh / H or 1
    return math.floor(TILE_W * sc), math.floor(TILE_H * sc)
end

local function home_show()
    if home.on then return end
    home.on = true
    home.items = read_history()
    home.sel, home.shown = 1, {}
    home.gen = home.gen + 1
    home.tw, home.th = home_sizes()
    home_bind()
    home.timer = mp.add_periodic_timer(1 / 30, home_draw)
    gen_thumbs(home.gen, 1)
end

local function home_hide()
    if not home.on then return end
    home.on = false
    home.gen = home.gen + 1
    home_unbind()
    if menu.open and menu.home_item then close_menu(true) end
    if home.timer then home.timer:kill(); home.timer = nil end
    home_ov:remove()
    for i = 1, HOME_MAX do mp.commandv("overlay-remove", HOME_OV + i - 1) end
    home.shown = {}
end

mp.observe_property("idle-active", "bool", function(_, v) if v then home_show() else home_hide() end end)

-- window resized: remake the thumbnails at the new size
local resize_t
mp.observe_property("osd-dimensions", "native", function()
    if not home.on then return end
    if resize_t then resize_t:kill() end
    resize_t = mp.add_timeout(0.4, function()
        local tw, th = home_sizes()
        if tw ~= home.tw then
            home.gen = home.gen + 1
            home.tw, home.th = tw, th
            for _, it in ipairs(home.items) do it.thumb = nil end
            gen_thumbs(home.gen, 1)
        end
    end)
end)

if mp.get_property_native("mouse-pos") ~= nil then
    mp.observe_property("mouse-pos", "native", function(_, m)
        if m then on_mouse(m.x, m.y, m.hover) end
    end)
else
    mp.add_key_binding("MOUSE_MOVE", "xmb-move", function()
        local x, y = mp.get_mouse_pos(); on_mouse(x, y, true)
    end)
    mp.add_key_binding("MOUSE_LEAVE", "xmb-leave", function() st.mouse_in = false; wake() end)
end

-- volume / mute changes pop the bar up briefly (mpv's own "Volume: xx%" text is turned off in input.conf)
local last_vol = {}
for _, p in ipairs({ "volume", "mute" }) do
    mp.observe_property(p, "native", function(_, v)
        if last_vol[p] ~= nil and v ~= last_vol[p] and not menu.open then st.seek_shown = mp.get_time() end
        last_vol[p] = v
        wake()
    end)
end

for _, p in ipairs({ "pause", "fullscreen", "speed", "chapter", "border", "osd-dimensions" }) do
    mp.observe_property(p, "native", function() wake() end)
end
mp.register_event("file-loaded", function() width_cache = {}; wake() end)
mp.register_event("seek", function() st.seek_shown = mp.get_time(); wake() end)

-- mpv's own grey seek bar isn't needed any more; this bar pops up on seeks instead
mp.set_property_bool("osd-bar", false)

mp.add_key_binding(nil, "show", function()
    st.last_move = mp.get_time(); st.mouse_in = true; wake()
end)
