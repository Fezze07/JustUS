#!/usr/bin/env node
// =============================================================================
// flutter_metrics.js - complexity metrics for the Flutter frontend.
//
// dart_code_metrics is discontinued and requires Dart <3.0.0, so method length,
// nesting depth and large-widget limits are measured here instead.
//
// Usage:
//   node scripts/ci/flutter_metrics.js [--check] [--top=N]
//
// Default prints a report. --check exits 1 when the limits below are exceeded.
// This is a lightweight lexer-based approximation (no full Dart parser): line
// counts and widget-call counts are exact, nesting depth is brace-based.
// =============================================================================

const fs = require('fs');
const path = require('path');

const ROOT = path.resolve(__dirname, '..', '..');
const LIB = path.join(ROOT, 'Flutter', 'lib');

// Metric limits (kept in sync with Flutter/analysis_options.yaml header).
const LIMITS = {
  methodLines: 120,
  widgetLines: 100,
  nestingDepth: 5,
  widgetCalls: 40,
  fileLines: 500,
};

const args = process.argv.slice(2);
const CHECK = args.includes('--check');
const topArg = args.find((a) => a.startsWith('--top='));
const TOP = topArg ? Math.max(1, parseInt(topArg.slice(6), 10)) : 20;

function walk(dir, out = []) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) walk(full, out);
    else if (entry.name.endsWith('.dart')) out.push(full);
  }
  return out;
}

// Replace comments, string contents and interpolation with spaces while keeping
// newlines, so brace/paren matching and line numbers stay accurate.
function maskSource(src) {
  let out = '';
  let i = 0;
  const n = src.length;
  while (i < n) {
    const c = src[i];
    const d = src[i + 1];
    if (c === '/' && d === '/') {
      while (i < n && src[i] !== '\n') { out += ' '; i++; }
    } else if (c === '/' && d === '*') {
      out += '  ';
      i += 2;
      while (i < n && !(src[i] === '*' && src[i + 1] === '/')) {
        out += src[i] === '\n' ? '\n' : ' ';
        i++;
      }
      if (i < n) { out += '  '; i += 2; }
    } else if (c === "'" || c === '"') {
      const quote = c;
      const triple = src[i + 1] === quote && src[i + 2] === quote;
      const delim = triple ? quote.repeat(3) : quote;
      out += ' '.repeat(delim.length);
      i += delim.length;
      while (i < n) {
        if (src[i] === '\\') {
          out += src[i] === '\n' ? '\n ' : '  ';
          i += 2;
          continue;
        }
        if (src.startsWith(delim, i)) {
          out += ' '.repeat(delim.length);
          i += delim.length;
          break;
        }
        out += src[i] === '\n' ? '\n' : ' ';
        i++;
      }
    } else {
      out += c;
      i++;
    }
  }
  return out;
}

function makeLineIndex(text) {
  const starts = [0];
  for (let i = 0; i < text.length; i++) if (text[i] === '\n') starts.push(i + 1);
  return starts;
}

function lineAt(starts, pos) {
  let lo = 0;
  let hi = starts.length - 1;
  while (lo < hi) {
    const mid = (lo + hi + 1) >> 1;
    if (starts[mid] <= pos) lo = mid;
    else hi = mid - 1;
  }
  return lo + 1;
}

function matchBrace(text, openPos, end) {
  let depth = 0;
  for (let i = openPos; i < end; i++) {
    if (text[i] === '{') depth++;
    else if (text[i] === '}') {
      depth--;
      if (depth === 0) return i;
    }
  }
  return end;
}

