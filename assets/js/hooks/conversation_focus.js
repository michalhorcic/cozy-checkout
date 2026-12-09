export const ConversationFocus = {
  mounted() {
    this.replyOpen = !!this.el.querySelector(".mail-reply-workspace")
    this.scope = this.el.closest(".mail-workspace") || this.el
    this.rememberReply = event => {
      const trigger = event.target.closest('[phx-click="reply"], [phx-click="reply-thread"]')
      if (!trigger || this.replyOpen) return
      const reader = this.el.closest(".mail-reader-scroll")
      this.replyReturn = {trigger, reader, top: reader ? reader.scrollTop : window.scrollY}
    }
    this.scope.addEventListener("click", this.rememberReply)
    this.focusUnread()
  },
  updated() {
    const replyOpen = !!this.el.querySelector(".mail-reply-workspace")
    if (this.replyOpen && !replyOpen && this.replyReturn) {
      const {trigger, reader, top} = this.replyReturn
      this.returnFrame = requestAnimationFrame(() => {
        if (!this.el.isConnected) return
        if (reader) reader.scrollTop = top
        else window.scrollTo({top})
        if (trigger.isConnected) trigger.focus({preventScroll: true})
      })
      this.replyReturn = null
    }
    this.replyOpen = replyOpen
    this.focusUnread()
  },
  destroyed() {
    this.scope.removeEventListener("click", this.rememberReply)
    cancelAnimationFrame(this.returnFrame)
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
