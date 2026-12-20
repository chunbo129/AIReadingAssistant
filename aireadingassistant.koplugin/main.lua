local Device = require("device")
local InputContainer = require("ui/widget/container/inputcontainer")
local NetworkMgr = require("ui/network/manager")
local _ = require("gettext")
local AICompanionViewer = require("aicompanionviewer")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local Notification = require("ui/widget/notification")
local Event = require("ui/event")

local ConversationHandler = require("conversation_handler")
local Utils = require("utils")
local menu_cleaner = require("menu_cleaner") -- NEW: for custom menu cleanup

local AIReadingAssistant = InputContainer:new {
  name = "aireadingassistant",
  is_doc_only = true,
}

local updateMessageShown = false

function AIReadingAssistant:init()
  local success, result = pcall(function() return require("configuration") end)
  local CONFIGURATION
  if success then
    CONFIGURATION = result
  else
    print("configuration.lua not found, using default menu text")
  end

  if self.ui and self.ui.menu then
    self.ui.menu:registerToMainMenu(self)
  end

  self:registerDictButtons()

  -- 动态生成并绑定最多 5 个菜单项槽
  for i = 1, 5 do
    local key = "aireadingassistant_AI_Prompt" .. i
    self.ui.highlight:addToHighlightDialog(key, function(_reader_highlight_instance)
      local enabled_key = "enabled" .. i
      local text_key = "menu_text" .. i
      local prompt_key = "prompt" .. i

      return {
        text = CONFIGURATION and CONFIGURATION[text_key] or ("AI Prompt " .. i),
        enabled = true,
        show_in_highlight_dialog_func = function()
          if CONFIGURATION and CONFIGURATION[enabled_key] == false then
            return false
          end
          return true
        end,
        callback = function()
          local text = _reader_highlight_instance.selected_text.text
          -- 使用 nextTick 确保 UI 响应
          UIManager:nextTick(function()
              self:handlePrompt(CONFIGURATION and CONFIGURATION[prompt_key], _reader_highlight_instance, text)
          end)
        end,
      }
    end)
  end
end

function AIReadingAssistant:handlePrompt(system_prompt_override, _reader_highlight_instance, captured_text)
  local highlightedText = captured_text or (_reader_highlight_instance.selected_text and _reader_highlight_instance.selected_text.text) or ""
  
  local success, CONFIGURATION = pcall(function() return require("configuration") end)

  if success and CONFIGURATION and CONFIGURATION.auto_expand_to_sentence then
    local success_ctx, prev, next_ctx = pcall(function()
      return _reader_highlight_instance:getSelectedWordContext(50)
    end)
    if success_ctx then
      highlightedText = Utils.expand_to_sentence(highlightedText, prev, next_ctx)
    end
  end

  NetworkMgr:runWhenOnline(function()
    if not updateMessageShown then
      updateMessageShown = true
    end

    local system_prompt = (system_prompt_override or "") .. "\n\n请返回纯文本，不要包含markdown格式符号"

    local message_history = {
      { role = "system", content = system_prompt },
      { role = "user", content = highlightedText }
    }

    ConversationHandler.start(_("AI阅读助手"), message_history, _reader_highlight_instance, {
      onClose = function()
        if _reader_highlight_instance and _reader_highlight_instance.onClose then
          pcall(function()
            _reader_highlight_instance:onClose()
          end)
        end
      end
    }, self.ui, UIManager)
  end)
end

function AIReadingAssistant:openAIDictionaryFromPopup(dict_popup)
    local word = dict_popup.word
    local highlight = dict_popup.highlight

    -- 这个逻辑之前已经确认成功
    if dict_popup.onClose then
        dict_popup:onClose()
    else
        UIManager:close(dict_popup)
    end

    if self.ui and self.ui.onClearSelection then
        self.ui:onClearSelection()
    end

    NetworkMgr:runWhenOnline(function()
        local showAIDictionary = require("ai_dictionary")
        showAIDictionary(self.ui, word, highlight)
    end)
