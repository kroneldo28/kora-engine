// Hooks of a room (D009): the message list, the writing field, local times.

// Keeps the list at the latest message, unless the reader scrolled up to
// read older ones: then a new message must not pull them down.
export const Fil = {
  mounted() {
    this.collé = true
    this.el.addEventListener("scroll", () => {
      const reste = this.el.scrollHeight - this.el.scrollTop - this.el.clientHeight
      this.collé = reste < 80
    })
    this.enBas()
    // Images load after the text and push the list up.
    this.el.addEventListener("load", () => this.collé && this.enBas(), true)
    // A room is read only while someone looks at it (D018): a tab in the
    // background or a phone in a pocket leaves new messages unread.
    this.vu = () => this.pushEvent("vu", {visible: document.visibilityState === "visible"})
    document.addEventListener("visibilitychange", this.vu)
    this.vu()
  },
  destroyed() {
    document.removeEventListener("visibilitychange", this.vu)
  },
  beforeUpdate() {
    this.hauteurAvant = this.el.scrollHeight
    this.hautAvant = this.el.scrollTop
  },
  updated() {
    if (this.collé) return this.enBas()
    // Older messages were added on top: keep the reader where they were.
    if (this.hautAvant < 80) {
      this.el.scrollTop = this.el.scrollHeight - this.hauteurAvant + this.hautAvant
    }
  },
  enBas() {
    this.el.scrollTop = this.el.scrollHeight
  },
}

// Enter sends, Shift+Enter goes to the line. On a phone, Enter stays a line
// break: the keyboard has no Shift at hand, and the button is right there.
// Mentions « @ » (D027) : comparer sans accents ni majuscules.
// The few words written by this file, in the language of the page (D033): the
// server sets <html lang>; everything else is translated by Gettext.
const langue = ["fr", "en", "de", "it"].includes(document.documentElement.lang) ? document.documentElement.lang : "fr"
const region = {fr: "fr-FR", en: "en-GB", de: "de-DE", it: "it-IT"}[langue]
const TEXTES = {
  fr: {agrandie: "Image agrandie", fermer: "Fermer", precedente: "Image précédente", suivante: "Image suivante"},
  en: {agrandie: "Enlarged image", fermer: "Close", precedente: "Previous image", suivante: "Next image"},
  de: {agrandie: "Vergrößertes Bild", fermer: "Schließen", precedente: "Vorheriges Bild", suivante: "Nächstes Bild"},
  it: {agrandie: "Immagine ingrandita", fermer: "Chiudi", precedente: "Immagine precedente", suivante: "Immagine successiva"},
}
const texte = (cle) => TEXTES[langue][cle]

const plat = (t) => t.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase()

