# Animeko MCP 服务接入指南（Tailscale / 局域网）

Animeko iOS 内置了基于 **Streamable HTTP (JSON-RPC 2.0, MCP 2025-03-26)** 的 MCP 服务端，自动监听设备所有网卡（含 **Tailscale `100.64.0.0/10`** 与局域网 Wi-Fi）。

## 1. 在 iPhone 上开启

1. 打开 Animeko → **设置** → **MCP 服务**。
2. 打开 **启用 MCP 服务**（默认端口 `38421`，自动生成 Bearer Token）。
3. 在「连接地址」中可直接看到识别出的 **Tailscale 地址**（例如 `http://100.x.y.z:38421/mcp`），点击 **复制 MCP 客户端配置 JSON**。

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
