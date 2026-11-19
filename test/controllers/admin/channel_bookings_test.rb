require "test_helper"

# Les pages de l'admin s'affichent avec une réservation Airbnb, qui y est signalée comme telle
# et n'offre aucune action réservée aux réservations du site.
class Admin::ChannelBookingsTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as(User.create!(email_address: "admin@example.com", password: "motdepasse"))
    sat = Date.current.next_occurring(:saturday) + 7
    @airbnb = Booking.create!(source: :airbnb, status: :confirmed, check_in: sat, check_out: sat + 7,
                              first_name: "Emma", last_name: "Larsen", guests_count: 8,
                              total_price_cents: 509_800, accommodation_cents: 509_800, deposit_cents: 0,
                              channel_reference: "HMABC12345", channel_commission_cents: 79_019,
                              beds24_booking_id: 96_500_001)
  end

  test "the booking list shows the Airbnb badge" do
    get admin_bookings_url
    assert_response :success
    assert_select "span[title^='Réservation Airbnb']", text: /Airbnb/
  end

  test "the booking page explains the Airbnb booking and offers no direct-booking action" do
    get admin_booking_url(@airbnb)
    assert_response :success
    assert_select "[data-channel-booking]", text: /HMABC12345/
    assert_select "[data-channel-booking]", text: /790,19/
    assert_select "a[href='#{edit_admin_booking_path(@airbnb)}']", count: 0
    assert_select "form[action='#{cancel_admin_booking_path(@airbnb)}']", count: 0
    assert_select "form[action='#{admin_booking_path(@airbnb)}']", count: 0
  end

  test "direct-booking actions are refused on an Airbnb booking" do
    patch cancel_admin_booking_url(@airbnb)
    assert @airbnb.reload.confirmed?
    get edit_admin_booking_url(@airbnb)
    assert_not_equal 200, response.status
  end

  test "the dashboard and the invoice list still render" do
    get admin_root_url
    assert_response :success
    get admin_invoices_url
    assert_response :success
  end
end
