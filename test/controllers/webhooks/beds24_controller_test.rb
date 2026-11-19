require "test_helper"

class Webhooks::Beds24ControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  def with_secret(value)
    previous = ENV["BEDS24_WEBHOOK_SECRET"]
    value ? ENV["BEDS24_WEBHOOK_SECRET"] = value : ENV.delete("BEDS24_WEBHOOK_SECRET")
    yield
  ensure
    previous ? ENV["BEDS24_WEBHOOK_SECRET"] = previous : ENV.delete("BEDS24_WEBHOOK_SECRET")
  end

  def notify(secret: nil, body: { timeStamp: Time.current.iso8601, booking: { id: 96_500_001, status: "new" } }.to_json)
    headers = { "CONTENT_TYPE" => "application/json" }
    headers["X-Beds24-Secret"] = secret if secret
    post webhooks_beds24_url, params: body, headers: headers
  end

  test "without a configured secret the webhook does not exist" do
    with_secret(nil) { notify(secret: "anything") }
    assert_response :not_found
  end

  test "a wrong or missing secret is refused and imports nothing" do
    with_secret("s3cret") do
      assert_no_enqueued_jobs do
        notify(secret: "wrong")
        assert_response :forbidden
        notify
        assert_response :forbidden
      end
    end
  end

  test "a valid notification schedules the import of that booking" do
    with_secret("s3cret") do
      assert_enqueued_with(job: Beds24::ImportBookingJob, args: [ 96_500_001 ]) { notify(secret: "s3cret") }
    end
    assert_response :ok
  end

  test "the old version-one format is understood too" do
    with_secret("s3cret") do
      assert_enqueued_with(job: Beds24::ImportBookingJob, args: [ 96_500_002 ]) { notify(secret: "s3cret", body: { bookId: "96500002" }.to_json) }
      assert_enqueued_with(job: Beds24::ImportBookingJob, args: [ 96_500_003 ]) do
        post webhooks_beds24_url(bookid: 96_500_003), headers: { "X-Beds24-Secret" => "s3cret" }
      end
    end
  end

  test "a notification without a booking id is acknowledged but imports nothing" do
    with_secret("s3cret") do
      assert_no_enqueued_jobs { notify(secret: "s3cret", body: { timeStamp: Time.current.iso8601 }.to_json) }
    end
    assert_response :ok
  end

  test "an unreadable body is rejected" do
    with_secret("s3cret") { notify(secret: "s3cret", body: "not json") }
    assert_response :bad_request
  end
end
