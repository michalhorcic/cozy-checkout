export const MailWorkspace = {
  mounted() {
    this.selected = this.el.dataset.selected || ""
    this.assignmentOpen = this.el.dataset.assignmentOpen === "true"
    // Only the standalone inbox fills the viewport. Booking communication
    // keeps its embedded size. Account for the visible viewport and mobile keyboard.
    const page = this.el.closest(".mail-page")
    if (page) {
      this.fitViewport = () => {
        // Use the document position: scrolling down to sync details must not
        // make the workspace taller on the next three-second mail refresh.
        const top = this.el.getBoundingClientRect().top + window.scrollY
        this.el.style.setProperty("--mail-available-height", `${Math.max(256, (window.visualViewport?.height || window.innerHeight) - top - 16)}px`)
      }
      this.viewportObserver = new ResizeObserver(this.fitViewport)
      this.viewportObserver.observe(page.querySelector(".mail-page-controls"))
      const workspace = this.el.closest("#admin-workspace")
      for (const header of workspace?.querySelectorAll(":scope > header, #admin-mobile-navigation") || []) {
        this.viewportObserver.observe(header)
      }
      window.addEventListener("resize", this.fitViewport)
      window.visualViewport?.addEventListener("resize", this.fitViewport)
      this.fitViewport()
    }
  },
  destroyed() {
    this.viewportObserver?.disconnect()
    if (this.fitViewport) {
      window.removeEventListener("resize", this.fitViewport)
      window.visualViewport?.removeEventListener("resize", this.fitViewport)
    }
  },
  updated() {
    this.fitViewport?.()
    const selected = this.el.dataset.selected || ""
    const assignmentOpen = this.el.dataset.assignmentOpen === "true"
    if (selected === this.selected && assignmentOpen === this.assignmentOpen) return
    const previous = this.selected
    this.selected = selected
    this.assignmentOpen = assignmentOpen
    requestAnimationFrame(() => {
      if (this.el.querySelector('[phx-hook="MailReplyWorkspace"]')) return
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
