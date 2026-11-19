module Beds24
  # Importe une réservation Beds24 signalée par le webhook (Webhooks::Beds24Controller).
  # Le contenu du webhook n'est pas utilisé : la réservation est relue dans l'API, qui fait foi.
  class ImportBookingJob < ApplicationJob
    queue_as :default
    retry_on Beds24::Client::Error, wait: :polynomially_longer, attempts: 5

    def perform(beds24_booking_id)
      return unless Config.enabled?

      import = BookingImport.new
      Client.new.bookings(room_id: Config.room_id, id: beds24_booking_id).each do |data|
        event = import.import(data)
        Rails.logger.info("Beds24 : réservation #{data['id']} (#{data['channel']}) → #{event}")
      end
    end
  end
end
