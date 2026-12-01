// Preserve PDF/JPEG/PNG bytes, EXIF and small receipt text. Only HEIC needs a
// browser-derived JPEG, explicitly named as a conversion rather than an original.
export const KitchenPricePhoto = {
  mounted() {
    this.onChange = async event => {
      if (!event.target.matches("[data-phone-photo]")) return
      event.stopImmediatePropagation()
      const files = Array.from(event.target.files)
      event.target.value = ""
      const uploads = []
      for (const file of files) {
        try {
          let prepared = file
          if (/\.(heic|heif)$/i.test(file.name) || /image\/hei[cf]/.test(file.type)) {
            const url = URL.createObjectURL(file)
            const image = new Image()
            let canvas
            try {
              image.src = url
              await image.decode()
              if (image.naturalWidth * image.naturalHeight > 40000000) throw new Error("Large image")
              canvas = document.createElement("canvas")
              canvas.width = image.naturalWidth
              canvas.height = image.naturalHeight
              const context = canvas.getContext("2d")
              if (!context) throw new Error("Canvas unavailable")
              context.fillStyle = "white"
              context.fillRect(0, 0, canvas.width, canvas.height)
              context.drawImage(image, 0, 0)
              const blob = await new Promise(resolve => canvas.toBlob(resolve, "image/jpeg", 0.96))
              if (!blob) throw new Error("Conversion failed")
              prepared = new File([blob], file.name.replace(/\.[^.]+$/, "-prevedeno.jpg"), {type: "image/jpeg"})
            } finally {
              image.src = ""
              if (canvas) { canvas.width = 0; canvas.height = 0 }
              URL.revokeObjectURL(url)
            }
          }
          if (prepared.size > 10000000) throw new Error("Large file")
          uploads.push(prepared)
        } catch (_) {
          this.pushEvent("photo_error", {filename: file.name})
        }
      }
      if (uploads.length) this.upload("receipt", uploads)
    }
    this.onInput = event => {
      if (event.target.matches("[data-phone-photo]")) event.stopImmediatePropagation()
    }
    this.el.addEventListener("input", this.onInput, true)
    this.el.addEventListener("change", this.onChange, true)
  },
  destroyed() {
    this.el.removeEventListener("input", this.onInput, true)
    this.el.removeEventListener("change", this.onChange, true)
  }
}
