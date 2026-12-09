import { Controller } from "@hotwired/stimulus"

// Os botões de escolha (mês, canal) e o campo de arquivo são inputs invisíveis estilizados.
// Quando um campo obrigatório falta, o Safari do iPhone não consegue apontar para ele e o
// envio simplesmente "não vai". Aqui mostramos o aviso no próprio campo e rolamos até ele.
export default class extends Controller {
  connect() {
    this.onInvalid = this.invalid.bind(this)
    this.onChange = this.clear.bind(this)
    this.element.addEventListener("invalid", this.onInvalid, true)
    this.element.addEventListener("change", this.onChange)
  }

  disconnect() {
    this.element.removeEventListener("invalid", this.onInvalid, true)
    this.element.removeEventListener("change", this.onChange)
  }

  invalid(e) {
    e.preventDefault() // sem o balão nativo, que não aparece em inputs invisíveis
    const input = e.target
    const box = input.closest(".field, .span-12, .dropzone") || input.parentElement
    if (box.classList.contains("is-invalid")) return
    box.classList.add("is-invalid")
    const msg = document.createElement("div")
    msg.className = "invalid-msg"
    msg.textContent = this.message(input)
    box.append(msg)
    if (!this.scrolled) {
      this.scrolled = true
      box.scrollIntoView({ behavior: "smooth", block: "center" })
      setTimeout(() => { this.scrolled = false }, 300)
    }
  }

  message(input) {
    if (input.name === "proof[month]") return "Escolha o mês de referência"
    if (input.name === "proof[kind]") return "Escolha o canal"
    if (input.type === "file") return "Adicione pelo menos um print ou vídeo"
    return input.validationMessage || "Preencha este campo"
  }

  clear(e) {
    const box = e.target.closest(".is-invalid")
    if (!box) return
    box.classList.remove("is-invalid")
    box.querySelectorAll(".invalid-msg").forEach((m) => m.remove())
  }
}
