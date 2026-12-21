# A3 Yearly Calendar

A ruby script to generate an A3 portrait calendar where the top half of each page is a montage of images
and the bottom half is the monthly calendar.

## Installation

Install Ruby and Bundler, then run:

```sh
bundle install
```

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

Omit `layout` to use the default layout.

## Events

Modify `events.yml` in the root directory to show events on the calendar. Dates use `YYYY-MM-DD` format
and each entry requires `start_date` and `end_date`. For single day events, you can use the same date
for both `start_date` and `end_date`. Each event also requires the assignment of either `text` or `icon`.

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

Icons must be `.png` or `.jpg/.jpeg` files.

## Generate a calendar

```sh
bundle exec ruby a3_calendar.rb --year 2027 --start mon
bundle exec ruby a3_calendar.rb --year 2027 --start mon --events data/events.yml
```

This writes `calendar-2027.pdf` in the current directory.

When generating the calendar, you can add the`--start` flag to use a different start day for each week.
Options are `sun`, `mon`, `tue`, `wed`, `thu`, `fri`, `sat`. The default is monday. If you need help,
use the `--help` flag.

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