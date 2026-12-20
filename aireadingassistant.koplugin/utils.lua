local _ = require("gettext")

local Utils = {}

function Utils.normalize_whitespace(text)
  if not text then return "" end
  -- Replace tabs with spaces, then multiple spaces with a single space
  text = text:gsub("\t", " "):gsub(" +", " ")
  -- Trim leading/trailing whitespace
  return text:match("^%s*(.-)%s*$")
end

-- Abbreviations whose trailing "." is not a sentence boundary.
-- Without this, "Mr. Smith walked in" loses everything before "Mr." because the
-- abbreviation dot is treated as the end of the previous sentence.
local ABBREVIATIONS = {
  mr = true, mrs = true, ms = true, dr = true, prof = true, st = true,
  jr = true, sr = true, vs = true, etc = true, no = true, vol = true,
  fig = true, approx = true, inc = true, ltd = true, co = true,
  corp = true, dept = true, est = true, al = true, cf = true,
}

-- Sentence terminators. Newlines are deliberately excluded: in EPUB text a
-- newline is a typesetting line break, not a sentence end, so treating it as
-- one would make the expansion run past paragraph and verse boundaries.
-- (Handled inline in lastSentenceEnd / firstSentenceEnd below.)

-- True when the "." at `pos` really ends a sentence.
local function isSentenceDot(text, pos)
  local before = text:sub(pos - 1, pos - 1)
  local after = text:sub(pos + 1, pos + 1)

  -- decimal number or version, e.g. 3.14 / v1.2
  if before:match("%d") and after:match("%d") then
    return false
  end

  -- Ellipsis: "..." / "…" runs are a single pause inside (or between) sentences,
  -- never a sentence end on their own. Skip the whole run instead of treating
  -- its last dot as a terminator -- otherwise "... and then he left." gets cut
  -- right after the ellipsis. A run followed by more dots (....) behaves the same.
  if before == "." or after == "." then
    local run_end = pos
    while text:sub(run_end + 1, run_end + 1) == "." do
      run_end = run_end + 1
    end
    local rest = text:sub(run_end + 1, run_end + 1)
    if rest == "" or rest:match("%s") then
      return false
    end
    -- No space after the run: it is a real terminator ("Stop...Now" style).
    if before == "." then return true end
    return false
  end

  -- abbreviation: check the word immediately before the dot
  local word = text:sub(1, pos - 1):match("([%a][%a']*)%s*$")
  if word and ABBREVIATIONS[word:lower()] then
    return false
  end
  return true
end

-- Index just past the n-th sentence-ending dot in `text` (dots that are part of
-- an abbreviation or a decimal are skipped), or nil if there is no such dot.
local function nthSentenceDot(text, n)
  local pos = 1
  while true do
    local _, e = text:find("%.", pos)
    if not e then return nil end
    if isSentenceDot(text, e) then
      n = n - 1
      if n == 0 then return e end
    end
    pos = e + 1
  end
end

-- Extend a sentence end over any closing quote/bracket that belongs to it,
-- so '"Stop!"' does not leave the quote stranded in the next fragment.
local function absorbClosing(text, stop)
  local nxt = text:sub(stop + 1, stop + 1)
  while nxt == '"' or nxt == "'" or nxt == ")" or nxt == "”" or nxt == "’" do
    stop = stop + 1
    nxt = text:sub(stop + 1, stop + 1)
  end
  return stop
end

-- Index just past the last sentence terminator in `text`, or 0 if none.
function Utils.lastSentenceEnd(text)
  local best = 0

  -- Only the dot needs the abbreviation check; the other terminators are unambiguous.
  local pos = 1
  while true do
    local s, e = text:find("%.", pos)
    if not s then break end
    if isSentenceDot(text, e) then
      best = absorbClosing(text, e)
    end
    pos = e + 1
  end

  -- find the LAST occurrence of each unambiguous terminator
  for _, sep in ipairs({ "%?", "%!", "。", "？", "！" }) do
    local cur = 1
    while true do
      local s, e = text:find(sep, cur)
      if not s then break end
      local stop = absorbClosing(text, e)
      if stop > best then best = stop end
      cur = e + 1
    end
  end
  return best
end

