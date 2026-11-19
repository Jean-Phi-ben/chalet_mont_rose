module Beds24
  # Filet de sécurité du webhook (recurring.yml, toutes les 15 minutes) : relit les réservations
  # Beds24 modifiées depuis le dernier passage et les importe. Rattrape un webhook perdu, et les
  # changements que Beds24 ne signale pas par webhook (montant, voyageurs, nom…).
  class PullBookingsJob < ApplicationJob
    queue_as :default

    LAST_RUN_KEY = "beds24/pull_bookings/last_run_at".freeze
    FIRST_RUN_WINDOW = 2.days    # sans trace du dernier passage (cache vidé, 1er lancement)
    OVERLAP = 5.minutes          # marge contre les décalages d'horloge

    def perform
      return unless Config.enabled?

      started_at = Time.current
      since = (Rails.cache.read(LAST_RUN_KEY) || (started_at - FIRST_RUN_WINDOW)) - OVERLAP

      import = BookingImport.new
      events = Client.new.bookings(room_id: Config.room_id, modified_from: since).map { |data| import.import(data) }
      Rails.cache.write(LAST_RUN_KEY, started_at)

      changed = events.tally.except(:unchanged, :ignored)
      Rails.logger.info("Beds24 : réservations relues depuis #{since.utc.iso8601}, #{changed.presence || 'aucun changement'}")
    end
  end
end
