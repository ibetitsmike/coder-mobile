// Writes DiffKit's word emphasis goldens and the file type table, all from
// the libraries the pinned web runs (`diff` 9.0.0 and `@pierre/diffs` 1.5.1):
//
// - WordDiffGoldens/words.json: diffWordsWithSpace change objects and the
//   emphasized ranges for the corpus pairs (WordDiffCorpus/pairs.json) and
//   the 1000 unit boundary.
// - WordDiffGoldens/fuzz.json: the same for seeded random pairs.
// - WordDiffGoldens/patches.json: every line's data-diff-span ranges in the
//   HAST @pierre/diffs renders for the corpus patches
//   (WordDiffCorpus/*.patch) and for generated 1000 and 1001 row patches.
// - WordDiffGoldens/rows.json: the order of the rendered rows, unified and
//   split, with the split view's buffers, for the corpus patches and the
//   row order patches (WordDiffCorpus/rows/*.patch).
// - Sources/DiffKit/PierreFiletypes.swift: the extensions
//   getFiletypeFromFileName maps to a language other than "text".
// - shared/rendering/assets/filetypes.json: the same extensions and their language IDs.
//
// Usage: ./goldens.sh, which installs the pinned lockfile first.
import { diffWordsWithSpace } from 'diff'
import { EXTENSION_TO_FILE_FORMAT, getFiletypeFromFileName, parsePatchFiles } from '@pierre/diffs'
import fs from 'node:fs'
import path from 'node:path'

const here = path.dirname(new URL(import.meta.url).pathname)
const pierreRoot = path.join(here, 'node_modules/@pierre/diffs')
const pierreVersion = JSON.parse(fs.readFileSync(path.join(pierreRoot, 'package.json'), 'utf8')).version
const diffVersion = JSON.parse(fs.readFileSync(path.join(here, 'node_modules/diff/package.json'), 'utf8')).version
// computeLineDiffDecorations is private; its span builder is exported from
// the module the renderer imports it from.
const { pushOrJoinSpan } = await import(path.join(pierreRoot, 'dist/utils/parseDiffDecorations.js'))
const { DiffHunksRenderer } = await import(path.join(pierreRoot, 'dist/renderers/DiffHunksRenderer.js'))
const { shouldUseTokenTransformer } = await import(path.join(pierreRoot, 'dist/utils/shouldUseTokenTransformer.js'))

const ui = path.resolve(here, '../../ios/Packages/CoderUI')
const tests = path.join(ui, 'Tests/DiffKitTests')
const corpus = path.join(tests, 'WordDiffCorpus')
const out = path.join(tests, 'WordDiffGoldens')
const maxLineDiffLength = 1000

// computeLineDiffDecorations (`utils/renderDiffWithHighlighter.js`) for the
// default "word-alt" type, without cleanLastNewline: corpus pairs are lines.
function emphasis(deletion, addition) {
  if (deletion.length > maxLineDiffLength || addition.length > maxLineDiffLength) return null
  const lineDiff = diffWordsWithSpace(deletion, addition)
  const deletionSpans = []
  const additionSpans = []
  const lastItem = lineDiff.at(-1)
  for (const item of lineDiff) {
    const isLastItem = item === lastItem
    if (!item.added && !item.removed) {
      pushOrJoinSpan({ item, arr: deletionSpans, enableJoin: true, isNeutral: true, isLastItem })
      pushOrJoinSpan({ item, arr: additionSpans, enableJoin: true, isNeutral: true, isLastItem })
    } else if (item.removed) {
      pushOrJoinSpan({ item, arr: deletionSpans, enableJoin: true, isLastItem })
    } else {
      pushOrJoinSpan({ item, arr: additionSpans, enableJoin: true, isLastItem })
    }
  }
  const ranges = (spans) => {
    const result = []
    let start = 0
    for (const [kind, value] of spans) {
      if (kind === 1) result.push([start, start + value.length])
      start += value.length
    }
    return result
  }
  return { changes: encodeChanges(lineDiff), deletion: ranges(deletionSpans), addition: ranges(additionSpans) }
}

