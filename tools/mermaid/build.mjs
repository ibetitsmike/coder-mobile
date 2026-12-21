// Builds DiagramKit's mermaid resources: the page (render.html), one script
// with mermaid, DOMPurify and entry.mjs (mermaid.js), and the NOTICE with the
// license of every package the script contains. Run through build.sh, which
// installs the pinned lockfile first.
//
// Usage: node build.mjs <output directory>
import { build } from 'esbuild'
import fs from 'node:fs'
import path from 'node:path'

const out = path.resolve(process.argv[2] ?? '')
if (!process.argv[2]) throw new Error('usage: node build.mjs <output directory>')
const here = path.dirname(new URL(import.meta.url).pathname)
fs.rmSync(out, { recursive: true, force: true })
fs.mkdirSync(out, { recursive: true })

const result = await build({
  entryPoints: [path.join(here, 'entry.mjs')],
  bundle: true,
  format: 'iife',
  minify: true,
  legalComments: 'external',
  target: 'safari18',
  metafile: true,
  outfile: path.join(out, 'mermaid.js'),
  logLevel: 'warning',
})
fs.copyFileSync(path.join(here, 'render.html'), path.join(out, 'render.html'))
// The license comments inside the bundled sources (cytoscape embeds code
// under its own notices), appended to the NOTICE below.
const legalFile = path.join(out, 'mermaid.js.LEGAL.txt')
const legal = fs.existsSync(legalFile) ? fs.readFileSync(legalFile, 'utf8').trim() : ''
fs.rmSync(legalFile, { force: true })

// The packages the bundle contains, from the files esbuild read.
const packages = new Map()
for (const input of Object.keys(result.metafile.inputs)) {
  const match = input.match(/^(.*node_modules\/((?:@[^/]+\/)?[^/]+))\//)
  if (!match) continue
  const pkg = JSON.parse(fs.readFileSync(path.join(here, match[1], 'package.json'), 'utf8'))
  packages.set(`${pkg.name}@${pkg.version}`, { dir: path.join(here, match[1]), pkg })
}

const permissive = /^(MIT|ISC|BSD-2-Clause|BSD-3-Clause|Apache-2\.0|Unlicense|0BSD|\(MPL-2\.0 OR Apache-2\.0\))$/
const licenseText = ({ dir, pkg }) => {
  const file = fs.readdirSync(dir).find((name) => /^licen[cs]e(\.(md|txt))?$/i.test(name))
  if (file) return fs.readFileSync(path.join(dir, file), 'utf8').trim()
  // fastdom and strictdom ship their MIT text only in the README.
  const readme = fs.readFileSync(path.join(dir, 'README.md'), 'utf8')
  const section = readme.match(/^## License\n([\s\S]*?)(?=^## |(?![\s\S]))/m)?.[1].trim()
  if (!section) throw new Error(`${pkg.name} has no license text`)
  return section
}

const separator = '='.repeat(105)
const blocks = [...packages.keys()].sort().map((id) => {
  const entry = packages.get(id)
  const text = licenseText(entry)
  // khroma's package.json names no license; its license file is MIT.
  const license = entry.pkg.license ?? (/^The MIT License/.test(text) ? 'MIT' : '')
  if (!permissive.test(license)) throw new Error(`${id} has license "${license}"; it needs a decision`)
  return [`Package: ${id} (${license})`, '-'.repeat(105), text].join('\n')
})
const notice = [
  'THIRD-PARTY SOFTWARE NOTICES AND INFORMATION',
  '',
  'DiagramKit bundles mermaid and DOMPurify (mermaid.js, built from the packages',
  'below). Their copyright notices and licenses follow. DOMPurify is used under',
  'the Apache License 2.0.',
  ...blocks.flatMap((block) => [separator, block]),
  ...(legal ? [separator, 'License comments in the bundled sources', '-'.repeat(105), legal] : []),
  '',
].join('\n')
fs.writeFileSync(path.join(out, 'NOTICE'), notice)
console.log(`${packages.size} packages, ${(fs.statSync(path.join(out, 'mermaid.js')).size / 1e6).toFixed(2)} MB`)
