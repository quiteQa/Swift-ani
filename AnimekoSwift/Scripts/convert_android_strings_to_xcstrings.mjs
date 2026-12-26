#!/usr/bin/env node
/**
 * Converts Animeko Android string resources (app/shared/app-lang)
 * into Apple `.lproj/Localizable.strings` bundles compatible with both Xcode and Linux xtool.
 *
 * Usage:
 *   node AnimekoSwift/Scripts/convert_android_strings_to_xcstrings.mjs
 */

import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const repoRoot = path.resolve(__dirname, "..", "..");

const resRoot = path.join(repoRoot, "app", "shared", "app-lang", "src", "androidMain", "res");
const resourcesDir = path.join(
  repoRoot,
  "AnimekoSwift",
  "Packages",
  "AniCore",
  "Sources",
  "AniCore",
  "Resources"
);

const localeDirs = [
  { dir: "values", lang: "en" },
  { dir: "values-zh-rCN", lang: "zh-Hans" },
  { dir: "values-zh-rTW", lang: "zh-Hant" },
  { dir: "values-zh-rHK", lang: "zh-HK" },
];

const includedFiles = [
  "strings.xml",
  "strings_danmaku.xml",
  "strings_media_selection.xml",
  "strings_notification.xml",
  "strings_settings.xml",
];

function decodeXmlEntities(raw) {
  return raw
    .replace(/<!\[CDATA\[([\s\S]*?)\]\]>/g, "$1")
    .replace(/<xliff:g\b[^>]*>([\s\S]*?)<\/xliff:g>/g, "$1")
    .replace(/<[^>]+>/g, "")
    .replace(/&lt;/g, "<")
    .replace(/&gt;/g, ">")
    .replace(/&quot;/g, '"')
    .replace(/&apos;/g, "'")
    .replace(/&#x([0-9a-fA-F]+);/g, (_, hex) => String.fromCodePoint(parseInt(hex, 16)))
    .replace(/&#([0-9]+);/g, (_, dec) => String.fromCodePoint(parseInt(dec, 10)))
    .replace(/&amp;/g, "&");
}

function unescapeAndroidString(raw) {
  let text = decodeXmlEntities(raw).trim();
  if (text.length >= 2 && text.startsWith('"') && text.endsWith('"')) {
    text = text.slice(1, -1);
  }

  let out = "";
  for (let i = 0; i < text.length; i++) {
    const ch = text[i];
    if (ch === "\\" && i + 1 < text.length) {
      const next = text[i + 1];
      if (next === "n") { out += "\n"; i++; }
      else if (next === "t") { out += "\t"; i++; }
      else if (next === "'") { out += "'"; i++; }
      else if (next === '"') { out += '"'; i++; }
      else if (next === "\\") { out += "\\"; i++; }
      else if (next === "u" && i + 5 < text.length) {
        const hex = text.slice(i + 2, i + 6);
        if (/^[0-9a-fA-F]{4}$/.test(hex)) {
          out += String.fromCharCode(parseInt(hex, 16));
          i += 5;
        } else {
          out += ch;
        }
      } else {
        out += next;
        i++;
      }
    } else {
      out += ch;
    }
  }

  out = out.replace(/(%%)|%([0-9]+\$)?([-+# 0,(]*[0-9]*(?:\.[0-9]+)?)s/g, (match, escaped, pos, flags) => {
    if (escaped) return "%%";
    return `%${pos ?? ""}${flags ?? ""}@`;
  });

  return out;
}

function escapeAppleStringsValue(value) {
  return value
    .replace(/\\/g, "\\\\")
    .replace(/"/g, '\\"')
    .replace(/\n/g, "\\n")
    .replace(/\r/g, "\\r")
    .replace(/\t/g, "\\t");
}

function parseStringsXml(xmlContent) {
  const cleaned = xmlContent.replace(/<!--[\s\S]*?-->/g, "");
  const strings = new Map();

  const stringRegex = /<string\s+[^>]*name="([^"]+)"[^>]*>([\s\S]*?)<\/string>/g;
  let match;
  while ((match = stringRegex.exec(cleaned)) !== null) {
    strings.set(match[1], unescapeAndroidString(match[2]));
  }
  return strings;
}

function main() {
  // Remove legacy .xcstrings if present (requires macOS-only xcstringstool)
  const legacyXcstrings = path.join(resourcesDir, "Localizable.xcstrings");
  if (fs.existsSync(legacyXcstrings)) {
    fs.unlinkSync(legacyXcstrings);
  }

  const stats = {};
  for (const { dir, lang } of localeDirs) {
    const merged = new Map();
    for (const fileName of includedFiles) {
      const fullPath = path.join(resRoot, dir, fileName);
      if (!fs.existsSync(fullPath)) continue;
      const strings = parseStringsXml(fs.readFileSync(fullPath, "utf8"));
      for (const [k, v] of strings.entries()) {
        merged.set(k, v);
      }
    }

    const lprojDir = path.join(resourcesDir, `${lang}.lproj`);
    fs.mkdirSync(lprojDir, { recursive: true });

    const lines = [...merged.keys()]
      .sort()
      .map((key) => `"${escapeAppleStringsValue(key)}" = "${escapeAppleStringsValue(merged.get(key))}";`);

    fs.writeFileSync(path.join(lprojDir, "Localizable.strings"), lines.join("\n") + "\n", "utf8");
    stats[lang] = merged.size;
  }

  console.log(`Generated .lproj/Localizable.strings bundles in ${resourcesDir}`);
  console.log("Per-locale counts:", JSON.stringify(stats, null, 2));
}

main();
