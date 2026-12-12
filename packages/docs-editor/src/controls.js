import { fonts, safeLink } from './content.js'
import {
  createElement, Undo2, Redo2, ChevronDown, ChevronRight, Check, Ellipsis, Type,
  Heading1, Heading2, Heading3, Heading4, Heading5, Heading6, Pilcrow, Quote,
  List, ListOrdered, ListTodo, SquareCode, Minus, Table2, Plus, Link2, Unlink,
  Bold, Italic, Underline, Strikethrough, Code, Subscript, Superscript,
  AlignLeft, AlignCenter, AlignRight, AlignJustify, RemoveFormatting, Baseline,
  IndentIncrease, IndentDecrease, ArrowUp, ArrowDown, ArrowLeft, ArrowRight,
  Rows3, Columns3, Trash2, TableCellsMerge, TableCellsSplit, PanelTop, PanelLeft,
  Highlighter, ImagePlus,
} from 'lucide'

function node(tag, className, text) {
  const el = document.createElement(tag)
  if (className) el.className = className
  if (text) el.textContent = text
  return el
}

function icon(shape) {
  const svg = createElement(shape)
  svg.setAttribute('aria-hidden', 'true')
  return svg
}

// A right-edge icon (submenu chevron or check). Only these are pushed right,
// so rows without a shortcut keep their leading icon on the left.
function trailing(shape) {
  const svg = icon(shape)
  svg.classList.add('trailing')
  return svg
}

function button(name, shape, run, shortcut = '') {
  const el = node('button')
  el.type = 'button'
  el.title = shortcut ? name + '  ' + shortcut : name
  el.setAttribute('aria-label', name)
  if (shape) el.append(icon(shape))
  el.onmousedown = event => event.preventDefault()
  el.onclick = run
  return el
}