-- Index of the end of the first sentence in `text`, or nil if there is none.
function Utils.firstSentenceEnd(text)
  local best = nil

  local d = nthSentenceDot(text, 1)
  if d then best = absorbClosing(text, d) end

  for _, sep in ipairs({ "%?", "%!", "。", "？", "！" }) do
    local s, e = text:find(sep)
    if s then
      local stop = absorbClosing(text, e)
      if best == nil or stop < best then best = stop end
    end
  end
  return best
end

-- Number of words that contain at least one letter.
function Utils.countWords(s)
  if not s then return 0 end
  local n = 0
  for w in s:gmatch("%S+") do
    if w:match("%a") then n = n + 1 end
  end
  return n
end

function Utils.expand_to_sentence(text, prev_context, next_context, opts)
    if not text then return "" end
    prev_context = prev_context or ""
    next_context = next_context or ""
    opts = opts or {}

    -- When the selection spans several sentences, the text on either side comes
    -- from the sentences adjacent to it, not from the selection. What sits next
    -- to the selection is only the opening of a longer sentence, so joining it
    -- produces something like "She I am fine." -- grammatically broken.
    --
    -- A capitalised short run is not a reason to keep it here: on the left it is
    -- always the start of the previous sentence ("She ", "Then he said "), which
    -- is exactly the leftover we want gone. On the right a short capitalised run
    -- can be a genuine short sentence ("Yes.", "No.") sitting between the
    -- selection and the next one, so it is kept.
    local MIN_FRAGMENT_WORDS = opts.min_fragment_words or 4

    local function fragmentLength(frag)
      if frag == nil then return 0 end
      return Utils.countWords(Utils.normalize_whitespace(frag))
    end

    local sel_first_end = Utils.firstSentenceEnd(text)
    local sel_multi = sel_first_end ~= nil and sel_first_end < #Utils.normalize_whitespace(text)

    local prefix = prev_context:sub(Utils.lastSentenceEnd(prev_context) + 1)
    local suffix
    local next_end = Utils.firstSentenceEnd(next_context)
    if next_end then suffix = next_context:sub(1, next_end) else suffix = next_context end

    if sel_multi then
      -- Left: anything short is the head of the previous sentence, never a
      -- sentence of its own.
      if fragmentLength(prefix) < MIN_FRAGMENT_WORDS then
        prefix = ""
      end
      -- Right: keep a short run only when it starts like a real sentence.
      local clean_suffix = Utils.normalize_whitespace(suffix)
      if fragmentLength(suffix) < MIN_FRAGMENT_WORDS then
        local first = clean_suffix:sub(1, 1)
        if not first:match("%u") then
          suffix = ""
        end
      end
    end

    local expanded = prefix .. text .. suffix
    return Utils.normalize_whitespace(expanded)
end

local function escapeHtml(s)
  if not s then return "" end
  return (s:gsub("&", "&amp;")
           :gsub("<", "&lt;")
           :gsub(">", "&gt;")
           :gsub('"', "&quot;"))
end

