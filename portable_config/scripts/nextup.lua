-- nextup.lua
-- Netflix-style "Next up" countdown near the end of a video when there's
-- another one queued (e.g. the next episode in the folder via autoload).
-- Pops up at the credits chapter if the file has one, otherwise at a
-- per-show or default number of seconds before the end. The countdown
-- runs until a few seconds past the end, then moves on.
--   Enter = play now, Esc = cancel
-- Shows a thumbnail of the next episode for local files.
-- Needs keep-open=always in mpv.conf so mpv waits at the end of each file.

-- XMB theme: this script's messages show as PS3-style pop-ups instead of plain text
mp.osd_message = function(text, dur)
    mp.commandv("script-message-to", "xmb", "notify", tostring(text or ""), "", tostring(dur or ""), "tv")
end

local utils = require "mp.utils"

------------------------------------------------------------------------
-- SETTINGS
------------------------------------------------------------------------

-- Seconds before the end to pop up, for anything not listed below
local DEFAULT_SHOW_AT = 25

-- Per-show overrides. Matches any part of the file or folder name,
-- not case sensitive. Add more lines like:  ["show name"] = seconds,
local SHOWS = {
    ["simpsons"] = 60,
}

-- Longest the countdown runs before moving on (skips the rest of long
-- credits). Short endings count down to just past the end instead.
-- With the default above, it moves on with about 15 seconds left.
local MAX_COUNTDOWN = 10

-- Only autoplay for videos inside these folders (and their subfolders).
-- Leave the list empty to allow everywhere.
local ALLOWED_FOLDERS = {
    -- Leave empty to autoplay everywhere, or limit it to your show folders, e.g.
    -- [[D:\TV Shows]],
}

-- Extra seconds the countdown keeps going after the video ends
local BUFFER = 3

-- If a file has a chapter with one of these in its name (in the second
-- half of the video), the popup starts at that chapter instead.
local CREDIT_CHAPTERS = { "credit", "ending", "outro", "closing", "end card", "^ed$", "^ed " }

------------------------------------------------------------------------
local SCALE = 0.66               -- overall size of the box
local TW, TH = 384, 216          -- thumbnail size generated (pixels)
local OVERLAY_ID = 57          -- thumbfast uses 42, keep clear of it

-- Colours follow the XMB theme setting in script-opts/xmb.conf (theme=blue/purple/...)
local xmb_opts = {   -- every xmb.conf key is listed so reading it doesn't warn about unknown keys
    theme = "blue", font = "Segoe UI", font_light = "Segoe UI Light",
    title = "", hidetimeout = 1.5, fadetime = 0.2, showonpause = true, clock = true,
    ribbon = true, ribbon_speed = 0.12, title_scroll_delay = 1.5, title_scroll_speed = 70, jump = 10,
    title_on_wave = true, seekbar = "ps3", layout = "top",
    sounds = true, sound_volume = 60, launch_sound = true,
    screensaver = true, screensaver_minutes = 5,
}
require("mp.options").read_options(xmb_opts, "xmb")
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
    local name = ((xmb_opts.theme or "blue"):gsub("^%s+", ""):gsub("%s+$", "")):lower()
    if name == "month" then
        return palette_from_hex(PS3_MONTHS[tonumber(os.date("%m"))]) or THEMES.blue
    end
    if name:sub(1, 1) == "#" then
        return palette_from_hex(name) or THEMES.blue
    end
    return THEMES[name] or THEMES.blue
end
local function bgr(hex)
    hex = hex:gsub("#", "")
    return hex:sub(5, 6) .. hex:sub(3, 4) .. hex:sub(1, 2)
end

local overlay = mp.create_osd_overlay("ass-events")
local timer = nil
local remaining = 0
local active = false
local cancelled = false
local show_at_cache = nil
local show_at_known = false   -- true when we know the credits start there

local tmp_dir = os.getenv("TEMP") or os.getenv("TMP") or "."
local thumb_file = utils.join_path(tmp_dir, "mpv_nextup_thumb.bgra")
local thumb_ready_for = nil

------------------------------------------------------------------------
-- Helpers
------------------------------------------------------------------------

local function next_path()
    local pos = mp.get_property_number("playlist-pos", -1)
    local count = mp.get_property_number("playlist-count", 0)
    if pos < 0 or pos >= count - 1 then return nil end
    return mp.get_property("playlist/" .. (pos + 1) .. "/filename"),
           mp.get_property("playlist/" .. (pos + 1) .. "/title")
