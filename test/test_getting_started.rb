# frozen_string_literal: true

require_relative "test_helper"
require_relative "../getting_started"

class GettingStartedTest < A3CalendarTestSupport
  class ScriptedPrompt
    def initialize(root)
      @root = root
      @main_choices = ["Images and monthly layout", "Calendar events", "Finish setup"]
      @copy_answers = [true] + Array.new(11, false)
      @event_answers = [true, false]
      @year_prompt_count = 0
    end

    def ask(question, default: nil)
      case question
      when /Which year/
        @year_prompt_count += 1
        "2027"
      when /Folder containing/ then File.join(@root, "photo-source")
      when /How many rows/ then "2"
      when /Photos in each row/ then "1, 2"
      when /Event start date/ then "04-15"
      when /Event end date/ then "04-15"
      when /Event label/ then "Birthday"
      else
        default
      end
    end

    attr_reader :year_prompt_count

    def select(question, _choices)
      case question
      when /What would you like/ then @main_choices.shift
      when /Image order/ then "Keep current (logical)"
      when /Montage layout for January/ then "Custom rows"
      when /Montage layout/ then "Automatic layout"
      when /How should the event appear/ then "Text label"
      end
    end

    def yes?(question, default: false)
      return @copy_answers.shift unless question == "Add an event?"

      @event_answers.shift || default
    end
  end

  def test_wizard_imports_photos_sets_month_layout_and_appends_event
    Dir.mktmpdir do |directory|
      source = File.join(directory, "photo-source")
      FileUtils.mkdir_p(source)
      3.times { |index| File.write(File.join(source, "photo-#{index}.jpg"), "image") }
      File.write(File.join(source, "readme.txt"), "not an image")
      File.write(File.join(directory, "events.yml"), <<~YAML)
        events:
          - start_date: '2027-01-01'
            end_date: '2027-01-01'
            text: New Year's Day
      YAML
      output = StringIO.new

      prompt = ScriptedPrompt.new(directory)
      status = A3Calendar::GettingStarted::Wizard.new(
        prompt: prompt, root: directory, today: Date.new(2027, 1, 1), output: output
      ).run

      assert_equal 0, status
      assert_equal 1, prompt.year_prompt_count
      january = File.join(directory, "images", "2027", "01")
      assert_equal 3, Dir.children(january).count { |name| name.end_with?(".jpg") }
      options = YAML.safe_load_file(File.join(january, "options.yml"))
      assert_equal({"rows" => 2, "cols" => [1, 2]}, options.fetch("layout"))
      assert_equal "logical", options.fetch("order")
      assert File.file?(File.join(directory, "images", "2027", "12", "options.yml"))
      events = YAML.safe_load_file(File.join(directory, "events.yml"))
      assert_equal 2, events.fetch("events").length
      assert_equal "Birthday", events.fetch("events").last.fetch("text")
      assert_includes output.string, "Setup complete"
    end
  end

  def test_stale_month_layout_is_reported_and_can_be_replaced
    Dir.mktmpdir do |directory|
      File.write(File.join(directory, "options.yml"), "order: logical\nlayout:\n  rows: 1\n  cols: [2]\n")
      output = StringIO.new
      wizard = A3Calendar::GettingStarted::Wizard.new(prompt: Object.new, root: directory, output: output)

      options = wizard.send(:read_month_options, directory, 0)

      assert_equal({"order" => "logical", "layout" => nil}, options)
      assert_includes output.string, "choose a new layout"
    end
  end
end
