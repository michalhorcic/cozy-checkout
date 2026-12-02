export const ConversationFocus = {
  mounted() {
    this.focusUnread()
  },
  updated() {
    this.focusUnread()
  },
  focusUnread() {
    const token = this.el.dataset.focusToken
    if (!token || token === this.lastFocusToken) return
    this.lastFocusToken = token
    const message = document.getElementById(this.el.dataset.focusMessage)
    if (message && this.el.contains(message)) {
      message.scrollIntoView({block: "center"})
      message.focus({preventScroll: true})
    }
  }
}
