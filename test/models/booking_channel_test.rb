require "test_helper"

# Une réservation Airbnb ne doit jamais rien déclencher côté voyageur ni repartir vers Beds24.
class BookingChannelTest < ActiveSupport::TestCase
  include ActionMailer::TestHelper
  include ActiveJob::TestHelper

  setup do
    ActionMailer::Base.deliveries.clear
    @sat = Date.current.next_occurring(:saturday) + 7
    @previous = ENV.slice("BEDS24_REFRESH_TOKEN", "BEDS24_ROOM_ID", "STAGING")
    ENV["BEDS24_REFRESH_TOKEN"] = "refresh"
    ENV["BEDS24_ROOM_ID"] = "42"
    ENV.delete("STAGING")
    @airbnb = Booking.create!(source: :airbnb, status: :confirmed, check_in: @sat, check_out: @sat + 7,
                              first_name: "Emma", last_name: "Larsen", email: "emma@guest.airbnb.com",
                              guests_count: 8, total_price_cents: 509_800, accommodation_cents: 509_800,
                              deposit_cents: 0, tourist_tax_cents: 0, beds24_booking_id: 96_500_001)
  end

  teardown do
    %w[BEDS24_REFRESH_TOKEN BEDS24_ROOM_ID STAGING].each { |k| @previous.key?(k) ? ENV[k] = @previous[k] : ENV.delete(k) }
  end

  test "client-facing emails are never sent for an Airbnb booking" do
    BookingMailer::CLIENT_ACTIONS.excluding(:contract_otp).each do |action|
      assert_nil BookingMailer.dispatch(action, @airbnb)
    end
    assert_nil BookingMailer.dispatch(:contract_otp, @airbnb, otp_code: "123456")
    assert_empty ActionMailer::Base.deliveries
    assert_equal 0, EmailLog.count
  end

  test "the balance reminder job skips Airbnb bookings" do
    BalanceReminderJob.perform_now(target_date: @sat + 1)
    assert_empty ActionMailer::Base.deliveries
  end

  test "changing or deleting an Airbnb booking is never sent back to Beds24" do
    assert_no_enqueued_jobs(only: [ Beds24::PushBookingJob, Beds24::CancelBookingJob ]) do
      @airbnb.update!(guests_count: 10, total_price_cents: 520_000)
      @airbnb.update!(status: :cancelled)
      @airbnb.destroy!
    end
  end

  test "the admin can neither confirm, cancel, edit, email nor delete an Airbnb booking" do
    admin = User.create!(email_address: "admin@example.com", password: "motdepasse")
    policy = BookingPolicy.new(admin, @airbnb)
    %i[edit? update? confirm? reject? cancel? send_balance_reminder? destroy?].each do |action|
      assert_not policy.public_send(action), "#{action} devrait être refusé"
    end
    assert policy.show?
  end

  test "Airbnb bookings stay out of the tourist tax and of the guest account" do
    assert_equal 0, TouristTaxPeriod.new(season: "winter", year: @sat.year).tax_total_cents
    assert_not_includes Booking.source_direct, @airbnb
  end
end