function encodeChanges(lineDiff) {
  return lineDiff.map((item) => [item.added ? 1 : item.removed ? -1 : 0, item.count, item.value])
}

function goldenPair(old, next) {
  const result = emphasis(old, next)
  return { old, new: next, changes: result?.changes ?? encodeChanges(diffWordsWithSpace(old, next)), emphasis: result && { deletion: result.deletion, addition: result.addition } }
}

// Corpus pairs plus the length cutoff, counted in UTF-16 units.
const pairs = JSON.parse(fs.readFileSync(path.join(corpus, 'pairs.json'), 'utf8'))
pairs.push(['a'.repeat(999) + 'b', 'a'.repeat(999) + 'c'])
pairs.push(['a'.repeat(1000) + 'b', 'a'.repeat(999) + 'c'])
pairs.push(['x '.repeat(499) + '\u{1F600}', 'x '.repeat(499) + 'y'])
pairs.push(['x '.repeat(499) + 'y\u{1F600}', 'x '.repeat(499) + 'y'])

// Seeded random pairs (mulberry32) built from the character classes the
// tokenizer distinguishes; the new side is an edit of the old one.
function mulberry32(seed) {
  return () => {
    seed |= 0
    seed = (seed + 0x6d2b79f5) | 0
    let t = Math.imul(seed ^ (seed >>> 15), 1 | seed)
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296
  }
}
const random = mulberry32(69)
const pick = (list) => list[Math.floor(random() * list.length)]
const pieces = [
  'a', 'b', 'foo', 'bar', 'Baz', 'x1', '_', 'id', '42', 'caf\u00e9', '\u00c0\u00ff', '\u0100\u024f', '\u1e00\u1eff', '\u02c8\u02d7', '\u02de',
  ' ', ' ', '  ', '\t', '\u00a0', '\u3000', '\u2028', '\u000b', '\ufeff', '\u0085', '\u180e', '\u200b',
  '\n', '\r\n', '\r',
  '.', ',', ';', '(', ')', '{', '}', '"', '\u00d7', '\u00f7', '\u02c7', '\u00ad', '-', '=', '+',
  '\u4f60', '\u597d', '\u{1F600}', '\u{1F44D}\u{1F3FD}', 'e\u0301', '\u212b', '\u00c5',
]
function randomLine(maxPieces) {
  let line = ''
  const count = Math.floor(random() * maxPieces)
  for (let i = 0; i < count; i++) line += pick(pieces)
  return line
}
function mutate(line) {
  const tokens = line.match(/[\s\S]{1,3}/gu) ?? []
  const edits = 1 + Math.floor(random() * 4)
  for (let i = 0; i < edits; i++) {
    const at = Math.floor(random() * (tokens.length + 1))
    const op = random()
    if (op < 0.4) tokens.splice(at, 0, pick(pieces))
    else if (op < 0.7) tokens.splice(at, 1)
    else tokens.splice(at, 1, pick(pieces))
  }
  return tokens.join('')
}
const fuzz = []
for (let i = 0; i < 2400; i++) {
  const old = randomLine(i % 10 === 0 ? 120 : 30)
  const next = random() < 0.2 ? randomLine(30) : mutate(old)
  fuzz.push(goldenPair(old, next))
}

// Patches rendered end to end. Each line's text and data-diff-span ranges
// come from the rendered HAST, after shiki splits the tokens at the
// decorations.
const options = { diffStyle: 'unified', overflow: 'wrap', theme: 'github-dark-high-contrast', diffIndicators: 'bars' }
const patchFiles = fs.readdirSync(corpus).filter((file) => file.endsWith('.patch')).sort()
const patches = patchFiles.map((file) => ({ name: file, patch: fs.readFileSync(path.join(corpus, file), 'utf8') }))
function bigPatch(fileName, pairsCount, contextCount) {
  const rows = []
  for (let i = 0; i < contextCount; i++) rows.push(` context line ${i}`)
  for (let i = 0; i < pairsCount; i++) {
    rows.push(`-value ${i} = compute(alpha, ${i})`)
    rows.push(`+value ${i} = compute(beta, ${i})`)
  }
  const count = contextCount + pairsCount
  return `diff --git a/${fileName} b/${fileName}\n--- a/${fileName}\n+++ b/${fileName}\n@@ -1,${count} +1,${count} @@\n${rows.join('\n')}\n`
}
patches.push({ name: 'generated-1001-rows.txt', patch: bigPatch('notes.txt', 500, 1) })
patches.push({ name: 'generated-1000-rows.txt', patch: bigPatch('notes.txt', 499, 2) })
patches.push({ name: 'generated-1001-rows.go', patch: bigPatch('main.go', 500, 1) })

