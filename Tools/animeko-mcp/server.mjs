#!/usr/bin/env node
/**
 * Animeko MCP stdio Bridge & Offline Log Analyzer (zero external dependencies, Node 18+).
 *
 * Bridges any stdio-only MCP client to the Animeko iOS in-app Streamable HTTP MCP server
 * over Tailscale or LAN (`ANIMEKO_MCP_URL` + `ANIMEKO_MCP_TOKEN`), and also exposes
 * `analyze_local_log_file` for offline inspection of exported `.log` files.
 */

import fs from "node:fs";
import readline from "node:readline";

const REMOTE_URL = (process.env.ANIMEKO_MCP_URL || "").trim();
const REMOTE_TOKEN = (process.env.ANIMEKO_MCP_TOKEN || "").trim();
const PROTOCOL_VERSION = "2025-03-26";

const LOCAL_TOOLS = [
  {
    name: "analyze_local_log_file",
    description:
      "离线分析从 Animeko iOS 导出的本地 .log 日志文件，统计日志等级分布、HTTP 异常码、验证码触发次数、播放错误与 Top 错误聚类模式。",
    inputSchema: {
      type: "object",
      properties: {
        path: {
          type: "string",
          description: "本地导出的 .log 文件绝对路径",
        },
        keyword: {
          type: "string",
          description: "可选，仅分析包含该关键词的行",
        },
      },
      required: ["path"],
    },
  },
];

function sendJSON(obj) {
  process.stdout.write(`${JSON.stringify(obj)}\n`);
}

function makeResult(id, result) {
  return { jsonrpc: "2.0", id, result };
}

function makeError(id, code, message) {
  return { jsonrpc: "2.0", id, error: { code, message } };
}

async function forwardToDevice(payload) {
  if (!REMOTE_URL) {
    throw new Error(
      "未设置 ANIMEKO_MCP_URL 环境变量（例如 http://100.x.y.z:38421/mcp）。若仅需离线分析导出日志，请调用 analyze_local_log_file。"
    );
  }
  const headers = {
    "Content-Type": "application/json",
    Accept: "application/json",
  };
  if (REMOTE_TOKEN) {
    headers.Authorization = `Bearer ${REMOTE_TOKEN}`;
  }
  const res = await fetch(REMOTE_URL, {
    method: "POST",
    headers,
    body: JSON.stringify(payload),
  });
  if (!res.ok) {
    const text = await res.text().catch(() => "");
    throw new Error(`远端 Animeko MCP 返回 HTTP ${res.status}: ${text.slice(0, 300)}`);
  }
  if (res.status === 202) {
    return null;
  }
  return await res.json();
}

function parseLogLine(line) {
  const m = line.match(/^\[([^\]]+)\]\s+\[([^\]]+)\]\s+\[([^\]]+)\]\s+(.*)$/);
  if (!m) return null;
  return {
    timestamp: m[1],
    level: m[2].toUpperCase(),
    category: m[3],
    message: m[4],
  };
}

function normalizeSignature(category, message) {
  const cleaned = message
    .replace(/https?:\/\/[^\s\])"']+/g, "<URL>")
    .replace(/\b\d{4,}\b/g, "<NUM>");
  return `[${category}] ${cleaned.slice(0, 120)}`;
}

