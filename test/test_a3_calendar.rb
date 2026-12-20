# frozen_string_literal: true

require 'base64'
require 'capybara'
require 'fileutils'
require 'minitest/autorun'
require 'pdf/reader'
require 'stringio'
require 'tmpdir'

require_relative '../a3_calendar'

class A3CalendarTest < Minitest::Test
  JPEG_DATA = Base64.decode64(
    '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAP//////////////////////////////////////////////////////////////////////////////////////' \
      'wAALCAABAAEBAREA/8QAFAABAAAAAAAAAAAAAAAAAAAAAP/EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AfwD/2Q=='
  ).freeze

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

    status = A3Calendar::CLI.run(['--year', '2026', '--start', 'funday'], output: StringIO.new, error: error)

    refute_equal 0, status
    assert_match(/start day/i, error.string)
  end

  def test_cli_requires_year
    error = StringIO.new

    status = A3Calendar::CLI.run(['--start', 'mon'], output: StringIO.new, error: error)

    refute_equal 0, status
    assert_match(/year/i, error.string)
  end

  def test_cli_rejects_invalid_year_and_unknown_arguments
    [['--year', '0'], ['--year', '2026', 'extra']].each do |arguments|
      error = StringIO.new

      refute_equal 0, A3Calendar::CLI.run(arguments, output: StringIO.new, error: error)
      assert_match(/year|unexpected/i, error.string)
    end
  end

  def test_empty_month_folders_still_generate_twelve_a3_pages
    Dir.mktmpdir do |directory|
      output = File.join(directory, 'calendar.pdf')
      images = File.join(directory, 'images')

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
      month_dir = File.join(directory, 'images', '2026', '01')
      FileUtils.mkdir_p(month_dir)
      File.binwrite(File.join(month_dir, 'one.png'), Base64.decode64(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO7+9WQAAAAASUVORK5CYII='
      ))
      File.binwrite(File.join(month_dir, 'two.jpg'), JPEG_DATA)
      output = File.join(directory, 'calendar.pdf')

      A3Calendar::Generator.new(
        year: 2026, start_day: :mon, images_dir: File.join(directory, 'images'), output_path: output
      ).generate

      pdf_data = File.binread(output)
      assert_operator pdf_data.scan(%r{/Subtype\s*/Image}).length, :>=, 2
      assert_includes pdf_data, '/DCTDecode'
      assert_includes pdf_data, '/SMask'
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
        x1 = separator['data-x1'].to_f
        y1 = separator['data-y1'].to_f
        x2 = separator['data-x2'].to_f
        y2 = separator['data-y2'].to_f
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

  def test_empty_month_has_a_full_size_montage_backdrop
    with_first_page_layout(image_count: 0) do |layout, page|
      background = layout.all(:css, 'div[data-kind="filled-rectangle"]').find do |rectangle|
        bounds = rect_bounds(rectangle)
        (bounds[0]).abs < 1 && (bounds[1] - page.height / 2).abs < 1 &&
          (bounds[2] - page.width).abs < 1 && (bounds[3] - page.height).abs < 1
      end

      refute_nil background
      assert_rect_bounds(rect_bounds(background), left: 0, bottom: page.height / 2,
                         right: page.width, top: page.height)
    end
  end

  def test_bad_image_produces_a_useful_cli_error_without_an_output_file
    Dir.mktmpdir do |directory|
      month_dir = File.join(directory, 'images', '2026', '01')
      FileUtils.mkdir_p(month_dir)
      image_path = File.join(month_dir, 'broken.jpg')
      File.write(image_path, 'not a JPEG')
      output_path = File.join(directory, 'calendar.pdf')
      error = StringIO.new

      status = A3Calendar::CLI.run(
        ['--year', '2026', '--images-dir', File.join(directory, 'images'), '--output', output_path],
        output: StringIO.new, error: error
      )

      refute_equal 0, status
      assert_includes error.string, image_path
      refute_path_exists output_path
    end
  end

  def test_cli_generates_requested_weekday_and_uses_four_digit_year_folders
    Dir.mktmpdir do |directory|
      month_dir = File.join(directory, 'images', '0004', '01')
      FileUtils.mkdir_p(month_dir)
      File.binwrite(File.join(month_dir, 'photo.JPG'), JPEG_DATA)
      output_path = File.join(directory, 'calendar.pdf')
      output = StringIO.new

      status = A3Calendar::CLI.run(
        ['--year', '4', '--start', 'sun', '--images-dir', File.join(directory, 'images'), '--output', output_path],
        output: output, error: StringIO.new
      )

      assert_equal 0, status
      assert_includes output.string, output_path
      assert_match(/SUN\s+MON\s+TUE\s+WED\s+THU\s+FRI\s+SAT/, PDF::Reader.new(output_path).pages.first.text)
      assert_includes File.binread(output_path), '/DCTDecode'
    end
  end

  private

  def with_first_page_layout(image_count:)
    Dir.mktmpdir do |directory|
      month_dir = File.join(directory, 'images', '2026', '01')
      FileUtils.mkdir_p(month_dir)
      image_count.times do |index|
        File.binwrite(File.join(month_dir, "photo-#{index}.jpg"), JPEG_DATA)
      end
      pdf_path = File.join(directory, 'calendar.pdf')
      A3Calendar::Generator.new(
        year: 2026, start_day: :mon, images_dir: File.join(directory, 'images'), output_path: pdf_path
      ).generate

      page = PDF::Reader.new(pdf_path).pages.first
      operations = PDFOperationCollector.new.tap { |collector| page.walk(collector) }.operations
      yield Capybara.string(layout_markup(operations)), page
    end
  end

  def layout_markup(operations)
    elements = image_clip_rectangles(operations).map do |rectangle|
      rectangle_element('image-clip', rectangle)
    end
    elements += separator_lines(operations).map do |line|
      data_element('separator', x1: line[0][0], y1: line[0][1], x2: line[1][0], y2: line[1][1])
    end
    elements += filled_rectangles(operations).map do |rectangle|
      rectangle_element('filled-rectangle', rectangle)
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
    data_attributes = attributes.map { |name, value| "data-#{name}=\"#{value}\"" }.join(' ')
    "<div data-kind=\"#{kind}\" #{data_attributes}></div>"
  end

  def rect_bounds(rectangle)
    x = rectangle['data-x'].to_f
    y = rectangle['data-y'].to_f
    width = rectangle['data-width'].to_f
    height = rectangle['data-height'].to_f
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