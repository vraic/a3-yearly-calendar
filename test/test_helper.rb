# frozen_string_literal: true

require "base64"
require "capybara"
require "fileutils"
require "minitest/autorun"
require "pdf/reader"
require "stringio"
require "tmpdir"

require_relative "../a3_calendar"

class A3CalendarTestSupport < Minitest::Test
  JPEG_DATA = Base64.decode64(
    "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAP//////////////////////////////////////////////////////////////////////////////////////" \
      "wAALCAABAAEBAREA/8QAFAABAAAAAAAAAAAAAAAAAAAAAP/EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AfwD/2Q=="
  ).freeze
  EVENT_BAR_COLOR = [46 / 255.0, 111 / 255.0, 163 / 255.0].freeze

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
