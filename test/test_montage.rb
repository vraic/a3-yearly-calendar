# frozen_string_literal: true

require_relative "test_helper"

class MontageTest < A3CalendarTestSupport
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
end
