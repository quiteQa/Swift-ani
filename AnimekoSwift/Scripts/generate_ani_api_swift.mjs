#!/usr/bin/env node
/**
 * Generates Swift 6 models and API service clients in AnimekoSwift/Packages/AniAPI
 * directly from Animeko's OpenAPI-generated Kotlin client (client/src/commonMain/gen).
 *
 * Usage:
 *   node AnimekoSwift/Scripts/generate_ani_api_swift.mjs
 */

import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const repoRoot = path.resolve(__dirname, "..", "..");

const modelsDir = path.join(repoRoot, "client", "src", "commonMain", "gen", "me", "him188", "ani", "client", "models");
const apisDir = path.join(repoRoot, "client", "src", "commonMain", "gen", "me", "him188", "ani", "client", "apis");
const outputDir = path.join(repoRoot, "AnimekoSwift", "Packages", "AniAPI", "Sources", "AniAPI", "Generated");

const SWIFT_KEYWORDS = new Set([
  "associatedtype", "class", "deinit", "enum", "extension", "fileprivate", "func",
  "import", "init", "inout", "internal", "let", "open", "operator", "private",
  "precedencegroup", "protocol", "public", "rethrows", "static", "struct",
  "subscript", "typealias", "var", "break", "case", "catch", "continue",
  "default", "defer", "do", "else", "fallthrough", "for", "guard", "if", "in",
  "repeat", "return", "throw", "switch", "where", "while", "as", "Any", "false",
  "is", "nil", "self", "Self", "super", "throws", "true", "try", "Type",
]);