end

local function next_title()
    local fn, t = next_path()
    if t and t ~= "" then return t end
    fn = (fn or ""):gsub("^.*[/\\]", ""):gsub("%.[^.]+$", "")
    fn = fn:gsub("%b[]", "")                          -- drop [release tags]
    if not fn:find(" ") then fn = fn:gsub("[._]", " ") end
    fn = fn:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s*%-$", "")
    return fn
end

local function wrap(text, max_chars, max_lines)
    text = text:gsub("[{}]", "")
    local lines, line = {}, ""
    for word in text:gmatch("%S+") do
        if line == "" then
            line = word
        elseif #line + 1 + #word <= max_chars then
            line = line .. " " .. word
        else
            lines[#lines + 1] = line
            line = word
        end
    end
    if line ~= "" then lines[#lines + 1] = line end
    if #lines > max_lines then
        local last = lines[max_lines]
        if #last > max_chars - 3 then last = last:sub(1, max_chars - 3) end
        lines[max_lines] = last .. "..."
        for i = #lines, max_lines + 1, -1 do lines[i] = nil end
    end
    for i, l in ipairs(lines) do
        if #l > max_chars then lines[i] = l:sub(1, max_chars - 3) .. "..." end
    end
    return lines
end

local function in_allowed_folder()
    if #ALLOWED_FOLDERS == 0 then return true end
    local path = mp.get_property("path")
    if not path or path:find("://") then return false end
    path = utils.join_path(mp.get_property("working-directory") or "", path)
    path = path:gsub("/", "\\"):lower()
    for _, folder in ipairs(ALLOWED_FOLDERS) do
        local f = folder:gsub("/", "\\"):gsub("\\+$", ""):lower() .. "\\"
        if path:sub(1, #f) == f then return true end
    end
    return false
end

------------------------------------------------------------------------
-- Thumbnail of the next file (made in the background with mpv itself)
------------------------------------------------------------------------

local function make_thumb()
    thumb_ready_for = nil
    if not in_allowed_folder() then return end
    local nextfile = next_path()
    if not nextfile or nextfile:find("://") then return end

    os.remove(thumb_file)
    local mpv_exe = mp.command_native({ "expand-path", "~~exe_dir/mpv.exe" })
    local vf = string.format(
        "lavfi=[scale=%d:%d:force_original_aspect_ratio=decrease,pad=%d:%d:(ow-iw)/2:(oh-ih)/2,format=bgra]",
        TW, TH, TW, TH)

    mp.command_native_async({
        name = "subprocess",
        playback_only = false,
        args = {
            mpv_exe, "--no-config", "--really-quiet", "--no-terminal",
            "--load-scripts=no", "--osc=no", "--ytdl=no", "--keep-open=no",
            "--no-audio", "--no-sub", "--start=25%", "--frames=1", "--hr-seek=no",
            "--vf=" .. vf, "--ovc=rawvideo", "--of=image2", "--ofopts=update=1",
            "--o=" .. thumb_file, "--", nextfile,
        },
    }, function()
        local f = io.open(thumb_file, "rb")
        if f then
            local size = f:seek("end")
            f:close()
            if size and size >= TW * TH * 4 then thumb_ready_for = nextfile end
        end
    end)
end

------------------------------------------------------------------------
-- Drawing
------------------------------------------------------------------------

local total = 0

local function draw()
    local w, h = mp.get_osd_size()
    if not w or w == 0 or h == 0 then return end
    local base = h / 720
    local s = base * SCALE
    local col = theme_colours()

    local has_thumb = thumb_ready_for ~= nil and thumb_ready_for == next_path()
    local gap = 18 * s
    local tw, th = 192 * s, 108 * s
    local textw = 290 * s
    local bw = (has_thumb and (tw + gap) or 0) + textw
    local bh = th
    local right, bottom = w - 60 * base, h - 178 * base   -- above the XMB title area
    local left, top = right - bw, bottom - bh
    local ev = {}

    local function rr(x, y, ww, hh, r)
        local k = r * 0.5523
        return string.format("m %.1f %.1f l %.1f %.1f b %.1f %.1f %.1f %.1f %.1f %.1f l %.1f %.1f b %.1f %.1f %.1f %.1f %.1f %.1f l %.1f %.1f b %.1f %.1f %.1f %.1f %.1f %.1f l %.1f %.1f b %.1f %.1f %.1f %.1f %.1f %.1f",
            x + r, y, x + ww - r, y,
            x + ww - r + k, y, x + ww, y + r - k, x + ww, y + r,
            x + ww, y + hh - r,
            x + ww, y + hh - r + k, x + ww - r + k, y + hh, x + ww - r, y + hh,
            x + r, y + hh,
            x + r - k, y + hh, x, y + hh - r + k, x, y + hh - r,
            x, y + r,
            x, y + r - k, x + r - k, y, x + r, y)
    end
    local function shape(path, color, alpha, extra)
        ev[#ev + 1] = string.format("{\\an7\\pos(0,0)\\bord0\\shad0\\1c&H%s&\\1a&H%02X&%s\\p1}%s{\\p0}",
            bgr(color), alpha, extra or "", path)
    end
    local function text(x, y, an, size, str, color, alpha, light)
        local font = light and xmb_opts.font_light or xmb_opts.font
        -- crisp text with a faint drop shadow (the panel behind gives the contrast)
        ev[#ev + 1] = string.format("{\\q2\\an%d\\pos(%.1f,%.1f)\\fn%s\\fs%.1f\\bord0\\shad%.1f\\4c&H000000&\\4a&HA8&\\1c&H%s&\\1a&H%02X&}%s",
            an, x, y, font, size, 1.2 * s, bgr(color), alpha, str)
    end

    -- PS3-style panel, matching the theme's notifications and Go to Time box:
    -- rounded dark body, glossy top, thin light border, framed thumbnail,
    -- and the countdown as the same green bar as the seek bar
    local pad = 16 * s
    local px0, py0 = left - pad, top - pad
    local pw, ph = bw + pad * 2, bh + pad * 2 + 22 * s
    -- kept quiet: see-through body, faint border, soft shadow, no gloss
    shape(rr(px0, py0 + 2 * s, pw, ph, 12 * s), "#000000", 0xA0, string.format("\\blur%.1f", 12 * s))
    shape(rr(px0, py0, pw, ph, 12 * s), col[2], 0x60)
    shape(rr(px0, py0, pw, ph, 12 * s), "#000000", 0xFF, string.format("\\bord%.1f\\3c&HFFFFFF&\\3a&HC8&", 1 * s))

    if has_thumb then   -- thin frame round the picture (the picture itself is drawn by overlay-add below)
        local inner = string.format("%.0f,%.0f,%.0f,%.0f", left, top, left + tw, top + th)
        shape(rr(left - 1.5 * s, top - 1.5 * s, tw + 3 * s, th + 3 * s, 3 * s), "#FFFFFF", 0xB0, string.format("\\iclip(%s)", inner))
    end

    local tx = left + (has_thumb and (tw + gap) or 0)
    local title_lines = wrap(next_title(), 24, 2)
    local y = top + 2 * s
    text(tx, y, 7, 15 * s, "Next up in " .. remaining, col[4], 0x10, false)
    y = y + 23 * s
    for _, line in ipairs(title_lines) do
        text(tx, y, 7, 23 * s, line, "#FFFFFF", 0x00, true)
        y = y + 27 * s
    end
    -- quiet prompts
    y = top + th - 10 * s
    text(tx, y, 4, 14 * s, "Enter{\\1a&H50&}  Play now      {\\1a&H30&}Esc{\\1a&H50&}  Cancel", "#FFFFFF", 0x30, false)

    -- countdown bar along the bottom of the panel, shrinking as it counts down
    local frac = (total > 0) and math.max(0, remaining / total) or 0
    local bx, by, bwid, bht = left, top + bh + 15 * s, bw, 4 * s
    shape(rr(bx, by, bwid, bht, bht / 2), "#FFFFFF", 0xD0)
    if frac > 0 then
        local clip = string.format("\\clip(%.0f,%.0f,%.0f,%.0f)", bx - 2, by - 6, bx + bwid * frac, by + bht + 6)
        if (xmb_opts.seekbar or "ps3") == "ps3" then
            shape(rr(bx, by, bwid, bht, bht / 2), "#B8D82A", 0xC8, string.format("\\blur%.1f%s", 4 * s, clip))
            shape(rr(bx, by, bwid, bht, bht / 2), "#8DB800", 0x30, clip)
        else
            shape(rr(bx, by, bwid, bht, bht / 2), col[4], 0x70, string.format("\\blur%.1f%s", 4 * s, clip))
            shape(rr(bx, by, bwid, bht, bht / 2), "#FFFFFF", 0x10, clip)
        end
    end

    overlay.res_x = w
    overlay.res_y = h
    overlay.data = table.concat(ev, "\n")
    overlay:update()

    if has_thumb then
        mp.commandv("overlay-add", OVERLAY_ID,
            math.floor(left), math.floor(top),
            thumb_file, 0, "bgra", TW, TH, TW * 4,
            math.floor(tw), math.floor(th))
    end
end

------------------------------------------------------------------------
-- When to pop up for the current file
------------------------------------------------------------------------

local function credits_chapter_start(duration)
    local chapters = mp.get_property_native("chapter-list") or {}
    local best = nil
    for _, ch in ipairs(chapters) do
        local title = (ch.title or ""):lower()
        if ch.time and ch.time > duration * 0.5 then
            for _, pat in ipairs(CREDIT_CHAPTERS) do
                if title:find(pat) then
                    if not best or ch.time < best then best = ch.time end
                    break
                end
            end
        end
    end
    return best
end

local function get_show_at()
    if show_at_cache then return show_at_cache end
    local duration = mp.get_property_number("duration")
    if not duration or duration <= 0 then return nil end

    local chap = credits_chapter_start(duration)
    if chap then
        show_at_cache = duration - chap
        show_at_known = true
        return show_at_cache
    end

    local path = (mp.get_property("path") or ""):lower()
    for name, secs in pairs(SHOWS) do
        if path:find(name:lower(), 1, true) then
            show_at_cache = secs
            show_at_known = true
            return show_at_cache
        end
    end

    show_at_cache = DEFAULT_SHOW_AT
    show_at_known = false
    return show_at_cache
end

------------------------------------------------------------------------
-- Countdown
------------------------------------------------------------------------

local function stop()
    if not active then return end
    active = false
    if timer then timer:kill() timer = nil end
    overlay:remove()
    mp.commandv("overlay-remove", OVERLAY_ID)
    mp.remove_key_binding("nextup-play")
    mp.remove_key_binding("nextup-play-kp")
    mp.remove_key_binding("nextup-cancel")
end

local function play_now()
    stop()
    mp.command("playlist-next")
    mp.set_property_bool("pause", false)
end

local function cancel()
    stop()
    cancelled = true
    mp.osd_message("Autoplay cancelled", 2)
end

local function start()
    if active or cancelled or not next_path() or not in_allowed_folder() then return end
    active = true
    local left = mp.get_property_number("time-remaining") or 0
    remaining = math.max(1, math.min(MAX_COUNTDOWN, math.ceil(left) + BUFFER))
    total = remaining
    mp.add_forced_key_binding("ENTER", "nextup-play", play_now)
    mp.add_forced_key_binding("KP_ENTER", "nextup-play-kp", play_now)
    mp.add_forced_key_binding("ESC", "nextup-cancel", cancel)
    draw()
    timer = mp.add_periodic_timer(1, function()
        -- countdown waits while you've paused the show,
        -- but keeps going once the video has actually ended
        local paused = mp.get_property_bool("pause")
        local ended = mp.get_property_bool("eof-reached")
        if paused and not ended then return end
        remaining = remaining - 1
        if remaining <= 0 then
            play_now()
        else
            draw()
        end
    end)
end

-- Pop up near the end
mp.observe_property("time-remaining", "number", function(_, left)
    if not left then return end
    local show_at = get_show_at()
    if not show_at then return end
    if left <= show_at then
        start()
    elseif left > show_at + 2 then
        -- seeked back out of the credits: hide it and allow it again later
        stop()
        cancelled = false
    end
end)

-- Fallback in case the end is reached without passing through the window
mp.observe_property("eof-reached", "bool", function(_, eof)
    if eof then start() end
end)

mp.register_event("start-file", function()
    stop()
    cancelled = false
    show_at_cache = nil
    show_at_known = false
end)

-- chapters/duration can show up a moment after loading
mp.observe_property("chapter-list", "native", function() show_at_cache = nil end)

mp.register_event("file-loaded", function()
    mp.add_timeout(3, make_thumb)   -- give autoload a moment to fill the queue
end)

mp.observe_property("osd-dimensions", "native", function()
    if active then draw() end
end)

mp.register_event("shutdown", function() os.remove(thumb_file) end)
