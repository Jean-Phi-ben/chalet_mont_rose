require "test_helper"

class Beds24::BookingImportTest < ActiveSupport::TestCase
  include ActionMailer::TestHelper
  include ActiveJob::TestHelper

  ROOM = 750_108

  setup do
    ActionMailer::Base.deliveries.clear
    @previous_owner = ENV["MAILER_OWNER_EMAIL"]
    ENV["MAILER_OWNER_EMAIL"] = "owner@example.com"
    @sat = Date.current.next_occurring(:saturday) + 14
    @import = Beds24::BookingImport.new(room_id: ROOM)
  end

  teardown { @previous_owner ? ENV["MAILER_OWNER_EMAIL"] = @previous_owner : ENV.delete("MAILER_OWNER_EMAIL") }

  def airbnb(overrides = {})
    {
      "id" => 96_500_001, "roomId" => ROOM, "status" => "new", "channel" => "airbnb", "apiSource" => "Airbnb.com",
      "apiReference" => "HMABC12345", "arrival" => @sat.iso8601, "departure" => (@sat + 7).iso8601,
      "numAdult" => 6, "numChild" => 2, "firstName" => "Emma", "lastName" => "Larsen",
      "email" => "emma.larsen@guest.airbnb.com", "phone" => "+4512345678",
      "price" => 5098.0, "commission" => 790.19, "comments" => "Arrivée vers 18 h"
    }.merge(overrides)
  end

  test "a new Airbnb booking is imported as a confirmed Airbnb booking, without deposit or tourist tax" do
    assert_no_enqueued_jobs(only: Beds24::PushBookingJob) do
      assert_equal :created, @import.import(airbnb)
    end

    booking = Booking.find_by!(beds24_booking_id: 96_500_001)
    assert booking.source_airbnb?
    assert booking.confirmed?
    assert_equal [ @sat, @sat + 7, 8 ], [ booking.check_in, booking.check_out, booking.guests_count ]
    assert_equal [ "Emma", "Larsen", "HMABC12345" ], [ booking.first_name, booking.last_name, booking.channel_reference ]
    assert_equal [ 509_800, 509_800, 0, 0, 0 ], booking.slice(:total_price_cents, :accommodation_cents, :cleaning_fee_cents,
                                                              :tourist_tax_cents, :deposit_cents).values
    assert_equal 79_019, booking.channel_commission_cents
    assert_nil booking.client, "pas de fiche client pour un voyageur Airbnb"
    assert Booking.unavailable?(@sat, @sat + 7), "les dates sont bloquées sur le site"

    mail = ActionMailer::Base.deliveries.last
    assert_equal [ "owner@example.com" ], mail.to
    assert_match "Nouvelle réservation Airbnb", mail.subject
  end

  test "our own mirrors, family weeks, blocks, other rooms and unknown cancellations are ignored" do
    mirror = Booking.create!(check_in: @sat, check_out: @sat + 7, first_name: "A", last_name: "B", email: "a@b.fr",
                             total_price_cents: 100_000, deposit_cents: 30_000)
    mirror.update_column(:beds24_booking_id, 111)
    WeeklyRate.create!(week_start: @sat + 28, price_cents: 100_000, blocked: true).update_column(:beds24_booking_id, 222)

    assert_equal :ignored, @import.import(airbnb("id" => 111, "apiReference" => "cmr-booking-1", "channel" => ""))
    assert_equal :ignored, @import.import(airbnb("id" => 111)) # même sans référence : l'id est celui d'une résa du site
    assert_equal :ignored, @import.import(airbnb("id" => 222))
    assert_equal :ignored, @import.import(airbnb("id" => 333, "status" => "black"))
    assert_equal :ignored, @import.import(airbnb("id" => 444, "roomId" => 1))
    assert_equal :ignored, @import.import(airbnb("id" => 555, "status" => "cancelled"))
    assert_equal :ignored, @import.import(airbnb("id" => 666, "referer" => Beds24::BookingSync::REFERER, "channel" => "direct", "apiSource" => "Direct"))
    # Beds24 remplace notre referer par « API » : un miroir dont l'id n'aurait pas été mémorisé.
    assert_equal :ignored, @import.import(airbnb("id" => 777, "referer" => "API", "channel" => "direct", "apiSource" => "Direct", "apiReference" => ""))
    assert_equal 1, Booking.count
    assert_empty ActionMailer::Base.deliveries
  end

  test "an Airbnb booking is never mistaken for one of our mirrors" do
    assert_equal :created, @import.import(airbnb("referer" => "API"))
  end

  test "a booking keyed in by hand in Beds24 is imported" do
    assert_equal :created, @import.import(airbnb("channel" => "direct", "apiSource" => "Direct", "referer" => "", "apiReference" => ""))
    assert Booking.find_by!(beds24_booking_id: 96_500_001).source_beds24?
  end

  test "a change of dates updates the booking and tells the owner what changed" do
    @import.import(airbnb)
    ActionMailer::Base.deliveries.clear

    assert_equal :updated, @import.import(airbnb("arrival" => (@sat + 7).iso8601, "departure" => (@sat + 14).iso8601))
    assert_equal @sat + 7, Booking.find_by!(beds24_booking_id: 96_500_001).check_in
    mail = ActionMailer::Base.deliveries.last
    assert_match "Réservation Airbnb modifiée", mail.subject
    assert_match "Arrivée : #{@sat.strftime('%d/%m/%Y')} → #{(@sat + 7).strftime('%d/%m/%Y')}", mail.text_part.body.to_s
  end

  test "re-reading an identical booking changes nothing and sends nothing" do
    @import.import(airbnb)
    ActionMailer::Base.deliveries.clear
    assert_equal :unchanged, @import.import(airbnb)
    assert_empty ActionMailer::Base.deliveries
  end

  test "a cancellation frees the dates and is reported" do
    @import.import(airbnb)
    assert_equal :cancelled, @import.import(airbnb("status" => "cancelled"))
    assert Booking.find_by!(beds24_booking_id: 96_500_001).cancelled?
    assert_not Booking.unavailable?(@sat, @sat + 7)
    assert_match "Réservation Airbnb annulée", ActionMailer::Base.deliveries.last.subject
  end

  test "an overlap with a direct booking or a family week is imported anyway and flagged as a conflict" do
    Booking.create!(check_in: @sat, check_out: @sat + 7, first_name: "Jean", last_name: "Dupont", email: "jean@example.com",
                    total_price_cents: 100_000, deposit_cents: 30_000, status: :confirmed)
    WeeklyRate.create!(week_start: @sat + 7, price_cents: 100_000, blocked: true)

    assert_equal :created, @import.import(airbnb("departure" => (@sat + 14).iso8601))
    mail = ActionMailer::Base.deliveries.last
    assert_match "CONFLIT", mail.subject
    assert_match "Réservation du site de Jean Dupont", mail.text_part.body.to_s
    assert_match "Semaine Famille du #{(@sat + 7).strftime('%d/%m/%Y')}", mail.text_part.body.to_s
  end

  test "a stay that does not start on a Saturday, without email or names, is still imported" do
    assert_equal :created, @import.import(airbnb("arrival" => (@sat + 1).iso8601, "departure" => (@sat + 9).iso8601,
                                                 "email" => "", "firstName" => "", "lastName" => "", "numAdult" => 14))
    booking = Booking.find_by!(beds24_booking_id: 96_500_001)
    assert_equal [ "Voyageur", "Airbnb", nil, 16 ], [ booking.first_name, booking.last_name, booking.email, booking.guests_count ]
  end

  test "a booking made in another channel is imported with the Beds24 source" do
    @import.import(airbnb("channel" => "booking", "apiSource" => "Booking.com"))
    assert Booking.find_by!(beds24_booking_id: 96_500_001).source_beds24?
  end
end
