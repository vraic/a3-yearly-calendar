# frozen_string_literal: true

require_relative "test_helper"

class CliTest < A3CalendarTestSupport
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
end
