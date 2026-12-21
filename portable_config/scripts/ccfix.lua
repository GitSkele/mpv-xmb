-- ccfix.lua
-- Fixes jumbled TV closed captions (eia_608, e.g. iTunes / TV recordings).
--
-- TV captions place every row at its own spot on screen (often near whoever
-- is talking). mpv only honours the first position per caption, and roll-up
-- captions leave the previous caption on screen one row higher, so lines end
-- up drawn over each other. This script hides mpv's own drawing for caption
-- tracks and draws each row at the position the captions asked for, with the
-- newest text winning when two captions want the same row.
-- Normal subtitle tracks are left completely alone.
--   v   still toggles subtitles on/off while it's active

-- XMB theme: this script's messages show as PS3-style pop-ups instead of plain text
mp.osd_message = function(text, dur)
    mp.commandv("script-message-to", "xmb", "notify", tostring(text or ""), "", tostring(dur or ""), "subs")
end

local options = require "mp.options"
local msg = require "mp.msg"
local last_logged = nil
local opts = {
    codecs = "eia_608,eia_708",   -- which subtitle codecs to fix
    positioned = true,            -- false = ignore caption positions, stack at the bottom instead
    size = 1.0,                   -- text size multiplier
    max_lines = 4,                -- (stacked mode only) most lines shown at once
    force = false,                -- testing: treat every subtitle track as captions
}
options.read_options(opts, "ccfix")

-- ffmpeg lays caption positions out on this canvas
local CC_W, CC_H = 384, 288
local ROW_H = 15

local overlay = mp.create_osd_overlay("ass-events")
local active = false
local shown = true
local saved_visibility = nil

local function is_cc(codec)
    if opts.force then return codec ~= nil end
    if not codec then return false end
    for c in opts.codecs:gmatch("[^,%s]+") do
        if c == codec then return true end
    end
    return false
end

local function esc(s)
    return (s:gsub("\\", "\\\\"):gsub("{", "\\{"):gsub("}", "\\}"))
end

local function strip_tags(s)
    -- \h is a caption "hard space" (used to indent); \n is a soft line break
    return (s:gsub("{[^}]*}", ""):gsub("\\h", " "):gsub("\\n", " "))
end

local function tidy(s)
    return (s:gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " "))
end

-- ASS-tagged caption text, whichever name this mpv version uses
local function caption_ass()
    local t = mp.get_property("sub-text/ass")
    if t == nil then t = mp.get_property("sub-text-ass") end
    return t
end

------------------------------------------------------------------------
-- Positioned mode: one entry per screen row, newest wins
------------------------------------------------------------------------

-- Captions that arrive together (same update) form a "batch". iTunes-style
-- caption tracks often stamp several captions that should appear one after
-- another with the same start and end time; we play a batch in order,
-- giving each caption a share of the time based on how much text it has.
local first_batch, batch_counter = {}, 0
local batch_arrival = {}       -- batch id -> time-pos when it arrived
local need_ticks = false

