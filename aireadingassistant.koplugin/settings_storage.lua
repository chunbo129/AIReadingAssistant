local json = require("json")
local util = require("util")

local SettingsStorage = {}

function SettingsStorage.getSettingsPath()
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
  return settings_dir .. "/aireadingassistant_settings.json"
end

function SettingsStorage.load(default_config)
  local path = SettingsStorage.getSettingsPath()
  local f = io.open(path, "r")
  if not f then
    -- Return a copy of defaults
    local copy = {}
    for k, v in pairs(default_config) do
      copy[k] = v
    end
    return copy
  end
  local content = f:read("*a")
  f:close()
  if not content or content == "" then
    local copy = {}
    for k, v in pairs(default_config) do
      copy[k] = v
    end
    return copy
  end
  local success, res = pcall(json.decode, content)
  if success and type(res) == "table" then
    -- Legacy menu texts that should NOT override modern configuration.lua
    local legacy_menu_texts = {
      ["通用语境赏析"] = true,
      ["学术概念解析"] = true,
      ["英语句子翻译"] = true,
      ["英语语法解析"] = true,
      ["自定义助手"] = true,
    }

    -- Merge defaults with loaded settings
    local merged = {}
    for k, v in pairs(default_config) do
      merged[k] = v
    end
    for k, v in pairs(res) do
      local is_legacy_text = type(v) == "string" and legacy_menu_texts[v]
      local is_legacy_prompt = false
      if type(k) == "string" and k:match("^prompt%d") then
        local idx = k:match("%d")
        local old_text = res["menu_text" .. idx]
        if old_text and legacy_menu_texts[old_text] then
          is_legacy_prompt = true
        end
      end

      -- Only override if it's NOT a legacy default (preserve user custom keys & models)
      if not is_legacy_text and not is_legacy_prompt then
        merged[k] = v
      end
    end
    return merged
  else
    local copy = {}
    for k, v in pairs(default_config) do
      copy[k] = v
    end
    return copy
  end
end

function SettingsStorage.save(config)
  local path = SettingsStorage.getSettingsPath()
  local f = io.open(path, "w")
  if f then
    -- Strip helper methods
    local clean_config = {}
    for k, v in pairs(config) do
      if type(v) ~= "function" then
        clean_config[k] = v
      end
    end
    f:write(json.encode(clean_config))
    f:close()
    return true
  end
  return false
end

return SettingsStorage