function parseBlock(text, starts, start, end, className, relFile, methods) {
  let pos = start;
  while (pos < end) {
    while (pos < end && /\s/.test(text[pos])) pos++;
    if (pos >= end) break;
    if (text[pos] === ';') { pos++; continue; }

    const declStart = pos;
    let paren = 0;
    let bodyKind = null;
    let openPos = -1;
    let j = pos;
    while (j < end) {
      const ch = text[j];
      if (ch === '(') paren++;
      else if (ch === ')') paren--;
      else if (paren === 0) {
        if (ch === '{') { bodyKind = 'block'; openPos = j; break; }
        if (ch === '=' && text[j + 1] === '>') { bodyKind = 'arrow'; openPos = j; break; }
        if (ch === ';') { bodyKind = 'semi'; openPos = j; break; }
      }
      j++;
    }
    if (bodyKind === null) break;

    let bodyEnd = openPos;
    if (bodyKind === 'block') bodyEnd = matchBrace(text, openPos, end);
    if (bodyKind === 'arrow') {
      let k = openPos + 2;
      let p = 0;
      let b = 0;
      while (k < end) {
        const ch = text[k];
        if (ch === '(') p++;
        else if (ch === ')') p--;
        else if (ch === '{') b++;
        else if (ch === '}') b--;
        else if (p === 0 && b === 0 && ch === ';') break;
        k++;
      }
      bodyEnd = k;
    }

    const header = text.slice(declStart, openPos);
    const firstParen = header.indexOf('(');
    const isMethod = bodyKind !== 'semi' && firstParen !== -1 &&
      !/^(?:import|export|part|library|typedef)\b/.test(header.trim()) &&
      !header.slice(0, firstParen).includes('=');
    if (isMethod) {
      const beforeParen = header.slice(0, firstParen).replace(/<[^<>]*>/g, ' ');
      const nameMatch = /([A-Za-z_]\w*)\s*$/.exec(beforeParen);
      const name = nameMatch ? nameMatch[1] : '?';
      const skip = new Set(['if', 'for', 'while', 'switch', 'catch', 'return', 'assert', 'super', 'this', name === className ? className : '']);
      if (!skip.has(name)) {
        const bodyText = text.slice(openPos, bodyEnd + 1);
        let depth = 0;
        let maxDepth = 0;
        for (const ch of bodyText) {
          if (ch === '{') { depth++; if (depth > maxDepth) maxDepth = depth; }
          else if (ch === '}') depth--;
        }
        const widgetCalls = (bodyText.match(/\b[A-Z][A-Za-z0-9_]*\s*\(/g) || []).length;
        const isWidget = /\bWidget\??\s+/.test(header) || name === 'build';
        const namePos = header.lastIndexOf(name, firstParen);
        const declLine = lineAt(starts, declStart + Math.max(0, namePos));
        const endLine = lineAt(starts, bodyEnd);
        methods.push({
          file: relFile,
          className,
          name,
          declLine,
          endLine,
          lines: endLine - declLine + 1,
          maxDepth,
          widgetCalls,
          isWidget,
          key: `${relFile}:${declLine} ${className ? `${className}.` : ''}${name}`,
        });
      }
    }
    pos = bodyEnd + 1;
  }
}

function parseFile(file) {
  const raw = fs.readFileSync(file, 'utf8');
  const text = maskSource(raw);
  const starts = makeLineIndex(text);
  const relFile = path.relative(ROOT, file).replace(/\\/g, '/');
  const methods = [];
  const classRe = /^(?:abstract\s+|sealed\s+|base\s+|final\s+|interface\s+|mixin\s+)*(?:class|enum|mixin|extension(?:\s+type)?)\s+([A-Za-z_]\w*)[^{]*\{/gm;
  let cursor = 0;
  let match;
  while ((match = classRe.exec(text))) {
    if (match.index < cursor) continue;
    if (match.index > cursor) parseBlock(text, starts, cursor, match.index, null, relFile, methods);
    const openPos = match.index + match[0].length - 1;
    const closePos = matchBrace(text, openPos, text.length);
    parseBlock(text, starts, openPos + 1, closePos, match[1], relFile, methods);
    cursor = closePos + 1;
    classRe.lastIndex = cursor;
  }
  if (cursor < text.length) parseBlock(text, starts, cursor, text.length, null, relFile, methods);
  return { file: relFile, lines: raw.split(/\r?\n/).length, methods };
}

const files = walk(LIB).filter((f) => {
  const rel = f.replace(/\\/g, '/');
  return !rel.includes('/generated/') && !rel.endsWith('/all_imports.dart');
});

const parsed = files.map(parseFile);
const allMethods = parsed.flatMap((f) => f.methods);

const violations = {
  methodLines: allMethods.filter((m) => m.lines > LIMITS.methodLines),
  widgetMethods: allMethods.filter((m) => m.isWidget && m.lines > LIMITS.widgetLines),
  nesting: allMethods.filter((m) => m.maxDepth > LIMITS.nestingDepth),
  widgetCalls: allMethods.filter((m) => m.widgetCalls > LIMITS.widgetCalls),
  files: parsed.filter((f) => f.lines > LIMITS.fileLines),
};

const fmt = (m) => `${String(m.lines).padStart(4)}L nest ${String(m.maxDepth).padStart(2)} calls ${String(m.widgetCalls).padStart(3)}  ${m.key}`;

console.log(`Scanned ${parsed.length} Dart files, ${allMethods.length} methods.\n`);
console.log(`=== LONGEST METHODS (limit ${LIMITS.methodLines}) ===`);
for (const m of [...allMethods].sort((a, b) => b.lines - a.lines).slice(0, TOP)) console.log(fmt(m));

console.log(`\n=== LARGEST WIDGET/BUILD METHODS (limit ${LIMITS.widgetLines}) ===`);
for (const m of allMethods.filter((x) => x.isWidget).sort((a, b) => b.lines - a.lines).slice(0, TOP)) console.log(fmt(m));

console.log(`\n=== DEEPEST NESTING (limit ${LIMITS.nestingDepth}) ===`);
for (const m of [...allMethods].sort((a, b) => b.maxDepth - a.maxDepth || b.lines - a.lines).slice(0, TOP)) console.log(fmt(m));

console.log(`\n=== LARGEST BUILDERS / WIDGET TREES (limit ${LIMITS.widgetCalls} capitalised calls, approx.) ===`);
for (const m of [...allMethods].sort((a, b) => b.widgetCalls - a.widgetCalls).slice(0, TOP)) console.log(fmt(m));

console.log(`\n=== LARGEST FILES (limit ${LIMITS.fileLines}) ===`);
for (const f of [...parsed].sort((a, b) => b.lines - a.lines).slice(0, TOP)) {
  console.log(`${String(f.lines).padStart(4)}L  ${f.methods.length} methods  ${f.file}`);
}

console.log('\n=== VIOLATIONS ===');
for (const [label, items] of Object.entries(violations)) {
  console.log(`${label}: ${items.length}`);
}

const failed = CHECK && Object.values(violations).some((items) => items.length > 0);
if (CHECK) {
  console.log(failed ? '\nFAILED: metric limits exceeded.' : '\nOK: all metric limits passed.');
}
process.exit(failed ? 1 : 0);
