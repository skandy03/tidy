# 大模型 API 提供商参考（AI_PROVIDERS）

> 本文件由 `app/docs/API说明/大模型API.md` 上迁并同步（v1.14.0）。
> **仓库不内置任何厂商 Key**，所有 Key 由用户在「本机设置」或「家庭公用 Key」自行填写；
> 提供商与模型清单以代码 `app/lib/providers/ai_provider.dart` 为准，本文与之逐项对齐。
> 服务端家庭 AI 配额与转发契约见 [docs/API.md](API.md)，客户端实现见 `app/lib/providers/ai_provider.dart`。

当前内置 **9 家提供商**（更新日期：2026-12-29）：

| key | 名称 | API Base URL | 速率限制 | 免费额度 |
| --- | --- | --- | --- | --- |
| `siliconflow` | 硅基流动 / SiliconFlow | `https://api.siliconflow.cn/v1` | 1000 RPM (each model) | 部分 9B 以下模型永久免费 |
| `bigmodel` | 智谱AI / Bigmodel | `https://open.bigmodel.cn/api/paas/v4` | 只有并发数限制（1~20） | 部分 Flash 模型永久免费 |
| `modelscope` | 魔搭社区 / ModelScope | `https://api-inference.modelscope.cn/v1` | 2000次/天，每个模型≤500次/天 | 无公开免费额度 |
| `aihubmix` | AIHubMix | `https://aihubmix.com/v1` | 5 RPM / 500 RPD | 带有 free 标签的模型可以免费调用 |
| `nvidia` | NVIDIA NIM | `https://integrate.api.nvidia.com/v1` | 40 RPM | 无公开免费额度 |
| `openrouter` | OpenRouter | `https://openrouter.ai/api/v1` | 20 RPM / 50 RPD | 带有 free 标签的模型可以免费调用 |
| `openbmb` | 面壁智能 / OpenBMB | `https://api.modelbest.cn/v1` | 未知 | 需注册获取 API Key |
| `agnes` | Agnes AI | `https://apihub.agnes-ai.cn/v1` | 免费档文本 10 RPM | Flash 系模型限免（阶段性 0 元） |
| `sensenova` | 商汤日日新 / SenseNova | `https://token.sensenova.cn/v1` | 公测积分池：通用 12万积分/5小时（周 120万）；Flash-lite 系列单独积分池，与通用分别计算 | 公测期免费（积分制，需注册+实名） |

## 各提供商内置模型

### 硅基流动 / SiliconFlow（`siliconflow`）

- 注册地址：https://cloud.siliconflow.cn
- API 地址：`https://api.siliconflow.cn/v1`
- 模型列表：
    - `deepseek-ai/DeepSeek-R1-0528-Qwen3-8B`（文本）
    - `Qwen/Qwen3-8B`（文本）
    - `Qwen/Qwen3.5-4B`（支持识图）
    - `THUDM/GLM-4-9B-0414`（文本）
    - `THUDM/GLM-Z1-9B-0414`（文本）

### 智谱AI / Bigmodel（`bigmodel`）

- 注册地址：https://www.bigmodel.cn
- API 地址：`https://open.bigmodel.cn/api/paas/v4`
- 模型列表：
    - `GLM-4-Flash-250414`（文本）
    - `GLM-4.1V-Thinking-Flash`（支持识图）
    - `GLM-4.6V-Flash`（支持识图）
    - `GLM-4.7-Flash`（文本）

### 魔搭社区 / ModelScope（`modelscope`）

- 注册地址：https://www.modelscope.cn/register
- API 地址：`https://api-inference.modelscope.cn/v1`
- 模型列表：
    - `deepseek-ai/DeepSeek-V4-Pro`（文本）
    - `deepseek-ai/DeepSeek-V4-Flash`（文本）
    - `ZhipuAI/GLM-5.1`（文本）
    - `ZhipuAI/GLM-5`（文本）
    - `moonshotai/Kimi-K2.6`（支持识图）
    - `moonshotai/Kimi-K2.5`（支持识图）
    - `MiniMax/MiniMax-M2.7`（文本）
    - `MiniMax/MiniMax-M2.5`（文本）
    - `Qwen/Qwen3.5-397B-A17B`（支持识图）
    - `Qwen/Qwen3.5-35B-A3B`（支持识图）

### AIHubMix（`aihubmix`）

- 注册地址：https://aihubmix.com
- API 地址：`https://aihubmix.com/v1`
- 模型列表：
    - `gpt-5.5-free`（支持识图）
    - `coding-glm-5.1-free`（文本）
    - `xiaomi-mimo-v2.6-pro-free`（支持识图）
    - `coding-glm-5-free`（文本）
    - `k2.6-code-preview-free`（文本）
    - `coding-minimax-m3-free`（文本）

### NVIDIA NIM（`nvidia`）

- 注册地址：https://build.nvidia.com/models
- API 地址：`https://integrate.api.nvidia.com/v1`
- 模型列表：
    - `deepseek-ai/deepseek-v4-pro`（文本）
    - `deepseek-ai/deepseek-v4-flash`（文本）
    - `z-ai/glm-5.1`（文本）
    - `moonshotai/kimi-k2.6`（支持识图）
    - `minimaxai/minimax-m2.7`（文本）
    - `stepfun-ai/step-3.7-flash`（支持识图）
    - `qwen/qwen3.5-397b-a17b`（支持识图）
    - `qwen/qwen3.5-122b-a10b`（支持识图）
    - `google/gemma-4-31b-it`（支持识图）
    - `openai/gpt-oss-120b`（文本）

### OpenRouter（`openrouter`）

- 注册地址：https://openrouter.ai
- API 地址：`https://openrouter.ai/api/v1`
- 模型列表：
    - `openrouter/free`（文本）
    - `deepseek/deepseek-v4-flash:free`（文本）
    - `moonshotai/kimi-k2.6:free`（支持识图）
    - `minimax/minimax-m2.5:free`（文本）
    - `google/gemma-4-31b-it:free`（支持识图）
    - `openai/gpt-oss-120b:free`（文本）

### 面壁智能 / OpenBMB（`openbmb`）

- 注册地址：https://platform.modelbest.cn/
- API 地址：`https://api.modelbest.cn/v1`
- 模型列表：
    - `MiniCPM-V-4.6-Instruct`（支持识图）
    - `MiniCPM-V-4.6-Thinking`（支持识图）
    - `MiniCPM-o-4.5`（支持识图）

### Agnes AI（`agnes`）

- 注册地址：https://platform.agnes-ai.cn
- API 地址：`https://apihub.agnes-ai.cn/v1`
- 模型列表：
    - `agnes-3.0-flash`（文本）
    - `agnes-2.0-flash`（支持识图）

### 商汤日日新 / SenseNova（`sensenova`）

- 注册地址：https://platform.sensenova.cn
- API 地址：`https://token.sensenova.cn/v1`
- 模型列表：
    - `sensenova-6.8-flash-lite`（支持识图）
