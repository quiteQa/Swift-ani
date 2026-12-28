# Animeko MCP 服务接入指南（Tailscale / 局域网）

Animeko iOS 内置了基于 **Streamable HTTP (JSON-RPC 2.0, MCP 2025-03-26)** 的 MCP 服务端，自动监听设备所有网卡（含 **Tailscale `100.64.0.0/10`** 与局域网 Wi-Fi）。

## 1. 在 iPhone 上开启

1. 打开 Animeko → **设置** → **MCP 服务**。
2. 打开 **启用 MCP 服务**（默认绑定 `0.0.0.0:38421`，采用 POSIX BSD 套接字监听全部网卡，自动生成 Bearer Token）。
3. 可点击 **本机连通性自检** 立即验证各网卡（本机 / Tailscale / 个人热点 / Wi-Fi）端口是否可达；在「连接地址」中可直接复制地址或点击 **复制 MCP 客户端配置 JSON**。

### 排查提示：iOS Tailscale / Egern 入站超时时

- 请确认 Animeko 停留在前台（iOS 切后台会冻结应用监听套接字）。
- 若手机端使用代理软件（如 Egern）内置的 Tailscale 出站模式，其 `NEPacketTunnelProvider` 用户态协议栈可能不向本机其他 App 转发入站 TCP；此时可在连接了手机热点（`172.20.10.1`）或同局域网的电脑上运行零依赖转发脚本：

```bash
node Tools/animeko-mcp/relay.mjs --target 172.20.10.1:38421 --listen 0.0.0.0:38421
```

随后让 Tailnet 中的 Agent 连接 `http://<电脑的Tailscale-IP>:38421/mcp` 即可。

## 2. 方式 A：支持 Streamable HTTP 的 Agent 直连（推荐）

直接粘贴在 App 中复制的配置：

```json
{
  "mcpServers": {
    "animeko": {
      "url": "http://100.x.y.z:38421/mcp",
      "headers": {
        "Authorization": "Bearer <你的Token>"
      }
    }
  }
}
```

## 3. 方式 B：仅支持 stdio 的 Agent 使用桥接脚本

本目录提供零依赖 Node.js 桥接脚本 `Tools/animeko-mcp/server.mjs`（同时附带离线 `.log` 文件分析工具 `analyze_local_log_file`）：

```json
{
  "mcpServers": {
    "animeko": {
      "command": "node",
      "args": ["<仓库路径>/Tools/animeko-mcp/server.mjs"],
      "env": {
        "ANIMEKO_MCP_URL": "http://100.x.y.z:38421/mcp",
        "ANIMEKO_MCP_TOKEN": "<你的Token>"
      }
    }
  }
}
```

## 4. 提供的 MCP 工具一览

- **数据源管理与真机实测**
  - `list_media_sources`：列出全部订阅与数据源实例
  - `add_subscription` / `remove_subscription` / `sync_subscriptions`：管理并同步远程订阅
  - `import_subscription_json`：直接传入订阅 JSON 批量导入数据源
  - `add_selector_source` / `add_json_api_source` / `add_rss_source`：直接新增或更新网页选择器、JSON API、RSS/BT 源
  - `set_media_source_enabled` / `delete_media_source`：启停或删除数据源
  - `test_media_source`：在真机网络环境下实测单个或全部已启用源对指定番剧/集数的检索解析效果
- **真机日志读取与诊断分析**
  - `get_log_status` / `set_log_level`：查看或远程切换日志等级（`OFF` / `ERROR` / `WARN` / `INFO` / `DEBUG`）
  - `read_logs`：按文件、最低等级、分类、关键词读取最新日志
  - `analyze_logs`：自动聚类报错模式、统计 HTTP 异常码、验证码事件与播放故障并生成排查建议
  - `analyze_local_log_file`（仅 stdio 脚本）：离线分析导出的 `.log` 文件
- **播放与换源设置**
  - `get_playback_settings` / `update_playback_settings`：读取或更新自动换源、手动选源锁定和 HLS 过滤等设置。

## 5. 数据源开发与播放诊断

内置服务同时提供以下 11 个诊断工具，适用于同一个 MCP 连接与 Bearer Token。支持读取官方客户端导出的 Selector 配置及 Swift 配置。

| 用途 | 工具 |
| --- | --- |
| 在 Ani API 中选择测试番剧与集数 | `search_subjects`、`get_subject_episodes`、`get_trends` |
| 离线校验、单步分析和完整解析 | `validate_selector_config`、`selector_run_step`、`selector_resolve_episode`、`get_selector_engine_docs` |
| 测试已启用或临时配置的数据源 | `test_subject_episode_source` |
| 提取最终流并验证 | `test_resource_page_url`、`probe_video` |
| 查看 HLS 过滤结果 | `detect_hls_ads` |

可以让 Muse 先调用 `search_subjects` 和 `get_subject_episodes` 取得准确 ID，再对指定数据源运行 `test_subject_episode_source`。`selector_resolve_episode` 返回各阶段的 HTTP 状态、解析数量或错误。只验证解析时可传 `extractVideo=false`。设置 `listSubjectsOnly=true` 可先查看搜索候选。

播放页由 iOS WebKit 提取。`probe_video` 默认用独立的静音 AVPlayer 试播，返回实际推进的播放时间、分辨率以及可读取的媒体信息。传 `analyze=false` 可只检查 HTTP。`detect_hls_ads` 检查首个媒体变体，并使用 Swift 内置 HLS 过滤器报告预计移除的分片数。BT 源的剧集诊断验证资源匹配，返回 `verification=episodeMatch`。

已有 17 个真机管理工具仍可通过相同的 MCP URL 调用。桌面桥接脚本连接成功后会直接转发完整工具列表。
