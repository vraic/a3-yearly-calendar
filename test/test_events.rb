# frozen_string_literal: true

require_relative "test_helper"

class EventsTest < A3CalendarTestSupport
  def test_events_appear_on_single_days_and_every_day_of_an_inclusive_range
    Dir.mktmpdir do |directory|
      events_path = File.join(directory, "events.yml")
      File.write(events_path, <<~YAML)
        events:
          - start_date: 2027-01-02
            end_date: 2027-01-02
            text: Birthday
          - start_date: 2027-01-31
            end_date: 2027-02-01
            text: Winter break
      YAML
      output_path = File.join(directory, "calendar.pdf")

      A3Calendar::Generator.new(
        year: 2027, start_day: :mon, images_dir: File.join(directory, "images"),
        events_path: events_path, output_path: output_path
      ).generate

      pages = PDF::Reader.new(output_path).pages
      assert_includes pages[0].text, "Birthday"
      assert_includes pages[0].text, "Winter break"
      assert_includes pages[1].text, "Winter break"
      refute_includes pages[2].text, "Winter break"
      assert_equal 1, event_bar_rectangles(pages[0]).length
      assert_equal 1, event_bar_rectangles(pages[1]).length
    end
  end

  def test_multi_day_text_is_drawn_as_blue_bar_segments_with_white_labels
    Dir.mktmpdir do |directory|
      events_path = File.join(directory, "events.yml")
      File.write(events_path, <<~YAML)
        events:
          - start_date: 2027-01-01
            end_date: 2027-01-15
            text: Winter break
      YAML
      output_path = File.join(directory, "calendar.pdf")
      A3Calendar::Generator.new(
        year: 2027, start_day: :mon, images_dir: File.join(directory, "images"),
        events_path: events_path, output_path: output_path
      ).generate

      page = PDF::Reader.new(output_path).pages.first
      bars = event_bar_rectangles(page).sort_by { |rectangle| -rectangle[1] }
      column_width = (page.width - 2 * A3Calendar::Generator::MARGIN) / 7.0

      assert_equal [3, 7, 5], bars.map { |rectangle| (rectangle[2] / column_width).round }
      assert_equal [4, 0, 0], bars.map { |rectangle| ((rectangle[0] - A3Calendar::Generator::MARGIN) / column_width).round }
      assert_equal 3, white_text_runs(page).count { |text| text.include?("Winter break") }
      bars.each do |rectangle|
        assert_in_delta 12, rectangle[3], 0.01
        rectangle[4].zip(EVENT_BAR_COLOR).each { |actual, expected| assert_in_delta expected, actual, 0.001 }
      end
    end
  end

  def test_overlapping_multi_day_events_use_separate_bar_lanes
    Dir.mktmpdir do |directory|
      events_path = File.join(directory, "events.yml")
      File.write(events_path, <<~YAML)
        events:
          - start_date: 2027-01-04
            end_date: 2027-01-08
            text: First event
          - start_date: 2027-01-06
            end_date: 2027-01-10
            text: Second event
      YAML
      output_path = File.join(directory, "calendar.pdf")
      A3Calendar::Generator.new(
        year: 2027, start_day: :mon, images_dir: File.join(directory, "images"),
        events_path: events_path, output_path: output_path
      ).generate

      page = PDF::Reader.new(output_path).pages.first
      bars = event_bar_rectangles(page)

      assert_equal 2, bars.length
      assert_operator (bars[0][1] - bars[1][1]).abs, :>=, 12
      assert_equal 1, white_text_runs(page).count { |text| text.include?("First event") }
      assert_equal 1, white_text_runs(page).count { |text| text.include?("Second event") }
    end
  end

  def test_multiyear_icon_range_keeps_its_bar_when_clipped_to_one_year_day
    Dir.mktmpdir do |directory|
      icon_path = File.join(directory, "icons", "holiday.png")
      FileUtils.mkdir_p(File.dirname(icon_path))
      File.binwrite(icon_path, Base64.decode64(
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO7+9WQAAAAASUVORK5CYII="
      ))
      events_path = File.join(directory, "events.yml")
      File.write(events_path, <<~YAML)
        events:
          - start_date: 2026-12-31
            end_date: 2027-01-02
            icon: icons/holiday.png
          - start_date: 2027-01-02
            end_date: 2027-01-02
            text: New year birthday
      YAML

      outputs = [2026, 2027].to_h do |year|
        output_path = File.join(directory, "calendar-#{year}.pdf")
        A3Calendar::Generator.new(
          year: year, start_day: :mon, images_dir: File.join(directory, "images"),
          events_path: events_path, output_path: output_path
        ).generate
        [year, PDF::Reader.new(output_path).pages]
      end

      december = outputs.fetch(2026).last
      january = outputs.fetch(2027).first
      december_bar = event_bar_rectangles(december).first
      january_bars = event_bar_rectangles(january)

      refute_nil december_bar
      assert_equal 1, january_bars.length
      assert_includes january.text, "New year birthday"
      assert_equal 1, event_image_placements(december).length
      assert_equal 2, event_image_placements(january).length
    end
  end

  def test_overlapping_event_bars_that_cannot_fit_are_rejected
    Dir.mktmpdir do |directory|
      events_path = File.join(directory, "events.yml")
      File.write(events_path, <<~YAML)
        events:
          - start_date: 2020-08-31
            end_date: 2020-09-01
            text: First
          - start_date: 2020-08-31
            end_date: 2020-09-02
            text: Second
          - start_date: 2020-08-31
            end_date: 2020-09-03
            text: Third
          - start_date: 2020-08-31
            end_date: 2020-09-04
            text: Fourth
      YAML
      output_path = File.join(directory, "calendar.pdf")

      error = assert_raises(ArgumentError) do
        A3Calendar::Generator.new(
          year: 2020, start_day: :sun, images_dir: File.join(directory, "images"),
          events_path: events_path, output_path: output_path
        ).generate
      end

      assert_match(/overlapping multi-day events do not fit/i, error.message)
      refute_path_exists output_path
    end
  end

  def test_multi_day_label_that_does_not_fit_its_bar_is_rejected
    Dir.mktmpdir do |directory|
      events_path = File.join(directory, "events.yml")
      output_path = File.join(directory, "calendar.pdf")
      File.write(events_path, <<~YAML)
        events:
          - start_date: 2027-01-04
            end_date: 2027-01-05
            text: #{"Too long " * 100}
      YAML

      error = assert_raises(ArgumentError) do
        A3Calendar::Generator.new(
          year: 2027, start_day: :mon, images_dir: File.join(directory, "images"),
          events_path: events_path, output_path: output_path
        ).generate
      end

      assert_match(/does not fit in its calendar bar/i, error.message)
      refute_path_exists output_path
    end
  end

  def test_equal_quoted_start_and_end_dates_define_a_single_day
    Dir.mktmpdir do |directory|
      events_path = File.join(directory, "events.yml")
      File.write(events_path, <<~YAML)
        events:
          - start_date: '2027-01-02'
            end_date: '2027-01-02'
            text: Quoted single day
      YAML
      output_path = File.join(directory, "calendar.pdf")

      A3Calendar::Generator.new(
        year: 2027, start_day: :mon, images_dir: File.join(directory, "images"),
        events_path: events_path, output_path: output_path
      ).generate

      pages = PDF::Reader.new(output_path).pages
      assert_includes pages[0].text, "Quoted single day"
      refute_includes pages[1].text, "Quoted single day"
    end
  end

  def test_event_schema_requires_both_start_and_end_dates
    Dir.mktmpdir do |directory|
      [
        "events:\n  - start_date: 2027-01-02\n    text: Missing end\n",
        "events:\n  - end_date: 2027-01-02\n    text: Missing start\n"
      ].each do |event_data|
        events_path = File.join(directory, "events.yml")
        File.write(events_path, event_data)
        output_path = File.join(directory, "calendar.pdf")
        error = StringIO.new

        status = A3Calendar::CLI.run(
          ["--year", "2027", "--events", events_path, "--output", output_path],
          output: StringIO.new, error: error
        )

        refute_equal 0, status
        assert_match(/start_date and end_date/i, error.string)
        refute_path_exists output_path
      end
    end
  end

  def test_event_schema_rejects_legacy_date_fields
    Dir.mktmpdir do |directory|
      [
        "events:\n  - date: 2027-01-02\n    text: Legacy date\n",
        "events:\n  - start: 2027-01-02\n    end: 2027-01-03\n    text: Legacy range\n"
      ].each do |event_data|
        events_path = File.join(directory, "events.yml")
        File.write(events_path, event_data)
        output_path = File.join(directory, "calendar.pdf")
        error = StringIO.new

        status = A3Calendar::CLI.run(
          ["--year", "2027", "--events", events_path, "--output", output_path],
          output: StringIO.new, error: error
        )

        refute_equal 0, status
        assert_match(/unknown fields:.*\b(date|start|end)\b/i, error.string)
        refute_path_exists output_path
      end
    end
  end

  def test_event_ranges_cross_year_boundaries
    Dir.mktmpdir do |directory|
      events_path = File.join(directory, "events.yml")
      File.write(events_path, <<~YAML)
        events:
          - start_date: 2026-12-31
            end_date: 2027-01-01
            text: New year holiday
      YAML

      [2026, 2027].each do |year|
        output_path = File.join(directory, "calendar-#{year}.pdf")
        A3Calendar::Generator.new(
          year: year, start_day: :mon, images_dir: File.join(directory, "images"),
          events_path: events_path, output_path: output_path
        ).generate
        pages = PDF::Reader.new(output_path).pages
        event_page = pages[(year == 2026) ? 11 : 0]

        assert_includes event_page.text, "New year holiday"
      end
    end
  end

  def test_event_icons_are_loaded_relative_to_the_yaml_file_and_embedded
    Dir.mktmpdir do |directory|
      icon_path = File.join(directory, "icons", "birthday.png")
      FileUtils.mkdir_p(File.dirname(icon_path))
      File.binwrite(icon_path, Base64.decode64(
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO7+9WQAAAAASUVORK5CYII="
      ))
      events_path = File.join(directory, "events.yml")
      File.write(events_path, <<~YAML)
        events:
          - start_date: 2027-01-02
            end_date: 2027-01-02
            icon: icons/birthday.png
      YAML
      output_path = File.join(directory, "calendar.pdf")

      A3Calendar::Generator.new(
        year: 2027, start_day: :mon, images_dir: File.join(directory, "images"),
        events_path: events_path, output_path: output_path
      ).generate

      assert_includes File.binread(output_path), "/Subtype /Image"
    end
  end

  def test_multiple_event_icons_are_sized_and_placed_in_the_day_cells_upper_right_quarter
    Dir.mktmpdir do |directory|
      icon_path = File.join(directory, "icons", "icon.png")
      FileUtils.mkdir_p(File.dirname(icon_path))
      File.binwrite(icon_path, Base64.decode64(
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO7+9WQAAAAASUVORK5CYII="
      ))
      events_path = File.join(directory, "events.yml")
      File.write(events_path, <<~YAML)
        events:
          - start_date: 2026-01-02
            end_date: 2026-01-02
            icon: icons/icon.png
          - start_date: 2026-01-02
            end_date: 2026-01-02
            icon: icons/icon.png
      YAML
      output_path = File.join(directory, "calendar.pdf")
      A3Calendar::Generator.new(
        year: 2026, start_day: :mon, images_dir: File.join(directory, "images"),
        events_path: events_path, output_path: output_path
      ).generate

      page = PDF::Reader.new(output_path).pages.first
      placements = event_image_placements(page)
      column_width = (page.width - 2 * A3Calendar::Generator::MARGIN) / 7.0
      cell_x = A3Calendar::Generator::MARGIN + 4 * column_width
      cell_top = page.height / 2.0 - 100

      assert_equal 2, placements.length
      placements.each do |matrix|
        width, height, x, y = [matrix[0], matrix[3], matrix[4], matrix[5]]
        assert_in_delta 12, width, 0.1
        assert_in_delta 12, height, 0.1
        assert_operator x, :>=, cell_x + column_width * 0.75 - 0.1
        assert_operator x + width, :<=, cell_x + column_width + 0.1
        assert_operator y, :>=, cell_top - (cell_top - A3Calendar::Generator::MARGIN) / 5 - 0.1
        assert_operator y + height, :<=, cell_top + 0.1
        assert_operator y + height, :>=, cell_top - (cell_top - A3Calendar::Generator::MARGIN) / 20 - 0.1
      end
      assert_operator placements[1][4], :>, placements[0][4]
    end
  end

  def test_invalid_event_icons_fail_without_creating_a_pdf
    Dir.mktmpdir do |directory|
      icon_directory = File.join(directory, "icons")
      FileUtils.mkdir_p(icon_directory)
      File.write(File.join(icon_directory, "broken.png"), "not a PNG")
      [
        ["missing.svg", /PNG or JPEG/],
        ["missing.png", /not found/],
        ["broken.png", /Unable to read/]
      ].each do |icon_name, message|
        events_path = File.join(directory, "events.yml")
        File.write(events_path, "events:\n  - start_date: 2027-01-02\n    end_date: 2027-01-02\n    icon: icons/#{icon_name}\n")
        output_path = File.join(directory, "calendar.pdf")
        error = StringIO.new

        status = A3Calendar::CLI.run(
          ["--year", "2027", "--events", events_path, "--output", output_path],
          output: StringIO.new, error: error
        )

        refute_equal 0, status
        assert_match message, error.string
        refute_path_exists output_path
      end
    end
  end

  def test_too_many_icons_for_a_day_cell_are_not_silently_omitted
    Dir.mktmpdir do |directory|
      icon_path = File.join(directory, "icon.png")
      File.binwrite(icon_path, Base64.decode64(
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO7+9WQAAAAASUVORK5CYII="
      ))
      events_path = File.join(directory, "events.yml")
      File.write(events_path, <<~YAML)
        events:
          - start_date: 2027-01-02
            end_date: 2027-01-02
            icon: icon.png
          - start_date: 2027-01-02
            end_date: 2027-01-02
            icon: icon.png
          - start_date: 2027-01-02
            end_date: 2027-01-02
            icon: icon.png
      YAML
      output_path = File.join(directory, "calendar.pdf")
      error = StringIO.new

      status = A3Calendar::CLI.run(
        ["--year", "2027", "--events", events_path, "--output", output_path],
        output: StringIO.new, error: error
      )

      refute_equal 0, status
      assert_match(/Too many event icons/i, error.string)
      refute_path_exists output_path
    end
  end

  def test_event_icon_fits_in_a_six_week_month_day_cell
    Dir.mktmpdir do |directory|
      icon_path = File.join(directory, "icon.png")
      File.binwrite(icon_path, Base64.decode64(
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO7+9WQAAAAASUVORK5CYII="
      ))
      events_path = File.join(directory, "events.yml")
      File.write(events_path, "events:\n  - start_date: 2020-08-31\n    end_date: 2020-08-31\n    icon: icon.png\n")
      output_path = File.join(directory, "calendar.pdf")
      A3Calendar::Generator.new(
        year: 2020, start_day: :sun, images_dir: File.join(directory, "images"),
        events_path: events_path, output_path: output_path
      ).generate

      page = PDF::Reader.new(output_path).pages[7]
      matrix = event_image_placements(page).first
      assert_equal 6, A3Calendar::CalendarGrid.weeks(year: 2020, month: 8, start_day: :sun).length
      refute_nil matrix
      column_width = (page.width - 2 * A3Calendar::Generator::MARGIN) / 7.0
      cell_x = A3Calendar::Generator::MARGIN + column_width
      grid_top = page.height / 2.0 - 100
      row_height = (grid_top - A3Calendar::Generator::MARGIN) / 6
      cell_top = grid_top - 5 * row_height

      assert_operator matrix[4], :>=, cell_x + column_width * 0.75 - 0.1
      assert_operator matrix[4] + matrix[0], :<=, cell_x + column_width + 0.1
      assert_operator matrix[5], :>=, cell_top - row_height + 0.1
      assert_operator matrix[5] + matrix[3], :<=, cell_top + 0.1
      assert_operator matrix[5] + matrix[3], :>=, cell_top - row_height / 4 - 0.1
    end
  end

  def test_default_events_file_is_used_when_present
    Dir.mktmpdir do |directory|
      File.write(File.join(directory, "events.yml"), <<~YAML)
        events:
          - start_date: 2027-01-02
            end_date: 2027-01-02
            text: Local event
      YAML
      output_path = File.join(directory, "calendar.pdf")

      Dir.chdir(directory) do
        A3Calendar::Generator.new(
          year: 2027, start_day: :mon, images_dir: File.join(directory, "images"), output_path: output_path
        ).generate
      end

      assert_includes PDF::Reader.new(output_path).pages.first.text, "Local event"
    end
  end

  def test_invalid_or_missing_selected_event_data_fails_without_creating_a_pdf
    Dir.mktmpdir do |directory|
      output_path = File.join(directory, "calendar.pdf")
      missing_path = File.join(directory, "missing.yml")
      error = StringIO.new

      status = A3Calendar::CLI.run(
        ["--year", "2027", "--events", missing_path, "--output", output_path],
        output: StringIO.new, error: error
      )

      refute_equal 0, status
      assert_includes error.string, missing_path
      refute_path_exists output_path

      events_path = File.join(directory, "events.yml")
      File.write(events_path, "events:\n  - start_date: 2027-02-30\n    end_date: 2027-02-30\n    text: Impossible day\n")
      error = StringIO.new
      status = A3Calendar::CLI.run(
        ["--year", "2027", "--events", events_path, "--output", output_path],
        output: StringIO.new, error: error
      )

      refute_equal 0, status
      assert_match(/event|date/i, error.string)
      refute_path_exists output_path
    end
  end

  def test_event_must_have_exactly_one_indicator_and_valid_date_range
    Dir.mktmpdir do |directory|
      [
        "events:\n  - start_date: 2027-01-02\n    end_date: 2027-01-02\n    text: Birthday\n    icon: birthday.png\n",
        "events:\n  - start_date: 2027-02-02\n    end_date: 2027-02-01\n    text: Reversed\n"
      ].each do |event_data|
        events_path = File.join(directory, "events.yml")
        File.write(events_path, event_data)
        output_path = File.join(directory, "calendar.pdf")
        error = StringIO.new
        status = A3Calendar::CLI.run(
          ["--year", "2027", "--events", events_path, "--output", output_path],
          output: StringIO.new, error: error
        )

        refute_equal 0, status
        refute_path_exists output_path
      end
    end
  end

  def test_event_text_that_cannot_fit_a_day_cell_is_rejected
    Dir.mktmpdir do |directory|
      events_path = File.join(directory, "events.yml")
      File.write(events_path, "events:\n  - start_date: 2027-01-02\n    end_date: 2027-01-02\n    text: #{"Too long " * 500}\n")
      output_path = File.join(directory, "calendar.pdf")
      error = StringIO.new

      status = A3Calendar::CLI.run(
        ["--year", "2027", "--events", events_path, "--output", output_path],
        output: StringIO.new, error: error
      )

      refute_equal 0, status
      assert_match(/fit|overflow|event/i, error.string)
      refute_path_exists output_path
    end
  end
end