-- Convert inline **bold** / __bold__ and leading "标签：" into clean HTML
local function formatInlineHtml(line)
  local escaped = escapeHtml(line)
  -- **bold** -> <strong>bold</strong>
  escaped = escaped:gsub("%*%*(.-)%*%*", "<strong>%1</strong>")
  -- Clean leftover stray markdown markers
  escaped = escaped:gsub("%*", "")
  -- Highlight common Chinese/English field labels at start of line, e.g. "释义：" / "例句："
  -- Use plain substring find for UTF-8 "：" to avoid Lua byte-set issues in [^...]
  local label, sep, rest
  local cn_pos = escaped:find("：", 1, true)
  if cn_pos and cn_pos > 1 and cn_pos <= 19 then
    local cand = escaped:sub(1, cn_pos - 1)
    if not cand:find("[<>]") then
      label = cand
      sep = "："
      rest = escaped:sub(cn_pos + #"：")
    end
  end
  if not label then
    local l, s, r = escaped:match("^([^:<>]+)(:%s+)(.+)$")
    if l and #l <= 18 and not l:find("^https?$") then
      label, sep, rest = l, s, r
    end
  end
  if label and rest and rest ~= "" then
    return '<span class="field-label">' .. label .. sep .. '</span>' .. rest
  end
  return escaped
end

-- Format a block of AI/user plain or lightly-marked text into readable HTML paragraphs and lists
local function formatBlockToHtml(text)
  if not text or text == "" then return "" end
  -- Normalize CRLF to LF
  text = text:gsub("\r\n", "\n"):gsub("\r", "\n")

  local html_parts = {}
  local in_list = false
  local list_tag = nil

  local function closeList()
    if in_list then
      table.insert(html_parts, "</" .. list_tag .. ">")
      in_list = false
      list_tag = nil
    end
  end

  local lines = {}
  for line in (text .. "\n"):gmatch("(.-)\n") do
    table.insert(lines, line)
  end

  for _, raw_line in ipairs(lines) do
    local line = raw_line:match("^%s*(.-)%s*$")
    if line == "" then
      closeList()
    else
      -- Markdown heading: ### Title
      local heading = line:match("^#+%s+(.+)$")
      -- Unordered list: - item / • item / * item (avoid UTF-8 char inside Lua byte-set)
      local ul_item = line:match("^%-%s+(.+)$")
        or line:match("^•%s*(.+)$")
        or line:match("^%*%s+(.+)$")
      -- Ordered list: 1. item / 1) item / 1、item
      local ol_num, ol_item = line:match("^(%d+)[%.%)]%s+(.+)$")
      if not ol_item then
        ol_num, ol_item = line:match("^(%d+)、%s*(.+)$")
      end

      if heading then
        closeList()
        table.insert(html_parts, '<div class="sub-heading">' .. formatInlineHtml(heading) .. '</div>')
      elseif ul_item then
        if not in_list or list_tag ~= "ul" then
          closeList()
          table.insert(html_parts, "<ul>")
          in_list = true
          list_tag = "ul"
        end
        table.insert(html_parts, "<li>" .. formatInlineHtml(ul_item) .. "</li>")
      elseif ol_item then
        if not in_list or list_tag ~= "ol" then
          closeList()
          table.insert(html_parts, "<ol>")
          in_list = true
          list_tag = "ol"
        end
        table.insert(html_parts, "<li>" .. formatInlineHtml(ol_item) .. "</li>")
      else
        closeList()
        table.insert(html_parts, "<p>" .. formatInlineHtml(line) .. "</p>")
      end
    end
  end
  closeList()

  return table.concat(html_parts, "\n")
end

function Utils.createResultText(message_history)
  local result_text = ""
  for i = 1, #message_history do
    if message_history[i].role == "user" then
      result_text = result_text .. _("原文: ") .. message_history[i].content .. "\n\n"
    elseif message_history[i].role == "assistant" then
      result_text = result_text .. _("AI助手: ") .. message_history[i].content .. "\n\n"
    end
  end
  return result_text
end

function Utils.createResultHtml(message_history, opts)
  opts = opts or {}
  local blocks = {}
  local user_turn = 0
  local ai_label = opts.assistant_label or _("AI 助手")

  for i = 1, #message_history do
    local msg = message_history[i]
    if msg.role == "user" then
      user_turn = user_turn + 1
      if user_turn > 1 then
        table.insert(blocks, '<hr class="turn-sep"/>')
      end

      local label, content
      if user_turn == 1 and opts.first_user_display then
        label = opts.first_user_display.label or _("原文")
        content = opts.first_user_display.content or msg.content
      else
        label = (user_turn == 1) and _("原文") or _("追问")
        content = msg.content
      end

      table.insert(blocks,
        '<div class="msg-user">'
        .. '<div class="role-tag">' .. escapeHtml(label) .. '</div>'
        .. '<div class="msg-body">' .. formatBlockToHtml(content) .. '</div>'
        .. '</div>'
      )
    elseif msg.role == "assistant" then
      local content = msg.content
      if opts.transform_assistant then
        content = opts.transform_assistant(content)
      end
      table.insert(blocks,
        '<div class="msg-ai">'
        .. '<div class="role-tag role-ai">' .. escapeHtml(ai_label) .. '</div>'
        .. '<div class="msg-body">' .. formatBlockToHtml(content) .. '</div>'
        .. '</div>'
      )
    end
  end

  return '<div class="ai-conversation">' .. table.concat(blocks, "\n") .. '</div>'
end

return Utils
