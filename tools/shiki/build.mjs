// Builds HighlightKit's shiki resources: the highlighter bundle (core.mjs),
// one JSON file per grammar registration, the language manifest, and the
// NOTICE. Run through build.sh, which installs the pinned lockfile first.
//
// Usage: node build.mjs <output directory>
import { build } from 'esbuild'
import { bundledLanguages, bundledLanguagesInfo } from 'shiki'
import { grammars, injections } from 'tm-grammars'
import fs from 'node:fs'
import path from 'node:path'

// Grammars that render as plain text. DECISIONS.md "D56 grammar licenses"
// records why: GPL (ada ahk2 gnuplot nginx org racket) or no license found at
// the pinned upstream source (dax dream-maker glsl tcl).
const EXCLUDED = ['ada', 'ahk2', 'dax', 'dream-maker', 'glsl', 'gnuplot', 'nginx', 'org', 'racket', 'tcl']

const out = path.resolve(process.argv[2] ?? '')
if (!process.argv[2]) throw new Error('usage: node build.mjs <output directory>')
const here = path.dirname(new URL(import.meta.url).pathname)
const excluded = new Set(EXCLUDED)

// Every registration shiki knows, keyed by name, with the shipped set's
// embedded languages only (shiki throws on a missing embedded language).
const registrations = new Map()
const bundleOrder = new Map()
for (const info of bundledLanguagesInfo) {
  const regs = (await info.import()).default
  for (const reg of regs) {
    if (!registrations.has(reg.name)) registrations.set(reg.name, reg)
  }
  bundleOrder.set(info.id, [...new Set(regs.map((reg) => reg.name))])
}
for (const name of excluded) {
  if (!registrations.has(name)) throw new Error(`excluded grammar ${name} is not a shiki registration`)
}
const shipped = new Map()
for (const [name, reg] of registrations) {
  if (excluded.has(name)) continue
  const copy = { ...reg }
  for (const key of ['embeddedLangs', 'embeddedLangsLazy']) {
    if (!copy[key]) continue
    copy[key] = copy[key].filter((dep) => !excluded.has(dep))
    if (copy[key].length === 0) delete copy[key]
  }
  shipped.set(name, copy)
}

// Load order of a language: its embedded languages depth first, then itself,
// the order shiki's own language modules list them in.
function loadOrder(name, seen = new Set(), order = []) {
  if (seen.has(name)) return order
  seen.add(name)
  for (const dep of shipped.get(name).embeddedLangs ?? []) loadOrder(dep, seen, order)
  order.push(name)
  return order
}

const languages = {}
const aliases = {}
for (const info of bundledLanguagesInfo) {
  if (excluded.has(info.id)) continue
  const order = loadOrder(info.id)
  const upstream = bundleOrder.get(info.id)
  if (!upstream.some((name) => excluded.has(name)) && order.join() !== upstream.join()) {
    throw new Error(`${info.id}: load order ${order} differs from shiki's ${upstream}`)
  }
  languages[info.id] = order
  for (const alias of [info.id, ...(info.aliases ?? [])]) aliases[alias] = info.id
}
for (const key of Object.keys(bundledLanguages)) {
  const id = aliases[key]
  if (!id && !excluded.has(key) && !bundledLanguagesInfo.some((info) => excluded.has(info.id) && info.aliases?.includes(key))) {
    throw new Error(`shiki language key ${key} has no shipped grammar`)
  }
}

// License texts: tm-grammars' NOTICE block, or a vendored text in licenses/
// for grammars whose license tm-grammars does not record.
const tmRoot = path.join(here, 'node_modules/tm-grammars')
const separator = '='.repeat(105)
const noticeBlocks = new Map()
for (const block of fs.readFileSync(path.join(tmRoot, 'NOTICE'), 'utf8').split(separator).slice(1)) {
  const files = block.match(/^\s*Files:\s+(.*)$/m)[1].split(', ').map((file) => file.replace(/\.json$/, ''))
  for (const file of files) noticeBlocks.set(file, block.trim())
}
const meta = new Map([...grammars, ...injections].map((grammar) => [grammar.name, grammar]))
const licenseTexts = new Map()
for (const name of shipped.keys()) {
  const license = meta.get(name)?.license ?? ''
  if (/GPL|GNU/.test(license)) throw new Error(`${name} is ${license}; add it to EXCLUDED`)
  const vendored = path.join(here, 'licenses', `${name}.txt`)
  const text = fs.existsSync(vendored) ? fs.readFileSync(vendored, 'utf8').trim() : noticeBlocks.get(name)
  if (!text || (!license && !fs.existsSync(vendored))) {
    throw new Error(`${name} has no license text; vendor one in licenses/ or add it to EXCLUDED`)
  }
  licenseTexts.set(text, [...(licenseTexts.get(text) ?? []), name])
}

const bundle = await build({
  entryPoints: [path.join(here, 'core.mjs')],
  bundle: true,
  format: 'iife',
  minify: true,
  legalComments: 'none',
  metafile: true,
  write: false,
})
const packages = [...new Set(Object.keys(bundle.metafile.inputs).map((input) => input.match(/node_modules\/((?:@[^/]+\/)?[^/]+)\//)?.[1]).filter(Boolean))].sort()

fs.rmSync(out, { recursive: true, force: true })
fs.mkdirSync(path.join(out, 'grammars'), { recursive: true })
fs.writeFileSync(path.join(out, 'shiki.js'), bundle.outputFiles[0].contents)
for (const [name, reg] of [...shipped].sort(([a], [b]) => a.localeCompare(b))) {
  fs.writeFileSync(path.join(out, 'grammars', `${name}.json`), JSON.stringify(reg))
}
const sortedObject = (object) => Object.fromEntries(Object.entries(object).sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0)))
fs.writeFileSync(path.join(out, 'languages.json'), `${JSON.stringify({ aliases: sortedObject(aliases), languages: sortedObject(languages) }, null, 1)}\n`)

const notice = [
  'THIRD-PARTY SOFTWARE NOTICES AND INFORMATION',
  '',
  'HighlightKit bundles shiki (shiki.js, built from the packages below) and the',
  'TextMate grammars in grammars/, converted by tm-grammars. Their copyright',
  'notices and licenses follow.',
]
for (const name of packages) {
  const dir = path.join(here, 'node_modules', name)
  const file = fs.readdirSync(dir).find((entry) => /^licen[cs]e/i.test(entry))
  if (!file) throw new Error(`${name} has no LICENSE file`)
  const version = JSON.parse(fs.readFileSync(path.join(dir, 'package.json'), 'utf8')).version
  notice.push(separator, `Package: ${name}@${version}`, '-'.repeat(105), fs.readFileSync(path.join(dir, file), 'utf8').trim())
}
for (const [text] of [...licenseTexts].sort(([, a], [, b]) => a[0].localeCompare(b[0]))) {
  notice.push(separator, text)
}
fs.writeFileSync(path.join(out, 'NOTICE'), `${notice.join('\n')}\n`)

console.log(`${shipped.size} grammars, ${Object.keys(languages).length} languages, ${Object.keys(aliases).length} names, ${packages.length} packages`)
