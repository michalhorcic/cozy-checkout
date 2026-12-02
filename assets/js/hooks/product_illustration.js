export const ProductIllustration = {
  mounted() { this.bindImage() },
  updated() { this.bindImage() },
  bindImage() {
    const image = this.el.querySelector("[data-product-image]")
    if (!image) return
    image.hidden = image.complete && image.naturalWidth === 0
    image.onerror = () => { image.hidden = true }
    image.onload = () => { image.hidden = false }
  }
}
