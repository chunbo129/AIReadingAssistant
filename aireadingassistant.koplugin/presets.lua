local PRESETS = {
  {
    name = "DeepSeek (官方)",
    api_endpoint = "https://api.deepseek.com/chat/completions",
    models = { "deepseek-flash", "deepseek-chat" },
    default_model = "deepseek-flash"
  },
  {
    name = "硅基流动 (SiliconFlow)",
    api_endpoint = "https://api.siliconflow.cn/v1/chat/completions",
    models = {
      "tencent/Hy4-preview",
      "deepseek-ai/DeepSeek-V4-Flash",
      "Qwen/Qwen2.5-7B-Instruct"
    },
    default_model = "tencent/Hy4-preview"
  },
  {
    name = "火山引擎 (火山方舟)",
    api_endpoint = "https://ark.cn-beijing.volces.com/api/v3/chat/completions",
    -- 实测可用（2026-10）：lite/pro 需在方舟控制台开通后才可调用。
    models = {
      "doubao-seed-2-1-lite-260915",
      "deepseek-v4-1-flash-260910",
      "doubao-seed-2-0-pro-260215"
    },
    default_model = "doubao-seed-2-0-mini-260215"
  },
  {
    name = "通义千问 (阿里 DashScope)",
    api_endpoint = "https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions",
    models = {
      "qwen-turbo",
      "qwen-plus"
    },
    default_model = "qwen-turbo"
  },
  {
    name = "智谱 AI (GLM)",
    api_endpoint = "https://open.bigmodel.cn/api/paas/v4/chat/completions",
    models = { "glm-4-flash", "glm-4-plus" },
    default_model = "glm-4-flash"
  },
  {
    name = "自定义",
    api_endpoint = "",
    models = {},
    default_model = "custom-model"
  }
}

return PRESETS
