// A LiveView "error" starts a connection-status indication, not a page load.
// It has no matching stop event, so it must not leave the progress bar running.
export function initPageProgress(topbar, socket, target = window) {
  const pending = new Map()
  const key = detail => detail.target || `${detail.kind}:${detail.to || ""}`
  const reset = () => { pending.clear(); topbar.hide() }
  target.addEventListener("phx:page-loading-start", ({detail = {}}) => {
    if (detail.kind === "error") { reset(); return }
    const id = key(detail)
    pending.set(id, (pending.get(id) || 0) + 1)
    topbar.show(300)
  })
  target.addEventListener("phx:page-loading-stop", ({detail = {}}) => {
    const id = key(detail)
    const count = pending.get(id) || 0
    if (count > 1) pending.set(id, count - 1)
    else pending.delete(id)
    if (pending.size === 0) topbar.hide()
  })
  socket.onClose(reset)
  socket.onError(reset)
  target.addEventListener("pagehide", reset)
}