local function split_events(ass)
    local list = {}
    for ev in (ass .. "\n"):gmatch("(.-)\n") do
        if ev:match("%S") then list[#list + 1] = ev end
    end
    return list
end

local function pick_event(ass)
    local list = split_events(ass)
    need_ticks = false
    if #list == 0 then return "" end

    -- give events we haven't seen before a new batch id (one id per update)
    local present, new_batch = {}, nil
    for _, ev in ipairs(list) do
        present[ev] = true
        if not first_batch[ev] then
            if not new_batch then
                batch_counter = batch_counter + 1
                new_batch = batch_counter
                batch_arrival[new_batch] = mp.get_property_number("time-pos", 0)
            end
            first_batch[ev] = new_batch
        end
    end
    for ev in pairs(first_batch) do
        if not present[ev] then first_batch[ev] = nil end
    end

    -- only the newest batch counts; older captions are on their way out
    local newest = 0
    for _, ev in ipairs(list) do newest = math.max(newest, first_batch[ev]) end
    local batch = {}
    for _, ev in ipairs(list) do
        if first_batch[ev] == newest then batch[#batch + 1] = ev end
    end
    if #batch == 1 then return batch[1] end

    -- several captions bundled together: play them in sequence
    local now = mp.get_property_number("time-pos", 0)
    local s_start = mp.get_property_number("sub-start")
    local s_end = mp.get_property_number("sub-end")
    local arrival = batch_arrival[newest] or now
    local start = (s_start and math.abs(s_start - arrival) < 1.5) and s_start or arrival
    local stop = (s_end and s_end > start) and s_end or (start + 2 * #batch)
    local weights, total = {}, 0
    for i, ev in ipairs(batch) do
        local n = #strip_tags(ev) + 12          -- even short lines get a moment
        weights[i] = n; total = total + n
    end
    local frac = (now - start) / math.max(0.1, stop - start)
    local acc = 0
    need_ticks = true
    for i, ev in ipairs(batch) do
        acc = acc + weights[i] / total
        if frac < acc then return ev end
    end
    return batch[#batch]
end

local function parse_rows(ass)
    local rows, order = {}, {}
    local last_x, last_y
    local newest = pick_event(ass)
    -- rows inside a caption are separated by \N
    local text = newest:gsub("\\N", "\n")
    for piece in (text .. "\n"):gmatch("(.-)\n") do
        local x, y = piece:match("\\pos%(([%-%d%.]+),([%-%d%.]+)%)")
        x, y = tonumber(x), tonumber(y)
        if not y and last_y then x, y = last_x, last_y + ROW_H end
        local content = tidy(strip_tags(piece))
        if y and content ~= "" then
            local key = math.floor(y / ROW_H + 0.5)
            if not rows[key] then order[#order + 1] = key end
            rows[key] = { x = x or 38, y = y, text = content }
        end
        if y then last_x, last_y = x, y end
    end
    local out = {}
    for _, k in ipairs(order) do out[#out + 1] = rows[k] end
    table.sort(out, function(a, b) return a.y < b.y end)
    return out
end

------------------------------------------------------------------------
-- Stacked mode (fallback when there are no positions)
------------------------------------------------------------------------

local function clean_lines(text)
    local raw = {}
    for piece in (text .. "\n"):gmatch("(.-)\n") do
        local line = tidy(piece)
        if line ~= "" then raw[#raw + 1] = line end
    end
    local out = {}
    for i, line in ipairs(raw) do
        local keep = true
        for j, other in ipairs(raw) do
            if i ~= j then
                if other == line and j < i then keep = false; break end
                if #other > #line and other:sub(1, #line) == line then keep = false; break end
            end
        end
        if keep then out[#out + 1] = line end
    end
    while #out > opts.max_lines do
        local n = 1
        while out[n + 1] and not out[n + 1]:match("^[-–]") and n + 1 < #out do n = n + 1 end
        if #out - n < 1 then n = #out - opts.max_lines end
        for _ = 1, math.max(1, n) do table.remove(out, 1) end
    end
    return out
end

------------------------------------------------------------------------
-- Drawing
------------------------------------------------------------------------

local function style(size)
    local bord = mp.get_property_number("sub-border-size", 3) or 3
    local font = mp.get_property("sub-font", "sans-serif")
    return string.format("\\q2\\fn%s\\fs%.1f\\bord%.2f\\shad1\\3c&H000000&\\4c&H000000&\\4a&H80&\\1c&HFFFFFF&",
        font, size, bord * size / 38)
end

local function draw()
    if not active or not shown then overlay:remove(); return end
    local dim = mp.get_property_native("osd-dimensions") or {}
    local w, h = dim.w or 0, dim.h or 0
    if w == 0 or h == 0 then return end

    local events = {}
    local ass = opts.positioned and caption_ass() or nil
    local rows = ass and parse_rows(ass) or {}
    for _, r in ipairs(rows) do
        if not r.x or r.x < 0 or r.x > CC_W or r.y < 0 or r.y > CC_H then
            rows = {}   -- positions not in the expected layout: use the stacked style instead
            break
        end
    end
    if ass and ass ~= last_logged then
        last_logged = ass
        msg.verbose("caption: " .. ass:gsub("\n", " / "))
        msg.verbose(#rows > 0 and ("drawing " .. #rows .. " positioned row(s)") or "drawing stacked")
    end

    if #rows > 0 then
        -- map the caption canvas onto the actual picture (handles black bars)
        local ml, mr, mt, mb = dim.ml or 0, dim.mr or 0, dim.mt or 0, dim.mb or 0
        local vw, vh = w - ml - mr, h - mt - mb
        local size = vh / CC_H * ROW_H * 1.05 * opts.size
        local st = style(size)
        for _, r in ipairs(rows) do
            local x = ml + r.x / CC_W * vw
            local y = mt + r.y / CC_H * vh
            events[#events + 1] = string.format("{\\an7\\pos(%.1f,%.1f)%s}%s", x, y, st, esc(r.text))
        end
    else
        local text = mp.get_property("sub-text") or ""
        local lines = clean_lines(text)
        if #lines == 0 then overlay:remove(); return end
        for i, l in ipairs(lines) do lines[i] = esc(l) end
        local size = (mp.get_property_number("sub-font-size", 38) or 38) * (mp.get_property_number("sub-scale", 1) or 1) * opts.size * h / 720
        local margin = (mp.get_property_number("sub-margin-y", 34) or 34) * h / 720
        local pos = (mp.get_property_number("sub-pos", 100) or 100) / 100
        events[1] = string.format("{\\an2\\pos(%.1f,%.1f)%s}%s", w / 2, h * pos - margin, style(size), table.concat(lines, "\\N"))
    end

    if #events == 0 then overlay:remove(); return end
    overlay.res_x, overlay.res_y = w, h
    overlay.data = table.concat(events, "\n")
    overlay:update()
end

local function safe_draw()
    local ok, err = pcall(draw)
    if not ok then
        msg.error("drawing failed, switching to stacked captions: " .. tostring(err))
        opts.positioned = false
        pcall(draw)
    end
end

local function activate(on)
    if on == active then return end
    active = on
    if on then
        saved_visibility = mp.get_property_bool("sub-visibility")
        shown = saved_visibility ~= false
        mp.set_property_bool("sub-visibility", false)
        mp.add_forced_key_binding("v", "ccfix-toggle", function()
            shown = not shown
            mp.osd_message("Subtitles: " .. (shown and "on" or "off"), 1)
            safe_draw()
        end)
        msg.info("closed captions detected: drawing them cleanly")
    else
        mp.remove_key_binding("ccfix-toggle")
        if saved_visibility ~= nil then mp.set_property_bool("sub-visibility", shown) end
        overlay:remove()
    end
    safe_draw()
end

mp.observe_property("current-tracks/sub/codec", "string", function(_, codec)
    activate(is_cc(codec))
end)
mp.observe_property("sub-text", "string", function() if active then safe_draw() end end)
mp.observe_property("osd-dimensions", "native", function() if active then safe_draw() end end)
mp.register_event("end-file", function() activate(false) end)
mp.register_event("seek", function() first_batch = {}; batch_arrival = {} end)

-- while a bundled batch is playing, the text doesn't change by itself,
-- so redraw a few times a second to step through it
mp.add_periodic_timer(0.15, function()
    if active and need_ticks then safe_draw() end
end)

-- put mpv's own subtitle setting back before the file closes, so the
-- "hidden" state this script uses never gets saved by save-position-on-quit
mp.add_hook("on_unload", 10, function()
    if active and saved_visibility ~= nil then
        mp.set_property_bool("sub-visibility", shown)
    end
end)
