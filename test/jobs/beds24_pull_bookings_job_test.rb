require "test_helper"

class Beds24PullBookingsJobTest < ActiveJob::TestCase
  include ActiveSupport::Testing::TimeHelpers

  setup do
    @previous = ENV.slice("BEDS24_REFRESH_TOKEN", "BEDS24_ROOM_ID", "STAGING")
    ENV["BEDS24_REFRESH_TOKEN"] = "refresh"
    ENV["BEDS24_ROOM_ID"] = "42"
    ENV.delete("STAGING")
    @sat = Date.current.next_occurring(:saturday) + 7
  end

  teardown do
    %w[BEDS24_REFRESH_TOKEN BEDS24_ROOM_ID STAGING].each { |k| @previous.key?(k) ? ENV[k] = @previous[k] : ENV.delete(k) }
  end

  def fake_client(bookings, calls)
    fake = Object.new
    fake.define_singleton_method(:bookings) { |**kwargs| calls << kwargs; bookings }
    fake
  end

  test "imports the bookings modified since the last run, with a safety overlap" do
    travel_to Time.zone.local(2026, 11, 20, 10, 0) do
      Rails.cache.write(Beds24::PullBookingsJob::LAST_RUN_KEY, 15.minutes.ago)
      calls = []
      data = { "id" => 7, "roomId" => 42, "status" => "confirmed", "channel" => "airbnb", "arrival" => @sat.iso8601,
               "departure" => (@sat + 7).iso8601, "firstName" => "Emma", "lastName" => "Larsen", "price" => 3000 }
      Beds24::Client.stub_new(fake_client([ data ], calls)) { Beds24::PullBookingsJob.perform_now }

      assert_equal [ { room_id: 42, modified_from: 20.minutes.ago } ], calls
      assert Booking.find_by!(beds24_booking_id: 7).source_airbnb?
      assert_equal Time.current, Rails.cache.read(Beds24::PullBookingsJob::LAST_RUN_KEY)
    end
  end

  test "the first run looks two days back" do
    travel_to Time.zone.local(2026, 11, 20, 10, 0) do
      calls = []
      Beds24::Client.stub_new(fake_client([], calls)) { Beds24::PullBookingsJob.perform_now }
      assert_equal 2.days.ago - 5.minutes, calls.first[:modified_from]
    end
  end
end
