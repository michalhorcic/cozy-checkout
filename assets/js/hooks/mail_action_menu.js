// Native popovers escape the scroll panes without changing the trigger's layout.
export const MailActionMenu = {
  mounted() {
    this.trigger = this.el.querySelector("[popovertarget]")
    this.panel = this.el.querySelector("[popover]")
    this.position = () => {
      if (!this.panel.matches(":popover-open")) return
      const anchor = this.trigger.getBoundingClientRect()
      const margin = 12
      const gap = 6
      const below = window.innerHeight - anchor.bottom - margin - gap
      const above = anchor.top - margin - gap
      const useBelow = below >= Math.min(this.panel.scrollHeight, 320) || below >= above
      this.panel.style.maxHeight = `${Math.max(0, useBelow ? below : above)}px`
      const panel = this.panel.getBoundingClientRect()
      this.panel.style.top = `${useBelow ? anchor.bottom + gap : anchor.top - panel.height - gap}px`
      this.panel.style.left = `${Math.max(margin, Math.min(anchor.right - panel.width, window.innerWidth - panel.width - margin))}px`
    }
    this.toggle = () => {
      this.trigger.setAttribute("aria-expanded", String(this.panel.matches(":popover-open")))
      this.position()
    }
    this.action = event => {
      if (event.target.closest("a, button") && !event.target.closest("form")) this.panel.hidePopover()
    }
    this.stateChanged = event => {
      if (event.target.matches('select[name="state"]')) this.panel.hidePopover()
    }
    this.panel.addEventListener("change", this.stateChanged)
    this.panel.addEventListener("toggle", this.toggle)
    this.panel.addEventListener("click", this.action)
    this.panel.addEventListener("toggle", this.position, true)
    this.resizeObserver = new ResizeObserver(this.position)
    this.resizeObserver.observe(this.panel)
    window.addEventListener("resize", this.position)
    window.addEventListener("scroll", this.position, true)
  },
  updated() { this.toggle() },
  destroyed() {
    this.panel.removeEventListener("change", this.stateChanged)
    this.panel.removeEventListener("toggle", this.toggle)
    this.panel.removeEventListener("click", this.action)
    this.panel.removeEventListener("toggle", this.position, true)
    this.resizeObserver.disconnect()
    window.removeEventListener("resize", this.position)
    window.removeEventListener("scroll", this.position, true)
  }
}
