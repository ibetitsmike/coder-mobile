// Streamdown 2.6.0 uses remend 1.3.1, not the dashboard's top-level version.
import { build } from 'esbuild'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { runInNewContext } from 'node:vm'

const out = path.resolve(process.argv[2] ?? '')
if (!process.argv[2]) throw new Error('usage: node remend.mjs <output directory>')
const here = fileURLToPath(new URL('.', import.meta.url))

const bundle = await build({
  stdin: { contents: 'import remend from "remend"; globalThis.CoderRemend = remend', resolveDir: here },
  bundle: true,
  format: 'iife',
  minify: true,
  legalComments: 'none',
  write: false,
})

const script = bundle.outputFiles[0]
const repair = runInNewContext(`${script.text}\nCoderRemend`)
assert.equal(repair('**hello 🌎'), '**hello 🌎**')
assert.equal(repair('[docs](https://example.org'), '[docs](streamdown:incomplete-link)')
assert.equal(repair('![image](https://example.org'), '')
assert.equal(repair('```js\nlet text = "**value"'), '```js\nlet text = "**value"')

fs.mkdirSync(out, { recursive: true })
fs.writeFileSync(path.join(out, 'remend.js'), script.contents)
fs.copyFileSync(path.join(here, 'node_modules/remend/LICENSE'), path.join(out, 'LICENSE'))
