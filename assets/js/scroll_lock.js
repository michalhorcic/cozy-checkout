// Each overlay owns one lock. Removing a parent in LiveView does not run its
// children's phx-remove commands, so also retire owners that leave the DOM.
export class ScrollLockManager {
  constructor(document, window) {
    this.window = window
    this.owners = new Set()
    this.position = null
    this.sync = () => {
      for (const owner of this.owners) {
        if (!owner.isConnected) this.owners.delete(owner)
      }
      const locked = this.owners.size > 0
      const root = document.documentElement
      if (locked && !this.position) {
        this.position = this.patchPosition || {left: window.scrollX, top: window.scrollY}
        this.offsets = ["--cozy-scroll-top", "--cozy-scroll-left"].map(name => ({
          name, value: root.style.getPropertyValue(name), priority: root.style.getPropertyPriority(name)
        }))
        root.style.setProperty("--cozy-scroll-top", `${-this.position.top}px`)
        root.style.setProperty("--cozy-scroll-left", `${-this.position.left}px`)
      }
      // phx-remove may run while stream rows are temporarily absent. Keep the
      // body frozen until the patch is complete so scroll restoration cannot clamp.
      if (!locked && this.position && this.patchPosition) return
      root.classList.toggle("cozy-scroll-locked", locked)
      if (!locked && this.position) {
        for (const {name, value, priority} of this.offsets) {
          if (value) root.style.setProperty(name, value, priority)
          else root.style.removeProperty(name)
        }
        // Freezing the body removes the document's scroll range. Restore it only
        // after the last overlay closes, without a smooth-scroll animation.
        window.scrollTo({...this.position, behavior: "instant"})
        this.position = null
      }
    }
    window.addEventListener("cozy:scroll-lock", event => this.lock(event.target))
    window.addEventListener("cozy:scroll-unlock", event => this.unlock(event.target))
    window.addEventListener("phx:page-loading-stop", this.sync)
    window.addEventListener("pageshow", this.sync)
    this.observer = new window.MutationObserver(() => {
      if (this.owners.size > 0) this.sync()
    })
    this.observer.observe(document.body, {childList: true, subtree: true})
  }

  beforePatch() {
    // Stream resets can briefly shrink the page before phx-mounted runs.
    this.patchPosition = this.position || {left: this.window.scrollX, top: this.window.scrollY}
  }

  afterPatch() {
    this.patchPosition = null
    this.sync()
  }

  lock(owner) {
    if (owner.isConnected) this.owners.add(owner)
    this.sync()
  }

  unlock(owner) {
    this.owners.delete(owner)
    this.sync()
  }
}

let manager
export function initScrollLock() {
  return manager ||= new ScrollLockManager(document, window)
}

export const ScrollLock = {
  mounted() { initScrollLock().lock(this.el) },
  destroyed() { initScrollLock().unlock(this.el) }
}
