#!/usr/bin/env node
/**
 * Zero-dependency TCP port forwarder bridging a Tailscale-connected PC
 * to an iPhone running Animeko MCP over Personal Hotspot (172.20.10.1:38421) or LAN Wi-Fi.
 *
 * Usage:
 *   node Tools/animeko-mcp/relay.mjs --target 172.20.10.1:38421 --listen 0.0.0.0:38421
 */

import net from "node:net";

function parseArgs(argv) {
  const opts = { target: "172.20.10.1:38421", listen: "0.0.0.0:38421" };
  for (let i = 0; i < argv.length; i += 1) {
    if (argv[i] === "--target" && argv[i + 1]) {
      opts.target = argv[++i];
    } else if (argv[i] === "--listen" && argv[i + 1]) {
      opts.listen = argv[++i];
    }
  }
  return opts;
}

function splitHostPort(spec, fallbackHost, fallbackPort) {
  const idx = spec.lastIndexOf(":");
  if (idx === -1) return { host: spec || fallbackHost, port: fallbackPort };
  return {
    host: spec.slice(0, idx) || fallbackHost,
    port: Number(spec.slice(idx + 1)) || fallbackPort,
  };
}

const opts = parseArgs(process.argv.slice(2));
const target = splitHostPort(opts.target, "172.20.10.1", 38421);
const listen = splitHostPort(opts.listen, "0.0.0.0", 38421);

const server = net.createServer((inbound) => {
  const outbound = net.createConnection({ host: target.host, port: target.port });
  inbound.pipe(outbound);
  outbound.pipe(inbound);

  const cleanup = () => {
    inbound.destroy();
    outbound.destroy();
  };
  inbound.on("error", cleanup);
  outbound.on("error", (err) => {
    console.error(`[relay] upstream ${target.host}:${target.port} error: ${err.message}`);
    cleanup();
  });
});

server.on("error", (err) => {
  console.error(`[relay] listen failed: ${err.message}`);
  process.exit(1);
});

server.listen(listen.port, listen.host, () => {
  console.log(`[relay] forwarding ${listen.host}:${listen.port} -> ${target.host}:${target.port}`);
  console.log(`[relay] tailnet clients can now connect to http://<this-PC-tailscale-IP>:${listen.port}/mcp`);
});
