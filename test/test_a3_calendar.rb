# frozen_string_literal: true

require "base64"
require "capybara"
require "fileutils"
require "minitest/autorun"
require "pdf/reader"
require "stringio"
require "tmpdir"

require_relative "../a3_calendar"

class A3CalendarTest < Minitest::Test
  JPEG_DATA = Base64.decode64(
    "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAP//////////////////////////////////////////////////////////////////////////////////////" \
      "wAALCAABAAEBAREA/8QAFAABAAAAAAAAAAAAAAAAAAAAAP/EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AfwD/2Q=="
  ).freeze
  EVENT_BAR_COLOR = [46 / 255.0, 111 / 255.0, 163 / 255.0].freeze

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

  def test_cli_reports_invalid_start_day
    error = StringIO.new

    status = A3Calendar::CLI.run(["--year", "2027", "--start", "funday"], output: StringIO.new, error: error)

    refute_equal 0, status
    assert_match(/start day/i, error.string)
  end

  def test_cli_requires_year
    error = StringIO.new

    status = A3Calendar::CLI.run(["--start", "mon"], output: StringIO.new, error: error)

    refute_equal 0, status
    assert_match(/year/i, error.string)
  end

  def test_cli_rejects_invalid_year_and_unknown_arguments
    [["--year", "0"], ["--year", "2027", "extra"]].each do |arguments|
      error = StringIO.new

      refute_equal 0, A3Calendar::CLI.run(arguments, output: StringIO.new, error: error)
      assert_match(/year|unexpected/i, error.string)
    end
  end

  def test_empty_month_folders_still_generate_twelve_a3_pages
    Dir.mktmpdir do |directory|
      output = File.join(directory, "calendar.pdf")
      images = File.join(directory, "images")

      A3Calendar::Generator.new(year: 2026, start_day: :mon, images_dir: images, output_path: output).generate

      pdf = PDF::Reader.new(output)
      assert_equal 12, pdf.pages.length
      assert_match(/JANUARY/, pdf.pages.first.text)
      assert_match(/MON\s+TUE\s+WED\s+THU\s+FRI\s+SAT\s+SUN/, pdf.pages.first.text)
      assert_match(/DECEMBER/, pdf.pages.last.text)
      pdf.pages.each do |page|
        assert_in_delta 841.89, page.attributes[:MediaBox][2] - page.attributes[:MediaBox][0], 0.1
        assert_in_delta 1190.55, page.attributes[:MediaBox][3] - page.attributes[:MediaBox][1], 0.1
      end
    end
  end

  def test_png_and_jpeg_month_images_are_embedded
    Dir.mktmpdir do |directory|
      month_dir = File.join(directory, "images", "2027", "01")
      FileUtils.mkdir_p(month_dir)
      File.binwrite(File.join(month_dir, "one.png"), Base64.decode64(
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO7+9WQAAAAASUVORK5CYII="
      ))
      File.binwrite(File.join(month_dir, "two.jpg"), JPEG_DATA)
      output = File.join(directory, "calendar.pdf")

      A3Calendar::Generator.new(
        year: 2027, start_day: :mon, images_dir: File.join(directory, "images"), output_path: output
      ).generate

      pdf_data = File.binread(output)
      assert_operator pdf_data.scan(%r{/Subtype\s*/Image}).length, :>=, 2
      assert_includes pdf_data, "/DCTDecode"
      assert_includes pdf_data, "/SMask"
    end
  end

  def test_single_image_montage_reaches_top_and_side_edges
    with_first_page_layout(image_count: 1) do |layout, page|
      clip_paths = layout.all(:css, 'div[data-kind="image-clip"]')

      assert_equal 1, clip_paths.length
      assert_rect_bounds(rect_bounds(clip_paths.first), left: 0, bottom: page.height / 2,
        right: page.width, top: page.height)
    end
  end

  def test_uneven_image_rows_fill_the_montage_and_only_have_internal_separators
    with_first_page_layout(image_count: 5) do |layout, page|
      clip_paths = layout.all(:css, 'div[data-kind="image-clip"]')
      bounds = clip_paths.map { |clip_path| rect_bounds(clip_path) }
      separators = layout.all(:css, 'div[data-kind="separator"]')

      assert_equal 5, bounds.length
      assert_in_delta 0, bounds.map(&:first).min, 1
      assert_in_delta page.width, bounds.map { |box| box[2] }.max, 1
      assert_in_delta page.height / 2, bounds.map { |box| box[1] }.min, 1
      assert_in_delta page.height, bounds.map { |box| box[3] }.max, 1
      assert_equal 4, separators.length
      separators.each do |separator|
        x1 = separator["data-x1"].to_f
        y1 = separator["data-y1"].to_f
        x2 = separator["data-x2"].to_f
        y2 = separator["data-y2"].to_f
        vertical = (x1 - x2).abs < 0.1
        horizontal = (y1 - y2).abs < 0.1

        assert vertical || horizontal
        if vertical
          assert_operator x1, :>, 0
          assert_operator x1, :<, page.width
          assert_operator [y1, y2].min, :>=, page.height / 2
          assert_operator [y1, y2].max, :<=, page.height
        else
          assert_operator y1, :>, page.height / 2
          assert_operator y1, :<, page.height
          assert_in_delta 0, [x1, x2].min, 0.1
          assert_in_delta page.width, [x1, x2].max, 0.1
        end
      end
    end
  end

  def test_month_options_support_natural_image_order
    Dir.mktmpdir do |directory|
      month_dir = File.join(directory, "images", "2027", "01")
      FileUtils.mkdir_p(month_dir)
      %w[photo-10.jpg photo-2.jpg photo-1.jpg].each do |name|
        File.binwrite(File.join(month_dir, name), JPEG_DATA)
      end
      File.write(File.join(month_dir, "options.yml"), "order: logical\n")
      generator = A3Calendar::Generator.new(
        year: 2027, start_day: :mon, images_dir: File.join(directory, "images")
      )

      assert_equal %w[photo-1.jpg photo-2.jpg photo-10.jpg],
        generator.send(:month_images, 1).map { |path| File.basename(path) }
    end
  end

  def test_month_options_randomize_image_order
    Dir.mktmpdir do |directory|
      month_dir = File.join(directory, "images", "2027", "01")
      FileUtils.mkdir_p(month_dir)
      %w[photo-1.jpg photo-2.jpg photo-3.jpg photo-4.jpg].each do |name|
        File.binwrite(File.join(month_dir, name), JPEG_DATA)
      end
      File.write(File.join(month_dir, "options.yml"), "order: random\n")
      generator = A3Calendar::Generator.new(
        year: 2027, start_day: :mon, images_dir: File.join(directory, "images")
      )
      srand(17)
      expected = Dir.children(month_dir).grep(/\.jpg\z/).sort.shuffle
      srand(17)

      assert_equal expected, generator.send(:month_images, 1).map { |path| File.basename(path) }
    end
  end

  def test_month_options_set_custom_row_layout
    options = <<~YAML
      layout:
        rows: 2
        cols: [2, 3]
    YAML

    with_first_page_layout(image_count: 5, options: options) do |layout, page|
      bounds = layout.all(:css, 'div[data-kind="image-clip"]').map { |clip_path| rect_bounds(clip_path) }
      top_row = bounds.select { |box| box[1] > page.height * 0.74 }.sort_by(&:first)
      bottom_row = bounds.select { |box| box[1] <= page.height * 0.74 }.sort_by(&:first)

      assert_equal 2, top_row.length
      assert_equal 3, bottom_row.length
      top_row.each { |box| assert_in_delta page.width / 2, box[2] - box[0], 1 }
      bottom_row.each { |box| assert_in_delta page.width / 3, box[2] - box[0], 1 }
    end
  end

  def test_invalid_month_layout_fails_without_creating_a_pdf
    Dir.mktmpdir do |directory|
      month_dir = File.join(directory, "images", "2027", "01")
      FileUtils.mkdir_p(month_dir)
      3.times { |index| File.binwrite(File.join(month_dir, "photo-#{index}.jpg"), JPEG_DATA) }
      File.write(File.join(month_dir, "options.yml"), "layout:\n  rows: 2\n  cols: [2, 2]\n")
      output_path = File.join(directory, "calendar.pdf")
      error = StringIO.new

      status = A3Calendar::CLI.run(
        ["--year", "2027", "--images-dir", File.join(directory, "images"), "--output", output_path],
        output: StringIO.new, error: error
      )

      refute_equal 0, status
      assert_match(/layout|image/i, error.string)
      refute_path_exists output_path
    end
  end

  def test_empty_month_has_a_full_size_montage_backdrop
    with_first_page_layout(image_count: 0) do |layout, page|
      background = layout.all(:css, 'div[data-kind="filled-rectangle"]').find do |rectangle|
        bounds = rect_bounds(rectangle)
        bounds[0].abs < 1 && (bounds[1] - page.height / 2).abs < 1 &&
          (bounds[2] - page.width).abs < 1 && (bounds[3] - page.height).abs < 1
      end

      refute_nil background
      assert_rect_bounds(rect_bounds(background), left: 0, bottom: page.height / 2,
        right: page.width, top: page.height)
    end
  end

  def test_bad_image_produces_a_useful_cli_error_without_an_output_file
    Dir.mktmpdir do |directory|
      month_dir = File.join(directory, "images", "2027", "01")
      FileUtils.mkdir_p(month_dir)
      image_path = File.join(month_dir, "broken.jpg")
      File.write(image_path, "not a JPEG")
      output_path = File.join(directory, "calendar.pdf")
      error = StringIO.new

      status = A3Calendar::CLI.run(
        ["--year", "2027", "--images-dir", File.join(directory, "images"), "--output", output_path],
        output: StringIO.new, error: error
      )

      refute_equal 0, status
      assert_includes error.string, image_path
      refute_path_exists output_path
    end
  end

  def test_cli_generates_requested_weekday_and_uses_four_digit_year_folders
    Dir.mktmpdir do |directory|
      month_dir = File.join(directory, "images", "0004", "01")
      FileUtils.mkdir_p(month_dir)
      File.binwrite(File.join(month_dir, "photo.JPG"), JPEG_DATA)
      output_path = File.join(directory, "calendar.pdf")
      output = StringIO.new

      status = A3Calendar::CLI.run(
        ["--year", "4", "--start", "sun", "--images-dir", File.join(directory, "images"), "--output", output_path],
        output: output, error: StringIO.new
      )

      assert_equal 0, status
      assert_includes output.string, output_path
      assert_match(/SUN\s+MON\s+TUE\s+WED\s+THU\s+FRI\s+SAT/, PDF::Reader.new(output_path).pages.first.text)
      assert_includes File.binread(output_path), "/DCTDecode"
    end
  end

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

  private

  def with_first_page_layout(image_count:, options: nil)
    Dir.mktmpdir do |directory|
      month_dir = File.join(directory, "images", "2027", "01")
      FileUtils.mkdir_p(month_dir)
      File.write(File.join(month_dir, "options.yml"), options) if options
      image_count.times do |index|
        File.binwrite(File.join(month_dir, "photo-#{index}.jpg"), JPEG_DATA)
      end
      pdf_path = File.join(directory, "calendar.pdf")
      A3Calendar::Generator.new(
        year: 2027, start_day: :mon, images_dir: File.join(directory, "images"), output_path: pdf_path
      ).generate

      page = PDF::Reader.new(pdf_path).pages.first
      operations = PDFOperationCollector.new.tap { |collector| page.walk(collector) }.operations
      yield Capybara.string(layout_markup(operations)), page
    end
  end

  def event_image_placements(page)
    operations = PDFOperationCollector.new.tap { |collector| page.walk(collector) }.operations
    operations.each_cons(2).filter_map do |(name, matrix), (next_name, _arguments)|
      matrix if name == :concatenate_matrix && next_name == :invoke_xobject
    end
  end

  def event_bar_rectangles(page)
    operations = PDFOperationCollector.new.tap { |collector| page.walk(collector) }.operations
    fill_color = nil
    rectangle = nil
    operations.filter_map do |name, arguments|
      case name
      when :set_color_for_nonstroking_and_special
        fill_color = arguments
        nil
      when :append_rectangle
        rectangle = arguments
        nil
      when :fill_path_with_nonzero
        is_bar = fill_color&.zip(EVENT_BAR_COLOR)&.all? do |actual, expected|
          (actual - expected).abs < 0.001
        end
        filled_rectangle = rectangle + [fill_color] if is_bar && rectangle
        rectangle = nil
        filled_rectangle
      when :set_clipping_path_with_nonzero, :begin_new_subpath, :stroke_path
        rectangle = nil
        nil
      end
    end
  end

  def white_text_runs(page)
    operations = PDFOperationCollector.new.tap { |collector| page.walk(collector) }.operations
    fill_color = nil
    operations.filter_map do |name, arguments|
      if name == :set_color_for_nonstroking_and_special
        fill_color = arguments
      elsif name == :show_text_with_positioning && fill_color == [1.0, 1.0, 1.0]
        arguments.flatten.grep(String).join
      end
    end
  end

  def layout_markup(operations)
    elements = image_clip_rectangles(operations).map do |rectangle|
      rectangle_element("image-clip", rectangle)
    end
    elements += separator_lines(operations).map do |line|
      data_element("separator", x1: line[0][0], y1: line[0][1], x2: line[1][0], y2: line[1][1])
    end
    elements += filled_rectangles(operations).map do |rectangle|
      rectangle_element("filled-rectangle", rectangle)
    end
    "<main>#{elements.join}</main>"
  end

  def image_clip_rectangles(operations)
    operations.each_with_index.filter_map do |(name, _arguments), index|
      next unless name == :set_clipping_path_with_nonzero

      rectangle = operations[index - 1]
      next unless rectangle&.first == :append_rectangle

      following_operations = operations[(index + 1)..].take_while do |operation, _args|
        operation != :restore_graphics_state
      end
      rectangle.last if following_operations.any? { |operation, _args| operation == :invoke_xobject }
    end
  end

  def separator_lines(operations)
    stroke_color = nil
    line_width = nil
    path_points = []
    lines = []
    operations.each do |name, arguments|
      case name
      when :set_color_for_stroking_and_special
        stroke_color = arguments
      when :set_line_width
        line_width = arguments.first
      when :begin_new_subpath
        path_points = [arguments]
      when :append_line
        path_points << arguments
      when :stroke_path
        if line_width == 2 && stroke_color == [1.0, 1.0, 1.0] && path_points.length == 2
          lines << path_points
        end
        path_points = []
      end
    end
    lines
  end

  def filled_rectangles(operations)
    current_rectangle = nil
    rectangles = []
    operations.each do |name, arguments|
      case name
      when :append_rectangle
        current_rectangle = arguments
      when :fill_path_with_nonzero
        rectangles << current_rectangle if current_rectangle
        current_rectangle = nil
      when :set_clipping_path_with_nonzero, :begin_new_subpath, :append_line, :stroke_path
        current_rectangle = nil
      end
    end
    rectangles
  end

  def rectangle_element(kind, rectangle)
    x, y, width, height = rectangle
    data_element(kind, x: x, y: y, width: width, height: height)
  end

  def data_element(kind, attributes)
    data_attributes = attributes.map { |name, value| "data-#{name}=\"#{value}\"" }.join(" ")
    "<div data-kind=\"#{kind}\" #{data_attributes}></div>"
  end

  def rect_bounds(rectangle)
    x = rectangle["data-x"].to_f
    y = rectangle["data-y"].to_f
    width = rectangle["data-width"].to_f
    height = rectangle["data-height"].to_f
    [x, y, x + width, y + height]
  end

  def assert_rect_bounds(bounds, left:, bottom:, right:, top:, tolerance: 1)
    assert_in_delta left, bounds[0], tolerance
    assert_in_delta right, bounds[2], tolerance
    assert_in_delta bottom, bounds[1], tolerance
    assert_in_delta top, bounds[3], tolerance
  end
end

class PDFOperationCollector
  attr_reader :operations

  def initialize
    @operations = []
  end

  def method_missing(name, *arguments)
    @operations << [name, arguments]
  end

  def respond_to_missing?(_name, _include_private = false)
    true
  end
end
