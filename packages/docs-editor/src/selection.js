import { getHTMLFromFragment, getText } from '@tiptap/core'

// Prepare a local formatting proposal without dispatching an edit. Swift checks
// the draft's identity and persists it using the same undo path as a Waly rewrite.
export function formatSelection(editor, command) {
  const { selection, tr, schema } = editor.state
  const { from, to } = selection
  if (selection.empty) return null
  const { mark, color } = command
  if (!['bold', 'italic', 'underline', 'strike', 'textStyle', 'highlight'].includes(mark)) return null
  if (mark === 'textStyle') {
    if (!/^#[0-9a-f]{6}$/i.test(color)) return null
    editor.state.doc.nodesBetween(from, to, (node, pos) => {
      if (!node.isText) return
      const existing = schema.marks.textStyle.isInSet(node.marks)
      tr.addMark(Math.max(from, pos), Math.min(to, pos + node.nodeSize),
        schema.marks.textStyle.create({ ...existing?.attrs, color }))
    })
  } else {
    tr.addMark(from, to, schema.marks[mark].create())
  }
  return { html: getHTMLFromFragment(tr.doc.content, schema), body: getText(tr.doc) }
}
