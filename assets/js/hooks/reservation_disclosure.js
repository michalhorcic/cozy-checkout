// Preserve native disclosure choices across LiveView patches, opening fields
// that need attention even when the user previously collapsed their section.
export const ReservationDisclosure = {
  mounted() {
    if (this.el.dataset.forceOpen === "true") this.el.open = true
    if (this.el.matches(".mail-more, .mail-message-menu, .mail-work-controls")) {
      this.dismiss = (event) => {
        if (!this.el.open) return
        if (event.type === "keydown") {
          if (event.key !== "Escape" || !this.el.contains(document.activeElement)) return
          event.preventDefault()
          event.stopPropagation()
          this.el.open = false
          this.el.querySelector(":scope > summary")?.focus()
        } else if (!this.el.contains(event.target) ||
          (event.target.closest("a, button") && !event.target.closest("form"))) {
          this.el.open = false
        }
      }
      document.addEventListener("click", this.dismiss)
      this.el.addEventListener("keydown", this.dismiss)
    }
  },
  destroyed() {
    if (this.dismiss) {
      document.removeEventListener("click", this.dismiss)
      this.el.removeEventListener("keydown", this.dismiss)
    }
  },
  beforeUpdate() {
    this.wasOpen = this.el.open
  },
  updated() {
    this.el.open = this.wasOpen || this.el.dataset.forceOpen === "true"
  }
}
