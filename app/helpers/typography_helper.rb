# Typographie française : espaces insécables et accords.
module TypographyHelper
  NBSP = " ".freeze

  # Espace insécable avant « : ; ? ! » et dans « 30 % », « 260 m² ».
  def nbsp_punct(text)
    text.to_s
        .gsub(/ ([:;?!])/, "#{NBSP}\\1")
        .gsub(/(\d) (%|m²|€)/, "\\1#{NBSP}\\2")
  end

  # « 1 nuit », « 2 nuits ». Pluriel régulier par défaut.
  def fr_plural(count, singular, plural = "#{singular}s")
    "#{count} #{count.to_i > 1 ? plural : singular}"
  end

  # Durée d'un séjour : « 2 semaines · 14 nuits » pour un séjour samedi → samedi,
  # « 3 nuits » pour un séjour aux dates libres (les semaines n'y ont pas de sens).
  # `with_nights: false` : uniquement les semaines (ou les nuits à défaut).
  def fr_stay_duration(booking, separator: " · ", with_nights: true)
    nights = fr_plural(booking.nights, "nuit")
    return nights unless booking.weekly_stay?

    weeks = fr_plural(booking.weeks, "semaine")
    with_nights ? "#{weeks}#{separator}#{nights}" : weeks
  end
end
