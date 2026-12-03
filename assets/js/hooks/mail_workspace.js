export const MailWorkspace = {
  mounted() {
    this.selected = this.el.dataset.selected || ""
    this.assignmentOpen = this.el.dataset.assignmentOpen === "true"
  },
  updated() {
    const selected = this.el.dataset.selected || ""
    const assignmentOpen = this.el.dataset.assignmentOpen === "true"
    if (selected === this.selected && assignmentOpen === this.assignmentOpen) return
    const previous = this.selected
    this.selected = selected
    this.assignmentOpen = assignmentOpen
    requestAnimationFrame(() => {
      if (assignmentOpen) {
        this.el.querySelector("[data-assignment-heading]")?.focus({preventScroll: true})
        const reader = this.el.querySelector(".mail-reader-scroll")
        if (reader) reader.scrollTop = 0
      } else if (selected) {
        this.el.querySelector("[data-reader-heading]")?.focus({preventScroll: true})
        const reader = this.el.querySelector(".mail-reader-scroll")
        if (reader) reader.scrollTop = 0
      } else {
        const row = this.el.querySelector(`[data-open-thread][phx-value-id="${CSS.escape(previous)}"]`)
        const fallback = this.el.querySelector(".mail-list-pane input[type=search]")
        const target = row || fallback
        target?.focus({preventScroll: true})
      }
    })
  }
}