export const Composer = {
  mounted() {
    this.champ = this.el.querySelector("textarea")
    const tactile = window.matchMedia("(pointer: coarse)").matches
    this.monterMentions()
    this.ajuster = () => {
      this.champ.style.height = "auto"
      this.champ.style.height = Math.min(this.champ.scrollHeight, 192) + "px"
    }
    this.champ.addEventListener("input", this.ajuster)
    this.champ.addEventListener("keydown", (e) => {
      if (e.key === "Enter" && !e.shiftKey && !tactile && !e.isComposing) {
        e.preventDefault()
        this.el.requestSubmit()
      }
    })
    // ⌘B / ⌘I (Ctrl on Windows) wrap the selection in the marks the club
    // reads as bold and italic (D030); without a selection, the cursor lands
    // between the two marks.
    this.champ.addEventListener("keydown", (e) => {
      if (!(e.metaKey || e.ctrlKey) || e.altKey || e.shiftKey) return
      const marque = {b: "**", i: "*"}[e.key.toLowerCase()]
      if (!marque) return
      e.preventDefault()
      const {selectionStart: debut, selectionEnd: fin, value} = this.champ
      const choisi = value.slice(debut, fin)
      this.champ.setRangeText(marque + choisi + marque, debut, fin, "select")
      this.champ.setSelectionRange(debut + marque.length, fin + marque.length)
      this.champ.dispatchEvent(new Event("input", {bubbles: true}))
    })
    // An image pasted from the clipboard joins the message, as in any messenger.
    this.el.addEventListener("paste", (e) => {
      const images = [...(e.clipboardData?.files || [])].filter((f) => f.type.startsWith("image/"))
      if (images.length === 0) return
      e.preventDefault()
      this.upload("images", images)
    })
    this.handleEvent("focus-composer", () => this.champ.focus())
    this.handleEvent("fill-composer", ({body}) => {
      this.champ.value = body
      this.champ.dispatchEvent(new Event("input", {bubbles: true}))
      this.ajuster()
      this.champ.focus()
    })
    this.handleEvent("sent", () => {
      this.champ.value = ""
      this.ajuster()
      this.champ.focus()
      const fil = document.getElementById("fil")
      if (fil) fil.scrollTop = fil.scrollHeight
    })
  },
  // La liste des membres à nommer (D027). Écoutée avant l'envoi par Entrée :
  // quand elle est ouverte, Entrée choisit un nom, elle n'envoie pas.
  monterMentions() {
    this.liste = this.el.querySelector("#mentions-liste")
    if (!this.liste) return
    this.candidats = []
    this.choix = 0
    this.champ.addEventListener("keydown", (e) => {
      if (this.candidats.length === 0) return
      if (e.key === "ArrowDown" || e.key === "ArrowUp") {
        const pas = e.key === "ArrowDown" ? 1 : -1
        this.choix = (this.choix + pas + this.candidats.length) % this.candidats.length
        this.dessiner()
      } else if (e.key === "Enter" || e.key === "Tab") {
        this.inserer(this.choix)
      } else if (e.key === "Escape") {
        this.fermer()
      } else {
        return
      }
      e.preventDefault()
      e.stopImmediatePropagation()
    })
    this.champ.addEventListener("input", () => this.suggerer())
    this.champ.addEventListener("click", () => this.suggerer())
    this.champ.addEventListener("blur", () => setTimeout(() => this.fermer(), 150))
  },
  membres() {
    try { return JSON.parse(this.el.dataset.membres || "[]") } catch { return [] }
  },
  // Le « @… » juste avant le curseur, s'il y en a un.
  requete() {
    const pos = this.champ.selectionStart
    const m = this.champ.value.slice(0, pos).match(/(?:^|[\s(])@([^@\n]{0,30})$/)
    return m ? {debut: pos - m[1].length - 1, texte: m[1]} : null
  },
  suggerer() {
    const q = this.requete()
    if (!q) return this.fermer()
    const cle = plat(q.texte)
    this.candidats = this.membres()
      .filter((m) => [m.nom, m.mention || m.nom].some((n) => plat(n).startsWith(cle) || plat(n).split(" ").some((mot) => mot.startsWith(cle))))
      .slice(0, 8)
    if (this.candidats.length === 0) return this.fermer()
    this.requeteCourante = q
    this.choix = Math.min(this.choix, this.candidats.length - 1)
    this.dessiner()
  },
  // Construit en texte, jamais en HTML : un nom est une saisie.
  dessiner() {
    this.liste.replaceChildren(...this.candidats.map((m, i) => {
      const li = document.createElement("li")
      li.setAttribute("role", "option")
      li.setAttribute("aria-selected", i === this.choix ? "true" : "false")
      li.className = "cursor-pointer rounded-field px-3 py-2" + (i === this.choix ? " bg-base-200 font-semibold" : "")
      li.textContent = "@" + m.nom
      li.addEventListener("mousedown", (e) => { e.preventDefault(); this.inserer(i) })
      return li
    }))
    this.liste.classList.remove("hidden")
  },
  inserer(i) {
    const m = this.candidats[i]
    if (!m || !this.requeteCourante) return
    const {debut} = this.requeteCourante
    const pos = this.champ.selectionStart
    // Le nom court s'il désigne ce seul membre dans le salon (D042), sinon le nom complet.
    const ajout = "@" + (m.mention || m.nom) + " "
    this.champ.value = this.champ.value.slice(0, debut) + ajout + this.champ.value.slice(pos)
    const curseur = debut + ajout.length
    this.champ.setSelectionRange(curseur, curseur)
    this.fermer()
    this.champ.dispatchEvent(new Event("input", {bubbles: true}))
    this.champ.focus()
  },
  fermer() {
    if (!this.liste) return
    this.liste.classList.add("hidden")
    this.candidats = []
    this.choix = 0
  },
  // Chaque frappe est envoyée au serveur, qui redessine le champ et efface la
  // hauteur posée ici : sans cela, la zone restait haute d'une ligne pendant
  // qu'on écrivait la troisième.
  updated() {
    this.ajuster()
  },
}

// Le club vit dans un cadre, chez Patrimoware : quand un salon passe en lu, on
// le dit à la page au-dessus, qui éteint son point vert sans attendre (D020).
for (const quoi of ["lu", "nouveau"]) {
  window.addEventListener(`phx:kora:${quoi}`, () => {
    if (window.parent !== window) window.parent.postMessage({source: "kora", type: quoi}, "*")
  })
}

// The server writes times in UTC; the reader sees them in their own zone,
// in the language of the page (D033).
const heure = new Intl.DateTimeFormat(region, { hour: "2-digit", minute: "2-digit" })
const jour = new Intl.DateTimeFormat(region, { day: "numeric", month: "short" })

export const HeureLocale = {
  mounted() { this.écrire() },
  updated() { this.écrire() },
  écrire() {
    const d = new Date(this.el.getAttribute("datetime"))
    if (isNaN(d)) return
    const aujourdhui = new Date().toDateString() === d.toDateString()
    this.el.textContent = aujourdhui ? heure.format(d) : `${jour.format(d)}, ${heure.format(d)}`
    this.el.title = d.toLocaleString(region)
  },
}

// The emoji picker (D012): one for the room, opened next to the button that
// asked for it. « react » sends the emoji to a message; « insert » types it
// into the field where the caret is.
export const EmojiPicker = {
  mounted() {
    this.ouvrir = (e) => {
      const {mode, id} = e.detail || {}
      this.mode = mode
      this.messageId = id
      this.el.hidden = false
      const r = e.target.getBoundingClientRect()
      const largeur = this.el.offsetWidth
      const hauteur = this.el.offsetHeight
      const gauche = Math.min(Math.max(8, r.left), window.innerWidth - largeur - 8)
      const haut = r.top - hauteur - 8 > 8 ? r.top - hauteur - 8 : Math.min(r.bottom + 8, window.innerHeight - hauteur - 8)
      this.el.style.left = gauche + "px"
      this.el.style.top = haut + "px"
      this.el.querySelector("button")?.focus()
    }
    this.fermer = () => { this.el.hidden = true }
    document.addEventListener("kora:pick", this.ouvrir)
    this.el.addEventListener("click", (e) => {
      const emoji = e.target.closest("[data-emoji]")?.dataset.emoji
      if (!emoji) return
      if (this.mode === "react") {
        this.pushEvent("react", {id: String(this.messageId), emoji})
      } else {
        const champ = document.getElementById("composer-body")
        if (champ) {
          const debut = champ.selectionStart ?? champ.value.length
          const fin = champ.selectionEnd ?? debut
          champ.value = champ.value.slice(0, debut) + emoji + champ.value.slice(fin)
          champ.selectionStart = champ.selectionEnd = debut + emoji.length
          champ.dispatchEvent(new Event("input", {bubbles: true}))
          champ.focus()
        }
      }
      this.fermer()
    })
    this.horsCadre = (e) => {
      if (!this.el.hidden && !this.el.contains(e.target) && !e.target.closest?.("[phx-click*='kora:pick']")) this.fermer()
    }
    this.echap = (e) => e.key === "Escape" && this.fermer()
    document.addEventListener("mousedown", this.horsCadre)
    document.addEventListener("keydown", this.echap)
  },
  destroyed() {
    document.removeEventListener("kora:pick", this.ouvrir)
    document.removeEventListener("mousedown", this.horsCadre)
    document.removeEventListener("keydown", this.echap)
  },
}

// Jump to a quoted message and make it glow a moment.
window.addEventListener("kora:goto", (e) => {
  const cible = document.getElementById(e.detail?.id)
  if (!cible) return
  cible.scrollIntoView({behavior: "smooth", block: "center"})
  cible.classList.add("eclaire")
  setTimeout(() => cible.classList.remove("eclaire"), 1400)
})

// Full-screen viewer for the images of a message, with arrows and Escape.
document.addEventListener("click", (e) => {
  const bouton = e.target.closest("[data-lightbox]")
  if (!bouton) return
  e.stopPropagation()
  const images = [...document.querySelectorAll(`[data-lightbox="${bouton.dataset.lightbox}"]`)]
  let index = images.indexOf(bouton)
  const fond = document.createElement("div")
  fond.setAttribute("role", "dialog")
  fond.setAttribute("aria-label", texte("agrandie"))
  fond.className = "fixed inset-0 z-50 flex items-center justify-center bg-black/90 p-4"
  const img = document.createElement("img")
  img.className = "max-h-full max-w-full object-contain"
  const bouton_ = (texte, label, classe) => {
    const b = document.createElement("button")
    b.type = "button"
    b.textContent = texte
    b.setAttribute("aria-label", label)
    b.className = "absolute text-white text-3xl px-4 py-2 " + classe
    return b
  }
  const fermer = bouton_("×", texte("fermer"), "top-2 right-2")
  const prec = bouton_("‹", texte("precedente"), "left-2 top-1/2 -translate-y-1/2")
  const suiv = bouton_("›", texte("suivante"), "right-2 top-1/2 -translate-y-1/2")
  const montrer = () => {
    img.src = images[index].dataset.src
    img.alt = images[index].dataset.alt || ""
    prec.hidden = suiv.hidden = images.length < 2
  }
  const partir = () => { fond.remove(); document.removeEventListener("keydown", clavier); bouton.focus() }
  const clavier = (k) => {
    if (k.key === "Escape") partir()
    if (k.key === "ArrowLeft") { index = (index - 1 + images.length) % images.length; montrer() }
    if (k.key === "ArrowRight") { index = (index + 1) % images.length; montrer() }
  }
  fermer.onclick = partir
  prec.onclick = (ev) => { ev.stopPropagation(); clavier({key: "ArrowLeft"}) }
  suiv.onclick = (ev) => { ev.stopPropagation(); clavier({key: "ArrowRight"}) }
  fond.onclick = (ev) => ev.target === fond && partir()
  fond.append(img, fermer, prec, suiv)
  document.body.append(fond)
  document.addEventListener("keydown", clavier)
  montrer()
  fermer.focus()
}, true)

// A message's menu (D015): the « ⋯ » next to the time opens it, one at a
// time, placed next to that button — above it when there is no room below,
// always inside the window. A click elsewhere, Escape, or an action closes it.
const fermerMenus = () =>
  document.querySelectorAll("[data-actions].ouvert").forEach((m) => m.classList.remove("ouvert"))

document.addEventListener("click", (e) => {
  if (e.target.closest("[data-actions] button")) return setTimeout(fermerMenus, 0)
  if (e.target.closest("[data-actions]")) return
  const bouton = e.target.closest("[data-menu]")
  if (!bouton) return fermerMenus()
  const menu = document.getElementById(`actions-${bouton.dataset.menu}`)
  if (!menu) return
  const ouvert = menu.classList.contains("ouvert")
  fermerMenus()
  if (ouvert) return
  menu.classList.add("ouvert")
  const r = bouton.getBoundingClientRect()
  const l = menu.offsetWidth
  const h = menu.offsetHeight
  const gauche = Math.min(Math.max(8, r.right - l), window.innerWidth - l - 8)
  const haut = r.bottom + 6 + h > window.innerHeight - 8 ? r.top - h - 6 : r.bottom + 6
  menu.style.left = gauche + "px"
  menu.style.top = Math.max(8, haut) + "px"
})
document.addEventListener("keydown", (e) => e.key === "Escape" && fermerMenus())
// A fixed menu would float away from its message while the thread scrolls.
document.addEventListener("scroll", fermerMenus, true)

// On a computer, /salons opens the first room; on a phone it is the list.
// Which lists of the side bar are folded (D030), kept by this browser only:
// a convenience, the page works the same without it.
export const Listes = {
  mounted() {
    try {
      const gardees = JSON.parse(localStorage.getItem("kora:listes") || "null")
      if (gardees) this.pushEvent("listes-memorisees", gardees)
    } catch (_) { /* nothing kept */ }
    this.handleEvent("kora:listes", (ouvertes) => {
      try { localStorage.setItem("kora:listes", JSON.stringify(ouvertes)) } catch (_) { /* not kept */ }
    })
  },
}

export const SalonParDefaut = {
  mounted() {
    if (window.matchMedia("(min-width: 640px)").matches) this.pushEvent("open-first", {})
  },
}

// A country code named in the reader's language, by the browser itself.
export const NomPays = {
  mounted() {
    try {
      this.el.textContent = new Intl.DisplayNames([langue], {type: "region"}).of(this.el.dataset.pays)
    } catch (_) { /* the code stays */ }
  },
}
