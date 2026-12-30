import './view.js'

const view = document.getElementById('reader')
let eventsBound = false

function callFlutter(name, ...args) {
  window.flutter_inappwebview?.callHandler?.(name, ...args)
}

function reportLocation() {
  const loc = view.lastLocation || {}
  callFlutter('onRelocate', JSON.stringify({
    fraction: Number.isFinite(loc.fraction) ? loc.fraction : (loc.progress ?? 0),
    cfi: loc.cfi ?? null,
    tocTitle: loc.tocItem?.title ?? null,
  }))
}

function bindEvents() {
  if (eventsBound) return
  eventsBound = true
  view.addEventListener('relocate', reportLocation)
  view.addEventListener('load', reportLocation)
  view.addEventListener('error', (e) => {
    callFlutter('onError', String(e?.detail ?? e?.message ?? '书籍加载失败'))
  })
}

let currentStyle = {}
let readingDir = 'ltr'

function bindTapZones() {
  let startX = 0, startY = 0, startTime = 0
  document.addEventListener('pointerdown', (e) => {
    if (e.pointerType === 'mouse' && e.button !== 0) return
    startX = e.clientX
    startY = e.clientY
    startTime = Date.now()
  }, true)
  document.addEventListener('pointerup', (e) => {
    if (e.pointerType === 'mouse' && e.button !== 0) return
    if (Math.abs(e.clientX - startX) > 12 || Math.abs(e.clientY - startY) > 12) return
    if (Date.now() - startTime > 320) return
    const sel = window.getSelection?.()?.toString?.()
    if (sel?.trim()) return
    const ratio = e.clientX / window.innerWidth
    if (ratio <= 0.25) {
      readingDir === 'rtl' ? window.pandaReader.next() : window.pandaReader.prev()
    } else if (ratio >= 0.75) {
      readingDir === 'rtl' ? window.pandaReader.prev() : window.pandaReader.next()
    } else {
      callFlutter('onCenterTap')
    }
  }, true)
}

let tapsBound = false

function styleCss(cfg) {
  const bg = cfg.background || '#f5ead6'
  const text = cfg.text || '#4a3b2c'
  const link = cfg.link || '#8b5a2b'
  const fontSize = cfg.fontSize || 18
  const lineHeight = cfg.lineHeight || 1.75
  const indent = cfg.textIndent ?? 2
  const spacing = cfg.paragraphSpacing ?? 0.45
  const fontFamily = cfg.fontFamily || 'serif'
  return `
    @namespace epub "http://www.idpf.org/2007/ops";
    html, body { background: ${bg}; color: ${text}; }
    p, li, blockquote, dd {
      font-family: ${fontFamily}, serif;
      font-size: ${fontSize}px;
      line-height: ${lineHeight};
      text-align: justify;
      text-indent: ${indent}em;
      margin-block-start: 0;
      margin-block-end: ${spacing}em;
      hanging-punctuation: allow-end last;
      widows: 2;
      orphans: 2;
    }
    [align="left"] { text-align: left; }
    [align="right"] { text-align: right; }
    [align="center"] { text-align: center; }
    a { color: ${link}; }
  `
}

window.pandaReader = {
  setAppearance(cfg) {
    currentStyle = { ...currentStyle, ...cfg }
    document.documentElement.style.background = currentStyle.background || '#f5ead6'
    document.body.style.background = currentStyle.background || '#f5ead6'
    view.style.background = currentStyle.background || '#f5ead6'
    if (view.renderer?.setStyles) {
      view.renderer.setStyles(styleCss(currentStyle))
    }
    if (cfg.flow && view.renderer?.setAttribute) {
      view.renderer.setAttribute('flow', cfg.flow)
    }
    return true
  },

  async open(url, savedJson) {
    try {
      view.close()
      await view.open(url)
      bindEvents()
      if (!tapsBound) {
        tapsBound = true
        bindTapZones()
      }
      readingDir = book?.dir === 'rtl' ? 'rtl' : 'ltr'
      this.setAppearance(currentStyle)

      let saved = null
      try { saved = savedJson ? JSON.parse(savedJson) : null } catch (_) {}
      if (saved?.cfi) {
        try { await view.goTo(saved.cfi) } catch (_) {}
      } else if (Number.isFinite(saved?.fraction) && saved.fraction > 0) {
        try { await view.goToFraction(saved.fraction) } catch (_) {}
      }

      const book = view.book
      const metaText = (v) => {
        if (!v) return ''
        if (typeof v === 'string') return v
        if (Array.isArray(v)) return v.map(metaText).filter(Boolean).join('、')
        return Object.values(v).map(metaText).filter(Boolean).join('、')
      }
      const toc = (book?.toc || []).map(item => ({
        href: item.href ?? null,
        label: metaText(item.label ?? item.title),
      }))
      callFlutter('onReady', JSON.stringify({
        title: metaText(book?.metadata?.title),
        author: metaText(book?.metadata?.author),
        toc,
        dir: book?.dir ?? 'ltr',
        isFixedLayout: Boolean(view.isFixedLayout),
      }))
      reportLocation()
      return true
    } catch (e) {
      callFlutter('onError', String(e?.message ?? e))
      return false
    }
  },

  setReadingDirection(dir) {
    readingDir = dir === 'rtl' ? 'rtl' : 'ltr'
    return readingDir
  },

  next() {
    return view.next().catch(e => callFlutter('onError', String(e?.message ?? e)))
  },

  prev() {
    return view.prev().catch(e => callFlutter('onError', String(e?.message ?? e)))
  },

  goToToc(href) {
    if (!href) return
    return view.goTo(href).catch(e => callFlutter('onError', String(e?.message ?? e)))
  },

  goToFraction(fraction) {
    return view.goToFraction(fraction).catch(e => callFlutter('onError', String(e?.message ?? e)))
  },

  close() {
    view.close()
  },
}

callFlutter('onBridgeReady')
