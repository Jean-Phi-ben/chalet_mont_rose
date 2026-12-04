# Pastilles et libellés de statut, partagés entre l'admin et l'espace client.
module StatusHelper
  BOOKING_STATUSES = {
    "pending"   => { label: "En attente", long: "En attente de validation", cls: "bg-amber-50 text-amber-700 border-amber-200" },
    "confirmed" => { label: "Confirmée",  long: "Confirmée",                 cls: "bg-emerald-50 text-emerald-700 border-emerald-200" },
    "rejected"  => { label: "Refusée",    long: "Refusée",                   cls: "bg-rose-50 text-rose-700 border-rose-200" },
    "cancelled" => { label: "Annulée",    long: "Annulée",                   cls: "bg-stone-100 text-stone-600 border-stone-200" }
  }.freeze

  CAUTION_STATUSES = {
    "pending"  => "En attente de dépôt",
    "accepted" => "Déposée",
    "released" => "Libérée",
    "captured" => "Encaissée",
    "declined" => "Refusée"
  }.freeze

  def booking_status_label(status, long: false)
    entry = BOOKING_STATUSES.fetch(status.to_s, BOOKING_STATUSES["pending"])
    long ? entry[:long] : entry[:label]
  end

  def booking_status_classes(status)
    BOOKING_STATUSES.fetch(status.to_s, BOOKING_STATUSES["pending"])[:cls]
  end

  # <span> pastille complète.
  def booking_status_badge(booking, long: false, size: :sm, class_name: nil)
    base = size == :lg ? "text-xs px-3 py-1" : "text-[11px] px-2.5 py-0.5"
    tag.span(booking_status_label(booking.status, long: long),
             class: [ base, "uppercase tracking-widest rounded-full border", booking_status_classes(booking.status), class_name ].compact.join(" "))
  end

  # Pastille d'origine, seulement pour une réservation importée d'un canal (Airbnb…) :
  # une réservation du site n'en a pas, pour que l'exception saute aux yeux.
  def booking_source_badge(booking, size: :sm, class_name: nil)
    return unless booking.from_channel?

    base = size == :lg ? "text-xs px-3 py-1" : "text-[11px] px-2.5 py-0.5"
    colors = booking.source_airbnb? ? "bg-rose-500 text-white border-rose-500" : "bg-sky-50 text-sky-700 border-sky-200"
    tag.span(class: [ base, "inline-flex items-center gap-1 uppercase tracking-widest rounded-full border font-medium", colors, class_name ].compact.join(" "),
             title: "Réservation #{booking.source_label}, gérée sur #{booking.source_label}") do
      safe_join([ tag.i(class: booking.source_airbnb? ? "fa-brands fa-airbnb" : "fa-solid fa-plug"), booking.source_label ], " ")
    end
  end

  # Couleur et icône de la pastille d'origine, par source de réservation (une nouvelle source,
  # Abritel par exemple, n'a qu'à s'ajouter ici ; à défaut elle prend le style « autre canal »).
  BOOKING_ORIGIN_STYLES = {
    "direct" => { colors: "bg-stone-800 text-white border-stone-800", icon: "fa-solid fa-house" },
    "airbnb" => { colors: "bg-rose-500 text-white border-rose-500", icon: "fa-brands fa-airbnb" }
  }.freeze
  BOOKING_ORIGIN_DEFAULT_STYLE = { colors: "bg-sky-50 text-sky-700 border-sky-200", icon: "fa-solid fa-plug" }.freeze

  # Pastille d'origine toujours affichée, réservation du site comprise (grille des tarifs).
  def booking_origin_badge(booking)
    style = BOOKING_ORIGIN_STYLES.fetch(booking.source, BOOKING_ORIGIN_DEFAULT_STYLE)
    tag.span(class: "text-[10px] px-2 py-0.5 inline-flex items-center gap-1 uppercase tracking-widest rounded-full border font-medium #{style[:colors]}") do
      safe_join([ tag.i(class: style[:icon], "aria-hidden": true), booking.source_label ], " ")
    end
  end

  def caution_status_label(caution)
    return "Caution non créée" unless caution

    "Caution : #{CAUTION_STATUSES.fetch(caution.status.to_s, caution.status.to_s.humanize).downcase}"
  end
end
