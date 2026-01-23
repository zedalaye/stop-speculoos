import { Controller } from "@hotwired/stimulus"

// Connects to data-controller="modal"
export default class extends Controller {
  static targets = ["container"]

  connect() {
    // Prevent body scroll when modal is open
    document.body.style.overflow = "hidden"
  }

  disconnect() {
    // Restore body scroll when modal is closed
    document.body.style.overflow = ""
  }

  close(event) {
    // Close if clicking on backdrop or close button
    if (event.target === this.containerTarget || event.target.dataset.action === "modal#close") {
      this.element.remove()
    }
  }

  closeWithKeyboard(event) {
    if (event.code === "Escape") {
      this.element.remove()
    }
  }

  // Prevent clicks inside modal content from closing the modal
  stopPropagation(event) {
    event.stopPropagation()
  }
}
