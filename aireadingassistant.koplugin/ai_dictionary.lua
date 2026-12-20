local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local _ = require("gettext")
local queryAI = require("ai_query")
local Utils = require("utils") -- Import new Utils module
local ConversationHandler = require("conversation_handler") -- Import new ConversationHandler

local function showAIDictionary(ui, word, highlight_instance)
  local system_prompt = "你是一个专业的AI词典。请结合上下文解释该单词或短语，按以下结构分行清晰输出（每项单独占行，不要写成一整段，不要使用markdown符号）：\n音标：\n词性：\n释义：\n例句：\n1. （英文例句及中文翻译）\n2. （英文例句及中文翻译）\n词源：\n总字数控制在250字以内。"

  local prev_context, next_context = "", ""
  if ui.highlight and ui.highlight.getSelectedWordContext then
    local success, prev, next = pcall(function()
        return ui.highlight:getSelectedWordContext(20) -- Get 20 words of context
    end)
    if success then
        prev_context = prev or ""
        next_context = next or ""
    end
  end

  local context_text = Utils.normalize_whitespace(prev_context .. " [" .. word .. "] " .. next_context)
  local user_content = "请在以下上下文中解释单词 ‘" .. word .. "’:\n\n" .. context_text

  local message_history = {
    { role = "system", content = system_prompt },
    { role = "user", content = user_content }
  }

  local display_content = "**" .. word .. "**"
  if prev_context ~= "" or next_context ~= "" then
    display_content = display_content .. "\n" .. context_text
  end

  ConversationHandler.start(_("AI 词典"), message_history, highlight_instance, {
    disable_save_note = true,
    assistant_label = _("AI 词典"),
    first_user_display = {
      label = _("查词"),
      content = display_content,
    },
  }, ui, UIManager)
end

return showAIDictionary
