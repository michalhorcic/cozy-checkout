// A fixed footer follows the actual content column, including sidebar changes.
// Reserve its measured height so it never covers the final inputs on mobile.
export const BillingSummaryFooter = {
  mounted() {
    this.workspace = document.getElementById("billing-workspace")
    this.measure = () => {
      const bounds = this.workspace.getBoundingClientRect()
      this.el.style.left = `${bounds.left}px`
      this.el.style.width = `${bounds.width}px`
      this.workspace.style.paddingBottom = `${this.el.offsetHeight + 24}px`
    }
    this.observer = new ResizeObserver(this.measure)
    this.observer.observe(this.el)
    this.observer.observe(this.workspace)
    window.addEventListener("resize", this.measure)
    this.measure()
  },
  updated() { this.measure() },
  destroyed() {
    this.observer.disconnect()
    window.removeEventListener("resize", this.measure)
    this.workspace.style.removeProperty("padding-bottom")
  }
}

export const BillingInfo = {
  mounted() {
    this.pinned = false
    this.summary = this.el.querySelector("summary")
    this.content = this.el.querySelector(".billing-info-content")
    this.open = () => {
      this.el.open = true
      this.content.style.transform = ""
      const rect = this.content.getBoundingClientRect()
      const shift = rect.left < 8 ? 8 - rect.left : Math.min(0, window.innerWidth - 8 - rect.right)
      this.content.style.transform = `translateX(${shift}px)`
    }
    this.close = () => {
      if (!this.pinned && !this.el.contains(document.activeElement)) this.el.open = false
    }
    this.onClick = event => {
      event.preventDefault()
      this.pinned = !this.pinned
      if (this.pinned) this.open()
      else this.el.open = false
    }
    this.onKey = event => {
      if (event.key === "Escape") {
        this.pinned = false
        this.el.open = false
      }
    }
    this.onOutside = event => {
      if (!this.el.contains(event.target)) {
        this.pinned = false
        this.el.open = false
      }
    }
    this.el.addEventListener("mouseenter", this.open)
    this.el.addEventListener("mouseleave", this.close)
    this.el.addEventListener("focusin", this.open)
    this.el.addEventListener("focusout", this.close)
    this.summary.addEventListener("click", this.onClick)
    this.el.addEventListener("keydown", this.onKey)
    document.addEventListener("click", this.onOutside)
  },
  beforeUpdate() { this.wasOpen = this.el.open },
  updated() { if (this.wasOpen) this.open() },
  destroyed() {
    this.el.removeEventListener("mouseenter", this.open)
    this.el.removeEventListener("mouseleave", this.close)
    this.el.removeEventListener("focusin", this.open)
    this.el.removeEventListener("focusout", this.close)
    this.summary.removeEventListener("click", this.onClick)
    this.el.removeEventListener("keydown", this.onKey)
    document.removeEventListener("click", this.onOutside)
  }
}

export const BillingActions = {
  mounted() {
    this.onKey = event => {
      if (!["ArrowLeft", "ArrowRight", "Home", "End"].includes(event.key)) return
      const tabs = [...this.el.querySelectorAll('[role="tab"]')]
      const index = tabs.indexOf(event.target)
      if (index < 0) return
      event.preventDefault()
      const next = event.key === "Home" ? 0 : event.key === "End" ? tabs.length - 1 :
        (index + (event.key === "ArrowRight" ? 1 : -1) + tabs.length) % tabs.length
      tabs[next].focus({preventScroll: true})
      tabs[next].click()
    }
    this.el.addEventListener("keydown", this.onKey)
  },
  destroyed() { this.el.removeEventListener("keydown", this.onKey) }
}

// Native validation must reveal invalid inputs even if their settings are collapsed.
export const BillingDraftForm = {
  mounted() {
    this.onInvalid = event => event.target.closest("details")?.setAttribute("open", "")
    this.el.addEventListener("invalid", this.onInvalid, true)
  },
  destroyed() { this.el.removeEventListener("invalid", this.onInvalid, true) }
}
