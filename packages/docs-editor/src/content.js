import DOMPurify from 'dompurify'
import { marked } from 'marked'

export const fonts = ['Arial', 'Avenir', 'Georgia', 'Helvetica', 'Menlo', 'Palatino', 'Times New Roman', 'Verdana']

export function safeLink(value) {
  if (!/^(https?:\/\/|mailto:|tel:)/i.test(value)) return false
  try {
    return Boolean(new URL(value))
  } catch {
    return false
  }
}

const inlineImage = /^data:image\/(?:png|jpeg|gif|webp);base64,[a-z0-9+/]+=*$/i
const color = /^(?:#[a-f0-9]{3,8}|[a-z]+|rgba?\([\d.,% /]+\))$/i
const attributes = [
  'style', 'href', 'alt', 'title', 'src', 'start', 'colspan', 'rowspan', 'colwidth',
  'data-type', 'data-checked', 'data-color', 'type', 'checked', 'align', 'class',
]

function cleanElement(el) {
  const tag = el.localName
  if (tag === 'img' && !inlineImage.test(el.getAttribute('src'))) {
    el.replaceWith(el.getAttribute('alt') || '')
    return
  }
  if (tag !== 'img') el.removeAttribute('src')
  if (tag !== 'a' || !safeLink(el.getAttribute('href'))) el.removeAttribute('href')
  if (tag !== 'code' || !/^language-[\w+#.-]+$/.test(el.className)) el.removeAttribute('class')
  for (const attr of ['colspan', 'rowspan', 'colwidth']) {
    if (!/^[1-9]\d{0,2}$/.test(el.getAttribute(attr))) el.removeAttribute(attr)
  }
  const highlight = el.getAttribute('data-color')
  if (tag !== 'mark' || !highlight || !color.test(highlight)) el.removeAttribute('data-color')

  // Rebuild the supported declarations from parsed values. Never forward arbitrary CSS.
  const { color: ink, backgroundColor, fontFamily, fontSize, textAlign, fontWeight, fontStyle, textDecorationLine } = el.style
  const align = textAlign || el.getAttribute('align')
  el.removeAttribute('align')
  el.removeAttribute('style')
  const family = fontFamily.split(',')[0].trim().replace(/["']/g, '')
  if (fonts.includes(family)) el.style.fontFamily = family
  if (color.test(ink)) el.style.color = ink
  if (tag === 'mark' && color.test(backgroundColor)) el.style.backgroundColor = backgroundColor
  if (/^\d+(?:\.\d+)?px$/.test(fontSize) && parseFloat(fontSize) >= 8 && parseFloat(fontSize) <= 96) el.style.fontSize = fontSize
  if (/^(left|right|center|justify)$/.test(align)) el.style.textAlign = align
  if (/^(bold|[6-9]00)$/.test(fontWeight)) el.style.fontWeight = 'bold'
  if (fontStyle === 'italic') el.style.fontStyle = fontStyle
  if (/^(underline|line-through)$/.test(textDecorationLine)) el.style.textDecoration = textDecorationLine
}

export function sanitize(html) {
  // Template contents stay inert even before the sanitizer removes resource URLs.
  const template = document.createElement('template')
  template.innerHTML = html
  const root = template.content.ownerDocument.createElement('section')
  root.append(template.content)
  DOMPurify.sanitize(root, {
    IN_PLACE: true,
    ALLOWED_TAGS: ('section p br div h1 h2 h3 h4 h5 h6 blockquote pre code hr strong b i em u s strike del sub sup mark span a img ul ol li input table thead tbody tfoot tr th td').split(' '),
    ALLOWED_ATTR: attributes,
    ALLOW_DATA_ATTR: false,
    ALLOW_ARIA_ATTR: false,
  })
  root.querySelectorAll('*').forEach(cleanElement)
  for (const input of root.querySelectorAll('input')) {
    const item = input.closest('li')
    if (input.type === 'checkbox' && item?.parentElement.localName === 'ul') {
      item.parentElement.dataset.type = 'taskList'
      item.dataset.type = 'taskItem'
      item.dataset.checked = String(input.checked)
    }
    input.remove()
  }
  return root.innerHTML
}

export function documentHTML({ body = '', html }) {
  return sanitize(html ?? marked.parse(body, { async: false, gfm: true }))
}
