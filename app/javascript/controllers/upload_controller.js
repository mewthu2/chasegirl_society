import { Controller } from "@hotwired/stimulus"

// Reduz as fotos no próprio celular antes de enviar (prints de stories chegam com 3–8 MB)
// e mostra miniaturas. Vídeos passam sem alteração.
const MAX_SIDE = 1600
const QUALITY = 0.82

export default class extends Controller {
  static targets = ["input", "previews", "zone", "submit", "count", "status", "error"]

  over(e) { e.preventDefault(); this.zoneTarget.classList.add("is-over") }
  leave() { this.zoneTarget.classList.remove("is-over") }

  async changed() {
    this.leave()
    const files = Array.from(this.inputTarget.files)
    this.showCount(files.length)
    if (!files.length) { this.previewsTarget.innerHTML = ""; return }

    this.element.classList.add("is-uploading")
    if (this.hasSubmitTarget) this.submitTarget.disabled = true
    try {
      const processed = await Promise.all(files.map((f) => this.compress(f)))
      const dt = new DataTransfer()
      processed.forEach((f) => dt.items.add(f))
      this.inputTarget.files = dt.files
      this.render(processed)
    } catch (err) {
      console.warn("Falha ao comprimir, enviando originais", err)
      this.render(files)
    } finally {
      this.element.classList.remove("is-uploading")
      if (this.hasSubmitTarget) this.submitTarget.disabled = false
    }
  }

  // Envio direto para o S3 (Active Storage): o arquivo não passa pelo servidor,
  // então vídeos grandes não caem no timeout do Heroku. Mostra o progresso total.
  uploadsStart() {
    this.hideError()
    this.element.classList.add("is-uploading")
    this.setStatus("Enviando arquivos… 0%")
  }

  // Obs.: "direct-upload:initialize" dispara antes de "direct-uploads:start"
  uploadInit(e) {
    this.uploads ||= {}
    this.uploads[e.detail.id] = { size: e.detail.file.size, loaded: 0 }
  }

  uploadProgress(e) {
    const { id, file, progress } = e.detail
    this.uploads ||= {}
    this.uploads[id] = { size: file.size, loaded: file.size * progress / 100 }
    const list = Object.values(this.uploads)
    const total = list.reduce((a, u) => a + u.size, 0)
    const done = list.reduce((a, u) => a + u.loaded, 0)
    const pct = total ? Math.floor((done / total) * 100) : 0
    this.setStatus(pct >= 100 ? "Finalizando…" : `Enviando arquivos… ${pct}%`)
  }

  uploadError(e) {
    e.preventDefault() // evita o alert() padrão
    const { file, error } = e.detail
    console.warn("Falha no envio direto", file?.name, error)
    this.showError(`Não foi possível enviar ${file?.name || "um arquivo"}. Verifique a internet e tente de novo.`)
  }

  uploadsEnd() {
    this.uploads = {}
    this.element.classList.remove("is-uploading")
    this.setStatus("Preparando as fotos…")
  }

  setStatus(text) { if (this.hasStatusTarget) this.statusTarget.textContent = text }
  showError(text) {
    this.element.classList.remove("is-uploading")
    if (!this.hasErrorTarget) return
    this.errorTarget.textContent = text
    this.errorTarget.hidden = false
  }
  hideError() { if (this.hasErrorTarget) this.errorTarget.hidden = true }

  showCount(n) {
    if (!this.hasCountTarget) return
    this.countTarget.hidden = n === 0
    this.countTarget.textContent = n === 1 ? "1 print selecionado = 1 story entregue" : `${n} prints selecionados = ${n} stories entregues`
  }

  render(files) {
    this.previewsTarget.innerHTML = ""
    files.forEach((file) => {
      const box = document.createElement("div")
      box.className = "pv"
      const url = URL.createObjectURL(file)
      const media = document.createElement(file.type.startsWith("video/") ? "video" : "img")
      media.src = url
      if (media.tagName === "VIDEO") { media.muted = true; media.playsInline = true }
      const size = document.createElement("span")
      size.textContent = `${(file.size / 1024 / 1024).toFixed(1)} MB`
      box.append(media, size)
      this.previewsTarget.append(box)
    })
  }

  async compress(file) {
    if (!file.type.startsWith("image/") || file.type === "image/gif") return file
    const bitmap = await createImageBitmap(file)
    const scale = Math.min(1, MAX_SIDE / Math.max(bitmap.width, bitmap.height))
    if (scale === 1 && file.size < 900 * 1024) return file
    const canvas = document.createElement("canvas")
    canvas.width = Math.round(bitmap.width * scale)
    canvas.height = Math.round(bitmap.height * scale)
    canvas.getContext("2d").drawImage(bitmap, 0, 0, canvas.width, canvas.height)
    const blob = await new Promise((resolve) => canvas.toBlob(resolve, "image/jpeg", QUALITY))
    if (!blob || blob.size >= file.size) return file
    const name = file.name.replace(/\.[^.]+$/, "") + ".jpg"
    return new File([blob], name, { type: "image/jpeg", lastModified: Date.now() })
  }
}
