// Keep the print document independent of LiveView, themes and the opener's CSS.
import "../css/shopping_print.css"

document.querySelector('[data-shopping-print-button]')?.addEventListener('click', () => {
  window.print()
})
