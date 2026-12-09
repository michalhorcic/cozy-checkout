import {Editor} from "@tiptap/core"
import Document from "@tiptap/extension-document"
import Paragraph from "@tiptap/extension-paragraph"
import Text from "@tiptap/extension-text"
import Bold from "@tiptap/extension-bold"
import Italic from "@tiptap/extension-italic"
import BulletList from "@tiptap/extension-bullet-list"
import ListItem from "@tiptap/extension-list-item"
import Link from "@tiptap/extension-link"
import HardBreak from "@tiptap/extension-hard-break"
import {UndoRedo} from "@tiptap/extensions"

export const MailRichText = {
  mounted() {
    this.input = this.el.querySelector("textarea")
    this.sequence = Number(this.el.dataset.sequence)
    this.recovery = this.el.dataset.recovery
    this.edited = false
    this.revision = this.el.dataset.revision
    this.editor = new Editor({
      element: this.el.querySelector("[data-editor-content]"),
      extensions: [Document, Paragraph, Text, Bold, Italic, BulletList, ListItem, HardBreak, UndoRedo,
        Link.configure({openOnClick: false, autolink: false, protocols: ["http", "https", "mailto"],
          HTMLAttributes: {target: null, rel: null, class: null}})],
      content: this.input.value,
      editorProps: {attributes: {role: "textbox", "aria-multiline": "true", "aria-labelledby": `${this.el.id}-label`}},
      onUpdate: () => {
        this.edited = true
        this.sequence++
        this.sync()
        this.input.dispatchEvent(new Event("input", {bubbles: true}))
        this.updateStatus()
      },
      onTransaction: () => this.updateButtons()
    })
    this.sync()
    this.click = event => {
      const button = event.target.closest("[data-editor-action]")
      if (!button) return
      const action = button.dataset.editorAction
      const chain = this.editor.chain().focus()
      if (action === "bold") chain.toggleBold().run()
      if (action === "italic") chain.toggleItalic().run()
      if (action === "bulletList") chain.toggleBulletList().run()
      if (action === "clear") chain.unsetAllMarks().clearNodes().run()
      if (action === "undo") chain.undo().run()
      if (action === "redo") chain.redo().run()
      if (action === "link") {
        const href = window.prompt("Adresa odkazu (https://, http:// nebo mailto:). Prázdná adresa odstraní odkaz.", this.editor.getAttributes("link").href || "https://")
        if (href === null) return
        if (href === "") chain.extendMarkRange("link").unsetLink().run()
        else if (/^(https?:\/\/|mailto:)[^\s\p{Cc}\p{Cf}]+$/iu.test(href)) chain.extendMarkRange("link").setLink({href}).run()
        else window.alert("Zadejte platnou adresu s https://, http:// nebo mailto:.")
      }
    }
    this.pointer = event => {
      if (event.target.closest("[data-editor-action]")) event.preventDefault()
    }
    this.el.addEventListener("mousedown", this.pointer)
    this.el.addEventListener("click", this.click)
    this.updateButtons()
    if (this.el.dataset.editorAutofocus === "true") {
      this.focusFrame = requestAnimationFrame(() => {
        this.editor.view.dom.focus({preventScroll: true})
        this.editor.view.dom.scrollIntoView({block: "nearest"})
      })
    }
  },
  sync() {
    this.input.value = this.editor.getHTML()
    this.el.querySelector("[data-editor-sequence]").value = String(this.sequence)
  },
  beforeUpdate(toEl) {
    // Read the incoming server tree before LiveView preserves an in-flight
    // form input's local value. That textarea may still hold the old HTML in
    // updated(), even though the replacement revision has already advanced.
    this.serverHTML = toEl.querySelector("textarea").value
  },
  updated() {
    this.input = this.el.querySelector("textarea")
    // A remounted hook starts from the DB, then receives the browser's recovered
    // form. Restore that content only if no newer local edit has happened here.
    if (this.recovery !== this.el.dataset.recovery) {
      this.recovery = this.el.dataset.recovery
      if (!this.edited) {
        this.editor.commands.setContent(this.serverHTML, {emitUpdate: false})
        this.sequence = Number(this.el.dataset.sequence)
      }
    }
    // Only explicit server actions replace content. An ordinary save ACK must
    // never reset the selection or the undo stack. Discard delayed replacements
    // when the user has typed since submitting the action.
    if (this.revision !== this.el.dataset.revision) {
      this.revision = this.el.dataset.revision
      if (this.sequence === Number(this.el.dataset.sequence)) {
        this.editor.commands.setContent(this.serverHTML, {emitUpdate: false})
      }
    }
    this.sync()
    this.updateStatus()
  },
  updateStatus() {
    const form = this.el.closest("form")
    const status = form?.querySelector("[data-draft-saved]")
    if (status) status.hidden = [...form.querySelectorAll('[phx-hook="MailRichText"]')].some(el =>
      el.querySelector("[data-editor-sequence]").value !== el.dataset.sequence)
  },
  updateButtons() {
    if (!this.editor) return
    this.el.querySelectorAll("[data-editor-action]").forEach(button => {
      const action = button.dataset.editorAction
      if (["bold", "italic", "bulletList", "link"].includes(action)) {
        button.setAttribute("aria-pressed", String(this.editor.isActive(action)))
      }
    })
  },
  destroyed() {
    cancelAnimationFrame(this.focusFrame)
    this.el.removeEventListener("mousedown", this.pointer)
    this.el.removeEventListener("click", this.click)
    this.editor.destroy()
  }
}

// Only UI identity is sent at join. LiveView recovers the named HTML inputs
// through its normal version-checked form recovery once this editor is rendered.
export function mailDraftConnectParams() {
  const form = document.querySelector("[data-mail-draft]")
  if (!form) return null
  return {owner: form.dataset.draftOwner, source: form.dataset.draftSource, scope: form.dataset.draftScope}
}
