class BookingPolicy < ApplicationPolicy
  def index?   = admin?
  def show?    = admin?
  def new?     = admin?
  def create?  = admin?
  # Une réservation Airbnb est gérée sur Airbnb (dates, statut, paiement) : ni modification,
  # ni confirmation, ni annulation, ni e-mail au voyageur, ni suppression depuis le site.
  def edit?    = direct? && !record.amounts_locked?
  def update?  = direct? && !record.amounts_locked?
  # Seule une demande en attente se confirme (pas de reconfirmation d'une refusée/annulée).
  def confirm?           = direct? && record.pending?
  def reject?            = direct? && record.pending?
  def cancel?            = direct? && record.confirmed?
  def send_balance_reminder? = direct? && record.confirmed?
  # Déblocage de la signature verrouillée (trop d'essais / d'envois de code).
  def unlock_contract?    = direct? && record.contract&.status_sent? && record.contract.otp_locked?
  # Jamais une réservation confirmée, facturée ou au contrat signé.
  def destroy?           = direct? && !record.confirmed? && record.deletable?
  def archive_invoicing? = admin? && record.is_a?(Booking) && !record.invoicing_archived? && record.balance_invoice&.payment_received?

  private

  # Réservation prise sur le site (pas importée d'Airbnb ou d'un autre canal).
  def direct? = admin? && record.is_a?(Booking) && record.source_direct?
end
