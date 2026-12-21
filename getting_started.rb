# frozen_string_literal: true

require "date"
require "fileutils"
require "tty-prompt"
require "yaml"

require_relative "a3_calendar"

module A3Calendar
  module GettingStarted
    MONTHS = %w[January February March April May June July August September October November December].freeze

    class Wizard
      IMAGE_EXTENSIONS = %w[.jpg .jpeg .png].freeze

      def initialize(prompt: TTY::Prompt.new, root: Dir.pwd, today: Date.today, output: $stdout)
        @prompt = prompt
        @root = File.expand_path(root)
        @today = today
        @output = output
      end

      def run
        @output.puts "Welcome to the A3 Yearly Calendar setup."
        year = ask_year

        loop do
          section = @prompt.select("What would you like to set up?", [
            "Images and monthly layout",
            "Calendar events",
            "Finish setup"
          ])
          case section
          when "Images and monthly layout"
            setup_images(year)
          when "Calendar events"
            setup_events(year)
          else
            @output.puts "Setup complete. Generate your calendar with:"
            @output.puts "bundle exec ruby a3_calendar.rb --year #{year} --start mon"
            return 0
          end
        end
      rescue Interrupt
        @output.puts "Setup cancelled."
        130
      rescue ArgumentError, IOError, SystemCallError, Psych::Exception => e
        @output.puts "Setup stopped: #{e.message}"
        1
      end

      private

      def ask_year
        loop do
          answer = @prompt.ask("Which year is your calendar for?", default: @today.year.to_s)
          year = Integer(answer, 10)
          return year if (1..9999).cover?(year)

          @output.puts "Enter a year from 1 to 9999."
        rescue ArgumentError, TypeError
          @output.puts "Enter a whole-number year from 1 to 9999."
        end
      end

      def setup_images(year)
        year_directory = File.join(@root, "images", format("%04d", year))
        FileUtils.mkdir_p(year_directory)
        MONTHS.each_with_index do |month_name, index|
          month = index + 1
          directory = File.join(year_directory, format("%02d", month))
          FileUtils.mkdir_p(directory)
          image_count = image_files(directory).length
          photo_label = (image_count == 1) ? "photo" : "photos"
          @output.puts "\n#{month_name}: #{image_count} #{photo_label} currently in #{relative_path(directory)}."
          if @prompt.yes?("Copy photos from another folder?", default: false)
            source = @prompt.ask("Folder containing this month's photos (leave blank to skip)")
            image_count += copy_images(source, directory) unless source.to_s.strip.empty?
          end
          configure_month(directory, month_name, image_count)
        end
      end

      def image_files(directory)
        Dir.children(directory).filter_map do |name|
          path = File.join(directory, name)
          path if File.file?(path) && IMAGE_EXTENSIONS.include?(File.extname(name).downcase)
        end
      end

      def copy_images(source, destination)
        source_directory = File.expand_path(source, @root)
        raise ArgumentError, "Photo folder not found: #{source}" unless Dir.exist?(source_directory)

        candidates = image_files(source_directory)
        copied = 0
        candidates.each do |path|
          target = File.join(destination, File.basename(path))
          if File.exist?(target)
            @output.puts "Skipped existing file #{File.basename(path)}."
          else
            FileUtils.cp(path, target)
            copied += 1
          end
        end
        photo_label = (copied == 1) ? "photo" : "photos"
        @output.puts "Copied #{copied} #{photo_label}."
        copied
      end

      def configure_month(directory, month_name, image_count)
        options = read_month_options(directory, image_count)
        order_choice = @prompt.select("Image order for #{month_name} (current: #{options.fetch("order")})", [
          "Keep current (#{options.fetch("order")})",
          "Filename order",
          "Random order"
        ])
        order = case order_choice
        when "Filename order" then "logical"
        when "Random order" then "random"
        else options.fetch("order")
        end

        layout = options["layout"]
        if image_count.zero?
          @output.puts "Add photos before setting a custom layout."
          layout = nil
        else
          current_layout = layout ? "#{layout.fetch("rows")} rows" : "automatic"
          layout_choice = @prompt.select("Montage layout for #{month_name} (current: #{current_layout})", [
            "Keep current (#{current_layout})",
            "Automatic layout",
            "Custom rows"
          ])
          layout = case layout_choice
          when "Automatic layout" then nil
          when "Custom rows" then ask_layout(image_count)
          else layout
          end
        end

        document = {"order" => order}
        document["layout"] = layout if layout
        File.write(File.join(directory, "options.yml"), YAML.dump(document))
      end

      def read_month_options(directory, image_count)
        path = File.join(directory, "options.yml")
        return {"order" => "logical", "layout" => nil} unless File.file?(path)

        options = YAML.safe_load_file(path, aliases: false)
        unless options.is_a?(Hash) && (options.keys - %w[order layout]).empty?
          raise ArgumentError, "Invalid options file #{relative_path(path)}: expected order and layout fields"
        end
        order = options.fetch("order", "logical")
        raise ArgumentError, "Invalid image order in #{relative_path(path)}" unless %w[logical random].include?(order)

        layout = options["layout"]
        if layout
          begin
            validate_layout!(layout, image_count, path)
          rescue ArgumentError => e
            @output.puts "#{e.message}; choose a new layout for this month."
            layout = nil
          end
        end
        {"order" => order, "layout" => layout}
      rescue Psych::Exception => e
        raise ArgumentError, "Unable to read #{relative_path(path)}: #{e.message}"
      end

      def validate_layout!(layout, image_count, path)
        unless layout.is_a?(Hash) && layout.keys.sort == %w[cols rows] &&
            layout["rows"].is_a?(Integer) && layout["rows"].positive? &&
            layout["cols"].is_a?(Array) && layout["cols"].length == layout["rows"] &&
            layout["cols"].all? { |count| count.is_a?(Integer) && count.positive? } &&
            layout["cols"].sum == image_count
          raise ArgumentError, "Invalid layout in #{relative_path(path)}; it must account for all #{image_count} photos"
        end
      end

      def ask_layout(image_count)
        loop do
          rows = Integer(@prompt.ask("How many rows? (1–#{image_count})"), 10)
          unless (1..image_count).cover?(rows)
            @output.puts "Choose between 1 and #{image_count} rows."
            next
          end

          columns = @prompt.ask("Photos in each row, comma-separated (must total #{image_count})")
            .split(",").map { |value| Integer(value.strip, 10) }
          if columns.length == rows && columns.all?(&:positive?) && columns.sum == image_count
            return {"rows" => rows, "cols" => columns}
          end
          @output.puts "Enter #{rows} positive row counts that add up to #{image_count}."
        rescue ArgumentError, TypeError
          @output.puts "Use whole numbers for the row count and photo counts."
        end
      end

      def setup_events(year)
        path = File.join(@root, "events.yml")
        events = read_events(path, year)
        event_label = (events.length == 1) ? "event" : "events"
        @output.puts "\n#{events.length} #{event_label} currently in #{relative_path(path)}."
        added = false
        while @prompt.yes?("Add an event?", default: false)
          events << ask_event(year)
          added = true
        end
        if added
          File.write(path, YAML.dump({"events" => events}))
          @output.puts "Saved #{events.length} events to #{relative_path(path)}."
        else
          @output.puts "No changes made to events."
        end
      end

      def read_events(path, year)
        return [] unless File.file?(path)

        A3Calendar::EventData.load(path: path, year: year)
        document = YAML.safe_load_file(path, permitted_classes: [Date], aliases: false)
        events = document.fetch("events")
        events.each do |event|
          %w[start_date end_date].each do |key|
            event[key] = event[key].iso8601 if event[key].is_a?(Date)
          end
        end
        events
      end

      def ask_event(year)
        date_hint = "MM-DD for #{year}, or YYYY-MM-DD for another year"
        start_date = ask_date("Event start date (#{date_hint})", year)
        end_date = ask_date("Event end date (#{date_hint})", year)
        raise ArgumentError, "Event end date must not be before its start date" if end_date < start_date

        event = {"start_date" => start_date.iso8601, "end_date" => end_date.iso8601}
        kind = @prompt.select("How should the event appear?", ["Text label", "Image icon"])
        if kind == "Text label"
          text = @prompt.ask("Event label")
          raise ArgumentError, "Event label cannot be empty" if text.to_s.strip.empty?

          event["text"] = text
        else
          icon = @prompt.ask("Icon path relative to the project folder (png/jpg)")
          icon_path = File.expand_path(icon, @root)
          unless IMAGE_EXTENSIONS.include?(File.extname(icon).downcase) && File.file?(icon_path)
            raise ArgumentError, "Icon must be an existing .png or .jpg file"
          end

          event["icon"] = icon
        end
        event
      end

      def ask_date(question, year)
        value = @prompt.ask(question)
        if value.match?(/\A\d{2}-\d{2}\z/)
          month, day = value.split("-").map { |part| Integer(part, 10) }
          Date.new(year, month, day)
        elsif value.match?(/\A\d{4}-\d{2}-\d{2}\z/)
          Date.iso8601(value)
        else
          raise ArgumentError, "Dates must use MM-DD or YYYY-MM-DD format"
        end
      rescue Date::Error
        raise ArgumentError, "Enter a valid calendar date in MM-DD or YYYY-MM-DD format"
      end

      def relative_path(path)
        path.delete_prefix("#{@root}#{File::SEPARATOR}")
      end
    end
  end
end

exit A3Calendar::GettingStarted::Wizard.new.run if $PROGRAM_NAME == __FILE__
