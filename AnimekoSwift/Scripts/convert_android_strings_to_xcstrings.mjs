#!/usr/bin/env node
/**
 * Converts Animeko Android string resources (app/shared/app-lang)
 * into an Apple Xcode String Catalog (Localizable.xcstrings).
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
const outputPath = path.join(
  repoRoot,
  "AnimekoSwift",
  "Packages",
  "AniCore",
  "Sources",
  "AniCore",
  "Resources",
  "Localizable.xcstrings"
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
  // Strip wrapping double quotes if Android used them to preserve whitespace
  if (text.length >= 2 && text.startsWith('"') && text.endsWith('"')) {
    text = text.slice(1, -1);
  }

  let out = "";
  for (let i = 0; i < text.length; i++) {
    const ch = text[i];
    if (ch === "\\" && i + 1 < text.length) {
      const next = text[i + 1];
      if (next === "n") {
        out += "\n";
        i++;
      } else if (next === "t") {
        out += "\t";
        i++;
      } else if (next === "'") {
        out += "'";
        i++;
      } else if (next === '"') {
        out += '"';
        i++;
      } else if (next === "\\") {
        out += "\\";
        i++;
      } else if (next === "u" && i + 5 < text.length) {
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

  // Convert Android format specifiers (%s, %1$s) to Apple format specifiers (%@, %1$@),
  // preserving literal %% escapes.
  out = out.replace(/(%%)|%([0-9]+\$)?([-+# 0,(]*[0-9]*(?:\.[0-9]+)?)s/g, (match, escaped, pos, flags) => {
    if (escaped) return "%%";
    return `%${pos ?? ""}${flags ?? ""}@`;
  });

  return out;
}

function parseStringsXml(xmlContent) {
  const cleaned = xmlContent.replace(/<!--[\s\S]*?-->/g, "");
  const strings = new Map();
  const plurals = new Map();

  const stringRegex = /<string\s+[^>]*name="([^"]+)"[^>]*>([\s\S]*?)<\/string>/g;
  let match;
  while ((match = stringRegex.exec(cleaned)) !== null) {
    const name = match[1];
    const value = unescapeAndroidString(match[2]);
    strings.set(name, value);
  }

  const pluralRegex = /<plurals\s+[^>]*name="([^"]+)"[^>]*>([\s\S]*?)<\/plurals>/g;
  while ((match = pluralRegex.exec(cleaned)) !== null) {
    const name = match[1];
    const body = match[2];
    const items = {};
    const itemRegex = /<item\s+[^>]*quantity="([^"]+)"[^>]*>([\s\S]*?)<\/item>/g;
    let itemMatch;
    while ((itemMatch = itemRegex.exec(body)) !== null) {
      items[itemMatch[1]] = unescapeAndroidString(itemMatch[2]);
    }
    plurals.set(name, items);
  }

  return { strings, plurals };
}

function main() {
  const catalogStrings = {};
  const stats = {};

  for (const { dir, lang } of localeDirs) {
    let stringCount = 0;
    let pluralCount = 0;

    for (const fileName of includedFiles) {
      const fullPath = path.join(resRoot, dir, fileName);
      if (!fs.existsSync(fullPath)) continue;

      const xml = fs.readFileSync(fullPath, "utf8");
      const { strings, plurals } = parseStringsXml(xml);

      for (const [key, value] of strings.entries()) {
        if (!catalogStrings[key]) {
          catalogStrings[key] = {
            extractionState: "manual",
            localizations: {},
          };
        }
        catalogStrings[key].localizations[lang] = {
          stringUnit: {
            state: "translated",
            value,
          },
        };
        stringCount++;
      }

      for (const [key, items] of plurals.entries()) {
        if (!catalogStrings[key]) {
          catalogStrings[key] = {
            extractionState: "manual",
            localizations: {},
          };
        }
        const pluralVariations = {};
        for (const [quantity, value] of Object.entries(items)) {
          pluralVariations[quantity] = {
            stringUnit: {
              state: "translated",
              value,
            },
          };
        }
        catalogStrings[key].localizations[lang] = {
          variations: {
            plural: pluralVariations,
          },
        };
        pluralCount++;
      }
    }

    stats[lang] = { stringCount, pluralCount };
  }

  // Deterministic key ordering for clean git diffs
  const sortedStrings = {};
  for (const key of Object.keys(catalogStrings).sort()) {
    sortedStrings[key] = catalogStrings[key];
  }

  const xcstrings = {
    sourceLanguage: "en",
    strings: sortedStrings,
    version: "1.0",
  };

  fs.mkdirSync(path.dirname(outputPath), { recursive: true });
  fs.writeFileSync(outputPath, JSON.stringify(xcstrings, null, 2) + "\n", "utf8");

  console.log(`Generated ${outputPath}`);
  console.log(`Total unique keys: ${Object.keys(sortedStrings).length}`);
  console.log("Per-locale counts:", JSON.stringify(stats, null, 2));
}

main();
