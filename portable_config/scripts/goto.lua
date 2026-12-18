-- Press G, type a time (1:23:45, 45:00, 90), Enter to jump there.
-- Start with + or - to jump relative (+5:00, -30).
local input = require "mp.input"

mp.add_key_binding("g", "goto-time", function()
    input.get({
        prompt = "Go to:",
        submit = function(text)
            input.terminate()
            text = text:gsub("^%s+", ""):gsub("%s+$", "")
            if text == "" then return end
            local first = text:sub(1, 1)
            if first == "+" or first == "-" then
                mp.commandv("seek", text, "relative")
            else
                mp.commandv("seek", text, "absolute")
            end
        end,
    })
end)
