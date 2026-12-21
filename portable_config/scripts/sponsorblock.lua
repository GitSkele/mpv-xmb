-- sponsorblock.lua
-- Skips sponsor / self-promo / "like and subscribe" segments in YouTube links.
-- Uses the public SponsorBlock API via curl (built into Windows 10/11).

-- XMB theme: this script's messages show as PS3-style pop-ups instead of plain text
mp.osd_message = function(text, dur)
    mp.commandv("script-message-to", "xmb", "notify", tostring(text or ""), "", tostring(dur or ""), "ff")
end

local utils = require "mp.utils"
local msg = require "mp.msg"

local categories = { "sponsor", "selfpromo", "interaction" }

local segments = {}
local skipped = {}

local function get_youtube_id(path)
    if not path then return nil end
    return path:match("youtu%.be/([%w_%-]+)")
        or path:match("[?&]v=([%w_%-]+)")
        or path:match("youtube%.com/shorts/([%w_%-]+)")
        or path:match("youtube%.com/live/([%w_%-]+)")
end

local function fetch_segments(id)
    local cats = {}
    for _, c in ipairs(categories) do cats[#cats + 1] = '%22' .. c .. '%22' end
    local url = "https://sponsor.ajay.app/api/skipSegments?videoID=" .. id
        .. "&categories=%5B" .. table.concat(cats, ",") .. "%5D"

    msg.info("Fetching " .. url)

    mp.command_native_async({
        name = "subprocess",
        args = { "curl", "-s", "-L", "--ssl-no-revoke", url },
        capture_stdout = true,
        capture_stderr = true,
        playback_only = false,
    }, function(success, result)
        if not success or not result then
            mp.osd_message("SponsorBlock: couldn't run curl", 4)
            return
        end
        if result.status ~= 0 then
            msg.error("curl failed: " .. tostring(result.status) .. " " .. (result.stderr or ""))
            mp.osd_message("SponsorBlock: request failed (curl " .. tostring(result.status) .. ")", 4)
            return
        end
        local body = result.stdout or ""
        if body:match("^%s*Not Found") then
            mp.osd_message("SponsorBlock: no segments for this video", 3)
            return
        end
        local data = utils.parse_json(body)
        if type(data) ~= "table" then
            msg.error("Bad response: " .. body:sub(1, 200))
            mp.osd_message("SponsorBlock: unexpected response", 4)
            return
        end
        for _, s in ipairs(data) do
            if s.segment and s.segment[1] and s.segment[2] then
                segments[#segments + 1] = {
                    start = s.segment[1],
                    stop = s.segment[2],
                    category = s.category or "sponsor",
                }
            end
        end
        mp.osd_message("SponsorBlock: " .. #segments .. " segment(s) found", 3)
    end)
end

mp.register_event("file-loaded", function()
    segments = {}
    skipped = {}
    local path = mp.get_property("path")
    local id = get_youtube_id(path)
    if id then
        fetch_segments(id)
    else
        msg.verbose("Not a YouTube link: " .. tostring(path))
    end
end)

mp.observe_property("time-pos", "number", function(_, pos)
    if not pos or #segments == 0 then return end
    for i, s in ipairs(segments) do
        if not skipped[i] and pos >= s.start and pos < s.stop - 0.5 then
            skipped[i] = true
            mp.set_property_number("time-pos", s.stop)
            mp.osd_message("Skipped " .. s.category, 2)
            return
        end
    end
end)
