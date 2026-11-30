// Preserve native disclosure choices across LiveView patches, opening fields
// that need attention even when the user previously collapsed their section.
export const ReservationDisclosure = {
  mounted() {
    if (this.el.dataset.forceOpen === "true") this.el.open = true
  },
  beforeUpdate() {
    this.wasOpen = this.el.open
  },
  updated() {
    this.el.open = this.wasOpen || this.el.dataset.forceOpen === "true"
  }
}
