local json = require("json")
local util = require("util")

local HistoryManager = {}

function HistoryManager:getHistoryPath()
    local settings_dir = nil
    local ok, ds = pcall(require, "datastorage")
    if ok and ds and ds.getSettingsDir then
        settings_dir = ds:getSettingsDir()
    end
    if not settings_dir then
        local ok_u, util = pcall(require, "util")
        if ok_u and util and util.getSettingsDir then
            settings_dir = util.getSettingsDir()
        end
    end
    if not settings_dir then
        settings_dir = "settings"
    end
    return settings_dir .. "/aireadingassistant_history.json"
end

function HistoryManager:saveConversation(conversation)
    if not conversation or #conversation == 0 then return end
    
    local path = self:getHistoryPath()
    local history = self:loadHistory()
    
    table.insert(history, {
        timestamp = os.time(),
        messages = conversation
    })
    
    -- Keep last 50 conversations to prevent unlimited growth
    if #history > 50 then
        table.remove(history, 1)
    end
    
    local f = io.open(path, "w")
    if f then
        f:write(json.encode(history))
        f:close()
    end
end

function HistoryManager:loadHistory()
    local path = self:getHistoryPath()
    local f = io.open(path, "r")
    if not f then
        -- Fallback check for root directory (Kindle legacy path)
        f = io.open("./aireadingassistant_history.json", "r")
    end
    if not f then return {} end
    local content = f:read("*a")
    f:close()
    
    if not content or content == "" then return {} end
    local success, res = pcall(json.decode, content)
    if success and type(res) == "table" then return res else return {} end
end

return HistoryManager