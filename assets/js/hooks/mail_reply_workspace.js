export const MailReplyWorkspace = {
  mounted() {
    // The reply replaces the scrolled history inside the same reading pane.
    const reader = this.el.closest(".mail-reader-scroll")
    if (reader) reader.scrollTop = 0
    this.frame = requestAnimationFrame(() => {
      // Editable drafts focus their body after Tiptap has mounted. A sent or
      // unavailable draft still needs a visible, keyboard-accessible entry point.
      if (!this.el.querySelector('[data-editor-autofocus="true"]')) {
        this.el.querySelector('[phx-click="close-reply"]')?.focus({preventScroll: true})
      }
    })
  },
  destroyed() {
    cancelAnimationFrame(this.frame)
  }
}
