require "test_helper"

class PricingTest < ActiveSupport::TestCase
  setup do
    @check_in  = Date.new(2026, 1, 3)
    @check_out = Date.new(2026, 1, 17)
    WeeklyRate.create!(week_start: Date.new(2026, 1, 3),  price_cents: 100_000)
    WeeklyRate.create!(week_start: Date.new(2026, 1, 10), price_cents: 120_000)
  end

  test "returns a bookable quote with the full breakdown" do
    q = Pricing.quote(@check_in, @check_out, guests_count: 4)
    assert q[:bookable]
    assert_equal 220_000, q[:accommodation_cents]
    # Ménage : 40 000 ct/sem × 2 semaines.
    assert_equal 80_000, q[:cleaning_cents]
    # Taxe : 260 ct × 4 voyageurs × 14 nuits.
    assert_equal 14_560, q[:tax_cents]
    assert_equal 314_560, q[:total_cents]
    # Arrhes : 30 % de l'hébergement seulement.
    assert_equal 66_000, q[:deposit_cents]
  end

  test "non-saturday dates are refused without free_dates" do
    q = Pricing.quote(Date.new(2026, 1, 5), Date.new(2026, 1, 8))
    assert_not q[:bookable]
    assert_equal "samedi_requis", q[:reason]
  end

  test "free_dates prices the nights pro rata of the weekly rates, cleaning once" do
    # Jeudi 8 → mardi 13 janvier : 2 nuits semaine du 3 (100 000), 3 nuits semaine du 10 (120 000).
    q = Pricing.quote(Date.new(2026, 1, 8), Date.new(2026, 1, 13), guests_count: 2, free_dates: true)
    assert q[:bookable]
    assert_not q[:weekly]
    assert_nil q[:weeks]
    assert_equal 5, q[:nights]
    assert_equal (100_000 * 2 / 7.0).round + (120_000 * 3 / 7.0).round, q[:accommodation_cents]
    assert_equal 40_000, q[:cleaning_cents]               # un seul forfait pour le séjour
    assert_equal 260 * 2 * 5, q[:tax_cents]
    assert_equal q[:accommodation_cents] + 40_000 + 2_600, q[:total_cents]
  end

  test "free_dates with saturday dates keeps the weekly price and cleaning per week" do
    q = Pricing.quote(@check_in, @check_out, guests_count: 4, free_dates: true)
    assert q[:weekly]
    assert_equal 2, q[:weeks]
    assert_equal 220_000, q[:accommodation_cents]
    assert_equal 80_000, q[:cleaning_cents]
  end

  test "free_dates still refuses an unpriced night" do
    q = Pricing.quote(Date.new(2026, 1, 15), Date.new(2026, 1, 19), free_dates: true)
    assert_not q[:bookable]
    assert_equal "semaine_non_tarifee", q[:reason]
  end

  test "earliest_check_in rejects a week that has already started" do
    q = Pricing.quote(@check_in, @check_out, earliest_check_in: @check_in + 2)
    assert_not q[:bookable]
    assert_equal "semaine_commencee", q[:reason]
  end

  test "earliest_check_in accepts an arrival on that very day" do
    assert Pricing.quote(@check_in, @check_out, earliest_check_in: @check_in)[:bookable]
  end

  test "without earliest_check_in (admin) a past stay is still quotable" do
    travel_to @check_out + 30
    assert Pricing.quote(@check_in, @check_out)[:bookable]
  ensure
    travel_back
  end

  test "returns semaine_indisponible when overlapping a confirmed booking" do
    Booking.create!(
      check_in: @check_in, check_out: @check_out,
      first_name: "Jean", last_name: "Dupont", email: "j@example.com",
      total_price_cents: 220_000, deposit_cents: 66_000, status: :confirmed
    )
    q = Pricing.quote(@check_in, @check_out)
    refute q[:bookable]
    assert_equal "semaine_indisponible", q[:reason]
  end

  test "except_id ignores the target booking when checking overlap" do
    existing = Booking.create!(
      check_in: @check_in, check_out: @check_out,
      first_name: "Jean", last_name: "Dupont", email: "j@example.com",
      total_price_cents: 220_000, deposit_cents: 66_000, status: :confirmed
    )
    q = Pricing.quote(@check_in, @check_out, except_id: existing.id)
    assert q[:bookable]
  end
end
