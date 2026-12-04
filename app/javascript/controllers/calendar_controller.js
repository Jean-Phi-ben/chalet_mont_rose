import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["day", "summary", "total", "deposit", "nights", "reserve", "message",
                    "checkIn", "checkOut", "recapDates", "recapNights", "recapTotal", "recapDeposit",
                    "recapCleaning", "recapTax", "picker", "pickerPanel", "pickerBackdrop",
                    "datesLabel", "pickerInfo", "confirm", "submit", "guests",
                    "accommodationPlaceholder", "accommodationApply", "accommodationReset",
                    "recapAccommodation", "recapAccommodationNote", "recapAccommodationSite",
                    "freeDates", "periodHint", "pickerTitle", "pickerHint"]
  static values = { quoteUrl: String, depositRate: { type: Number, default: 0.3 } }

  connect() {
    this.checkIn = null
    this.checkOut = null
    this.quote = null
    // Prix d'hébergement saisi par l'admin et validé (centimes) ; null = tarif du site.
    // Après un re-rendu serveur, le champ reprend la saisie : on la considère validée.
    this.accommodationOverride = this.typedAccommodationCents()
    this._weeklyTexts = {
      periodHint: this.hasPeriodHintTarget ? this.periodHintTarget.innerHTML : null,
      pickerTitle: this.hasPickerTitleTarget ? this.pickerTitleTarget.innerHTML : null,
      pickerHint: this.hasPickerHintTarget ? this.pickerHintTarget.innerHTML : null
    }
    this._syncFreeDatesTexts()
    this._restoreSelection()
  }

  // --- Dates libres (admin) : arrivée et départ n'importe quel jour ---

  get freeDates() {
    return this.hasFreeDatesTarget && this.freeDatesTarget.checked
  }

  freeDatesChanged() {
    this._syncFreeDatesTexts()
    // Retour au mode semaine avec une sélection hors samedis : on repart de zéro.
    if (!this.freeDates && this.checkIn && !(this.isSaturday(this.checkIn) && this.checkOut && this.isSaturday(this.checkOut))) {
      this.clearSelection()
    } else if (this.checkIn && this.checkOut) {
      this.fetchQuote()
    }
  }

  _syncFreeDatesTexts() {
    const free = this.freeDates
    const texts = free
      ? { periodHint: "(dates libres)", pickerTitle: "Choisissez vos dates",
          pickerHint: "Cliquez le jour d'<strong>arrivée</strong> puis le jour de <strong>départ</strong>." }
      : this._weeklyTexts
    if (this.hasPeriodHintTarget && texts.periodHint !== null) this.periodHintTarget.innerHTML = texts.periodHint
    if (this.hasPickerTitleTarget && texts.pickerTitle !== null) this.pickerTitleTarget.innerHTML = texts.pickerTitle
    if (this.hasPickerHintTarget && texts.pickerHint !== null) this.pickerHintTarget.innerHTML = texts.pickerHint
  }

  clearSelection() {
    this.checkIn = null
    this.checkOut = null
    this.quote = null
    if (this.hasCheckInTarget) this.checkInTarget.value = ""
    if (this.hasCheckOutTarget) this.checkOutTarget.value = ""
    if (this.hasDatesLabelTarget) this.datesLabelTarget.textContent = "Choisir les dates"
    this.paint()
    this.hideSummary()
  }

  isSaturday(iso) {
    return new Date(`${iso}T00:00:00`).getDay() === 6
  }

  // Après un re-rendu serveur (demande invalide), les dates saisies sont dans les
  // champs cachés : on les reprend et on recalcule le devis.
  _restoreSelection() {
    if (!this.hasCheckInTarget || !this.hasCheckOutTarget) return
    const checkIn = this.checkInTarget.value, checkOut = this.checkOutTarget.value
    if (!checkIn || !checkOut) return
    this.checkIn = checkIn
    this.checkOut = checkOut
    this.paint()
    this.fetchQuote()
  }

  // --- Sélecteur de dates (overlay au-dessus de la modale) ---

  openPicker(event) {
    if (event) event.preventDefault()
    if (!this.hasPickerTarget) return

    this.pickerTarget.classList.remove("hidden")
    requestAnimationFrame(() => {
      this.pickerTarget.classList.remove("opacity-0")
      if (this.hasPickerPanelTarget) this.pickerPanelTarget.classList.remove("opacity-0", "translate-y-4", "scale-95")
    })
  }

  closePicker(event) {
    if (event) event.preventDefault()
    if (!this.hasPickerTarget) return

    this.pickerTarget.classList.add("opacity-0")
    if (this.hasPickerPanelTarget) this.pickerPanelTarget.classList.add("opacity-0", "translate-y-4", "scale-95")
    setTimeout(() => this.pickerTarget.classList.add("hidden"), 250)
  }

  backdropClosePicker(event) {
    if (this.hasPickerBackdropTarget && event.target === this.pickerBackdropTarget) this.closePicker()
  }

  // --- Retour au jour courant ---

  // Le calendrier est rendu deux fois (page + sélecteur de la modale) : on fait défiler
  // celui dont le bouton a été cliqué, jusqu'au mois contenant aujourd'hui.
  scrollToToday(event) {
    const scroller = event.currentTarget.closest("[data-calendar-scroller]")
    const today = scroller?.querySelector("[data-today]")
    if (!today) return

    const month = today.closest("[data-calendar-month]") || today
    const header = scroller.querySelector("[data-calendar-header]")
    const top = month.getBoundingClientRect().top - scroller.getBoundingClientRect().top
              + scroller.scrollTop - (header?.offsetHeight || 0) - 8
    scroller.scrollTo({ top: Math.max(top, 0), behavior: "smooth" })
  }

  // --- Sélection des jours ---

  pick(event) {
    const iso = event.currentTarget.dataset.date
    if (!iso) return

    const isFirstPick = !this.checkIn || this.checkOut

    if (this.freeDates) {
      // Jours exacts : le 1er clic fixe l'arrivée, le 2e le départ (s'il est après).
      if (isFirstPick || iso <= this.checkIn) {
        this.checkIn = iso
        this.checkOut = null
      } else {
        this.checkOut = iso
      }
    } else if (isFirstPick) {
      this.checkIn = this.arrivalFor(iso)
      this.checkOut = null
    } else {
      const candidate = this.snapForwardToSaturday(iso, this.checkIn)
      if (candidate <= this.checkIn) {
        this.checkIn = this.arrivalFor(iso)
        this.checkOut = null
      } else {
        this.checkOut = candidate
      }
    }

    this.paint()
    if (this.checkIn && this.checkOut) this.fetchQuote()
    else this.hideSummary()
  }

  // Arrivée pour un jour cliqué : le samedi de sa semaine, sauf si ce samedi est déjà
  // passé (semaine en cours commencée) → samedi suivant.
  arrivalFor(iso) {
    const saturday = this.snapBackToSaturday(iso)
    return saturday < this.isoOf(new Date()) ? this.snapForwardToSaturday(iso, null) : saturday
  }

  // Samedi du même jour ou immédiatement antérieur.
  snapBackToSaturday(iso) {
    const d = new Date(`${iso}T00:00:00`)
    const back = (d.getDay() + 1) % 7
    d.setDate(d.getDate() - back)
    return this.isoOf(d)
  }

  // Samedi du même jour ou immédiatement postérieur (pour le départ).
  // Si on tombe exactement sur la date d'arrivée, on saute au samedi suivant.
  snapForwardToSaturday(iso, checkInIso) {
    const d = new Date(`${iso}T00:00:00`)
    let forward = (6 - d.getDay() + 7) % 7
    if (forward === 0 && this.isoOf(d) === checkInIso) forward = 7
    d.setDate(d.getDate() + forward)
    return this.isoOf(d)
  }

  isoOf(d) {
    const y = d.getFullYear()
    const m = String(d.getMonth() + 1).padStart(2, "0")
    const day = String(d.getDate()).padStart(2, "0")
    return `${y}-${m}-${day}`
  }

  paint() {
    this.dayTargets.forEach((el) => {
      const d = el.dataset.date
      const selected = d === this.checkIn || d === this.checkOut
      const inRange = this.checkIn && this.checkOut && d > this.checkIn && d < this.checkOut
      el.classList.toggle("cal-selected", selected)
      el.classList.toggle("cal-range", Boolean(inRange))
    })
  }

  // Re-déclenché quand on change le nombre de voyageurs (la taxe de séjour en dépend).
  guestsChanged() {
    if (this.checkIn && this.checkOut) this.fetchQuote()
  }

  async fetchQuote() {
    const guests = this.hasGuestsTarget ? parseInt(this.guestsTarget.value || "1", 10) : 1
    const free = this.freeDates ? "&free_dates=1" : ""
    const url = `${this.quoteUrlValue}?check_in=${this.checkIn}&check_out=${this.checkOut}&guests=${guests}${free}`
    // Une seule requête en vol : une réponse ancienne ne doit pas écraser la dernière sélection.
    this._quoteAbort?.abort()
    this._quoteAbort = new AbortController()
    let data
    try {
      const res = await fetch(url, { headers: { Accept: "application/json" }, signal: this._quoteAbort.signal })
      data = await res.json()
    } catch (e) {
      if (e.name === "AbortError") return
      return this.showMessage("Impossible de calculer le tarif. Réessayez.")
    }

    if (!data.bookable) return this.showMessage(this.reason(data.reason))

    if (this.hasCheckInTarget) this.checkInTarget.value = this.checkIn
    if (this.hasCheckOutTarget) this.checkOutTarget.value = this.checkOut

    this.quote = data
    const range = `${this.frDate(this.checkIn)} → ${this.frDate(this.checkOut)}`
    if (this.hasNightsTarget) this.nightsTarget.textContent = data.nights
    if (this.hasRecapDatesTarget) this.recapDatesTarget.textContent = range
    if (this.hasRecapNightsTarget) this.recapNightsTarget.textContent = data.nights
    if (this.hasRecapCleaningTarget) this.recapCleaningTarget.textContent = this.euros(data.cleaning_cents)
    if (this.hasRecapTaxTarget) this.recapTaxTarget.textContent = this.euros(data.tax_cents)
    if (this.hasDatesLabelTarget) this.datesLabelTarget.textContent = range
    if (this.hasPickerInfoTarget) this.pickerInfoTarget.classList.remove("hidden")

    if (this.hasAccommodationPlaceholderTarget) {
      this.accommodationPlaceholderTarget.placeholder = `Auto · ${this.euros(data.accommodation_cents)}`
    }
    this.renderAmounts()
    this.syncAccommodationButtons()
    // Pluriel : sur l'accueil, récap / message / bouton existent à la fois dans la page
    // et dans la modale de réservation.
    this.toggleAll(this.summaryTargets, true)
    this.toggleAll(this.messageTargets, false)
    this.toggleAll(this.reserveTargets, true)
    if (this.hasConfirmTarget) this.confirmTarget.disabled = false
    if (this.hasSubmitTarget) this.submitTarget.disabled = false
  }

  // Montants du récapitulatif : tarif du site, ou prix d'hébergement validé par
  // l'admin (total et arrhes recalculés comme côté serveur : hébergement + ménage
  // + taxe de séjour, arrhes = part d'arrhes × hébergement).
  renderAmounts() {
    const q = this.quote
    if (!q) return

    const overridden = this.accommodationOverride !== null && this.accommodationOverride !== q.accommodation_cents
    const accommodation = overridden ? this.accommodationOverride : q.accommodation_cents
    const total = accommodation + q.cleaning_cents + q.tax_cents
    const deposit = overridden ? Math.round(accommodation * this.depositRateValue) : q.deposit_cents

    if (this.hasRecapAccommodationTarget) this.recapAccommodationTarget.textContent = this.euros(accommodation)
    if (this.hasRecapAccommodationSiteTarget) this.recapAccommodationSiteTarget.textContent = this.euros(q.accommodation_cents)
    if (this.hasRecapAccommodationNoteTarget) this.recapAccommodationNoteTarget.classList.toggle("hidden", !overridden)
    if (this.hasTotalTarget) this.totalTarget.textContent = this.euros(total)
    if (this.hasDepositTarget) this.depositTarget.textContent = this.euros(deposit)
    if (this.hasRecapTotalTarget) this.recapTotalTarget.textContent = this.euros(total)
    if (this.hasRecapDepositTarget) this.recapDepositTarget.textContent = this.euros(deposit)
    if (this.hasPickerInfoTarget) {
      this.pickerInfoTarget.textContent = `${q.nights} nuits · ${this.euros(total)} · arrhes ${this.euros(deposit)}`
    }
  }

  // --- Prix d'hébergement saisi à la main (admin) ---

  typedAccommodationCents() {
    if (!this.hasAccommodationPlaceholderTarget) return null
    const raw = this.accommodationPlaceholderTarget.value.trim()
    if (raw === "") return null
    const euros = parseFloat(raw.replace(",", "."))
    return Number.isFinite(euros) && euros >= 0 ? Math.round(euros * 100) : null
  }

  accommodationInput() {
    // Champ vidé : retour au tarif du site, comme on efface un filtre.
    if (this.accommodationPlaceholderTarget.value.trim() === "" && this.accommodationOverride !== null) {
      this.accommodationOverride = null
      this.renderAmounts()
    }
    this.syncAccommodationButtons()
  }

  applyAccommodation(event) {
    if (event) event.preventDefault() // Entrée dans le champ : valide le prix sans soumettre le formulaire
    const cents = this.typedAccommodationCents()
    if (cents === null) return
    this.accommodationOverride = cents
    this.renderAmounts()
    this.syncAccommodationButtons()
  }

  resetAccommodation(event) {
    if (event) event.preventDefault()
    this.accommodationOverride = null
    if (this.hasAccommodationPlaceholderTarget) this.accommodationPlaceholderTarget.value = ""
    this.renderAmounts()
    this.syncAccommodationButtons()
  }

  // « Valider » : saisie différente du prix actuellement appliqué (site ou validé).
  // « × » : un prix différent du site est appliqué, ou une saisie est en cours.
  syncAccommodationButtons() {
    const typed = this.typedAccommodationCents()
    const site = this.quote?.accommodation_cents ?? null
    const applied = this.accommodationOverride ?? site
    const pending = typed !== null && site !== null && typed !== applied
    const modified = this.accommodationOverride !== null || typed !== null
    if (this.hasAccommodationApplyTarget) this.accommodationApplyTarget.classList.toggle("hidden", !pending)
    if (this.hasAccommodationResetTarget) this.accommodationResetTarget.classList.toggle("hidden", !modified)
  }

  hideSummary() {
    this.toggleAll(this.summaryTargets, false)
    this.toggleAll(this.messageTargets, false)
    this.toggleAll(this.reserveTargets, false)
    if (this.hasPickerInfoTarget) this.pickerInfoTarget.classList.add("hidden")
    if (this.hasConfirmTarget) this.confirmTarget.disabled = true
    if (this.hasSubmitTarget) this.submitTarget.disabled = true
  }

  showMessage(text) {
    this.toggleAll(this.summaryTargets, false)
    this.toggleAll(this.reserveTargets, false)
    if (this.hasPickerInfoTarget) this.pickerInfoTarget.classList.add("hidden")
    if (this.hasConfirmTarget) this.confirmTarget.disabled = true
    if (this.hasSubmitTarget) this.submitTarget.disabled = true
    this.messageTargets.forEach((el) => { el.textContent = text })
    this.toggleAll(this.messageTargets, true)
  }

  toggleAll(elements, visible) {
    elements.forEach((el) => el.classList.toggle("hidden", !visible))
  }

  euros(cents) {
    return (cents / 100).toLocaleString("fr-FR", {
      style: "currency",
      currency: "EUR",
      maximumFractionDigits: 0
    })
  }

  frDate(iso) {
    return new Date(`${iso}T00:00:00`).toLocaleDateString("fr-FR", {
      day: "numeric",
      month: "short",
      year: "numeric"
    })
  }

  reason(code) {
    return {
      samedi_requis: "Les arrivées et départs se font le samedi.",
      semaine_commencee: "La semaine en cours a déjà commencé : arrivée possible à partir du prochain samedi.",
      ordre_invalide: "La date de départ doit suivre l'arrivée.",
      semaine_non_tarifee: "Une ou plusieurs semaines ne sont pas ouvertes à la réservation.",
      semaine_indisponible: "Cette semaine est déjà réservée.",
      dates_manquantes: "Choisissez vos dates d'arrivée et de départ."
    }[code] || "Période indisponible."
  }
}
