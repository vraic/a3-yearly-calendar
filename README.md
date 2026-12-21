# A3 Yearly Calendar

This Ruby script generates an A3 annual calendar in portrait orientation. The output is a 12 page PDF in A3 size
where the top half of each page is a montage of images you supply and the bottom half is a monthly calendar.

There's full support for single and multi-day events, various montage layouts (there's always one photo that
seems to have issues lining up...) and calendar styling.

Take the PDF then print it on your own printer using decent quality paper.

## Sample output

January 2027, generated with four winter photos from Unsplash:

![Sample January 2027 calendar page](screenshots/january-2027.png)

Sample photos: [winter forest](https://images.unsplash.com/photo-1483664852095-d6cc6870702d), [frost detail](https://images.unsplash.com/photo-1478265409131-1f65c88f965c), [snowy mountain range](https://images.unsplash.com/photo-1483921020237-2ff51e8e4b22), and [snowy peaks](https://images.unsplash.com/photo-1418985991508-e47386d96a71), all from [Unsplash](https://unsplash.com).

## Installation

Install Ruby 4.0.10 and the project dependencies. An internet connection is required during setup.

### 1. Download the project

Download the project as a ZIP file and extract it. In the extracted `a3-yearly-calendar` folder, confirm that `Gemfile` and `a3_calendar.rb` are present.

### 2. Install mise

Install `mise` by following the [mise installation instructions](https://mise.jdx.dev/installing-mise.html) for your operating system. You will use it in step 4 to install Ruby 4.0.10 for this project.

### 3. Open a terminal in the project folder

Run the following commands from the project folder containing `Gemfile`.

- **Windows:** In File Explorer, open the extracted folder, right-click an empty area, and choose **Open in Terminal**.
- **macOS:** In Terminal, use `cd` followed by the path to the extracted folder. You can drag the folder from Finder into Terminal to insert its path.

### 4. Install Ruby and the project packages

Install and select Ruby 4.0.10 for this project:

```sh
mise use ruby@4.0.10
```

This creates a `mise.toml` file in the project folder to select Ruby 4.0.10. Check the installed version:

```sh
ruby --version
```

Confirm the output reports Ruby 4.0.10. If the command cannot find `mise` or `ruby`, close and reopen the terminal. If the issue persists, check the shell activation steps in step 2.

Install Bundler, then the project dependencies:

```sh
gem install bundler
bundle install
```

When `bundle install` completes, the dependencies are ready. If it reports that `Gemfile` cannot be found, return to step 3 and switch to the project folder.

### 5. Generate a test calendar

Generate a sample calendar to verify the setup:

```sh
bundle exec ruby a3_calendar.rb --year 2027 --start mon
```

The command should report `Created calendar-2027.pdf` in the project folder.

## Images

Put image files (`.jpg/.jpeg` or `.png`) in `images/YYYY/MM` as shown below.

```text
images/2027/01/photo.jpg
images/2027/01/another.png
images/2027/02/photo.jpg
```

Images are ordered by filename (e.g. `photo-2.jpg` comes before `photo-10.jpg`). When an image is
displayed in the montage, it'll be cropped, not distorted. For clarity, the montage area boundaries
are the top and side edges of the page and the vertical midpoint.

Photos have narrow separators between tiles but no outer padding or border. All images in each
month's folder are loaded into the montage. Missing or empty folders still produce a calendar page with
a full-size blank montage area.

There's an optional `options.yml` you can add to a month's folder to randomise its image order
or specify the number of images in each layout row.

```text
images/2026/01/options.yml
```

```yaml
order: random # logical (default) or random
layout:
  rows: 2
  cols: [2, 1] # images per row - total must sum to the month's image count
```

## Events

Use `events.yml` in the root directory to show events on the calendar. Dates use `YYYY-MM-DD` format
and each entry requires `start_date` and `end_date`. For single day events, you can use the same date
for both dates. Each event also requires the assignment of either `text` or `icon`. 
Any icons used must be `.png` or `.jpg/jpeg` format.

```yaml
events:
  - start_date: 2026-04-15
    end_date: 2026-04-15
    text: Birthday
  - start_date: 2026-12-24
    end_date: 2027-01-02
    text: Christmas holidays
  - start_date: 2026-08-08
    end_date: 2026-08-08
    icon: icons/birthday.png
```

## Generate a calendar

```sh
bundle exec ruby a3_calendar.rb --year 2027 --start mon
bundle exec ruby a3_calendar.rb --year 2027 --start mon --events data/events.yml
```

This writes `calendar-2027.pdf` in the current directory. When generating the calendar, add `--start`
to use a different start day for your weeks (default: `mon`). Additional options can be found in `--help`.

```sh
bundle exec ruby a3_calendar.rb --help
```

## Tests and Standards

```sh
ruby -Itest test/test_a3_calendar.rb
bundle exec standardrb
```

## License

This software is released under the [MIT License](https://opensource.org/licenses/MIT).