export function controls(editor, bar, popup, chooseImage) {
  const active = (type, attrs) => () => editor.isActive(type, attrs)
  const action = (name, shape, command, isActive, shortcut) => ({ name, shape, command, isActive, shortcut })
  const toggle = (name, shape, type, method, key) =>
    action(name, shape, chain => chain[method](), active(type), key)
  const lists = [
    toggle('Bulleted list', List, 'bulletList', 'toggleBulletList', '⇧⌘8'),
    toggle('Numbered list', ListOrdered, 'orderedList', 'toggleOrderedList', '⇧⌘7'),
    toggle('To-do list', ListTodo, 'taskList', 'toggleTaskList', '⇧⌘9'),
  ]
  const blocks = [
    action('Text', Pilcrow, c => c.clearNodes().setParagraph(), active('paragraph'), '⌥⌘0'),
    ...[Heading1, Heading2, Heading3, Heading4, Heading5, Heading6].map((shape, i) => {
      const level = i + 1
      return action('Heading ' + level, shape, c => c.setHeading({ level }), active('heading', { level }), '⌥⌘' + level)
    }),
    ...lists,
    toggle('Quote', Quote, 'blockquote', 'toggleBlockquote', '⇧⌘B'),
    toggle('Code block', SquareCode, 'codeBlock', 'toggleCodeBlock', '⌥⌘C'),
  ]
  const currentBlock = () => blocks.slice(1).find(item => item.isActive()) || blocks[0]
  const inserts = [
    action('Table', Table2, c => c.insertTable({ rows: 3, cols: 3, withHeaderRow: true })),
    action('Divider', Minus, c => c.setHorizontalRule()),
    { name: 'Image from file', shape: ImagePlus, run: chooseImage },
  ]
  const tableCommands = [
    ['Row above', ArrowUp, 'addRowBefore'], ['Row below', ArrowDown, 'addRowAfter'],
    ['Column left', ArrowLeft, 'addColumnBefore'], ['Column right', ArrowRight, 'addColumnAfter'],
    ['Toggle header row', PanelTop, 'toggleHeaderRow'], ['Toggle header column', PanelLeft, 'toggleHeaderColumn'],
    ['Merge cells', TableCellsMerge, 'mergeCells'], ['Split cell', TableCellsSplit, 'splitCell'],
    ['Delete row', Rows3, 'deleteRow'], ['Delete column', Columns3, 'deleteColumn'],
    ['Delete table', Trash2, 'deleteTable'],
  ].map(([name, shape, method]) => ({
    ...action(name, shape, c => c[method]()), disabled: () => !editor.can()[method](),
  }))
  const alignments = [AlignLeft, AlignCenter, AlignRight, AlignJustify].map((shape, i) => {
    const textAlign = ['left', 'center', 'right', 'justify'][i]
    return action(i === 3 ? 'Justify' : 'Align ' + textAlign, shape, c => c.setTextAlign(textAlign),
      () => editor.isActive({ textAlign }) || (!i && !editor.getAttributes('paragraph').textAlign && !editor.getAttributes('heading').textAlign))
  })
  const sizes = [null, 10, 12, 14, 15, 16, 18, 20, 24, 28, 32, 36, 48, 64].map(size =>
    action(size ? String(size) : 'Default', null, c => size ? c.setFontSize(size + 'px') : c.unsetFontSize(),
      () => (parseFloat(editor.getAttributes('textStyle').fontSize) || null) === size))
  const indent = (name, shape, method) => ({
    ...action(name, shape, c => c[method](editor.isActive('taskItem') ? 'taskItem' : 'listItem')),
    disabled: () => !editor.can()[method](editor.isActive('taskItem') ? 'taskItem' : 'listItem'),
  })
  const link = { name: 'Link', shape: Link2, shortcut: '⌘K', isActive: active('link'), open: linkForm }
  const style = { name: 'Block style', items: () => blocks, label: () => currentBlock().name }
  const size = { name: 'Font size', items: () => sizes, label: () => {
    const level = editor.getAttributes('heading').level
    return parseFloat(editor.getAttributes('textStyle').fontSize) || [16, 30, 24, 20, 18, 16, 14][level || 0]
  } }
  const family = { name: 'Font family', shape: Type, items: () =>
    ['', ...fonts].map(font => action(font || 'System default', null,
      c => font ? c.setFontFamily(font) : c.unsetFontFamily(),
      () => (editor.getAttributes('textStyle').fontFamily || '') === font)) }
  const colors = { name: 'Text color and highlight', shape: Baseline, open: colorMenu }
  const insert = { name: 'Insert', shape: Plus, items: () => [...inserts, ...blocks] }
  const table = { name: 'Table', shape: Table2, items: () => editor.isActive('table') ? tableCommands : [inserts[0]], isActive: active('table') }
  const groups = [
    [style], [size],
    [toggle('Bold', Bold, 'bold', 'toggleBold', '⌘B'), toggle('Italic', Italic, 'italic', 'toggleItalic', '⌘I'),
      toggle('Underline', Underline, 'underline', 'toggleUnderline', '⌘U')],
    [toggle('Strikethrough', Strikethrough, 'strike', 'toggleStrike', '⇧⌘S'),
      toggle('Inline code', Code, 'code', 'toggleCode', '⌘E'), link, colors],
    lists,
    [{ name: 'Alignment', shape: AlignLeft, items: () => alignments }, table, insert],
    [family, indent('Outdent', IndentDecrease, 'liftListItem'), indent('Indent', IndentIncrease, 'sinkListItem')],
    [toggle('Subscript', Subscript, 'subscript', 'toggleSubscript'),
      toggle('Superscript', Superscript, 'superscript', 'toggleSuperscript'),
      action('Clear formatting', RemoveFormatting, c => c.unsetAllMarks().clearNodes(), null, '⌘\\')],
    [{ ...action('Undo', Undo2, c => c.undo(), null, '⌘Z'), disabled: () => !editor.can().undo() },
      { ...action('Redo', Redo2, c => c.redo(), null, '⇧⌘Z'), disabled: () => !editor.can().redo() }],
  ]
  let anchor, slash, cursor = -1
  const events = new AbortController()
  const options = { signal: events.signal }

  function close() {
    anchor?.removeAttribute('aria-expanded')
    anchor = slash = null
    popup.hidden = true
    popup.replaceChildren()
    cursor = -1
  }

  function execute(item, source) {
    const target = anchor || source
    const range = slash
    close()
    if (item.items) return menu(item.items(), target)
    if (item.open) return item.open(target)
    const chain = editor.chain().focus()
    if (range) chain.deleteRange(range)
    if (item.command) item.command(chain).run()
    else {
      chain.run()
      item.run()
    }
  }

  function position() {
    if (popup.hidden) return
    const rect = slash ? editor.view.coordsAtPos(slash.from) : anchor.getBoundingClientRect()
    const pad = 6
    const top = Math.max(bar.offsetHeight, rect.top)
    const above = top - bar.offsetHeight - pad * 2
    const below = innerHeight - rect.bottom - pad * 2
    const flip = below < Math.min(popup.scrollHeight, bar.offsetHeight * 8) && above > below
    popup.style.maxHeight = 'min(22rem, ' + Math.max(64, flip ? above : below) + 'px)'
    popup.style.left = Math.max(pad, Math.min(rect.left, innerWidth - popup.offsetWidth - pad)) + 'px'
    popup.style.top = (flip ? top - popup.offsetHeight - pad : rect.bottom + pad) + 'px'
  }

  function show(target, kind) {
    anchor = target
    anchor?.setAttribute('aria-expanded', 'true')
    popup.className = kind
    popup.hidden = false
    popup.scrollTop = 0
    position()
  }

  function rows() {
    return [...popup.querySelectorAll('button:enabled')]
  }

  function select(index) {
    const items = rows()
    cursor = (index + items.length) % items.length
    items.forEach((el, i) => el.classList.toggle('chosen', i === cursor))
    items[cursor]?.scrollIntoView({ block: 'nearest' })
  }

  function menu(items, target, range) {
    slash = range
    if (range) popup.append(node('small', '', 'Insert block'))
    for (const item of items) {
      const el = button(item.name, item.shape, () => execute(item, el), item.shortcut)
      el.append(document.createTextNode(item.name))
      el.disabled = !!item.disabled?.()
      if (item.items || item.open) el.append(trailing(ChevronRight))
      else if (item.isActive?.()) {
        el.setAttribute('aria-pressed', 'true')
        el.append(trailing(Check))
      }
      else if (item.shortcut) el.append(node('kbd', '', item.shortcut))
      el.onpointermove = () => {
        if (!el.disabled && !el.classList.contains('chosen')) select(rows().indexOf(el))
      }
      popup.append(el)
    }
    show(target, 'commands')
    if (range) select(0)
    else popup.querySelector('button[aria-pressed=true]')?.scrollIntoView({ block: 'nearest' })
  }

  function linkForm(target = bar) {
    const form = node('form')
    const input = node('input')
    input.placeholder = 'Paste or type a URL'
    input.setAttribute('aria-label', 'Link address')
    input.value = editor.getAttributes('link').href || ''
    input.required = true
    input.oninput = () => input.setCustomValidity('')
    const apply = node('button', 'apply', 'Apply')
    form.append(input, apply)
    if (editor.isActive('link')) {
      form.append(button('Remove link', Unlink, () => {
        close()
        editor.chain().focus().extendMarkRange('link').unsetLink().run()
      }))
    }
    form.onsubmit = event => {
      event.preventDefault()
      const value = input.value.trim()
      const href = /^[a-z][\w+.-]*:/i.test(value) ? value : 'https://' + value
      if (!safeLink(href)) {
        input.setCustomValidity('Enter a web, email or phone link.')
        return input.reportValidity()
      }
      close()
      const chain = editor.chain().focus()
      if (editor.state.selection.empty && !editor.isActive('link')) {
        chain.insertContent({ type: 'text', text: value, marks: [{ type: 'link', attrs: { href } }] }).run()
      } else chain.extendMarkRange('link').setLink({ href }).run()
    }
    popup.append(form)
    show(target, 'link')
    input.select()
    input.focus()
  }

  function colorMenu(target) {
    const names = ['Default', 'Gray', 'Red', 'Orange', 'Gold', 'Green', 'Blue', 'Violet', 'Pink']
    for (const background of [false, true]) {
      const name = background ? 'Highlight' : 'Text color'
      const heading = node('small', '', name)
      heading.prepend(icon(background ? Highlighter : Type))
      const palette = node('section', 'palette')
      names.forEach((label, i) => {
        const value = i ? getComputedStyle(bar).getPropertyValue('--ink-' + i).trim() : ''
        const paint = background && value ? value.replace('rgb(', 'rgba(').replace(')', ', 0.26)') : value
        const el = button(name + ' · ' + label, i ? null : RemoveFormatting, () => {
          close()
          const chain = editor.chain().focus()
          if (background) (paint ? chain.setHighlight({ color: paint }) : chain.unsetHighlight()).run()
          else (paint ? chain.setColor(paint) : chain.unsetColor()).run()
        })
        if (i) el.textContent = 'A'
        el.style[background ? 'backgroundColor' : 'color'] = paint
        palette.append(el)
      })
      const custom = node('input')
      custom.type = 'color'
      custom.title = 'Custom ' + name.toLowerCase()
      custom.setAttribute('aria-label', custom.title)
      custom.onchange = () => {
        const chain = editor.chain().focus()
        if (background) chain.setHighlight({ color: custom.value }).run()
        else chain.setColor(custom.value).run()
        close()
      }
      heading.append(custom)
      popup.append(heading, palette)
    }
    show(target, 'colors')
  }

  let overflow = []
  const more = { name: 'More options', shape: Ellipsis, items: () => overflow }
  const buttons = new Map()
  function control(item) {
    const el = button(item.name, item.shape, () => {
      if (anchor === el) close()
      else execute(item, el)
    }, item.shortcut)
    if (item.label) {
      el.className = item === style ? 'block' : 'size'
      el.append(document.createTextNode(''), icon(ChevronDown))
    }
    if (item.open || item.items) el.setAttribute('aria-haspopup', 'true')
    buttons.set(item, el)
    return el
  }

  const sections = groups.map(group => {
    const section = node('section')
    section.append(...group.map(control))
    return section
  })
  const extra = control(more)
  bar.replaceChildren(...sections, extra)
  bar.onkeydown = event => {
    if (!popup.hidden || !['ArrowRight', 'ArrowLeft'].includes(event.key)) return
    event.preventDefault()
    const visible = [...bar.querySelectorAll('button:enabled')].filter(el => el.offsetWidth)
    visible[(visible.indexOf(event.target) + visible.length + (event.key === 'ArrowRight' ? 1 : -1)) % visible.length]?.focus()
  }

  function fit() {
    sections.forEach(section => { section.hidden = false })
    extra.hidden = true
    // Keep the same single row height at every pane width.
    overflow = []
    for (const i of [6, 7, 8, 5, 4, 3, 1, 2, 0]) {
      if (bar.scrollWidth <= bar.clientWidth) break
      extra.hidden = false
      sections[i].hidden = true
      overflow.unshift(...groups[i])
    }
    if (anchor && !anchor.offsetWidth) close()
    position()
  }
  const observer = new ResizeObserver(fit)
  observer.observe(bar)

  function refresh() {
    for (const [item, el] of buttons) {
      if (item.label) el.firstChild.nodeValue = item.label()
      if (item.disabled) el.disabled = item.disabled()
      if (item.isActive) el.setAttribute('aria-pressed', String(item.isActive()))
    }
    buttons.get(colors).style.color = editor.getAttributes('textStyle').color || ''
  }
  refresh()
  fit()
  const commands = [...blocks.slice(0, 4), ...blocks.slice(7), ...inserts, ...blocks.slice(4, 7)]
  editor.on('transaction', ({ transaction }) => {
    refresh()
    if (!transaction.docChanged && !transaction.selectionSet) return
    close()
    const { empty, $from, from } = editor.state.selection
    if (!transaction.docChanged || !empty || !$from.parent.isTextblock || $from.parent.type.spec.code || editor.view.composing) return
    const match = $from.parent.textBetween(0, $from.parentOffset, '\n', '\ufffc').match(/(?:^|\s)\/([\w -]{0,25})$/)
    if (!match) return
    const query = match[1].toLowerCase()
    const filtered = commands.filter(item => {
      const name = item.name.toLowerCase()
      const aliases = { 'to-do list': 'task checkbox todo', 'bulleted list': 'unordered', 'numbered list': 'ordered', divider: 'horizontal rule', text: 'paragraph' }
      return (name + ' ' + (aliases[name] || '')).includes(query) || name.replace('heading ', 'h') === query
    })
    if (filtered.length) menu(filtered, null, { from: from - query.length - 1, to: from })
  })

  document.addEventListener('pointerdown', event => {
    if (!popup.contains(event.target) && !anchor?.contains(event.target)) close()
  }, options)
  window.addEventListener('resize', position, options)
  window.addEventListener('scroll', () => { if (slash) position() }, options)
  document.addEventListener('keydown', event => {
    if (event.isComposing) return
    const mod = event.metaKey || event.ctrlKey
    const key = event.key
    if (!popup.hidden && key === 'Escape') {
      event.preventDefault()
      close()
      editor.commands.focus()
    } else if (event.target.localName === 'input') return
    else if (mod && key.toLowerCase() === 'k') {
      event.preventDefault()
      close()
      linkForm(buttons.get(link).offsetWidth ? buttons.get(link) : extra)
    } else if (mod && key === '\\') {
      event.preventDefault()
      editor.chain().focus().unsetAllMarks().clearNodes().run()
    } else if (!popup.hidden && ['ArrowDown', 'ArrowUp', 'Enter', 'Tab'].includes(key)) {
      event.preventDefault()
      event.stopPropagation()
      if (key === 'Enter') rows()[Math.max(cursor, 0)]?.click()
      else select(cursor < 0 ? 0 : cursor + (key === 'ArrowUp' || event.shiftKey ? -1 : 1))
    }
  }, { ...options, capture: true })

  return () => {
    events.abort()
    observer.disconnect()
    close()
  }
}
