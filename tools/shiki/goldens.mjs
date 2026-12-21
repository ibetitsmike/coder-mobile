// Writes HighlightKit's golden tokens: each corpus sample tokenized by node
// shiki with its default Oniguruma engine, in both themes. The Swift tests
// compare JavaScriptCore with the JavaScript engine against these, so a
// mismatch is an engine difference.
//
// Usage: node goldens.mjs
import { createHighlighter } from 'shiki'
import fs from 'node:fs'
import path from 'node:path'

const tests = path.resolve(path.dirname(new URL(import.meta.url).pathname), '../../shared/goldens')
const corpus = path.join(tests, 'Corpus')
const out = path.join(tests, 'Goldens')
const themes = ['github-light', 'github-dark-high-contrast']
const samples = fs.readdirSync(corpus).filter((file) => file.endsWith('.txt')).sort()
const langs = samples.map((file) => file.replace(/\.txt$/, ''))
const highlighter = await createHighlighter({ themes, langs })

fs.rmSync(out, { recursive: true, force: true })
fs.mkdirSync(out)
for (const lang of langs) {
  const code = fs.readFileSync(path.join(corpus, `${lang}.txt`), 'utf8').replace(/\n$/, '')
  const golden = {}
  for (const theme of themes) {
    const result = highlighter.codeToTokens(code, { lang, theme })
    golden[theme] = {
      fg: result.fg,
      lines: result.tokens.map((line) => line.map((token) => [token.content, token.color ?? null, token.fontStyle ?? 0])),
    }
  }
  fs.writeFileSync(path.join(out, `${lang}.json`), `${JSON.stringify(golden)}\n`)
}
console.log(`${langs.length} goldens`)
