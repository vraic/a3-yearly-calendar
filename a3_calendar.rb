# frozen_string_literal: true

require "date"
require "optparse"
require "prawn"
require "yaml"

module A3Calendar
  WEEKDAYS = %w[Sun Mon Tue Wed Thu Fri Sat].freeze

  module CalendarGrid
    module_function

    def weekday_headers(start_day)
      index = WEEKDAYS.index(start_day.to_s.capitalize)
      raise ArgumentError, "Start day must be a three-letter weekday abbreviation" unless index

      WEEKDAYS.rotate(index)
    end

    def weeks(year:, month:, start_day:)
      raise ArgumentError, "Year must be between 1 and 9999" unless (1..9999).cover?(year)

      start_index = WEEKDAYS.index(weekday_headers(start_day).first)
      first_day = Date.new(year, month, 1, Date::GREGORIAN)
      last_day = Date.new(year, month, -1, Date::GREGORIAN).day
      cells = Array.new((first_day.wday - start_index) % 7) + (1..last_day).to_a
      cells.concat(Array.new((7 - cells.length % 7) % 7))
      cells.each_slice(7).to_a
    end
  end

  module EventData
    IMAGE_EXTENSIONS = %w[.jpg .jpeg .png].freeze
    EVENT_KEYS = %w[start_date end_date text icon].freeze

    module_function

    def load(path:, year:)
      explicit_path = !path.nil?
      source_path = path || "events.yml"
      return {} unless explicit_path || File.file?(source_path)
      raise ArgumentError, "Events file not found: #{source_path}" unless File.file?(source_path)

      document = YAML.safe_load_file(source_path, permitted_classes: [Date], aliases: false)
      unless document.is_a?(Hash) && document.keys == ["events"] && document["events"].is_a?(Array)
        raise ArgumentError, "Invalid events file #{source_path}: expected an events list"
      end

      events_by_date = Hash.new { |events, date| events[date] = [] }
      base_directory = File.dirname(File.expand_path(source_path))
      document["events"].each_with_index do |event, index|
        event_description = "Event #{index + 1} in #{source_path}"
        validate_event!(event, event_description)
        dates = event_dates(event, year, event_description)
        start_date = parse_date(event["start_date"], event_description)
        end_date = parse_date(event["end_date"], event_description)
        indicator = event_indicator(event, base_directory, event_description).merge(
          event_id: index,
          start_date: start_date,
          end_date: end_date,
          multi_day: start_date != end_date
        )
        dates.each { |date| events_by_date[date] << indicator }
      end
      events_by_date
    rescue Psych::Exception => e
      raise ArgumentError, "Unable to parse events file #{source_path}: #{e.message}"
    end

    def validate_event!(event, description)
      raise ArgumentError, "#{description} must be a mapping" unless event.is_a?(Hash)

      unknown_keys = event.keys - EVENT_KEYS
      raise ArgumentError, "#{description} has unknown fields: #{unknown_keys.join(", ")}" unless unknown_keys.empty?

      unless event.key?("start_date") && event.key?("end_date")
        raise ArgumentError, "#{description} must have both start_date and end_date"
      end

      indicators = %w[text icon].select { |key| event.key?(key) }
      raise ArgumentError, "#{description} must have exactly one of text or icon" unless indicators.length == 1
    end

    def event_dates(event, year, description)
      start_date = parse_date(event["start_date"], description)
      end_date = parse_date(event["end_date"], description)
      raise ArgumentError, "#{description} end date must not precede its start date" if end_date < start_date

      first_day = [start_date, Date.new(year, 1, 1, Date::GREGORIAN)].max
      last_day = [end_date, Date.new(year, 12, 31, Date::GREGORIAN)].min
      return [] if last_day < first_day

      (first_day..last_day).to_a
    end

    def parse_date(value, description)
      date = if value.is_a?(Date)
        Date.new(value.year, value.month, value.day, Date::GREGORIAN)
      elsif value.is_a?(String) && value.match?(/\A\d{4}-\d{2}-\d{2}\z/)
        parsed = Date.iso8601(value)
        Date.new(parsed.year, parsed.month, parsed.day, Date::GREGORIAN)
      else
        raise ArgumentError, "#{description} dates must use YYYY-MM-DD format"
      end
      raise ArgumentError, "#{description} dates must be between years 0001 and 9999" unless (1..9999).cover?(date.year)

      date
    rescue Date::Error
      raise ArgumentError, "#{description} contains an invalid date"
    end

    def event_indicator(event, base_directory, description)
      if event.key?("text")
        text = event["text"]
        raise ArgumentError, "#{description} text must be a non-empty string" unless text.is_a?(String) && !text.strip.empty?

        {text: text}
      else
        icon = event["icon"]
        unless icon.is_a?(String) && !icon.strip.empty? && IMAGE_EXTENSIONS.include?(File.extname(icon).downcase)
          raise ArgumentError, "#{description} icon must be a PNG or JPEG path"
        end

        icon_path = File.expand_path(icon, base_directory)
        raise ArgumentError, "#{description} icon not found: #{icon_path}" unless File.file?(icon_path)

        begin
          Prawn::Document.new.build_image_object(icon_path)
        rescue => e
          raise ArgumentError, "Unable to read #{description.downcase} icon #{icon_path}: #{e.message}"
        end
        {icon: icon_path}
      end
    end
  end

  class Generator
    MARGIN = 34.0
    EVENT_BAR_COLOR = "2E6FA3"
    EVENT_BAR_HEIGHT = 12.0
    EVENT_BAR_GAP = 2.0
    EVENT_BAR_BOTTOM_INSET = 3.0
    IMAGE_EXTENSIONS = %w[.jpg .jpeg .png].freeze

    def initialize(year:, start_day:, images_dir: "images", events_path: nil, output_path: nil)
      @year = year
      @start_day = start_day
      @images_dir = images_dir
      @events_path = events_path
      @output_path = output_path || "calendar-#{year}.pdf"
      CalendarGrid.weeks(year: year, month: 1, start_day: start_day)
    end

    def generate
      events = EventData.load(path: @events_path, year: @year)
      pdf = Prawn::Document.new(page_size: "A3", page_layout: :portrait, margin: 0,
        info: {Title: "#{@year} Calendar"})
      1.upto(12) do |month|
        pdf.start_new_page unless month == 1
        draw_montage(pdf, month)
        draw_calendar(pdf, month, events)
      end
      pdf.render_file(@output_path)
      @output_path
    end

    private

    def month_images(month)
      month_images_and_layout(month).first
    end

    def month_images_and_layout(month)
      directory = File.join(@images_dir, format("%04d", @year), format("%02d", month))
      return [[], nil] unless Dir.exist?(directory)

      images = Dir.children(directory).filter_map do |name|
        path = File.join(directory, name)
        path if File.file?(path) && IMAGE_EXTENSIONS.include?(File.extname(name).downcase)
      end
      options = load_month_options(directory, images.length)
      images = natural_sort(images)
      images = images.shuffle if options["order"] == "random"
      [images, options["layout"]]
    end

    def load_month_options(directory, image_count)
      path = File.join(directory, "options.yml")
      return {"order" => "logical", "layout" => nil} unless File.file?(path)

      options = YAML.safe_load_file(path, aliases: false)
      unless options.is_a?(Hash)
        raise ArgumentError, "Invalid options file #{path}: expected a mapping"
      end

      unknown_keys = options.keys - %w[order layout]
      unless unknown_keys.empty?
        raise ArgumentError, "Invalid options file #{path}: unknown fields: #{unknown_keys.join(", ")}"
      end

      order = options.fetch("order", "logical")
      unless %w[logical random].include?(order)
        raise ArgumentError, "Invalid options file #{path}: order must be logical or random"
      end

      layout = options["layout"]
      validate_month_layout!(layout, image_count, path) if layout
      {"order" => order, "layout" => layout && layout["cols"]}
    rescue Psych::Exception => e
      raise ArgumentError, "Unable to parse options file #{path}: #{e.message}"
    end

    def validate_month_layout!(layout, image_count, path)
      unless layout.is_a?(Hash) && layout.keys.sort == %w[cols rows]
        raise ArgumentError, "Invalid options file #{path}: layout must contain rows and cols"
      end

      rows = layout["rows"]
      columns = layout["cols"]
      unless rows.is_a?(Integer) && rows.positive? && columns.is_a?(Array) &&
          columns.length == rows && columns.all? { |count| count.is_a?(Integer) && count.positive? }
        raise ArgumentError, "Invalid options file #{path}: layout rows and cols must be positive and match"
      end
      unless columns.sum == image_count
        raise ArgumentError, "Invalid options file #{path}: layout must account for all #{image_count} images"
      end
    end

    def natural_sort(paths)
      paths.sort_by do |path|
        name = File.basename(path)
        [name.scan(/\d+|\D+/).map { |part| part.match?(/\A\d+\z/) ? [1, part.to_i] : [0, part.downcase] }, name]
      end
    end

    def draw_montage(pdf, month)
      width = pdf.bounds.width
      top = pdf.bounds.height
      height = pdf.bounds.height / 2.0
      images, row_counts = month_images_and_layout(month)

      pdf.fill_color "F2F1ED"
      pdf.fill_rectangle [0, top], width, height
      unless images.empty?
        unless row_counts
          columns = Math.sqrt(images.length * width / height).ceil.clamp(1, images.length)
          row_counts = Array.new(images.length / columns, columns)
          row_counts << images.length % columns unless (images.length % columns).zero?
        end
        tile_height = height / row_counts.length
        image_offset = 0
        row_counts.each_with_index do |count, row_index|
          row = images.slice(image_offset, count)
          tile_width = width / count
          row.each_with_index do |path, column_index|
            draw_image(pdf, path, column_index * tile_width,
              top - row_index * tile_height, tile_width, tile_height)
          end
          image_offset += count
        end
        draw_montage_separators(pdf, width, height, top, row_counts)
      end
    end

    def draw_montage_separators(pdf, width, height, top, row_counts)
      row_height = height / row_counts.length
      pdf.stroke_color "FFFFFF"
      pdf.line_width = 2
      (1...row_counts.length).each do |row|
        pdf.stroke_horizontal_line 0, width, at: top - row * row_height
      end
      row_counts.each_with_index do |count, row_index|
        tile_width = width / count
        tile_top = top - row_index * row_height
        tile_bottom = tile_top - row_height
        (1...count).each do |column|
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
        pdf.renderer.add_content("W n")
        pdf.embed_image(image_object, info, at: [x - (image_width - width) / 2.0,
          top + (image_height - height) / 2.0],
          width: image_width, height: image_height)
      end
    rescue => e
      raise ArgumentError, "Unable to read image #{path}: #{e.message}"
    end

    def draw_calendar(pdf, month, events)
      width = pdf.bounds.width - 2 * MARGIN
      top = pdf.bounds.height / 2.0 - 12
      pdf.fill_color "272B2D"
      pdf.font("Helvetica", style: :bold) do
        pdf.text_box Date::MONTHNAMES[month].upcase, at: [MARGIN, top], width: width - 150,
          height: 45, size: 31, character_spacing: 2
      end
      pdf.font("Helvetica") do
        pdf.text_box @year.to_s, at: [MARGIN + width - 150, top - 5], width: 150,
          height: 35, size: 21, align: :right, color: "7C8583"
      end

      header_top = top - 60
      column_width = width / 7.0
      pdf.fill_color "6B7473"
      CalendarGrid.weekday_headers(@start_day).each_with_index do |day, index|
        pdf.text_box day.upcase, at: [MARGIN + index * column_width, header_top],
          width: column_width, height: 24, size: 10, style: :bold, align: :center,
          character_spacing: 1
      end

      grid_top = header_top - 28
      grid_bottom = MARGIN
      weeks = CalendarGrid.weeks(year: @year, month: month, start_day: @start_day)
      row_height = (grid_top - grid_bottom) / weeks.length
      pdf.stroke_color "D9DDDA"
      pdf.line_width = 0.6
      (0..weeks.length).each do |row|
        pdf.stroke_horizontal_line MARGIN, MARGIN + width, at: grid_top - row * row_height
      end
      (0..7).each do |column|
        x = MARGIN + column * column_width
        pdf.stroke_vertical_line grid_bottom, grid_top, at: x
      end
      pdf.fill_color "303737"
      weeks.each_with_index do |week, row|
        bar_segments = week_event_bar_segments(week, month, events)
        assign_event_bar_lanes(bar_segments, row_height)
        lane_count = bar_segments.map { |segment| segment[:lane] }.max
        bar_reserve = event_bar_reserved_height(lane_count ? lane_count + 1 : 0)
        week.each_with_index do |day, column|
          next unless day

          cell_x = MARGIN + column * column_width
          cell_top = grid_top - row * row_height
          pdf.text_box day.to_s, at: [cell_x + 9, cell_top - 8],
            width: column_width - 18, height: 20, size: 12
          date = Date.new(@year, month, day, Date::GREGORIAN)
          draw_day_events(pdf, events[date] || [], date, cell_x, cell_top, column_width, row_height,
            bar_reserve)
        end
        draw_event_bars(pdf, bar_segments, grid_top - row * row_height, row_height, column_width)
      end
    end

    def week_event_bar_segments(week, month, events)
      events_by_id = {}
      columns_by_id = Hash.new { |columns, id| columns[id] = [] }
      week.each_with_index do |day, column|
        next unless day

        date = Date.new(@year, month, day, Date::GREGORIAN)
        (events[date] || []).each do |event|
          next unless event[:multi_day]

          events_by_id[event[:event_id]] = event
          columns_by_id[event[:event_id]] << column
        end
      end

      columns_by_id.map do |event_id, columns|
        {event: events_by_id.fetch(event_id), first_column: columns.min, last_column: columns.max}
      end.sort_by { |segment| [segment[:first_column], segment[:last_column], segment[:event][:event_id]] }
    end

    def assign_event_bar_lanes(segments, row_height)
      lanes = []
      segments.each do |segment|
        lane = lanes.index { |last_column| last_column < segment[:first_column] }
        if lane
          lanes[lane] = segment[:last_column]
        else
          lanes << segment[:last_column]
          lane = lanes.length - 1
        end
        segment[:lane] = lane
      end

      reserved_height = event_bar_reserved_height(lanes.length)
      if reserved_height >= row_height - 32
        raise ArgumentError, "Overlapping multi-day events do not fit in the calendar week"
      end

      segments
    end

    def event_bar_reserved_height(lane_count)
      return 0 if lane_count.zero?

      EVENT_BAR_BOTTOM_INSET + lane_count * EVENT_BAR_HEIGHT + (lane_count - 1) * EVENT_BAR_GAP
    end

    def draw_event_bars(pdf, segments, row_top, row_height, column_width)
      segments.each do |segment|
        event = segment[:event]
        text = event[:text]
        if text && (text.include?("\n") || pdf.width_of(text, size: 7) >
            (segment[:last_column] - segment[:first_column] + 1) * column_width - 8)
          raise ArgumentError, "Event text for #{event[:start_date].iso8601} does not fit in its calendar bar"
        end

        x = MARGIN + segment[:first_column] * column_width
        width = (segment[:last_column] - segment[:first_column] + 1) * column_width
        bar_bottom = row_top - row_height + EVENT_BAR_BOTTOM_INSET +
          segment[:lane] * (EVENT_BAR_HEIGHT + EVENT_BAR_GAP)
        bar_top = bar_bottom + EVENT_BAR_HEIGHT
        pdf.fill_color EVENT_BAR_COLOR
        pdf.fill_rectangle [x, bar_top], width, EVENT_BAR_HEIGHT
        next unless text

        pdf.fill_color "FFFFFF"
        pdf.text_box text, at: [x + 4, bar_top - 1], width: width - 8, height: EVENT_BAR_HEIGHT - 2,
          size: 7, align: :center, valign: :center
      end
      pdf.fill_color "303737"
    end

    def draw_day_events(pdf, events, date, cell_x, cell_top, cell_width, cell_height, bar_reserve)
      text = events.filter_map { |event| event[:text] unless event[:multi_day] }.join("\n")
      draw_event_text(pdf, text, date, cell_x, cell_top, cell_width, cell_height, bar_reserve) unless text.empty?

      icons = events.filter_map { |event| event[:icon] }
      draw_event_icons(pdf, icons, date, cell_x, cell_top, cell_width, cell_height) unless icons.empty?
    end

    def draw_event_text(pdf, text, date, cell_x, cell_top, cell_width, cell_height, bar_reserve)
      text_width = cell_width - 10
      text_top = cell_top - 29
      text_height = cell_height - 32 - bar_reserve
      required_height = pdf.height_of(text, width: text_width, size: 7, leading: 1)
      if text_height <= 0 || required_height > text_height
        raise ArgumentError, "Event text for #{date.iso8601} does not fit in its day cell"
      end

      pdf.fill_color "4E5B58"
      pdf.text_box text, at: [cell_x + 5, text_top], width: text_width, height: text_height,
        size: 7, leading: 1
      pdf.fill_color "303737"
    end

    def draw_event_icons(pdf, icons, date, cell_x, cell_top, cell_width, cell_height)
      quadrant_width = cell_width / 4.0
      quadrant_height = cell_height / 4.0
      icon_size = [12.0, quadrant_width, quadrant_height].min
      gap = 2.0
      columns = ((quadrant_width + gap) / (icon_size + gap)).floor
      rows = ((quadrant_height + gap) / (icon_size + gap)).floor
      capacity = columns * rows
      if icons.length > capacity
        raise ArgumentError, "Too many event icons for #{date.iso8601} day cell (maximum #{capacity})"
      end

      icons.each_with_index do |path, index|
        column = index % columns
        row = index / columns
        x = cell_x + cell_width * 0.75 + column * (icon_size + gap)
        top = cell_top - row * (icon_size + gap)
        pdf.image path, at: [x, top], fit: [icon_size, icon_size]
      end
    end
  end

  class CLI
    def self.run(argv, output: $stdout, error: $stderr)
      options = {start_day: :mon, images_dir: "images"}
      parser = OptionParser.new do |opts|
        opts.banner = "Usage: ruby a3_calendar.rb --year YYYY --start mon [options]"
        opts.on("--year YEAR", Integer, "Calendar year (1–9999)") { |year| options[:year] = year }
        opts.on("--start DAY", "First weekday: sun, mon, tue, wed, thu, fri, sat (default: mon)") do |day|
          options[:start_day] = day.downcase.to_sym
        end
        opts.on("--images-dir DIRECTORY", "Image root directory (default: images)") do |directory|
          options[:images_dir] = directory
        end
        opts.on("--events FILE", "Event data YAML file (default: events.yml if present)") do |path|
          options[:events_path] = path
        end
        opts.on("--output FILE", "Output PDF path (default: calendar-YYYY.pdf)") do |path|
          options[:output_path] = path
        end
        opts.on("-h", "--help", "Show this help") do
          output.puts opts
          return 0
        end
      end
      remaining = parser.parse(argv)
      raise ArgumentError, "Year is required (--year YYYY)" unless options[:year]
      raise ArgumentError, "Unexpected arguments: #{remaining.join(" ")}" unless remaining.empty?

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