function escapeSwiftIdent(name) {
  const clean = name.replace(/`/g, "");
  return SWIFT_KEYWORDS.has(clean) ? `\`${clean}\`` : clean;
}

function toSwiftEnumCase(rawName) {
  let clean = rawName.replace(/[^A-Za-z0-9_]/g, "_");
  if (/^[0-9]/.test(clean)) clean = "_" + clean;
  // Convert SCREAMING_SNAKE_CASE or snake_case to camelCase
  const parts = clean.split("_").filter(Boolean);
  if (parts.length === 0) return "`unknown`";
  const camel = parts
    .map((p, idx) => {
      const lower = p.toLowerCase();
      return idx === 0 ? lower : lower[0].toUpperCase() + lower.slice(1);
    })
    .join("");
  return escapeSwiftIdent(camel);
}

function mapKotlinType(rawType) {
  let t = rawType.trim();
  const isOptional = t.endsWith("?");
  if (isOptional) t = t.slice(0, -1).trim();

  // Generic collections
  const listMatch = t.match(/^(?:kotlin\.collections\.)?List<(.+)>$/);
  if (listMatch) {
    const inner = mapKotlinType(listMatch[1]);
    return `[${inner}]${isOptional ? "?" : ""}`;
  }
  const setMatch = t.match(/^(?:kotlin\.collections\.)?Set<(.+)>$/);
  if (setMatch) {
    const inner = mapKotlinType(setMatch[1]);
    return `[${inner}]${isOptional ? "?" : ""}`;
  }
  const mapMatch = t.match(/^(?:kotlin\.collections\.)?Map<([^,]+),\s*(.+)>$/);
  if (mapMatch) {
    const k = mapKotlinType(mapMatch[1]);
    const v = mapKotlinType(mapMatch[2]);
    return `[${k}: ${v}]${isOptional ? "?" : ""}`;
  }

  let base;
  switch (t) {
    case "kotlin.String":
    case "String":
      base = "String";
      break;
    case "kotlin.Int":
    case "Int":
      base = "Int";
      break;
    case "kotlin.Long":
    case "Long":
      base = "Int64";
      break;
    case "kotlin.Float":
    case "Float":
      base = "Float";
      break;
    case "kotlin.Double":
    case "Double":
      base = "Double";
      break;
    case "kotlin.Boolean":
    case "Boolean":
      base = "Bool";
      break;
    case "kotlin.ByteArray":
    case "OctetByteArray":
    case "io.ktor.http.content.OutgoingContent":
      base = "Data";
      break;
    case "kotlin.Any":
    case "Any":
    case "kotlinx.serialization.json.JsonElement":
      base = "AnyCodable";
      break;
    case "kotlinx.serialization.json.JsonObject":
      base = "[String: AnyCodable]";
      break;
    case "kotlin.Unit":
    case "Unit":
      base = "Void";
      break;
    default:
      base = t;
      break;
  }

  return `${base}${isOptional ? "?" : ""}`;
}

function generateModels() {
  const files = fs.readdirSync(modelsDir).filter((f) => f.endsWith(".kt")).sort();
  const enumNames = new Set();
  const blocks = [];

  for (const file of files) {
    const name = file.replace(/\.kt$/, "");
    if (name === "AniPlaybackHistoryOp") continue; // Hand-written polymorphic enum

    const src = fs.readFileSync(path.join(modelsDir, file), "utf8");

    if (/^enum class /m.test(src)) {
      enumNames.add(name);
      const cases = [];
      const seenCases = new Set();
      for (const m of src.matchAll(/@SerialName\(value = "([^"]+)"\)\s*\n\s*[A-Za-z0-9_`]+\("([^"]+)"\)/g)) {
        const rawValue = m[1];
        let caseName = toSwiftEnumCase(rawValue);
        if (seenCases.has(caseName)) {
          caseName = escapeSwiftIdent(`${caseName.replace(/`/g, "")}_${cases.length}`);
        }
        seenCases.add(caseName);
        cases.push({ caseName, rawValue });
      }
      const lines = [
        `public enum ${name}: String, Codable, Equatable, Hashable, CaseIterable, Sendable {`,
        ...cases.map((c) => `    case ${c.caseName} = "${c.rawValue}"`),
        `}`,
      ];
      blocks.push(lines.join("\n"));
      continue;
    }

    if (/^data class /m.test(src)) {
      const normalized = src.replace(/\r\n/g, "\n");
      const props = [];
      const headerMatch = normalized.match(/data class\s+[A-Za-z0-9_]+\s*\(([\s\S]*?)\)\s*(?::|\{)/);
      if (headerMatch) {
        for (const piece of splitTopLevelParams(headerMatch[1])) {
          const m = piece.match(/@SerialName\(value = "([^"]+)"\)\s*(?:@Required\s+)?val\s+(`?[A-Za-z0-9_]+`?)\s*:\s*([\s\S]+)/);
          if (!m) continue;
          const serialName = m[1];
          const kotlinName = m[2].replace(/`/g, "");
          const swiftName = escapeSwiftIdent(kotlinName);
          // Strip trailing default value `= null` or `= ...` outside angle brackets
          const rawType = m[3].replace(/\s*=\s*[\s\S]*$/, "").trim();
          const swiftType = mapKotlinType(rawType);
          const isOptional = swiftType.endsWith("?");
          props.push({ serialName, kotlinName, swiftName, swiftType, isOptional });
        }
      }

      const lines = [];
      lines.push(`public struct ${name}: Codable, Equatable, Hashable, Sendable {`);
      for (const p of props) {
        lines.push(`    public let ${p.swiftName}: ${p.swiftType}`);
      }
      if (props.length > 0) {
        lines.push("");
        lines.push("    public init(");
        props.forEach((p, idx) => {
          const comma = idx < props.length - 1 ? "," : "";
          const defaultVal = p.isOptional ? " = nil" : "";
          lines.push(`        ${p.swiftName}: ${p.swiftType}${defaultVal}${comma}`);
        });
        lines.push("    ) {");
        for (const p of props) {
          lines.push(`        self.${p.swiftName} = ${p.swiftName}`);
        }
        lines.push("    }");

        const needsCodingKeys = props.some((p) => p.kotlinName !== p.serialName);
        if (needsCodingKeys) {
          lines.push("");
          lines.push("    private enum CodingKeys: String, CodingKey {");
          for (const p of props) {
            if (p.kotlinName !== p.serialName) {
              lines.push(`        case ${p.swiftName} = "${p.serialName}"`);
            } else {
              lines.push(`        case ${p.swiftName}`);
            }
          }
          lines.push("    }");
        }
      } else {
        lines.push("    public init() {}");
      }
      lines.push("}");
      blocks.push(lines.join("\n"));
    }
  }

  const header = `// Auto-generated from client/src/commonMain/gen/me/him188/ani/client/models.
// Regenerate via: node AnimekoSwift/Scripts/generate_ani_api_swift.mjs

import Foundation

`;
  fs.mkdirSync(outputDir, { recursive: true });
  fs.writeFileSync(path.join(outputDir, "AniModels.swift"), header + blocks.join("\n\n") + "\n", "utf8");
  return { count: blocks.length, enumNames };
}

