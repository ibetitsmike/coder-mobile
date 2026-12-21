// Writes ConversationFeature's smooth streaming goldens from the web engine at
// the handoff pin (site/src/pages/AgentsPage/components/ChatConversation/
// SmoothText.ts), run as is with Node's type stripping:
//
// - SmoothTextGoldens/schedule.json: a seeded bursty schedule of updates,
//   animation frames, direct ticks, disposes, resumes and resets, with the
//   engine's visible length, caught up flag, pending frame and notify count
//   after every step. SmoothTextGoldenTests replays it against the port.
// - SmoothTextGoldens/graphemes.json: sliceAtGraphemeBoundary's prefix
//   length, under Intl.Segmenter, for every cut of a corpus of strings.
//
// Usage: ./goldens.sh.
import { execFileSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'

const pin = '5f61a045ab6c50b93603b520fea62f2911ac232a'
const sourcePath = 'site/src/pages/AgentsPage/components/ChatConversation/SmoothText.ts'
const repo = process.env.CODER_REPO
if (!repo) throw new Error('set CODER_REPO to a coder/coder checkout that has the pin')
const here = path.dirname(new URL(import.meta.url).pathname)
const out = path.resolve(here, '../../Packages/CoderFeatures/Tests/ConversationFeatureTests/SmoothTextGoldens')

// The hook's React import is the only line the engine does not need.
const source = execFileSync('git', ['-C', repo, 'show', `${pin}:${sourcePath}`], { encoding: 'utf8' })
  .split('\n')
  .filter((line) => !/^import .* from "react";$/.test(line))
  .join('\n')
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'smoothtext-'))
fs.writeFileSync(path.join(dir, 'SmoothText.ts'), source)

// requestAnimationFrame holds one callback; the schedule fires it.
let pendingFrame = null
let nextFrameID = 0
globalThis.requestAnimationFrame = (callback) => {
  nextFrameID += 1
  pendingFrame = { id: nextFrameID, callback }
  return nextFrameID
}
globalThis.cancelAnimationFrame = (id) => {
  if (pendingFrame?.id === id) pendingFrame = null
}

const { SmoothTextEngine, sliceAtGraphemeBoundary } = await import(path.join(dir, 'SmoothText.ts'))
fs.rmSync(dir, { recursive: true })

// mulberry32
function random(seed) {
  let a = seed >>> 0
  return () => {
    a = (a + 0x6d2b79f5) >>> 0
    let t = a
    t = Math.imul(t ^ (t >>> 15), t | 1)
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61)
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296
  }
}
const rand = random(72)
const pick = (items) => items[Math.floor(rand() * items.length)]
const between = (min, max) => min + Math.floor(rand() * (max - min + 1))

// Frame gaps in milliseconds, all exact in binary so both sides parse the
// same doubles: 60, 120, 144, 30 and 240 Hz, a stall past the 100 ms clamp,
// and a zero gap.
const frameGaps = [16.6875, 16.6875, 16.6875, 8.34375, 6.9375, 33.375, 4.171875, 250, 0]
const tickGaps = [-5, 0, 16.6875, 250]

const streams = []
let frames = 0
for (let s = 0; s < 8; s++) {
  pendingFrame = null
  const engine = new SmoothTextEngine()
  let notifications = 0
  const listen = () => engine.subscribe(() => { notifications += 1 })
  listen()
  let time = 1000 + s * 100000
  let length = s % 2 === 0 ? 0 : between(1, 600)
  let disposed = false
  const steps = []
  const record = (step) => {
    steps.push([...step, engine.visibleLength, engine.isCaughtUp ? 1 : 0, pendingFrame ? 1 : 0, notifications])
  }
  const update = (isStreaming, bypass) => {
    engine.update('x'.repeat(length), isStreaming, bypass)
    record(['u', length, isStreaming ? 1 : 0, bypass ? 1 : 0])
  }
  const frame = (gap) => {
    time += gap
    if (pendingFrame) {
      const { callback } = pendingFrame
      pendingFrame = null
      callback(time)
      frames += 1
    }
    record(['f', time])
  }
  update(true, false)
  for (let i = 0; i < 420; i++) {
    const r = rand()
    if (r < 0.6) {
      frame(pick(frameGaps))
    } else if (r < 0.85) {
      const size = rand()
      length += size < 0.5 ? between(1, 8) : size < 0.85 ? between(10, 60) : between(100, 400)
      update(true, rand() < 0.03)
    } else if (r < 0.88) {
      length = Math.floor(length * rand())
      update(true, false)
    } else if (r < 0.91) {
      const gap = pick(tickGaps)
      engine.tick(gap)
      record(['t', gap])
    } else if (r < 0.95) {
      if (disposed) {
        listen()
        engine.resume()
        disposed = false
        record(['r'])
      } else {
        engine.dispose()
        disposed = true
        record(['d'])
      }
    } else if (r < 0.96) {
      engine.reset()
      record(['x'])
    } else {
      // A quiet stretch: the frames that drain the backlog.
      for (let k = between(5, 40); k > 0; k--) frame(16.6875)
    }
  }
  update(false, false)
  frame(16.6875)
  streams.push({ seed: s, steps })
}
if (frames < 2000) throw new Error(`only ${frames} frames fired`)

const corpus = [
  'Hello, world',
  'Wave 👋🏽 and the family 👨‍👩‍👧‍👦 arrive',
  'Flags 🇺🇸🇩🇪🇯🇵 in a row',
  'Combining e\u0301 and a\u0308\u0323 marks',
  'Line one\r\nline two\r\n',
  'Hangul \u1100\u1161\u11A8 jamo and 한국어',
  'Keycap 1\uFE0F\u20E3 and #\uFE0F\u20E3',
  'Devanagari \u0915\u094D\u0937\u093F and \u0928\u092E\u0938\u094D\u0924\u0947',
  'Tag flag \u{1F3F4}\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F} end',
  '```swift\nlet 🐶 = "dog"\n```\n',
  'Coder 🧑🏻‍💻 at work, thumbs 👍🏿',
]
const graphemes = corpus.map((text) => ({
  text,
  prefixLengths: Array.from({ length: text.length + 2 }, (_, cut) => sliceAtGraphemeBoundary(text, cut).length),
}))

fs.mkdirSync(out, { recursive: true })
fs.writeFileSync(path.join(out, 'schedule.json'), JSON.stringify({ pin, frames, streams }) + '\n')
fs.writeFileSync(path.join(out, 'graphemes.json'), JSON.stringify({ pin, node: process.version, icu: process.versions.icu, unicode: process.versions.unicode, strings: graphemes }) + '\n')
console.log(`${streams.reduce((n, s) => n + s.steps.length, 0)} steps, ${frames} frames, ${graphemes.length} grapheme strings`)
