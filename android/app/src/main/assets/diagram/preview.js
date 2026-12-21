// Draw the sanitized SVG as an inert image. Neither markup nor links reach the Android view.
async function preview({ source, dark }) {
  const diagram = await coderRenderMermaid(source, dark)
  if (diagram.error != null) return { error: diagram.error }
  const { width, height, title, description, type } = diagram
  const svg = document.querySelector('#stage > svg')
  if (!svg || !(width > 0 && height > 0)) return {}

  const scale = Math.min(2, 2048 / Math.max(width, height), Math.sqrt(1500000 / (width * height)))
  const canvas = document.createElement('canvas')
  canvas.width = Math.ceil(width * scale)
  canvas.height = Math.ceil(height * scale)
  svg.setAttribute('width', canvas.width)
  svg.setAttribute('height', canvas.height)
  const xml = new XMLSerializer().serializeToString(svg)
  const url = URL.createObjectURL(new Blob([xml], { type: 'image/svg+xml' }))
  try {
    const image = new Image()
    image.src = url
    await image.decode()
    canvas.getContext('2d').drawImage(image, 0, 0)
    return { png: canvas.toDataURL().split(',')[1], title, description, type }
  } finally {
    URL.revokeObjectURL(url)
  }
}

window.addEventListener('message', async event => {
  const port = event.ports[0]
  try {
    port.postMessage(JSON.stringify(await preview(JSON.parse(event.data))))
  } catch {
    port.postMessage('{}')
  }
}, { once: true })
