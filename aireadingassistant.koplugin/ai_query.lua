local api_key = nil
local CONFIGURATION = nil

-- Attempt to load the api_key module. IN A LATER VERSION, THIS WILL BE REMOVED
local success, result = pcall(function() return require("api_key") end)
if success then
  api_key = result.key
else
  print("api_key.lua not found, skipping...")
end

-- Attempt to load the configuration module
success, result = pcall(function() return require("configuration") end)
if success then
  CONFIGURATION = result
else
  print("configuration.lua not found, skipping...")
end

-- Define your queryAI function
local https = require("ssl.https")
local http = require("socket.http")
local ltn12 = require("ltn12")
local json = require("json")

local function isGeminiEndpoint(url)
  return url:match("generativelanguage%.googleapis%.com") ~= nil
end

local function formatGeminiRequest(message_history)
  -- Find system prompt and combine user messages
  local systemPrompt = ""
  local userContent = {}
  
  for _, msg in ipairs(message_history) do
    if msg.role == "system" then
      systemPrompt = msg.content
    elseif msg.role == "user" then
      table.insert(userContent, msg.content)
    end
  end

  -- Combine all user content with proper context
  local combinedPrompt = ""
  if systemPrompt ~= "" then
    combinedPrompt = "Instructions: " .. systemPrompt .. "\n\n"
  end
  
  -- Join all user messages with proper context
  combinedPrompt = combinedPrompt .. table.concat(userContent, "\n\nFollow-up: ")

  return {
    contents = {
      {
        parts = {
          { text = combinedPrompt }
        }
      }
    }
  }
end

local function formatOpenAIRequest(message_history, model, disable_thinking)
  local body = {
    model = model,
    messages = message_history
  }
  -- 关闭深度思考（思维链）。
  -- 豆包/DeepSeek 等模型默认开启 thinking，会先花十几秒输出 reasoning token
  -- 再给答案，而这些任务（翻译/拆句/语法）并不需要推理。实测 11.6s -> 1.0s。
  -- 不支持该参数的服务商会忽略它，不会报错。
  if disable_thinking then
    body.thinking = { type = "disabled" }
  end
  return body
end

local function parseGeminiResponse(response)
  if response.candidates and response.candidates[1] and response.candidates[1].content then
    return response.candidates[1].content.parts[1].text
  end
  error("Invalid Gemini response format: " .. json.encode(response))
end

local function parseOpenAIResponse(response)
  if response.choices and response.choices[1] and response.choices[1].message then
    return response.choices[1].message.content
  end
  error("Invalid OpenAI response format: " .. json.encode(response))
end

-- Model names that were shipped in older presets but do not exist upstream.
-- A settings file saved before the fix can still carry these, which would turn
-- every request into a 404. Map them onto a name that is known to work.
local MODEL_ALIASES = {
  ["doubao-seed-2-0-lite"] = "doubao-seed-2-0-lite-260215",
  ["THUDM/glm-4-9b-chat"] = "Qwen/Qwen2.5-7B-Instruct",
  ["deepseek-v4-flash"] = "deepseek-flash",
}

-- Resolve the endpoint of a provider from the preset table.
-- "自定义" has no preset endpoint, so it falls back to custom_endpoint.
local function endpointForProvider(provider)
  local ok, presets = pcall(require, "presets")
  if ok and presets then
    for _, preset in ipairs(presets) do
      if preset.name == provider then
        if preset.api_endpoint and preset.api_endpoint ~= "" then
          return preset.api_endpoint
        end
      end
    end
  end
  return CONFIGURATION.custom_endpoint
end

