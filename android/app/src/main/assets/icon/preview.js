window.addEventListener('message', async event => {
  const port = event.ports[0]
  try {
    const { source, filter } = JSON.parse(event.data)
    // The SVG stays an inert image. Never insert its markup into the page.
    const image = new Image()
    image.src = source
    await image.decode()
    const { naturalWidth: width, naturalHeight: height } = image
    const canvas = document.createElement('canvas')
    canvas.width = canvas.height = 128
    const scale = canvas.width / Math.max(width, height)
    const ctx = canvas.getContext('2d')
    if (filter) ctx.filter = filter
    ctx.drawImage(image, (128 - width * scale) / 2, (128 - height * scale) / 2, width * scale, height * scale)
    port.postMessage(canvas.toDataURL().split(',')[1])
  } catch {
    port.postMessage('')
  }
}, { once: true })
