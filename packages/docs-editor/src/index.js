import { formatSelection } from './selection.js'
import { Editor } from '@tiptap/core'
import StarterKit from '@tiptap/starter-kit'
import { Color, FontFamily, FontSize, TextStyle } from '@tiptap/extension-text-style'
import Highlight from '@tiptap/extension-highlight'
import TextAlign from '@tiptap/extension-text-align'
import { TableKit } from '@tiptap/extension-table'
import TaskList from '@tiptap/extension-task-list'
import TaskItem from '@tiptap/extension-task-item'
import Placeholder from '@tiptap/extension-placeholder'
import Typography from '@tiptap/extension-typography'
import Subscript from '@tiptap/extension-subscript'
import Superscript from '@tiptap/extension-superscript'
import Image from '@tiptap/extension-image'
import { documentHTML, sanitize, safeLink } from './content.js'
import { controls } from './controls.js'
import css from './editor.css'

const post = message => window.webkit?.messageHandlers?.docs?.postMessage(message)
const raster = /^image\/(png|jpeg|gif|webp)$/

function start() {
  const policy = document.createElement('meta')
  policy.httpEquiv = 'Content-Security-Policy'
  policy.content = "default-src 'none'; img-src data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'"
  const style = document.createElement('style')
  style.textContent = css
  document.head.append(policy, style)

  const bar = document.createElement('nav')
  bar.setAttribute('role', 'toolbar')
  bar.setAttribute('aria-label', 'Formatting')
  const main = document.createElement('main')
  const popup = document.createElement('aside')
  popup.hidden = true
  document.body.replaceChildren(bar, main, popup)
  for (const event of ['click', 'auxclick', 'dragstart']) {
    document.addEventListener(event, e => {
      if (e.target.closest('a')) e.preventDefault()
    }, true)
  }
  document.addEventListener('dragover', e => e.preventDefault())
  document.addEventListener('drop', e => e.preventDefault())

  let editor, dispose
  window.formatSelection = command => formatSelection(editor, command)
  window.loadDocument = data => {
    const content = documentHTML(data)
    dispose?.()
    editor?.destroy()
    main.replaceChildren()
    window.scrollTo(0, 0)
    const pending = new Set()
    let latest = null
    // Leave untouched Markdown alone. Only return content after a real edit.
    window.flushDocument = async () => {
      while (pending.size) await Promise.all(pending)
      return latest
    }
    const instance = new Editor({
      element: main,
      content,
      extensions: [
        StarterKit.configure({
          trailingNode: false,
          link: { openOnClick: false, defaultProtocol: 'https', isAllowedUri: safeLink, HTMLAttributes: { target: null } },
        }),
        TextStyle, Color, FontFamily, FontSize, Typography, Subscript, Superscript,
        Highlight.configure({ multicolor: true }),
        TextAlign.configure({ types: ['heading', 'paragraph'] }),
        TableKit.configure({ table: { resizable: true, lastColumnResizable: false } }),
        TaskList, TaskItem.configure({ nested: true }),
        Placeholder.configure({
          placeholder: ({ node, editor }) => {
            if (node.type.name !== 'paragraph') return ''
            if (data.placeholder && editor.isEmpty) return data.placeholder
            return "Start typing, or press ‘/’ for commands"
          },
        }),
        // Disable the image Markdown input rule, which otherwise accepts remote URLs.
        Image.extend({ addInputRules: () => [] }).configure({ allowBase64: true }),
      ],
      editorProps: {
        attributes: { role: 'textbox', 'aria-label': 'Document body', 'aria-multiline': 'true', spellcheck: 'true' },
        scrollMargin: { top: 60, bottom: 32, left: 10, right: 10 },
        scrollThreshold: { top: 48, bottom: 20, left: 0, right: 0 },
        transformPastedHTML: sanitize,
        handleDOMEvents: {
          paste(_, event) {
            if (!insertFiles(event.clipboardData?.files)) return false
            event.preventDefault()
            return true
          },
          drop(view, event) {
            if (!event.dataTransfer?.files.length) return false
            const point = view.posAtCoords({ left: event.clientX, top: event.clientY })
            insertFiles(event.dataTransfer.files, point?.pos)
            event.preventDefault()
            return true
          },
        },
      },
      onUpdate({ editor }) {
        latest = { body: editor.getText(), html: editor.getHTML() }
        post({ type: 'change', ...latest })
      },
    })
    editor = instance
    function insertFiles(files, position) {
      const images = Array.from(files || []).filter(file => raster.test(file.type))
      if (!images.length) return false
      const reads = images.map(file => new Promise(resolve => {
        const reader = new FileReader()
        reader.onloadend = () => resolve(reader.result && {
          type: 'image', attrs: { src: reader.result, alt: file.name },
        })
        reader.readAsDataURL(file)
      }))
      const insertion = Promise.all(reads).then(results => {
        const nodes = results.filter(Boolean)
        if (instance.isDestroyed || !nodes.length) return
        const chain = instance.chain().focus()
        if (position != null) chain.setTextSelection(position)
        chain.insertContent(nodes).run()
      }).finally(() => pending.delete(insertion))
      pending.add(insertion)
      return true
    }
    dispose = controls(editor, bar, popup, () => {
      const picker = document.createElement('input')
      picker.type = 'file'
      picker.accept = 'image/png,image/jpeg,image/gif,image/webp'
      picker.multiple = true
      picker.onchange = () => insertFiles(picker.files)
      picker.click()
    })
  }
  window.loadDocument({ body: '' })
  post({ type: 'ready' })
}

if (document.body) start()
else document.addEventListener('DOMContentLoaded', start, { once: true })