// The web renders a diff in two passes (DiffHunksRenderer.renderDiff): a
// plain pass, which turns word emphasis off for a plain-text file over 1000
// rows, then a highlighted pass for other files. renderDiff with the
// highlighter loaded reaches the same final state in one call. asyncRender,
// which the SSR helpers use, skips the plain-text rule, so it is only used
// here to load the highlighter.
function hunksRendererOptions(options) {
  // getHunksRendererOptions, `ssr/preloadDiffs.js`, which is not exported.
  return { ...options, useTokenTransformer: shouldUseTokenTransformer(options), headerRenderMode: 'default', hunkSeparators: options.hunkSeparators }
}
function textOf(node) {
  if (node.type === 'text') return node.value
  return (node.children ?? []).map(textOf).join('')
}
function renderedLines(hast) {
  const lines = []
  const visit = (node) => {
    const properties = node.properties ?? {}
    if (node.type === 'element' && properties['data-line'] != null && properties['data-line-type'] != null) {
      let text = ''
      const spans = []
      const walk = (child) => {
        if (child.type === 'text') {
          text += child.value
          return
        }
        const isSpan = child.type === 'element' && Object.hasOwn(child.properties ?? {}, 'data-diff-span')
        const start = text.length
        for (const grandchild of child.children ?? []) walk(grandchild)
        if (isSpan) spans.push([start, text.length])
      }
      for (const child of node.children ?? []) walk(child)
      lines.push({ type: properties['data-line-type'], number: Number(properties['data-line']), text: text.replace(/\n$/, ''), spans })
      return
    }
    for (const child of node.children ?? []) visit(child)
  }
  visit(hast)
  return lines
}
const patchGoldens = []
for (const { name, patch } of patches) {
  const files = parsePatchFiles(patch).flatMap((parsed) => parsed.files)
  if (files.length !== 1) throw new Error(`${name}: expected one file`)
  const renderer = new DiffHunksRenderer(hunksRendererOptions(options))
  await renderer.asyncRender(files[0])
  const lines = renderedLines(renderer.renderFullAST(renderer.renderDiff(files[0])))
  if (lines.length === 0) throw new Error(`${name}: no rendered lines`)
  patchGoldens.push({ name, patch, lines })
}

