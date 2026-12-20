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
    with_first_page_svg(image_count: 1) do |svg|
      clip_paths = montage_clip_paths(svg)

      assert_equal 1, clip_paths.length
      assert_bounds(path_bounds(clip_paths.first), left: 0, top: 0, right: 841.89, bottom: 595.275)
    end
  end

  def test_uneven_image_rows_fill_the_montage_and_only_have_internal_separators
    with_first_page_svg(image_count: 5) do |svg|
      clip_paths = montage_clip_paths(svg)
      bounds = clip_paths.map { |path| path_bounds(path) }
      separators = svg.all(:css, 'path[stroke="rgb(100%, 100%, 100%)"]')

      assert_equal 5, bounds.length
      assert_in_delta 0, bounds.map(&:first).min, 1
      assert_in_delta 841.89, bounds.map { |box| box[2] }.max, 1
      assert_in_delta 0, bounds.map { |box| box[1] }.min, 1
      assert_in_delta 595.275, bounds.map { |box| box[3] }.max, 1
      assert_equal 4, separators.length
      separators.each do |separator|
        left, top, right, bottom = path_bounds(separator)
        vertical = (left - right).abs < 0.1
        horizontal = (top - bottom).abs < 0.1

        assert vertical || horizontal
        assert left > 0 if vertical
        assert right < 841.89 if vertical
        assert top > 0 if horizontal
        assert bottom < 595.275 if horizontal
      end
    end
  end

  def test_empty_month_has_a_full_size_montage_backdrop
    with_first_page_svg(image_count: 0) do |svg|
      background = svg.find('path[fill="rgb(94.900513%, 94.509888%, 92.939758%)"]')

      assert_bounds(path_bounds(background), left: 0, top: 0, right: 841.89, bottom: 595.275)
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

  def with_first_page_svg(image_count:)
    Dir.mktmpdir do |directory|
      month_dir = File.join(directory, 'images', '2026', '01')
      FileUtils.mkdir_p(month_dir)
      image_count.times do |index|
        File.binwrite(File.join(month_dir, "photo-#{index}.jpg"), JPEG_DATA)
      end
      pdf_path = File.join(directory, 'calendar.pdf')
      svg_path = File.join(directory, 'first-page')
      A3Calendar::Generator.new(
        year: 2026, start_day: :mon, images_dir: File.join(directory, 'images'), output_path: pdf_path
      ).generate

      assert system('pdftocairo', '-f', '1', '-l', '1', '-svg', pdf_path, svg_path,
                    out: File::NULL, err: File::NULL)
      yield Capybara.string(File.read(svg_path))
    end
  end

  def path_bounds(path)
    coordinates = path['d'].scan(/-?\d+(?:\.\d+)?/).map(&:to_f).each_slice(2).to_a
    matrix = path['transform']&.scan(/-?\d+(?:\.\d+)?/)&.map(&:to_f)
    coordinates.map do |x, y|
      if matrix
        [matrix[0] * x + matrix[2] * y + matrix[4], matrix[1] * x + matrix[3] * y + matrix[5]]
      else
        [x, y]
      end
    end.then do |points|
      [points.map(&:first).min, points.map(&:last).min,
       points.map(&:first).max, points.map(&:last).max]
    end
  end

  def montage_clip_paths(svg)
    svg.all(:xpath, '//*[local-name()="clippath"]/*[local-name()="path"]').drop(1).select do |path|
      bounds = path_bounds(path)
      bounds[3] - bounds[1] > 10
    end
  end

  def assert_bounds(bounds, left:, top:, right:, bottom:, tolerance: 1)
    assert_in_delta left, bounds[0], tolerance
    assert_in_delta top, bounds[1], tolerance
    assert_in_delta right, bounds[2], tolerance
    assert_in_delta bottom, bounds[3], tolerance
  end
end