// DiagramKit's page script: the web's renderDiagram
// (site/src/pages/AgentsPage/components/ChatElements/MermaidDiagram.tsx:24-90
// at the pinned commit) with the measurements needed for snapshots.
// Keep dark as the default for callers that do not specify a theme.
import DOMPurify from 'dompurify'
import mermaid from 'mermaid'

const forbiddenTags = ['a', 'audio', 'embed', 'iframe', 'image', 'img', 'object', 'script', 'use', 'video']

const imageNodePattern = /@\{[^}]*\bimg\s*:/

let nextID = 0

const renderDiagram = async (source, isDark) => {
  if (imageNodePattern.test(source)) {
    throw new Error('Image nodes are not supported in chat diagrams.')
  }
  mermaid.initialize({
    startOnLoad: false,
    securityLevel: 'strict',
    suppressErrorRendering: true,
    theme: isDark ? 'dark' : 'neutral',
    fontFamily: 'inherit',
    htmlLabels: false,
    flowchart: { htmlLabels: false },
    secure: [
      'secure',
      'securityLevel',
      'startOnLoad',
      'maxTextSize',
      'suppressErrorRendering',
      'maxEdges',
      'htmlLabels',
      'flowchart',
      'themeCSS',
      'fontFamily',
      'altFontFamily',
    ],
  })
  nextID += 1
  const { svg } = await mermaid.render(`mermaid-${nextID}`, source)
  return DOMPurify.sanitize(svg, {
    USE_PROFILES: { html: true, svg: true, svgFilters: true },
    FORBID_TAGS: forbiddenTags,
  })
}

// site/src/api/errors.ts:74-91: an object with a string message (and no
// non-string detail) gives its message, a non-empty string gives itself.
const getErrorMessage = (error, defaultMessage) => {
  if (
    typeof error === 'object' &&
    error !== null &&
    typeof error.message === 'string' &&
    (error.detail === undefined || typeof error.detail === 'string')
  ) {
    return error.message
  }
  if (error && typeof error === 'string') return error
  return defaultMessage
}

// Draws the sanitized SVG in the page at its natural size and reports that
// size, so the app can snapshot exactly the diagram.
globalThis.coderRenderMermaid = async (source, isDark = true) => {
  const stage = document.getElementById('stage')
  stage.replaceChildren()
  let svg
  try {
    svg = await renderDiagram(source, isDark)
  } catch (error) {
    return { error: getErrorMessage(error, 'Unknown error') }
  }
  stage.innerHTML = svg
  const element = stage.querySelector('svg')
  if (!element) return { error: 'Unknown error' }
  const viewBox = element.viewBox.baseVal
  const width = viewBox && viewBox.width > 0 ? viewBox.width : element.getBoundingClientRect().width
  const height = viewBox && viewBox.height > 0 ? viewBox.height : element.getBoundingClientRect().height
  element.removeAttribute('style')
  element.setAttribute('width', String(width))
  element.setAttribute('height', String(height))
  return {
    svg,
    width,
    height,
    title: element.querySelector(':scope > title')?.textContent ?? '',
    description: element.querySelector(':scope > desc')?.textContent ?? '',
    type: element.getAttribute('aria-roledescription') ?? '',
  }
}

// The app's font, handed over as base64 because the web content process
// does not see the fonts the app registers, and the page loads nothing else.
globalThis.coderLoadFont = async (family, weight, base64) => {
  const bytes = Uint8Array.from(atob(base64), (character) => character.charCodeAt(0))
  const face = new FontFace(family, bytes.buffer, { weight })
  document.fonts.add(await face.load())
}
