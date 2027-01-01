// The highlighter HighlightKit runs in JavaScriptCore: shiki's core with the
// JavaScript regex engine, as @pierre/diffs uses by default
// (`preferredHighlighter = "shiki-js"`), and the two themes of the web's
// Markdown code blocks (`ChatElements/Response.tsx:136-139`).
import { createHighlighterCoreSync } from 'shiki/core'
import { createJavaScriptRegexEngine } from 'shiki/engine/javascript'
import githubDarkHighContrast from '@shikijs/themes/github-dark-high-contrast'
import githubLight from '@shikijs/themes/github-light'

let highlighter

globalThis.CoderShiki = {
  // Android can request ES2024 on V8 versions that accept RegExp modifiers
  // but match some case-insensitive SQL keywords as case-sensitive.
  reset(target = 'auto') {
    highlighter = createHighlighterCoreSync({
      themes: [githubLight, githubDarkHighContrast],
      langs: [],
      engine: createJavaScriptRegexEngine({ target }),
    })
  },
  loadLanguage(json) {
    highlighter.loadLanguageSync(JSON.parse(json))
  },
  tokens(code, lang, theme) {
    // shiki stops a line after 500 ms by default. JavaScriptCore compiles a
    // grammar's regexes on their first use far slower than V8, so a first
    // block would come out cut short. The limit only guards against a
    // runaway pattern, which would stall this queue, not the app.
    // The time for a line grows with the square of its length, so a line of
    // more than 2,000 characters stays plain (shiki skips from the limit on).
    const result = highlighter.codeToTokens(code, { lang, theme, tokenizeTimeLimit: 5000, tokenizeMaxLineLength: 2001 })
    return JSON.stringify({
      lines: result.tokens.map((line) => line.map((token) => [token.content, token.color || null, token.fontStyle ?? 0])),
    })
  },
}