function splitTopLevelParams(paramList) {
  const result = [];
  let depth = 0;
  let current = "";
  for (const ch of paramList) {
    if (ch === "<" || ch === "(") depth++;
    else if (ch === ">" || ch === ")") depth--;
    else if (ch === "," && depth === 0) {
      if (current.trim()) result.push(current.trim());
      current = "";
      continue;
    }
    current += ch;
  }
  if (current.trim()) result.push(current.trim());
  return result;
}

function extractMethodsFromApiSource(rawSrc) {
  const src = rawSrc.replace(/\r\n/g, "\n");
  const methods = [];
  const sigStartRegex = /open suspend fun\s+([A-Za-z0-9_]+)\(/g;
  let match;
  while ((match = sigStartRegex.exec(src)) !== null) {
    const name = match[1];
    const paramsStart = sigStartRegex.lastIndex;
    // Balanced parens for parameter list
    let depth = 1;
    let cursor = paramsStart;
    while (cursor < src.length && depth > 0) {
      if (src[cursor] === "(") depth++;
      else if (src[cursor] === ")") depth--;
      cursor++;
    }
    const rawParams = src.slice(paramsStart, cursor - 1).trim();

    // Find ": HttpResponse<"
    const afterParams = src.slice(cursor);
    const respPrefix = afterParams.match(/^\s*:\s*HttpResponse</);
    if (!respPrefix) continue;
    const retStart = cursor + respPrefix[0].length;
    let angleDepth = 1;
    let retCursor = retStart;
    while (retCursor < src.length && angleDepth > 0) {
      if (src[retCursor] === "<") angleDepth++;
      else if (src[retCursor] === ">") angleDepth--;
      retCursor++;
    }
    const rawReturn = src.slice(retStart, retCursor - 1).trim();

    // Find opening '{' and balanced closing '}'
    const bodyOpen = src.indexOf("{", retCursor);
    if (bodyOpen === -1) continue;
    let braceDepth = 1;
    let bodyCursor = bodyOpen + 1;
    while (bodyCursor < src.length && braceDepth > 0) {
      if (src[bodyCursor] === "{") braceDepth++;
      else if (src[bodyCursor] === "}") braceDepth--;
      bodyCursor++;
    }
    const body = src.slice(bodyOpen + 1, bodyCursor - 1);
    methods.push({ name, rawParams, rawReturn, body });
  }
  return methods;
}

function generateAPIs(enumNames) {
  const files = fs.readdirSync(apisDir).filter((f) => f.endsWith(".kt")).sort();
  const apiBlocks = [];
  const serviceNames = [];
  let totalEndpoints = 0;
  let totalExpected = 0;

  for (const file of files) {
    const kotlinClassName = file.replace(/\.kt$/, "");
    const swiftStructName = kotlinClassName.replace(/AniApi$/, "AniAPI");
    serviceNames.push({
      propName: swiftStructName[0].toLowerCase() + swiftStructName.slice(1).replace(/AniAPI$/, ""),
      typeName: swiftStructName,
    });

    const src = fs.readFileSync(path.join(apisDir, file), "utf8");
    const parsedMethods = extractMethodsFromApiSource(src);
    totalExpected += (src.match(/open suspend fun /g) || []).length;

    const methods = [];
    for (const m of parsedMethods) {
      const fnName = escapeSwiftIdent(m.name);
      const rawParams = m.rawParams;
      const rawReturn = m.rawReturn;
      const body = m.body;

      // Parse parameters
      const params = [];
      if (rawParams.length > 0) {
        for (const piece of splitTopLevelParams(rawParams)) {
          const pm = piece.match(/^(`?[A-Za-z0-9_]+`?)\s*:\s*([^=]+?)(?:\s*=\s*(.+))?$/);
          if (!pm) continue;
          const rawName = pm[1].replace(/`/g, "");
          const swiftName = escapeSwiftIdent(rawName);
          const swiftType = mapKotlinType(pm[2]);
          const hasDefaultNil = Boolean(pm[3]) && swiftType.endsWith("?");
          params.push({ rawName, swiftName, swiftType, hasDefaultNil });
        }
      }

      // HTTP method & path template
      const reqMatch = body.match(/RequestMethod\.([A-Z]+),\s*\n\s*"([^"]+)"([\s\S]*?),\s*\n\s*query =/);
      if (!reqMatch) continue;
      const httpMethod = reqMatch[1].toLowerCase();
      let pathTemplate = reqMatch[2];
      const replaceChain = reqMatch[3] || "";

      // Extract path replacements: .replace("{" + "id" + "}", "$id")
      const pathParams = new Map();
      for (const rm of replaceChain.matchAll(/\.replace\("\{" \+ "([^"]+)" \+ "\}",\s*"\$([A-Za-z0-9_]+)"\)/g)) {
        pathParams.set(rm[1], rm[2]);
      }

      // Replace {param} in pathTemplate with Swift interpolation
      let swiftPath = pathTemplate.replace(/\{([^}]+)\}/g, (_, placeholder) => {
        const varName = pathParams.get(placeholder) || placeholder;
        const p = params.find((x) => x.rawName === varName);
        if (p && enumNames.has(p.swiftType.replace(/\?$/, ""))) {
          return `\\(${p.swiftName}.rawValue)`;
        }
        return `\\(${escapeSwiftIdent(varName)})`;
      });

      // Query parameters: localVariableQuery["key"] = listOf(...) or toMultiValue(...)
      const queryBindings = [];
      for (const qm of body.matchAll(/(\w+)\?.apply\s*\{\s*localVariableQuery\["([^"]+)"\]\s*=\s*(?:listOf\("\$this"\)|toMultiValue\(this,\s*"[^"]+"\))/g)) {
        queryBindings.push({ varName: qm[1], queryName: qm[2], optional: true });
      }
      for (const qm of body.matchAll(/localVariableQuery\["([^"]+)"\]\s*=\s*listOf\("\$(\w+)"\)/g)) {
        if (!queryBindings.some((q) => q.queryName === qm[1])) {
          queryBindings.push({ varName: qm[2], queryName: qm[1], optional: false });
        }
      }
      for (const qm of body.matchAll(/localVariableQuery\["([^"]+)"\]\s*=\s*toMultiValue\((\w+),\s*"[^"]+"\)/g)) {
        if (!queryBindings.some((q) => q.queryName === qm[1])) {
          queryBindings.push({ varName: qm[2], queryName: qm[1], optional: false });
        }
      }

      // Body variable
      const bodyMatch = body.match(/val localVariableBody =\s*([A-Za-z0-9_.]+)/);
      let bodyParam = null;
      if (bodyMatch && bodyMatch[1] !== "io.ktor.client.utils.EmptyContent") {
        bodyParam = params.find((p) => p.rawName === bodyMatch[1]) || null;
      }

      // Auth requirement
      const requiresAuth = /requiresAuthentication\s*=\s*true/.test(body);

      // Return type
      const swiftReturn = mapKotlinType(rawReturn);
      const returnsVoidOrAny = swiftReturn === "AnyCodable" || swiftReturn === "Void";

      const sigParams = params
        .map((p) => `${p.swiftName}: ${p.swiftType}${p.hasDefaultNil ? " = nil" : ""}`)
        .join(", ");

      const methodLines = [];
      if (returnsVoidOrAny) {
        methodLines.push(`    public func ${fnName}(${sigParams}) async throws -> AniHTTPResponse {`);
      } else {
        methodLines.push(`    public func ${fnName}(${sigParams}) async throws -> ${swiftReturn} {`);
      }

      // Query items construction
      if (queryBindings.length > 0) {
        methodLines.push("        var queryItems: [URLQueryItem] = []");
        for (const qb of queryBindings) {
          const p = params.find((x) => x.rawName === qb.varName);
          if (!p) continue;
          const baseType = p.swiftType.replace(/\?$/, "");
          const isArray = baseType.startsWith("[");
          const elemType = isArray ? baseType.slice(1, -1) : baseType;
          const isEnum = enumNames.has(elemType);
          const formatVal = (expr) => (isEnum ? `${expr}.rawValue` : `String(describing: ${expr})`);

          if (p.swiftType.endsWith("?")) {
            methodLines.push(`        if let value = ${p.swiftName} {`);
            if (isArray) {
              methodLines.push(`            for item in value {`);
              methodLines.push(`                queryItems.append(URLQueryItem(name: "${qb.queryName}", value: ${formatVal("item")}))`);
              methodLines.push(`            }`);
            } else {
              methodLines.push(`            queryItems.append(URLQueryItem(name: "${qb.queryName}", value: ${formatVal("value")}))`);
            }
            methodLines.push("        }");
          } else if (isArray) {
            methodLines.push(`        for item in ${p.swiftName} {`);
            methodLines.push(`            queryItems.append(URLQueryItem(name: "${qb.queryName}", value: ${formatVal("item")}))`);
            methodLines.push("        }");
          } else {
            methodLines.push(`        queryItems.append(URLQueryItem(name: "${qb.queryName}", value: ${formatVal(p.swiftName)}))`);
          }
        }
      }

      // Headers & body
      const headersInit = bodyParam
        ? (bodyParam.swiftType === "Data" || bodyParam.swiftType === "Data?"
            ? `["Content-Type": "application/octet-stream"]`
            : `["Content-Type": "application/json", "Accept": "application/json"]`)
        : `["Accept": "application/json"]`;

      let bodyExpr = "nil";
      if (bodyParam) {
        if (bodyParam.swiftType === "Data" || bodyParam.swiftType === "Data?") {
          bodyExpr = bodyParam.swiftName;
        } else if (bodyParam.swiftType.endsWith("?")) {
          methodLines.push(`        let encodedBody = try ${bodyParam.swiftName}.map { try JSONEncoder.aniDefault.encode($0) }`);
          bodyExpr = "encodedBody";
        } else {
          methodLines.push(`        let encodedBody = try JSONEncoder.aniDefault.encode(${bodyParam.swiftName})`);
          bodyExpr = "encodedBody";
        }
      }

      methodLines.push("        let request = AniHTTPRequest(");
      methodLines.push(`            method: .${httpMethod},`);
      methodLines.push(`            pathOrURL: "${swiftPath}",`);
      if (queryBindings.length > 0) {
        methodLines.push("            queryItems: queryItems,");
      }
      methodLines.push(`            headers: ${headersInit},`);
      if (bodyExpr !== "nil") {
        methodLines.push(`            body: ${bodyExpr},`);
      }
      methodLines.push(`            requiresAuth: ${requiresAuth ? "true" : "false"}`);
      methodLines.push("        )");

      if (returnsVoidOrAny) {
        methodLines.push("        let response = try await client.send(request)");
        methodLines.push("        guard response.isSuccess else {");
        methodLines.push("            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? \"\"");
        methodLines.push("            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)");
        methodLines.push("        }");
        methodLines.push("        return response");
      } else {
        methodLines.push(`        return try await client.sendJSON(request)`);
      }
      methodLines.push("    }");

      methods.push(methodLines.join("\n"));
      totalEndpoints++;
    }

    const structBlock = [
      `public struct ${swiftStructName}: Sendable {`,
      `    public let client: AniHTTPClient`,
      ``,
      `    public init(client: AniHTTPClient) {`,
      `        self.client = client`,
      `    }`,
      ``,
      methods.join("\n\n"),
      `}`,
    ].join("\n");

    apiBlocks.push(structBlock);
  }

  // Aggregate services container
  const aggregateLines = [
    "/// Aggregate container exposing all generated Animeko backend API clients.",
    "public struct AniAPIServices: Sendable {",
    ...serviceNames.map((s) => `    public let ${s.propName}: ${s.typeName}`),
    "",
    "    public init(client: AniHTTPClient) {",
    ...serviceNames.map((s) => `        self.${s.propName} = ${s.typeName}(client: client)`),
    "    }",
    "}",
  ];

  const header = `// Auto-generated from client/src/commonMain/gen/me/him188/ani/client/apis.
// Regenerate via: node AnimekoSwift/Scripts/generate_ani_api_swift.mjs

import AniCore
import Foundation

`;
  fs.writeFileSync(
    path.join(outputDir, "AniAPIs.swift"),
    header + apiBlocks.join("\n\n") + "\n\n" + aggregateLines.join("\n") + "\n",
    "utf8"
  );
  if (totalEndpoints !== totalExpected) {
    throw new Error(`Endpoint count mismatch: generated ${totalEndpoints} != expected ${totalExpected}`);
  }
  return { apiCount: apiBlocks.length, endpointCount: totalEndpoints };
}

const modelResult = generateModels();
const apiResult = generateAPIs(modelResult.enumNames);

// Sanity check generated Swift for any leaked Kotlin syntax, recursive structs, empty enums, or unreplaced paths
const modelsSwift = fs.readFileSync(path.join(outputDir, "AniModels.swift"), "utf8");
const apisSwift = fs.readFileSync(path.join(outputDir, "AniAPIs.swift"), "utf8");
for (const [fileName, generated] of [["AniModels.swift", modelsSwift], ["AniAPIs.swift", apisSwift]]) {
  for (const forbidden of ["kotlin.", "List<", "Map<", "Set<", "JsonElement", "OutgoingContent", "OctetByteArray", "HttpResponse<", "-> Unit"]) {
    if (generated.includes(forbidden)) {
      throw new Error(`Leaked Kotlin token "${forbidden}" found in ${fileName}`);
    }
  }
}
for (const m of modelsSwift.matchAll(/public struct (\w+):[^{]*\{([\s\S]*?)^\}/gm)) {
  const name = m[1];
  for (const p of m[2].matchAll(/public let \S+:\s*([^\n]+)/g)) {
    const t = p[1].trim();
    if (t === name || t === `${name}?`) {
      throw new Error(`Direct recursive struct property: ${name} -> ${t}`);
    }
  }
}
for (const m of modelsSwift.matchAll(/public enum (\w+):[^{]*\{([\s\S]*?)^\}/gm)) {
  const cases = [...m[2].matchAll(/case (\S+) = "([^"]+)"/g)];
  if (cases.length === 0) throw new Error(`Empty generated enum: ${m[1]}`);
}
for (const m of apisSwift.matchAll(/pathOrURL: "([^"]+)"/g)) {
  if (/\{[^}]+\}/.test(m[1])) throw new Error(`Unreplaced path parameter in ${m[1]}`);
}

console.log(`Generated AniModels.swift (${modelResult.count} types, ${modelResult.enumNames.size} enums)`);
console.log(`Generated AniAPIs.swift (${apiResult.apiCount} services, ${apiResult.endpointCount} endpoints)`);
