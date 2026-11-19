class AddChannelFieldsToBookings < ActiveRecord::Migration[8.1]
  def change
    # Origine de la réservation : 0 = site (directe), 1 = Airbnb, 2 = autre canal Beds24.
    # Les réservations Airbnb sont importées depuis Beds24 (lot 3) et ne reçoivent ni
    # e-mail client, ni contrat, ni arrhes, ni caution, ni taxe de séjour.
    add_column :bookings, :source, :integer, default: 0, null: false
    add_index  :bookings, :source
    # Code de réservation du canal (ex. HMABC123 pour Airbnb) et commission prélevée.
    add_column :bookings, :channel_reference, :string
    add_column :bookings, :channel_commission_cents, :integer
    # Un voyageur Airbnb peut ne pas avoir d'e-mail transmis.
    change_column_null :bookings, :email, true
  end
end
