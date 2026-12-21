# frozen_string_literal: true

require_relative "test_helper"

class CalendarGridTest < A3CalendarTestSupport
  def test_weekday_headers_follow_the_requested_start_day
    assert_equal %w[Mon Tue Wed Thu Fri Sat Sun], A3Calendar::CalendarGrid.weekday_headers(:mon)
    assert_equal %w[Sun Mon Tue Wed Thu Fri Sat], A3Calendar::CalendarGrid.weekday_headers(:sun)
    assert_equal %w[Sat Sun Mon Tue Wed Thu Fri], A3Calendar::CalendarGrid.weekday_headers(:sat)
  end

  def test_calendar_grid_accounts_for_leap_years
    february = A3Calendar::CalendarGrid.weeks(year: 2024, month: 2, start_day: :mon).flatten

    assert_includes february, 29
    refute_includes A3Calendar::CalendarGrid.weeks(year: 2023, month: 2, start_day: :mon).flatten, 29
  end

  def test_calendar_grid_supports_six_week_months
    weeks = A3Calendar::CalendarGrid.weeks(year: 2020, month: 8, start_day: :sun)

    assert_equal 6, weeks.length
    assert_equal (1..31).to_a, weeks.flatten.compact
  end

  def test_calendar_grid_supports_four_week_months
    weeks = A3Calendar::CalendarGrid.weeks(year: 2021, month: 2, start_day: :mon)

    assert_equal 4, weeks.length
    assert_equal (1..28).to_a, weeks.flatten.compact
  end

  def test_invalid_calendar_inputs_are_rejected
    assert_raises(ArgumentError) { A3Calendar::CalendarGrid.weekday_headers(:noday) }
    assert_raises(ArgumentError) { A3Calendar::CalendarGrid.weeks(year: 0, month: 2, start_day: :mon) }
  end
end
