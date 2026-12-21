# frozen_string_literal: true

require_relative "test_helper"

class GeneratorTest < A3CalendarTestSupport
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

  def test_lowercase_and_uppercase_png_and_jpeg_month_images_are_embedded
    Dir.mktmpdir do |directory|
      month_dir = File.join(directory, "images", "2027", "01")
      FileUtils.mkdir_p(month_dir)
      File.binwrite(File.join(month_dir, "one.png"), Base64.decode64(
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO7+9WQAAAAASUVORK5CYII="
      ))
      File.binwrite(File.join(month_dir, "two.jpg"), JPEG_DATA)
      File.binwrite(File.join(month_dir, "three.PNG"), Base64.decode64(
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO7+9WQAAAAASUVORK5CYII="
      ))
      File.binwrite(File.join(month_dir, "four.JPG"), JPEG_DATA)
      output = File.join(directory, "calendar.pdf")

      generator = A3Calendar::Generator.new(
        year: 2027, start_day: :mon, images_dir: File.join(directory, "images"), output_path: output
      )
      assert_equal 4, generator.send(:month_images, 1).length
      generator.generate

      pdf_data = File.binread(output)
      assert_operator pdf_data.scan(%r{/Subtype\s*/Image}).length, :>=, 3
      assert_includes pdf_data, "/DCTDecode"
      assert_includes pdf_data, "/SMask"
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
end
