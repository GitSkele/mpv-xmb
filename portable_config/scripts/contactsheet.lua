-- contactsheet.lua
-- Press Ctrl+T to make an MPC-HC style thumbnail sheet of the current video.
-- Saved next to your screenshots (screenshot-directory), then opened.
-- Uses mpv itself to grab the frames, nothing else to install.

-- XMB theme: this script's messages show as PS3-style pop-ups instead of plain text
mp.osd_message = function(text, dur)
    mp.commandv("script-message-to", "xmb", "notify", tostring(text or ""), "", tostring(dur or ""), "camera")
end

local utils = require "mp.utils"
local msg = require "mp.msg"

------------------------------------------------------------------------
-- SETTINGS
------------------------------------------------------------------------
local COLUMNS = 5
local ROWS = 8
local THUMB_WIDTH = 320          -- width of each thumbnail in pixels
local JPEG_QUALITY = 3           -- 2 = best, 31 = worst
local KEY = "ctrl+t"
------------------------------------------------------------------------

local ON_WINDOWS = package.config:sub(1, 1) == "\\"
local busy = false

local function mpv_exe()
    if ON_WINDOWS then
        return mp.command_native({ "expand-path", "~~exe_dir/mpv.exe" })
    end
    return "mpv"
end

local function temp_dir()
    return os.getenv("TEMP") or os.getenv("TMP") or "/tmp"
end

-- Path for use inside a filter option: forward slashes, escaped colons
local function filter_path(p)
    return (p:gsub("\\", "/"):gsub(":", "\\:"))
end

local function font_option()
    if ON_WINDOWS then
        local win = os.getenv("WINDIR") or "C:\\Windows"
        for _, name in ipairs({ "segoeui.ttf", "arial.ttf" }) do
            local f = utils.join_path(utils.join_path(win, "Fonts"), name)
            if utils.file_info(f) then
                return ":fontfile='" .. filter_path(f) .. "'"
            end
        end
    end
    return ""   -- fall back to the default font
end

local function hms(secs)
    secs = math.floor(secs + 0.5)
    return string.format("%02d:%02d:%02d", math.floor(secs / 3600), math.floor((secs % 3600) / 60), secs % 60)
end

local function human_size(bytes)
    if not bytes then return "?" end
    local units = { "B", "KB", "MB", "GB", "TB" }
    local i, n = 1, bytes
    while n >= 1024 and i < #units do n = n / 1024; i = i + 1 end
    return string.format(i <= 2 and "%d %s" or "%.1f %s", n, units[i])
end

local function ensure_dir(dir)
    if utils.file_info(dir) then return end
    if ON_WINDOWS then
        mp.command_native({ name = "subprocess", playback_only = false,
            args = { "cmd", "/c", "mkdir", dir } })
    else
        mp.command_native({ name = "subprocess", playback_only = false,
            args = { "mkdir", "-p", dir } })
    end
end

local function build_graph(interval, count, header_file, header_h, with_text)
    local font = font_option()
    local parts = {
        string.format("select='gte(t\\,(selected_n+0.5)*%f)*lt(selected_n\\,%d)'", interval, count),
        string.format("scale=%d:-2", THUMB_WIDTH),
    }
    if with_text then
        parts[#parts + 1] = "drawtext=text='%{pts\\:gmtime\\:0\\:%H\\\\\\:%M\\\\\\:%S}'"
            .. ":x=w-tw-8:y=h-th-8:fontsize=18:fontcolor=white:borderw=2:bordercolor=black" .. font
    end
    parts[#parts + 1] = "pad=iw+8:ih+8:4:4:color=0x141414"
    parts[#parts + 1] = string.format("tile=%dx%d", COLUMNS, ROWS)
    if with_text then
        parts[#parts + 1] = string.format("pad=iw:ih+%d:0:%d:color=0x141414", header_h, header_h)
        parts[#parts + 1] = "drawtext=textfile='" .. filter_path(header_file) .. "'"
            .. ":expansion=none:x=14:y=12:fontsize=20:fontcolor=white:line_spacing=6" .. font
    end
    parts[#parts + 1] = "format=yuvj420p"
    return table.concat(parts, ",")
end

local function run(args, cb)
    mp.command_native_async({
        name = "subprocess", playback_only = false,
        capture_stdout = true, capture_stderr = true, args = args,
    }, function(ok, res)
        cb(ok and res and res.status == 0, res)
    end)
end

local function make_sheet()
    if busy then
        mp.osd_message("Thumbnail sheet already in progress...", 2)
        return
    end

    local path = mp.get_property("path")
    if not path then return end
    if path:find("://") then
        mp.osd_message("Thumbnail sheets only work on local files", 3)
        return
    end
    path = utils.join_path(mp.get_property("working-directory") or "", path)

    local duration = mp.get_property_number("duration")
    if not duration or duration <= 0 then
        mp.osd_message("Can't make a sheet: unknown video length", 3)
        return
    end

    local count = COLUMNS * ROWS
    local interval = duration / count

    -- Output file
    local out_dir = mp.get_property("screenshot-directory") or ""
    out_dir = (out_dir ~= "") and mp.command_native({ "expand-path", out_dir })
        or utils.split_path(path)
    ensure_dir(out_dir)
    local name = (mp.get_property("filename/no-ext") or "video"):gsub('[<>:"/\\|?*]', "_")
    local out_file = utils.join_path(out_dir, name .. " - thumbnails.jpg")

    -- Header text (written to a file so odd characters in names are safe)
    local w, h = mp.get_property_number("width"), mp.get_property_number("height")
    local size = mp.get_property_number("file-size")
    local header = {
        "File Name: " .. (mp.get_property("filename") or ""),
        "File Size: " .. human_size(size) .. (size and string.format(" (%d bytes)", size) or ""),
        "Resolution: " .. ((w and h) and (w .. "x" .. h) or "?"),
        "Duration: " .. hms(duration),
    }
    local header_file = utils.join_path(temp_dir(), "mpv_contactsheet_header.txt")
    local f = io.open(header_file, "w")
    if f then f:write(table.concat(header, "\n")) f:close() end
    local header_h = #header * 26 + 24

    local function args_for(with_text)
        return {
            mpv_exe(), "--no-config", "--load-scripts=no", "--really-quiet", "--no-terminal",
            "--no-audio", "--no-sub", "--hwdec=no", "--vd-lavc-skipframe=nonkey",
            "--vf=lavfi=[" .. build_graph(interval, count, header_file, header_h, with_text) .. "]",
            "--ovc=mjpeg", "--ovcopts=qscale=" .. JPEG_QUALITY,
            "--of=image2", "--ofopts=update=1", "--o=" .. out_file,
            "--", path,
        }
    end

    local function done(ok)
        busy = false
        os.remove(header_file)
        if ok and utils.file_info(out_file) then
            mp.osd_message("Thumbnail sheet saved:\n" .. out_file, 4)
            if ON_WINDOWS then
                -- Explorer needs backslashes, otherwise it just opens Documents
                mp.commandv("run", "explorer", (out_file:gsub("/", "\\")))
            end
        else
            mp.osd_message("Couldn't make the thumbnail sheet", 4)
        end
    end

    busy = true
    os.remove(out_file)
    mp.osd_message("Making thumbnail sheet...", 30)
    run(args_for(true), function(ok, res)
        if ok and utils.file_info(out_file) then
            done(true)
        else
            -- If text drawing isn't available, retry with plain thumbnails
            msg.warn("With text failed, retrying without: " .. ((res and res.stderr) or ""))
            run(args_for(false), done)
        end
    end)
end

mp.add_key_binding(KEY, "make", make_sheet)
