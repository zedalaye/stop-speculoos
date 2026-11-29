import { Controller } from "@hotwired/stimulus"

// La corde part du milieu et glisse vers l'équipe en tête. La position finale vient du
// SVG : sans JavaScript, ou avec les animations réduites, elle est déjà en place.
export default class extends Controller {
  static values = { pull: Number }

  connect() {
    if (this.pullValue === 0 || window.matchMedia("(prefers-reduced-motion: reduce)").matches) return

    this.animation = this.element.animate(
      [{ transform: `translateX(${-this.pullValue}px)` }, { transform: "translateX(0)" }],
      { duration: 700, delay: 200, easing: "cubic-bezier(.3, 1.5, .5, 1)", fill: "backwards" })
  }

  disconnect() {
    this.animation?.cancel()
  }
}
