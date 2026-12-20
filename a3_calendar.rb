# frozen_string_literal: true

require 'date'
require 'optparse'
require 'prawn'

module A3Calendar
  WEEKDAYS = %w[Sun Mon Tue Wed Thu Fri Sat].freeze

  module CalendarGrid
    module_function

    def weekday_headers(start_day)
      index = WEEKDAYS.index(start_day.to_s.capitalize)
      raise ArgumentError, 'Start day must be a three-letter weekday abbreviation' unless index

      WEEKDAYS.rotate(index)
    end

    def weeks(year:, month:, start_day:)
      raise ArgumentError, 'Year must be between 1 and 9999' unless (1..9999).cover?(year)

      start_index = WEEKDAYS.index(weekday_headers(start_day).first)
      first_day = Date.new(year, month, 1, Date::GREGORIAN)
      last_day = Date.new(year, month, -1, Date::GREGORIAN).day
      cells = Array.new((first_day.wday - start_index) % 7) + (1..last_day).to_a
      cells.concat(Array.new((7 - cells.length % 7) % 7))
      cells.each_slice(7).to_a
    end
  end

  class Generator
    MARGIN = 34.0
    IMAGE_EXTENSIONS = %w[.jpg .jpeg .png].freeze

    def initialize(year:, start_day:, images_dir: 'images', output_path: nil)
      @year = year
      @start_day = start_day
      @images_dir = images_dir
      @output_path = output_path || "calendar-#{year}.pdf"
      CalendarGrid.weeks(year: year, month: 1, start_day: start_day)
    end

    def generate
      pdf = Prawn::Document.new(page_size: 'A3', page_layout: :portrait, margin: 0,
                                info: { Title: "#{@year} Calendar" })
      1.upto(12) do |month|
        pdf.start_new_page unless month == 1
        draw_montage(pdf, month)
        draw_calendar(pdf, month)
      end
      pdf.render_file(@output_path)
      @output_path
    end

    private

    def month_images(month)
      directory = File.join(@images_dir, format('%04d', @year), format('%02d', month))
      return [] unless Dir.exist?(directory)

      Dir.children(directory).sort.filter_map do |name|
        path = File.join(directory, name)
        path if File.file?(path) && IMAGE_EXTENSIONS.include?(File.extname(name).downcase)
      end
    end

    def draw_montage(pdf, month)
      width = pdf.bounds.width
      top = pdf.bounds.height
      height = pdf.bounds.height / 2.0
      images = month_images(month)

      pdf.fill_color 'F2F1ED'
      pdf.fill_rectangle [0, top], width, height
      unless images.empty?
        columns = [[Math.sqrt(images.length * width / height).ceil, images.length].min, 1].max
        rows = (images.length.to_f / columns).ceil
        images.each_slice(columns).with_index do |row, row_index|
          tile_width = width / row.length
          tile_height = height / rows
          row.each_with_index do |path, column_index|
            draw_image(pdf, path, column_index * tile_width,
                       top - row_index * tile_height, tile_width, tile_height)
          end
        end
        draw_montage_separators(pdf, images, width, height, top, columns, rows)
      end
    end

    def draw_montage_separators(pdf, images, width, height, top, columns, rows)
      row_height = height / rows
      pdf.stroke_color 'FFFFFF'
      pdf.line_width = 2
      (1...rows).each do |row|
        pdf.stroke_horizontal_line 0, width, at: top - row * row_height
      end
      images.each_slice(columns).with_index do |row, row_index|
        tile_width = width / row.length
        tile_top = top - row_index * row_height
        tile_bottom = tile_top - row_height
        (1...row.length).each do |column|
          pdf.stroke_vertical_line tile_bottom, tile_top, at: column * tile_width
        end
      end
    end

    def draw_image(pdf, path, x, top, width, height)
      image_object, info = pdf.build_image_object(path)
      scale = [width / info.width.to_f, height / info.height.to_f].max
      image_width = info.width * scale
      image_height = info.height * scale
      pdf.save_graphics_state do
        pdf.rectangle [x, top], width, height
        pdf.renderer.add_content('W n')
        pdf.embed_image(image_object, info, at: [x - (image_width - width) / 2.0,
                                                top + (image_height - height) / 2.0],
                                           width: image_width, height: image_height)
      end
    rescue StandardError => e
      raise ArgumentError, "Unable to read image #{path}: #{e.message}"
    end

    def draw_calendar(pdf, month)
      width = pdf.bounds.width - 2 * MARGIN
      top = pdf.bounds.height / 2.0 - 12
      pdf.fill_color '272B2D'
      pdf.font('Helvetica', style: :bold) do
        pdf.text_box Date::MONTHNAMES[month].upcase, at: [MARGIN, top], width: width - 150,
                     height: 45, size: 31, character_spacing: 2
      end
      pdf.font('Helvetica') do
        pdf.text_box @year.to_s, at: [MARGIN + width - 150, top - 5], width: 150,
                     height: 35, size: 21, align: :right, color: '7C8583'
      end

      header_top = top - 60
      column_width = width / 7.0
      pdf.fill_color '6B7473'
      CalendarGrid.weekday_headers(@start_day).each_with_index do |day, index|
        pdf.text_box day.upcase, at: [MARGIN + index * column_width, header_top],
                     width: column_width, height: 24, size: 10, style: :bold, align: :center,
                     character_spacing: 1
      end

      grid_top = header_top - 28
      grid_bottom = MARGIN
      weeks = CalendarGrid.weeks(year: @year, month: month, start_day: @start_day)
      row_height = (grid_top - grid_bottom) / weeks.length
      pdf.stroke_color 'D9DDDA'
      pdf.line_width = 0.6
      (0..weeks.length).each do |row|
        pdf.stroke_horizontal_line MARGIN, MARGIN + width, at: grid_top - row * row_height
      end
      (0..7).each do |column|
        x = MARGIN + column * column_width
        pdf.stroke_vertical_line grid_bottom, grid_top, at: x
      end
      pdf.fill_color '303737'
      weeks.each_with_index do |week, row|
        week.each_with_index do |day, column|
          next unless day

          pdf.text_box day.to_s, at: [MARGIN + column * column_width + 9, grid_top - row * row_height - 8],
                       width: column_width - 18, height: 20, size: 12
        end
      end
    end
  end

  class CLI
    def self.run(argv, output: $stdout, error: $stderr)
      options = { start_day: :mon, images_dir: 'images' }
      parser = OptionParser.new do |opts|
        opts.banner = 'Usage: ruby a3_calendar.rb --year YYYY --start mon [options]'
        opts.on('--year YEAR', Integer, 'Calendar year (1–9999)') { |year| options[:year] = year }
        opts.on('--start DAY', 'First weekday: sun, mon, tue, wed, thu, fri, sat (default: mon)') do |day|
          options[:start_day] = day.downcase.to_sym
        end
        opts.on('--images-dir DIRECTORY', 'Image root directory (default: images)') do |directory|
          options[:images_dir] = directory
        end
        opts.on('--output FILE', 'Output PDF path (default: calendar-YYYY.pdf)') do |path|
          options[:output_path] = path
        end
        opts.on('-h', '--help', 'Show this help') do
          output.puts opts
          return 0
        end
      end
      remaining = parser.parse(argv)
      raise ArgumentError, 'Year is required (--year YYYY)' unless options[:year]
      raise ArgumentError, "Unexpected arguments: #{remaining.join(' ')}" unless remaining.empty?

      path = Generator.new(**options).generate
      output.puts "Created #{path}"
      0
    rescue OptionParser::ParseError, ArgumentError, SystemCallError => e
      error.puts "Error: #{e.message}"
      1
    end
  end
end

exit A3Calendar::CLI.run(ARGV) if $PROGRAM_NAME == __FILE__

