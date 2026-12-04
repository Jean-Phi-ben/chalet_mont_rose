class Admin::BookingsController < Admin::BaseController
  before_action :set_booking, only: %i[show edit update confirm reject cancel destroy send_balance_reminder resend_email unlock_contract]

  # Emails transactionnels renvoyables depuis la fiche réservation :
  #   - confirmation     : facture arrhes + lien contrat + lien caution
  #   - signed_contract  : PDF du contrat signé
  #   - balance_reminder : rappel de solde + facture solde + contrat signé + conditions/livret
  RESENDABLE_MAILER_ACTIONS = %w[confirmation signed_contract balance_reminder].freeze

  def index
    @archived_mode = false
    list_bookings(Booking.where("check_out >= ?", Date.current))
  end

  def archived
    @archived_mode = true
    list_bookings(Booking.where("check_out < ?", Date.current))
    render :index
  end

  def show
    authorize @booking
    @conflicts   = @booking.conflicting_bookings
    @email_logs  = EmailLog.where(booking_id: @booking.id).recent
    @planned_emails = BookingEmailPlanner.for(@booking)
  end

  def new
    @booking = Booking.new
    authorize @booking
  end

  # Devis JSON du calendrier de saisie admin : comme le devis public, mais sans contrainte
  # d'arrivée au plus tôt et avec les dates libres possibles (`free_dates=1`).
  def quote
    authorize Booking, :new?
    render json: Pricing.quote(parse_date(params[:check_in]), parse_date(params[:check_out]),
                               guests_count: params[:guests].to_i.clamp(1, 12),
                               free_dates: params[:free_dates] == "1")
  end

  def create
    @booking = Booking.new(booking_params)
    authorize @booking
    compute_pricing(@booking,
                    override: params.dig(:booking, :accommodation_euros).presence,
                    cleaning_override: params.dig(:booking, :cleaning_fee_euros).presence)

    if @booking.errors.empty? && @booking.save
      redirect_to admin_booking_path(@booking), notice: "Réservation créée."
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
    authorize @booking
  end

  def update
    authorize @booking
    @booking.assign_attributes(booking_params)
    if recalculation_requested?
      compute_pricing(@booking,
                      override: params.dig(:booking, :accommodation_euros).presence,
                      cleaning_override: params.dig(:booking, :cleaning_fee_euros).presence,
                      deposit_override: params.dig(:booking, :deposit_euros).presence)
    else
      keep_recorded_amounts
    end

    if @booking.errors.empty? && @booking.save
      GenerateInvoiceJob.perform_now(@booking) if @booking.confirmed? && @booking.invoices.any?
      redirect_to admin_booking_path(@booking), notice: "Réservation mise à jour."
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def confirm
    authorize @booking
    unless @booking.update(status: :confirmed)
      redirect_to admin_booking_path(@booking), alert: @booking.errors.full_messages.to_sentence and return
    end

    # À la confirmation : facture des arrhes + contrat à signer.
    # La caution Swikly est créée plus tard, en même temps que le rappel solde J-10.
    warnings = []
    GenerateInvoiceJob.perform_now(@booking)
    begin
      SendContractJob.perform_now(@booking)
    rescue StandardError => e
      warnings << "contrat : #{e.message}"
    end

    begin
      BookingMailer.dispatch(:confirmation, @booking)
    rescue StandardError => e
      warnings << "email de confirmation : #{e.message}"
    end

    if warnings.empty?
      redirect_to admin_booking_path(@booking),
                  notice: "Réservation confirmée — email envoyé (facture arrhes + lien signature)."
    else
      redirect_to admin_booking_path(@booking),
                  alert: "Réservation confirmée. Étapes en échec : #{warnings.join(' · ')}"
    end
  end

  def reject
    authorize @booking
    if @booking.update(status: :rejected)
      begin
        BookingMailer.dispatch(:rejected, @booking)
        redirect_to admin_booking_path(@booking), notice: "Demande refusée — le client a été notifié."
      rescue StandardError => e
        redirect_to admin_booking_path(@booking),
                    alert: "Demande refusée, mais l'email n'a pas pu être envoyé : #{e.message}"
      end
    else
      redirect_to admin_booking_path(@booking), alert: @booking.errors.full_messages.to_sentence
    end
  end

  def cancel
    authorize @booking
    if @booking.update(status: :cancelled)
      redirect_to admin_booking_path(@booking), notice: "Réservation annulée."
    else
      redirect_to admin_booking_path(@booking), alert: @booking.errors.full_messages.to_sentence
    end
  end

  # Envoi manuel du rappel solde (utile quand le job récurrent n'a pas tourné
  # ou que la date J-10 est dépassée pour ce booking).
  def send_balance_reminder
    authorize @booking, :send_balance_reminder?
    # La caution Swikly est créée à ce moment-là (avant le rappel) pour que
    # le lien de dépôt soit inclus dans l'email.
    begin
      CreateCautionJob.perform_now(@booking)
    rescue SwiklyProvider::Error => e
      Rails.logger.warn "[send_balance_reminder] caution : #{e.message}"
    end
    BookingMailer.dispatch(:balance_reminder, @booking)
    @booking.balance_invoice&.update!(balance_reminder_sent_at: Time.current)
    redirect_to admin_booking_path(@booking), notice: "Rappel solde envoyé (facture solde + caution + livret)."
  rescue StandardError => e
    redirect_to admin_booking_path(@booking),
                alert: "Échec de l'envoi du rappel : #{e.message}"
  end

  # Renvoie un email déjà émis (avec attachments régénérés depuis l'état
  # courant de la résa). Limité à un set blanc d'actions du BookingMailer.
  def resend_email
    authorize @booking, :send_balance_reminder?
    action = params[:mailer_action].to_s
    unless RESENDABLE_MAILER_ACTIONS.include?(action)
      redirect_to admin_booking_path(@booking), alert: "Action email inconnue." and return
    end

    BookingMailer.dispatch(action.to_sym, @booking)
    redirect_to admin_booking_path(@booking), notice: "Email « #{EmailLog::LABELS.fetch([ "BookingMailer", action ], action)} » renvoyé."
  rescue StandardError => e
    redirect_to admin_booking_path(@booking), alert: "Échec du renvoi : #{e.message}"
  end

  # Signature verrouillée (trop de codes faux ou d'envois) : remise à zéro par l'admin.
  def unlock_contract
    authorize @booking
    @booking.contract.unlock_otp!
    redirect_to admin_booking_path(@booking), notice: "Signature débloquée : le client peut redemander un code."
  end

  def destroy
    authorize @booking
    if @booking.destroy
      redirect_to admin_bookings_path, notice: "Demande de réservation supprimée."
    else
      redirect_to admin_booking_path(@booking), alert: @booking.errors.full_messages.to_sentence
    end
  end

  private

  # Recalcul complet (tarifs hebdomadaires + paramètres en cours) uniquement si les
  # dates changent ou si l'admin le demande. Sinon les montants enregistrés — y
  # compris ceux saisis à la main — sont conservés (corriger un téléphone ne doit
  # pas réécrire un prix négocié).
  def recalculation_requested?
    params.dig(:booking, :recalculate) == "1" || @booking.check_in_changed? || @booking.check_out_changed?
  end

  def keep_recorded_amounts
    if @booking.guests_count_changed?
      @booking.tourist_tax_cents = BookingSetting.current.tourist_tax_per_person_per_night_cents *
                                   @booking.guests_count.to_i * @booking.nights
    end
    manual_deposit = params.dig(:booking, :deposit_euros).presence
    deposit_override = if manual_deposit
      (manual_deposit.to_d * 100).round
    elsif @booking.accommodation_cents_changed?
      nil # hébergement ressaisi : arrhes recalculées au ratio en vigueur
    else
      @booking.deposit_cents
    end
    @booking.recompute_total(deposit_override: deposit_override)
  end

  def set_booking
    @booking = Booking.find(params[:id])
  end

  def booking_params
    params.require(:booking).permit(:check_in, :check_out, :guests_count,
                                    :first_name, :last_name, :email, :phone, :message,
                                    :address, :accommodation_euros, :cleaning_fee_euros, :deposit_euros,
                                    :free_dates)
  end

  # Applique le devis et le décompte. Overrides admin facultatifs pour hébergement / ménage / arrhes.
  def compute_pricing(booking, override: nil, cleaning_override: nil, deposit_override: nil)
    return unless booking.valid?

    quote = Pricing.quote(booking.check_in, booking.check_out,
                          guests_count: booking.guests_count.to_i, except_id: booking.id,
                          free_dates: booking.free_dates?)
    unless quote[:bookable]
      booking.errors.add(:base, "Période indisponible : #{quote_reason(quote[:reason])}.")
      return
    end

    booking.accommodation_cents = quote[:accommodation_cents] unless override
    cleaning_cents = cleaning_override.present? ? (cleaning_override.to_d * 100).round : nil
    deposit_cents  = deposit_override.present?  ? (deposit_override.to_d * 100).round  : nil
    booking.apply_breakdown!(cleaning_override_cents: cleaning_cents, deposit_override_cents: deposit_cents)
  end

  # Charge la liste (active ou archivée) en appliquant chips de statut + tri +
  # filtre par période (params :from / :to au format YYYY-MM-DD).
  def list_bookings(base_scope)
    authorize Booking, :index?
    scope = policy_scope(Booking).merge(base_scope)
    scope = scope.where(status: params[:status]) if Booking.statuses.key?(params[:status].to_s)
    @from = parse_date(params[:from])
    @to   = parse_date(params[:to])
    scope = scope.where("check_out >= ?", @from) if @from
    scope = scope.where("check_in <= ?", @to)   if @to
    @status_counts = policy_scope(Booking).merge(base_scope).group(:status).count
    # Eager loading pour éviter N+1 sur les pastilles paiements / docs.
    @bookings = scope.includes(:contract, :caution, invoices: { pdf_attachment: :blob }).order(sort_clause)
  end

  def parse_date(value)
    Date.parse(value.to_s)
  rescue StandardError
    nil
  end

  # Tri demandé via les en-têtes cliquables (Demande / Période).
  # Défaut : tri par période ascendante (séjours à venir d'abord).
  def sort_clause
    sort = params[:sort].presence || "check_in"
    dir  = params[:dir].presence || (sort == "check_in" ? "asc" : "desc")
    direction = dir == "asc" ? "ASC" : "DESC"
    case sort
    when "check_in" then "check_in #{direction}, created_at DESC"
    else                 "created_at #{direction}"
    end
  end

  def quote_reason(code)
    {
      "samedi_requis"        => "les dates doivent être des samedis (ou cochez « Dates libres »)",
      "ordre_invalide"       => "la date de départ doit suivre l'arrivée",
      "semaine_non_tarifee"  => "une ou plusieurs semaines ne sont pas tarifées",
      "semaine_indisponible" => "la période chevauche une réservation confirmée"
    }.fetch(code, "période invalide")
  end
end
