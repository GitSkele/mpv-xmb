-- Ctrl+V: play the link (or file path) currently on the clipboard.
-- Ctrl+Shift+V: add it to the playlist instead.

-- XMB theme: this script's messages show as PS3-style pop-ups instead of plain text
mp.osd_message = function(text, dur)
    mp.commandv("script-message-to", "xmb", "notify", tostring(text or ""), "", tostring(dur or ""), "playlist")
end

local function get_clipboard()
    local text = mp.get_property("clipboard/text")
    if text and text ~= "" then return text end
    -- Fallback for older builds: ask PowerShell
    local r = mp.command_native({
        name = "subprocess",
        args = { "powershell", "-NoProfile", "-Command", "Get-Clipboard" },
        capture_stdout = true,
        playback_only = false,
    })
    return r and r.stdout or ""
end

local function open_clipboard(mode)
    local text = get_clipboard():gsub("^%s+", ""):gsub("%s+$", ""):gsub('^"(.*)"$', "%1")
    if text == "" then
        mp.osd_message("Clipboard is empty", 2)
        return
    end
    mp.commandv("loadfile", text, mode)
    mp.osd_message((mode == "replace" and "Opening: " or "Queued: ") .. text, 3)
end

mp.add_forced_key_binding("ctrl+v", "paste-play", function() open_clipboard("replace") end)
mp.add_forced_key_binding("ctrl+V", "paste-queue", function() open_clipboard("append-play") end)