// Row order. A rendered line is its data-line-type and data-line number; a
// split side's run of missing rows is one data-content-buffer of
// data-buffer-size rows. The Git panel's split view scrolls
// (`DiffViewer.tsx`) and tool cards are unified and wrap
// (`tools/utils.ts`); the order does not depend on overflow.
const rowCorpus = path.join(corpus, 'rows')
const rowPatches = [
  ...patches.filter(({ name }) => name.endsWith('.patch')),
  ...fs.readdirSync(rowCorpus).filter((file) => file.endsWith('.patch')).sort()
    .map((file) => ({ name: `rows/${file}`, patch: fs.readFileSync(path.join(rowCorpus, file), 'utf8') })),
]
function renderedRows(hast) {
  const columns = { unified: [], deletions: [], additions: [] }
  const visit = (node, column) => {
    const properties = node.properties ?? {}
    if (node.type === 'element') {
      if (properties['data-deletions'] != null) column = 'deletions'
      if (properties['data-additions'] != null) column = 'additions'
      if (properties['data-content-buffer'] != null) {
        columns[column].push({ buffer: Number(properties['data-buffer-size']) })
        return
      }
      if (properties['data-line'] != null && properties['data-line-type'] != null && properties['data-column-number'] == null) {
        columns[column].push({ type: properties['data-line-type'], number: Number(properties['data-line']) })
        return
      }
    }
    for (const child of node.children ?? []) visit(child, column)
  }
  visit(hast, 'unified')
  return columns
}
const rowGoldens = []
for (const { name, patch } of rowPatches) {
  const render = async (diffStyle, overflow) => {
    const file = parsePatchFiles(patch).flatMap((parsed) => parsed.files)[0]
    const renderer = new DiffHunksRenderer(hunksRendererOptions({ ...options, diffStyle, overflow }))
    await renderer.asyncRender(file)
    return renderedRows(renderer.renderFullAST(renderer.renderDiff(file)))
  }
  const unified = (await render('unified', 'wrap')).unified
  const { deletions, additions } = await render('split', 'scroll')
  if (unified.length === 0 || deletions.length === 0) throw new Error(`${name}: no rendered rows`)
  rowGoldens.push({ name, patch, unified, split: { deletions, additions } })
}

// The file type table. Every entry is checked through the exported lookup.
const nonText = Object.keys(EXTENSION_TO_FILE_FORMAT).filter((key) => EXTENSION_TO_FILE_FORMAT[key] !== 'text').sort()
if (nonText.length !== Object.keys(EXTENSION_TO_FILE_FORMAT).length) throw new Error("an entry maps to \"text\"; PierreFiletypes.swift needs that case")
for (const key of Object.keys(EXTENSION_TO_FILE_FORMAT)) {
  if (getFiletypeFromFileName(key) !== EXTENSION_TO_FILE_FORMAT[key]) throw new Error(`lookup differs for ${key}`)
}
const total = Object.keys(EXTENSION_TO_FILE_FORMAT).length
const swiftLines = []
for (let i = 0; i < nonText.length; i += 6) {
  swiftLines.push('    ' + nonText.slice(i, i + 6).map((key) => JSON.stringify(key)).join(', ') + ',')
}
const swift = `// Generated by tools/worddiff/goldens.mjs from @pierre/diffs ${pierreVersion}
// dist/utils/getFiletypeFromFileName.js: the ${total} keys of
// EXTENSION_TO_FILE_FORMAT, none of which maps to "text".
// Do not edit by hand.

let pierreHighlightedExtensions: Set<String> = [
${swiftLines.join('\n')}
]
`

fs.rmSync(out, { recursive: true, force: true })
fs.mkdirSync(out)
const write = (file, value) => fs.writeFileSync(path.join(out, file), `${JSON.stringify(value)}\n`)
write('words.json', { diff: diffVersion, pierre: pierreVersion, pairs: pairs.map(([old, next]) => goldenPair(old, next)) })
write('fuzz.json', { diff: diffVersion, pierre: pierreVersion, seed: 69, pairs: fuzz })
write('patches.json', { diff: diffVersion, pierre: pierreVersion, options, patches: patchGoldens })
write('rows.json', { pierre: pierreVersion, patches: rowGoldens })
fs.writeFileSync(path.join(ui, 'Sources/DiffKit/PierreFiletypes.swift'), swift)
const renderingAssets = path.resolve(here, '../../shared/rendering/assets')
const types = Object.fromEntries(nonText.map((key) => [key, EXTENSION_TO_FILE_FORMAT[key]]))
fs.writeFileSync(path.join(renderingAssets, 'filetypes.json'), `${JSON.stringify({ pierre: pierreVersion, types })}\n`)
const spanCount = patchGoldens.reduce((sum, patch) => sum + patch.lines.reduce((lineSum, line) => lineSum + line.spans.length, 0), 0)
console.log(`${pairs.length} pairs, ${fuzz.length} fuzz pairs, ${patchGoldens.length} patches with ${spanCount} spans, ${rowGoldens.length} row order patches, ${nonText.length} of ${total} extensions`)
