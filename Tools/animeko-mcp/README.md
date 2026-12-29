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

## 在线源健康统计和批量检测

在「设置 → 观看偏好 → 搜源策略」管理自动巡检和去重。自动巡检要求开启稳定源优先，且应用处于前台并连接非计费、未开启低数据模式的 Wi-Fi。满足条件 20 秒后开始，每轮最多 4 个源，完成后间隔 3 分钟。正常源至少间隔 6 小时，检索失败后至少间隔 15 分钟。巡检使用固定番名并只发起检索。

连续三次检索错误或连续三次播放失败会暂停自动选用 15 分钟。两个计数独立，成功检索不能清除播放失败。超时计为错误，空结果、取消、断网与 HTTP 429 限流不累计失败。手动刷新可重试暂停和合并的源。统计保存在设备上，可在观看偏好中清除。

- `get_source_health` 返回逐源检索、播放、验证和暂停状态。`challenges` 记录播放器检测到的验证，`prompts` 记录进入交互验证界面的次数。未弹窗的验证可能已通过换源避开。
- `start_source_diagnostics` 对启用的网页和 JSON 源逐实例检测，不修改自动选源历史。调用时保持应用在前台。每批最多 250 个源，支持 1 至 3 个不同番名。省略 `sourceIds` 时检测全部在线源。可用 `list_media_sources` 的 `instanceId` 指定多个源。

```json
{"keywords":["孤独摇滚","葬送的芙莉莲","紫罗兰永恒花园"],"episodeSort":"1","resolve":true,"concurrency":2}
```

- 用返回的 `jobId` 调用 `get_source_diagnostics`，随后将 `nextOffset` 作为下一页的 `offset`。每页默认 30 条，最大 100 条。任务结束后继续翻页，直到 `nextOffset` 等于 `completed`。启动下一批或关闭服务会释放上批记录。
- `cancel_source_diagnostics` 接受相同的 `jobId`，保留已完成的记录。
- `resolve` 默认关闭。开启后逐条解析精确匹配的视频线路，并读取流响应的开头。每源每集的 `maxRoutes` 默认为 3，可设为 1 到 4。设为 1 可单测首条线路。检测到可达流、需要交互验证或遇到 HTTP 429 时结束该源的检测。

### 视频解析诊断

结果的 `routes` 保留每条已测线路的状态和 `timings`。线路编号从 1 开始，`winningRoute` 表示通过探测的线路。顶层 `timings` 对应最后一次尝试，`resolveAndProbeMs` 包含本次所有尝试。探测未启动播放器，`streamReachable` 表示流响应通过初步检查。需要检查播放进度时使用 `probe_video`。

| 字段 | 说明 |
| --- | --- |
| `searchMs` | 当前源的检索耗时 |
| `loadStartMs`、`responseMs`、`commitMs`、`domReadyMs`、`pageLoadedMs` | 从线路开始解析到 WebKit 各阶段的累计毫秒数 |
| `verificationCheckMs`、`verificationDetectedMs` | 最近一次验证页面检查耗时、检测到验证时的累计耗时 |
| `candidateMs`、`resolveMs` | 截获候选地址的时刻、地址解析总耗时，含页面加载 |
| `probeMs` | 视频流响应探测的独立耗时 |
| `pageHTTP`、`streamHTTP`、`navigationCode` | 主页面 HTTP 状态、媒体 HTTP 状态、导航失败代码 |

未发生的阶段省略。页面未完成加载前就可能取得流地址。日志中可按“线路解析”或“线路探测”筛选，成功记录使用 INFO，失败记录使用 ERROR。诊断日志不包含流地址和请求头。
