export const MailWorkspace = {
  mounted() {
    this.selected = this.el.dataset.selected || ""
  },
  updated() {
    const selected = this.el.dataset.selected || ""
    if (selected === this.selected) return
    const previous = this.selected
    this.selected = selected
    requestAnimationFrame(() => {
      if (selected) {
        this.el.querySelector("[data-reader-heading]")?.focus({preventScroll: true})
        const reader = this.el.querySelector(".mail-reader-scroll")
        if (reader) reader.scrollTop = 0
      } else {
        this.el.querySelector(`[data-open-thread][phx-value-id="${CSS.escape(previous)}"]`)?.focus({preventScroll: true})
      }
    })
  }
}
