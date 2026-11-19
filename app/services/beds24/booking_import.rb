module Beds24
  # Lot 3 : importe dans le site les réservations prises sur Airbnb (ou un autre canal Beds24).
  #
  # Une réservation Beds24 de la chambre devient une Booking `source: :airbnb` (ou `:beds24`),
  # retrouvée par `beds24_booking_id`. Elle bloque les dates sur le site, apparaît dans l'admin,
  # et chaque création, modification ou annulation est signalée au propriétaire par e-mail,
  # avec les chevauchements éventuels. Elle ne reçoit rien côté voyageur (e-mail, contrat,
  # arrhes, caution) et n'a pas de taxe de séjour : Airbnb la collecte et la reverse.
  #
  # Sont ignorées : nos propres réservations miroir (lot 2 : réservations du site et semaines
  # Famille), les blocages et les simples demandes d'information.
  class BookingImport
    # Statut Beds24 → statut du site. `request` (demande de réservation Airbnb) tient déjà les dates.
    STATUSES = { "confirmed" => :confirmed, "new" => :confirmed, "request" => :confirmed,
                 "cancelled" => :cancelled }.freeze

    # Champs dont la modification est détaillée dans l'e-mail au propriétaire.
    WATCHED = { "check_in" => "Arrivée", "check_out" => "Départ", "guests_count" => "Voyageurs",
                "total_price_cents" => "Montant", "status" => "Statut" }.freeze

    def initialize(room_id: Config.room_id, notify: true)
      @room_id = room_id
      @notify = notify
    end

    # Importe une réservation telle que renvoyée par GET /bookings. Renvoie l'événement :
    # :created, :updated, :cancelled, :unchanged ou :ignored.
    def import(data)
      return :ignored unless importable?(data)

      booking = Booking.find_or_initialize_by(beds24_booking_id: data["id"].to_i)
      return :ignored if booking.persisted? && booking.source_direct?

      status = STATUSES.fetch(data["status"].to_s)
      return :ignored if booking.new_record? && status == :cancelled

      booking.assign_attributes(attributes_from(data, status))
      return :unchanged unless booking.changed?

      event = event_for(booking)
      changes = event == :updated ? describe_changes(booking) : {}
      booking.save!
      notify(booking, event, changes)
      event
    end

    # Une de nos réservations miroir (lot 2) ? Beds24 ne garde ni notre apiReference ni notre
    # referer : il note `referer: "API"` pour toute réservation créée par l'API, c'est-à-dire par
    # le site. Une réservation Airbnb n'est jamais prise pour un miroir : en ignorer une à tort
    # laisserait ses dates libres sur le site.
    def self.own_mirror?(data)
      return false if airbnb?(data)

      data["apiReference"].to_s.start_with?("cmr-") || [ BookingSync::REFERER, "API" ].include?(data["referer"].to_s)
    end

    def self.airbnb?(data)
      data["channel"].to_s.match?(/airbnb/i) || data["apiSource"].to_s.match?(/airbnb/i)
    end

    # Description lisible des réservations et semaines Famille qui chevauchent `booking`.
    def self.conflicts_for(booking)
      return [] unless booking.confirmed?

      stays = Booking.confirmed.where.not(id: booking.id)
                     .where("check_in < ? AND check_out > ?", booking.check_out, booking.check_in)
                     .order(:check_in)
                     .map { |b| "#{b.source_label == 'Site' ? 'Réservation du site' : "Réservation #{b.source_label}"} de #{b.full_name} du #{b.check_in.strftime('%d/%m/%Y')} au #{b.check_out.strftime('%d/%m/%Y')}" }
      family = WeeklyRate.blocked.where("week_start < ? AND week_start + 7 > ?", booking.check_out, booking.check_in)
                         .order(:week_start)
                         .map { |r| "Semaine Famille du #{r.week_start.strftime('%d/%m/%Y')}" }
      stays + family
    end

    private

    def importable?(data)
      return false unless data["roomId"].to_i == @room_id
      return false unless STATUSES.key?(data["status"].to_s) # black, inquiry…
      return false if self.class.own_mirror?(data)
      return false if WeeklyRate.exists?(beds24_booking_id: data["id"].to_i)

      data["arrival"].present? && data["departure"].present?
    end

    def attributes_from(data, status)
      source = self.class.airbnb?(data) ? :airbnb : :beds24
      price_cents = cents(data["price"])
      guests = data["numAdult"].to_i + data["numChild"].to_i
      {
        source: source,
        status: status,
        check_in: Date.parse(data["arrival"].to_s),
        check_out: Date.parse(data["departure"].to_s),
        guests_count: guests.positive? ? guests : nil,
        first_name: data["firstName"].presence || "Voyageur",
        last_name: data["lastName"].presence || Booking::SOURCE_LABELS.fetch(source.to_s),
        email: data["email"].presence,
        phone: data["phone"].presence || data["mobile"].presence,
        message: data["comments"].presence,
        channel_reference: data["apiReference"].presence || data["reference"].presence,
        channel_commission_cents: cents(data["commission"]),
        # Montant brut versé par le voyageur pour les nuits, ménage compris (intégré au prix de nuit).
        # Ni arrhes ni taxe de séjour : le canal encaisse, et collecte la taxe lui-même.
        total_price_cents: price_cents,
        accommodation_cents: price_cents,
        cleaning_fee_cents: 0,
        tourist_tax_cents: 0,
        deposit_cents: 0
      }
    end

    def cents(value)
      value.present? ? (BigDecimal(value.to_s) * 100).round.to_i : 0
    end

    def event_for(booking)
      return :created if booking.new_record?
      return :cancelled if booking.status_changed? && booking.cancelled?

      :updated
    end

    def describe_changes(booking)
      WATCHED.each_with_object({}) do |(attribute, label), out|
        next unless booking.attribute_changed?(attribute)

        before, after = booking.changes.fetch(attribute)
        out[label] = [ display(attribute, before), display(attribute, after) ]
      end
    end

    def display(attribute, value)
      case attribute
      when "check_in", "check_out" then value&.strftime("%d/%m/%Y")
      when "total_price_cents"     then value && format("%.2f €", value / 100.0).sub(".00", "").tr(".", ",")
      when "status"                then { "confirmed" => "confirmée", "cancelled" => "annulée" }.fetch(value.to_s, value.to_s)
      else value.to_s
      end
    end

    def notify(booking, event, changes)
      return unless @notify
      # Seuls les changements visibles (dates, statut, voyageurs, montant) méritent un e-mail.
      return if event == :updated && changes.empty?

      BookingMailer.dispatch(:channel_booking_to_owner, booking, event: event, changes: changes,
                                                                 conflicts: self.class.conflicts_for(booking))
    rescue StandardError => e
      Rails.logger.error("[Beds24::BookingImport] e-mail propriétaire non envoyé (booking=#{booking.id}) : #{e.class} #{e.message}")
    end
  end
end
