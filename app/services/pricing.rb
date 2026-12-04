# Calculs de tarification — location à la semaine, du samedi au samedi.
# Tous les montants sont en centimes.
class Pricing
  def self.deposit_rate
    # `.presence` : une variable définie mais vide ne doit pas donner 0 € d'arrhes.
    (ENV["DEPOSIT_RATE"].presence || "0.30").to_f
  end

  # Samedi de début de la semaine contenant `date` (samedi le plus proche, <= date).
  def self.week_start_for(date)
    date - ((date.wday - 6) % 7)
  end

  # Tarif (WeeklyRate) de la semaine contenant `date`, ou nil.
  def self.rate_for(date)
    WeeklyRate.find_by(week_start: week_start_for(date))
  end

  # Prix indicatif par nuit pour le jour donné, ou nil si non tarifé.
  def self.nightly_cents_for(date)
    rate_for(date)&.nightly_cents
  end

  # { date => prix par nuit } pour chaque jour de [from, to] en UNE requête
  # (le calendrier affiche ~400 jours : une requête par jour serait prohibitif).
  def self.nightly_cents_by_date(from, to)
    first_week = week_start_for(from)
    by_week = WeeklyRate.where(week_start: first_week..to).index_by(&:week_start)
    (from..to).each_with_object({}) do |date, hash|
      rate = by_week[week_start_for(date)]
      hash[date] = rate&.nightly_cents
    end
  end

  # Séjour à la semaine : arrivée et départ un samedi (donc un nombre entier de semaines).
  def self.weekly_stay?(check_in, check_out)
    check_in.saturday? && check_out.saturday?
  end

  # Nombre de forfaits ménage : un par semaine pour un séjour à la semaine, un seul pour
  # un séjour aux dates libres (saisi par l'admin), quelle que soit sa durée.
  def self.cleaning_units(check_in, check_out)
    weekly_stay?(check_in, check_out) ? (check_out - check_in).to_i / 7 : 1
  end

  # Devis pour une période. Renvoie un hash sérialisable en JSON.
  # `guests_count` est utilisé pour la taxe de séjour.
  # `except_id` permet d'exclure une réservation existante (utile à l'admin lors d'un édit).
  # `earliest_check_in` : arrivée au plus tôt (côté client : aujourd'hui, donc pas de semaine
  # déjà commencée). Absent côté admin, qui peut saisir un séjour passé ou en cours.
  # `free_dates` (admin uniquement) : arrivée et départ n'importe quel jour. L'hébergement est
  # alors calculé au prorata des tarifs hebdomadaires (prix de la semaine ÷ 7 par nuit) et le
  # ménage compté une fois pour le séjour.
  def self.quote(check_in, check_out, guests_count: 1, except_id: nil, earliest_check_in: nil, free_dates: false)
    return { bookable: false, reason: "dates_manquantes" } if check_in.nil? || check_out.nil?
    return { bookable: false, reason: "samedi_requis" } unless free_dates || weekly_stay?(check_in, check_out)
    return { bookable: false, reason: "ordre_invalide" } unless check_out > check_in
    return { bookable: false, reason: "semaine_commencee" } if earliest_check_in && check_in < earliest_check_in

    # Nuits passées dans chaque semaine tarifaire (samedi → samedi) touchée par le séjour.
    nights_by_week = (check_in...check_out).group_by { |day| week_start_for(day) }.transform_values(&:size)
    rates = WeeklyRate.where(week_start: nights_by_week.keys).index_by(&:week_start)

    return { bookable: false, reason: "semaine_non_tarifee" } if nights_by_week.keys.any? { |ws| rates[ws].nil? }
    return { bookable: false, reason: "semaine_indisponible" } if Booking.unavailable?(check_in, check_out, except_id: except_id)

    nights  = (check_out - check_in).to_i
    setting = BookingSetting.current

    accommodation_cents = nights_by_week.sum do |week_start, week_nights|
      price = rates[week_start].price_cents
      week_nights == 7 ? price : (price * week_nights / 7.0).round
    end
    cleaning_cents      = setting.cleaning_fee_cents * cleaning_units(check_in, check_out)
    tax_cents           = setting.tourist_tax_per_person_per_night_cents * guests_count.to_i * nights
    total_cents         = accommodation_cents + cleaning_cents + tax_cents

    {
      bookable: true,
      check_in: check_in.iso8601,
      check_out: check_out.iso8601,
      weekly: weekly_stay?(check_in, check_out),
      weeks: weekly_stay?(check_in, check_out) ? nights / 7 : nil,
      nights: nights,
      accommodation_cents: accommodation_cents,
      cleaning_cents: cleaning_cents,
      tax_cents: tax_cents,
      total_cents: total_cents,
      deposit_cents: (accommodation_cents * deposit_rate).round
    }
  end
end