-- Resolve the active key / model / endpoint from the current provider.
-- Legacy flat fields are only consulted for "自定义" and for settings files
-- written before current_provider existed.
local function resolveCredentials()
  if not CONFIGURATION then
    return {
      key = api_key,
      endpoint = "https://api.openai.com/v1/chat/completions",
      model = "gpt-4-mini",
    }
  end
  local provider = CONFIGURATION.current_provider

  if not provider then
    -- Legacy-only configuration.
    return {
      key = CONFIGURATION.api_key or api_key,
      endpoint = CONFIGURATION.api_endpoint or "https://api.openai.com/v1/chat/completions",
      model = CONFIGURATION.model or "gpt-4-mini",
    }
  end

  local keys = CONFIGURATION.provider_keys or {}
  local models = CONFIGURATION.provider_models or {}
  local key = keys[provider]
  local model = models[provider]

  -- Never fall back to the legacy api_key here. That field holds whatever key
  -- was last written by an older version and may belong to a different provider,
  -- so pairing it with this provider's endpoint would always fail with a 401 and
  -- be far harder to diagnose than an explicit missing-key message.
  -- "自定义" also has no legacy fallback: the settings menu writes the key into
  -- provider_keys["自定义"] like it does for every other provider.
  if type(key) ~= "string" then
    key = ""
  end
  if not model then
    -- Prefer the provider's own preset default. Falling straight to the legacy
    -- model would send e.g. a doubao name to qwen's endpoint, which always 404s.
    model = ""
    if type(provider) == "string" then
      local ok2, presets2 = pcall(require, "presets")
      if ok2 and presets2 then
        for _, p in ipairs(presets2) do
          if p.name == provider and p.default_model then
            model = p.default_model
            break
          end
        end
      end
    end
    if model == "" then
      model = CONFIGURATION.model or "gpt-4-mini"
    end
  end
  model = MODEL_ALIASES[model] or model

  return {
    key = key,
    endpoint = endpointForProvider(provider),
    model = model,
  }
end

local function queryAI(message_history)
  local cred = resolveCredentials()
  local api_key_value = cred.key
  local api_url = cred.endpoint
  local model = cred.model
  local provider_name = CONFIGURATION and CONFIGURATION.current_provider or "API"

  if not api_key_value or api_key_value == "" then
    error("未设置 " .. provider_name .. " 的 API 密钥，请到插件菜单中填写")
  end
  if not api_url or api_url == "" then
    error("未设置 " .. provider_name .. " 的接口地址，请到插件菜单中填写")
  end

  local disable_thinking = CONFIGURATION.disable_thinking
  if disable_thinking == nil then
    disable_thinking = true  -- default on: these tasks never benefit from reasoning
  end

  -- Determine whether to use http or https
  local request_library = api_url:match("^https://") and https or http

  -- Determine if we're using Gemini API
  local isGemini = isGeminiEndpoint(api_url)

  -- Format request body based on API type
  local requestBodyTable
  if isGemini then
    requestBodyTable = formatGeminiRequest(message_history)
  else
    requestBodyTable = formatOpenAIRequest(message_history, model, disable_thinking)
  end

  -- Encode the request body as JSON
  local requestBody = json.encode(requestBodyTable)

  -- Set up headers based on API type
  local headers = {
    ["Content-Type"] = "application/json",
  }
  
  if isGemini then
    -- For Gemini, append the API key as a URL parameter
    api_url = api_url .. "?key=" .. api_key_value
  else
    -- For OpenAI and compatible APIs, use Bearer token
    headers["Authorization"] = "Bearer " .. api_key_value
  end

  local responseBody = {}

  -- Make the HTTP/HTTPS request
  local res, code, responseHeaders = request_library.request {
    url = api_url,
    method = "POST",
    headers = headers,
    source = ltn12.source.string(requestBody),
    sink = ltn12.sink.table(responseBody),
  }

  if code ~= 200 then
    local errorResponse = table.concat(responseBody)
    error(string.format("Error querying API (Code %d): %s", code, errorResponse))
  end

  local response = json.decode(table.concat(responseBody))
  
  -- Parse response based on API type
  if isGemini then
    return parseGeminiResponse(response)
  else
    return parseOpenAIResponse(response)
  end
end

return queryAI