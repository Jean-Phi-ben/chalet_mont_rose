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

      id = booking_id
      if id.positive?
        ::Beds24::ImportBookingJob.perform_later(id)
      else
        Rails.logger.warn("[Webhooks::Beds24] aucun identifiant de réservation reçu (#{request.content_type})")
      end
      head :ok
    rescue JSON::ParserError
      head :bad_request
    end

    private

    # Version 2 du webhook : JSON { "booking": { "id": … } }. La version 1 (ancien format) est
    # acceptée aussi : identifiant en `bookId` / `bookid` / `id`, en JSON ou en paramètre.
    def booking_id
      body = request.raw_post.presence
      json = body && request.content_mime_type&.json? ? JSON.parse(body) : {}
      json = {} unless json.is_a?(Hash)
      candidates = [ json.dig("booking", "id"), json["bookId"], json["bookid"], json["id"],
                     params[:bookId], params[:bookid], params[:id] ]
      candidates.map(&:to_i).find(&:positive?).to_i
    end
  end
end