end

function AIReadingAssistant:registerDictButtons()
    if not self.ui or not self.ui.dictionary or not self.ui.dictionary.addToDictButtons then
        return
    end
    self.ui.dictionary:addToDictButtons({
        id = "ai_reading_assistant_dictionary",
        menu_text = _("AI 词典"),
        text = _("AI 词典"),
        insert_first = true,
        callback = function(dict_popup)
            self:openAIDictionaryFromPopup(dict_popup)
        end,
    })
end

function AIReadingAssistant:onDictButtonsReady(dict_popup, buttons)
    -- 新版 KOReader 已通过 addToDictButtons 注册，避免重复插入
    if self.ui and self.ui.dictionary and self.ui.dictionary.addToDictButtons then
        return
    end
    table.insert(buttons, 1, {{
        id = "ai_reading_assistant_dictionary",
        text = _("AI 词典"),
        callback = function()
            self:openAIDictionaryFromPopup(dict_popup)
        end,
    }})
end

function AIReadingAssistant:addToMainMenu(menu_items)
    local CONFIGURATION = require("configuration")
    local SettingsMenu = require("settings_menu")
    local menu = SettingsMenu.getMenu(CONFIGURATION)
    menu.sorting_hint = "more_tools"
    menu_items.aireadingassistant = menu
end

-- ==================== AUTO SAVE READING PROGRESS ====================
function AIReadingAssistant:saveReadingProgress()
    pcall(function()
        if not self.ui or not self.ui.document then return end
        local util = require("util")
        local json = require("json")
        local doc = self.ui.document
        local doc_props = doc:getProps() or {}
        local doc_settings = self.ui.doc_settings

        local file_path = doc.file or ""
        if file_path == "" then return end

        local book_title = doc_props.title or file_path:match("([^/]+)%.%w+$") or file_path:match("([^/\\]+)%.%w+$") or "Unknown"
        local percent = (doc_settings and doc_settings:readSetting("percent_finished")) or 0
        local total_read_time = (doc_settings and doc_settings:readSetting("total_read_time")) or 0
        local current_page = (self.view and self.view.state and self.view.state.page) or 0
        local total_pages = doc:getPageCount() or 0

        local settings_dir = nil
        local ok, ds = pcall(require, "datastorage")
        if ok and ds and ds.getSettingsDir then
            settings_dir = ds:getSettingsDir()
        end
        if not settings_dir then
            local ok_u, u = pcall(require, "util")
            if ok_u and u and u.getSettingsDir then
                settings_dir = u.getSettingsDir()
            end
        end
        if not settings_dir then
            settings_dir = "settings"
        end
        local progress_file = settings_dir .. "/reading_progress.json"

        local progress_data = {}
        local f = io.open(progress_file, "r")
        if f then
            local content = f:read("*a")
            f:close()
            pcall(function()
                local parsed = json.decode(content)
                if type(parsed) == "table" then progress_data = parsed end
            end)
        end

        progress_data[book_title] = {
            title = book_title,
            file = file_path,
            percent_finished = percent,
            percent_display = string.format("%.1f%%", percent * 100),
            current_page = current_page,
            total_pages = total_pages,
            total_read_time = total_read_time,
            total_read_time_mins = math.floor(total_read_time / 60),
            last_open = os.time(),
            last_open_date = os.date("%Y-%m-%d %H:%M:%S")
        }

        local out_f = io.open(progress_file, "w")
        if out_f then
            out_f:write(json.encode(progress_data))
            out_f:close()
        end
    end)
end

function AIReadingAssistant:onCloseDocument()
    self:saveReadingProgress()
end

function AIReadingAssistant:onSuspend()
    self:saveReadingProgress()
end

function AIReadingAssistant:onFlushSettings()
    self:saveReadingProgress()
end

return AIReadingAssistant
