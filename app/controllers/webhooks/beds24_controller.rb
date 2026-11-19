module Webhooks
  # Webhook de réservation Beds24 (lot 3), à régler dans Beds24 > Settings > Properties >
  # Access > Booking Webhook :
  #   URL           : https://www.chaletmontrose.fr/webhooks/beds24 (hôte canonique, sans redirection)
  #   Custom header : X-Beds24-Secret: <BEDS24_WEBHOOK_SECRET>
  # Beds24 n'y signe rien : le secret partagé dans l'en-tête authentifie l'appel. Le contenu
  # n'est pas utilisé tel quel, la réservation est relue dans l'API (Beds24::ImportBookingJob).
  class Beds24Controller < ApplicationController
    allow_unauthenticated_access
    skip_before_action :verify_authenticity_token

    def create
      secret = ::Beds24::Config.webhook_secret
      return head(:not_found) if secret.blank?
      return head(:forbidden) unless ActiveSupport::SecurityUtils.secure_compare(request.headers["X-Beds24-Secret"].to_s, secret)

      id = JSON.parse(request.raw_post).dig("booking", "id")
      ::Beds24::ImportBookingJob.perform_later(id.to_i) if id.to_i.positive?
      head :ok
    rescue JSON::ParserError
      head :bad_request
    end
  end
end
