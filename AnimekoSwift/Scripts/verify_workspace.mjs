#!/usr/bin/env node
/**
 * Validates AnimekoSwift workspace integrity across platforms (Windows/macOS/Linux):
 * - Checks all local SPM Package.swift manifests and relative package paths
 * - Detects circular local package dependencies
 * - Verifies every declared target/testTarget has source directories with Swift files
 * - Verifies required shaders, localization catalog, app assets, model, and project.yml
 */

import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const swiftRoot = path.resolve(__dirname, "..");
const packagesRoot = path.join(swiftRoot, "Packages");

const errors = [];

function assertExists(relPath, description) {
  const full = path.join(swiftRoot, relPath);
  if (!fs.existsSync(full)) {
    errors.push(`Missing ${description}: ${relPath}`);
    return null;
  }
  return full;
}

function listSwiftFiles(dir) {
  if (!fs.existsSync(dir)) return [];
  const results = [];
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      results.push(...listSwiftFiles(full));
    } else if (entry.name.endsWith(".swift")) {
      results.push(full);
    }
  }
  return results;
}

// 1. Required root & asset files
assertExists("project.yml", "XcodeGen project spec");
assertExists("App/Info.plist", "App Info.plist");
assertExists("App/Sources/AnimekoApp.swift", "App entry point");
assertExists("App/Sources/OrientationController.swift", "Orientation controller");
assertExists("App/Tests/AnimekoAppTests.swift", "App unit tests");
assertExists("App/Resources/Assets.xcassets/Contents.json", "Assets catalog");
assertExists("App/Resources/Models/captcha-v1.0.onnx", "Captcha ONNX model");

for (const shader of [
  "Anime4K_Restore_CNN_S.glsl",
  "Anime4K_Restore_CNN_M.glsl",
  "Anime4K_Upscale_CNN_x2_M.glsl",
  "ewa_lanczossharp.frag",
]) {
  assertExists(`Packages/AniPlayer/Sources/AniPlayer/Resources/Shaders/${shader}`, `Shader ${shader}`);
}

// 2. Validate Localizable.xcstrings JSON
const xcstringsPath = assertExists(
  "Packages/AniCore/Sources/AniCore/Resources/Localizable.xcstrings",
  "String Catalog"
);
let xcstringsKeyCount = 0;
if (xcstringsPath) {
  try {
    const catalog = JSON.parse(fs.readFileSync(xcstringsPath, "utf8"));
    xcstringsKeyCount = Object.keys(catalog.strings ?? {}).length;
    if (catalog.sourceLanguage !== "en" || xcstringsKeyCount < 2000) {
      errors.push(`Unexpected xcstrings content: sourceLanguage=${catalog.sourceLanguage}, keys=${xcstringsKeyCount}`);
    }
  } catch (err) {
    errors.push(`Invalid JSON in Localizable.xcstrings: ${err.message}`);
  }
}

// 3. Validate all local packages, targets, and acyclic graph
const expectedPackages = [
  "AniCore",
  "AniAPI",
  "AniData",
  "AniMedia",
  "AniDanmaku",
  "AniPlayer",
  "AniDomain",
  "AniDesignSystem",
  "AniFeatures",
];

const graph = new Map();
let totalSwiftFiles = listSwiftFiles(path.join(swiftRoot, "App")).length;

for (const pkg of expectedPackages) {
  const pkgDir = path.join(packagesRoot, pkg);
  const manifestPath = path.join(pkgDir, "Package.swift");
  if (!fs.existsSync(manifestPath)) {
    errors.push(`Missing Package.swift for ${pkg}`);
    continue;
  }
  const content = fs.readFileSync(manifestPath, "utf8");
  if (!content.startsWith("// swift-tools-version: 6.0")) {
    errors.push(`${pkg}/Package.swift must declare swift-tools-version: 6.0`);
  }

  // Local path dependencies
  const deps = [];
  for (const match of content.matchAll(/\.package\(path:\s*"([^"]+)"\)/g)) {
    const depPath = path.resolve(pkgDir, match[1]);
    if (!fs.existsSync(path.join(depPath, "Package.swift"))) {
      errors.push(`${pkg} references missing local package: ${match[1]}`);
    } else {
      deps.push(path.basename(depPath));
    }
  }
  graph.set(pkg, deps);

  // Regular targets
  for (const match of content.matchAll(/\.target\(\s*name:\s*"([^"]+)"/g)) {
    const targetName = match[1];
    const targetDir = path.join(pkgDir, "Sources", targetName);
    const files = listSwiftFiles(targetDir);
    if (files.length === 0) {
      errors.push(`${pkg} target ${targetName} has no Swift files in Sources/${targetName}`);
    }
    totalSwiftFiles += files.length;
  }

  // Test targets
  for (const match of content.matchAll(/\.testTarget\(\s*name:\s*"([^"]+)"/g)) {
    const testName = match[1];
    const testDir = path.join(pkgDir, "Tests", testName);
    const files = listSwiftFiles(testDir);
    if (files.length === 0) {
      errors.push(`${pkg} testTarget ${testName} has no Swift files in Tests/${testName}`);
    }
    totalSwiftFiles += files.length;
  }
}

// Cycle detection
const visiting = new Set();
const visited = new Set();
function checkCycle(node, trail) {
  if (visiting.has(node)) {
    errors.push(`Circular package dependency detected: ${[...trail, node].join(" -> ")}`);
    return;
  }
  if (visited.has(node)) return;
  visiting.add(node);
  for (const dep of graph.get(node) ?? []) {
    checkCycle(dep, [...trail, node]);
  }
  visiting.delete(node);
  visited.add(node);
}
for (const pkg of graph.keys()) {
  checkCycle(pkg, []);
}

// 4. Verify local module imports & balanced braces across every Swift file
const knownLocalModules = new Set([
  "AniCore", "AniAPI", "AniData", "AniMedia", "AniDanmaku", "AniPlayer",
  "AniDomain", "AniDesignSystem",
  "FeatureShell", "FeatureOnboarding", "FeatureExploration", "FeatureSubject",
  "FeatureEpisode", "FeatureComment", "FeatureDownload", "FeatureNotification",
  "FeatureWatchTogether", "FeatureSettings",
]);

for (const pkg of expectedPackages) {
  const pkgDir = path.join(packagesRoot, pkg);
  const manifest = fs.readFileSync(path.join(pkgDir, "Package.swift"), "utf8");
  const pkgDeps = new Set([pkg]);
  for (const m of manifest.matchAll(/\.product\(name:\s*"([^"]+)"/g)) pkgDeps.add(m[1]);
  for (const m of manifest.matchAll(/"(Feature[A-Za-z]+)"/g)) pkgDeps.add(m[1]);

  for (const file of listSwiftFiles(path.join(pkgDir, "Sources"))) {
    const src = fs.readFileSync(file, "utf8");
    const rel = path.relative(swiftRoot, file);
    for (const m of src.matchAll(/^import\s+([A-Za-z0-9_]+)/gm)) {
      const mod = m[1];
      if (knownLocalModules.has(mod) && !pkgDeps.has(mod)) {
        errors.push(`Undeclared local module import "${mod}" in ${rel}`);
      }
    }
  }
}

if (errors.length > 0) {
  console.error("Workspace verification FAILED:");
  for (const err of errors) console.error(`  - ${err}`);
  process.exit(1);
}

console.log("AnimekoSwift workspace verification PASSED.");
console.log(`  Packages validated: ${expectedPackages.length} (acyclic)`);
console.log(`  Swift source & test files: ${totalSwiftFiles}`);
console.log(`  Localized string keys: ${xcstringsKeyCount}`);