function analyzeLocalLogFile(args) {
  const filePath = String(args.path || "").trim();
  const keyword = String(args.keyword || "").trim().toLowerCase();
  if (!filePath) {
    return { text: "缺少 path 参数", isError: true };
  }
  if (!fs.existsSync(filePath)) {
    return { text: `日志文件不存在：${filePath}`, isError: true };
  }

  const raw = fs.readFileSync(filePath, "utf8");
  const lines = raw
    .split(/\r?\n/)
    .map((l) => l.trim())
    .filter((l) => l.length > 0 && (!keyword || l.toLowerCase().includes(keyword)));

  const countsByLevel = { ERROR: 0, WARN: 0, INFO: 0, DEBUG: 0 };
  const countsByCategory = {};
  const httpStatusCounts = {};
  const patternCounts = {};
  const patternSamples = {};
  const recentErrors = [];
  let captchaEvents = 0;
  let playbackFailures = 0;

  for (const line of lines) {
    const parsed = parseLogLine(line);
    if (!parsed) continue;
    countsByLevel[parsed.level] = (countsByLevel[parsed.level] || 0) + 1;
    countsByCategory[parsed.category] = (countsByCategory[parsed.category] || 0) + 1;

    for (const m of parsed.message.matchAll(/HTTP\s+(\d{3})/gi)) {
      const code = m[1];
      httpStatusCounts[code] = (httpStatusCounts[code] || 0) + 1;
    }

    if (/captcha|验证/i.test(parsed.message)) {
      captchaEvents += 1;
    }
    if (parsed.category.toLowerCase() === "playback" && (parsed.level === "ERROR" || parsed.level === "WARN")) {
      playbackFailures += 1;
    }

    if (parsed.level === "ERROR" || parsed.level === "WARN") {
      recentErrors.push(line);
      const sig = normalizeSignature(parsed.category, parsed.message);
      patternCounts[sig] = (patternCounts[sig] || 0) + 1;
      if (!patternSamples[sig]) {
        patternSamples[sig] = line;
      }
    }
  }

  const topErrorPatterns = Object.entries(patternCounts)
    .sort((a, b) => b[1] - a[1])
    .slice(0, 15)
    .map(([pattern, count]) => ({ pattern, count, sample: patternSamples[pattern] }));

  return {
    text: JSON.stringify(
      {
        filePath,
        totalLinesAnalyzed: lines.length,
        countsByLevel,
        countsByCategory,
        httpStatusCounts,
        captchaEventCount: captchaEvents,
        playbackFailureCount: playbackFailures,
        topErrorPatterns,
        recentErrorsAndWarnings: recentErrors.slice(-30),
      },
      null,
      2
    ),
    isError: false,
  };
}

async function handleRequest(msg) {
  const { id, method, params = {} } = msg;
  if (id === undefined && typeof method === "string" && method.startsWith("notifications/")) {
    if (REMOTE_URL) {
      await forwardToDevice(msg).catch(() => {});
    }
    return;
  }

  try {
    if (method === "initialize") {
      sendJSON(
        makeResult(id, {
          protocolVersion: PROTOCOL_VERSION,
          capabilities: { tools: { listChanged: false } },
          serverInfo: { name: "animeko-mcp-bridge", version: "1.0.0" },
        })
      );
      return;
    }

    if (method === "ping") {
      sendJSON(makeResult(id, {}));
      return;
    }

    if (method === "tools/list") {
      let remoteTools = [];
      if (REMOTE_URL) {
        try {
          const remoteRes = await forwardToDevice({ jsonrpc: "2.0", id: 1, method: "tools/list", params: {} });
          if (remoteRes?.result?.tools && Array.isArray(remoteRes.result.tools)) {
            remoteTools = remoteRes.result.tools;
          }
        } catch {
          // Device offline: still return local offline analyzer tool.
        }
      }
      sendJSON(makeResult(id, { tools: [...remoteTools, ...LOCAL_TOOLS] }));
      return;
    }

    if (method === "tools/call") {
      const toolName = params.name;
      const args = params.arguments || {};
      if (toolName === "analyze_local_log_file") {
        const { text, isError } = analyzeLocalLogFile(args);
        sendJSON(makeResult(id, { content: [{ type: "text", text }], isError }));
        return;
      }

      const remoteRes = await forwardToDevice(msg);
      if (remoteRes && remoteRes.result) {
        sendJSON(makeResult(id, remoteRes.result));
      } else if (remoteRes && remoteRes.error) {
        sendJSON(makeError(id, remoteRes.error.code || -32000, remoteRes.error.message || "Remote error"));
      } else {
        sendJSON(makeError(id, -32000, "远端未返回有效响应"));
      }
      return;
    }

    sendJSON(makeError(id, -32601, `Method not found: ${method}`));
  } catch (err) {
    sendJSON(
      makeResult(id, {
        content: [{ type: "text", text: `MCP 调用失败：${err instanceof Error ? err.message : String(err)}` }],
        isError: true,
      })
    );
  }
}

const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
rl.on("line", (line) => {
  const trimmed = line.trim();
  if (!trimmed) return;
  let parsed;
  try {
    parsed = JSON.parse(trimmed);
  } catch {
    return;
  }
  void handleRequest(parsed);
});
