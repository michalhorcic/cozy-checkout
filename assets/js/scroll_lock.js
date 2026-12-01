// Each overlay owns one lock. Removing a parent in LiveView does not run its
// children's phx-remove commands, so also retire owners that leave the DOM.
export class ScrollLockManager {
  constructor(document, window) {
    this.owners = new Set()
    this.sync = () => {
      for (const owner of this.owners) {
        if (!owner.isConnected) this.owners.delete(owner)
      }
      document.documentElement.classList.toggle("cozy-scroll-locked", this.owners.size > 0)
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
