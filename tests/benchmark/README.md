# Orgplus performance

Run from the checkout with Neovim 0.13 or later and the Org Tree-sitter
parser installed. Use the same Neovim build, timezone and machine for
comparisons. The benchmark runs one worker at a time.

```sh
make bench
make bench CASES=4x250,40x250,4x2500,100x250 RUNS=3 PROFILE=1
```

Each case is **files × headings per file**. The default cases are
`4x250,40x250,4x2500`. Use a positive multiple of ten for the heading count.
The runner generates the documents once per case. Each group of ten headings
has one parent, a weekly task, a Paris meeting, a deadline, later and
completed work, a checklist, properties and notes. Three entries per group
appear in the week of March 4, 2030, viewed from America/Chicago.

Each column shows the median of three fresh headless Neovim processes unless
`RUNS` is set. Workers use temporary home and XDG directories. Document
generation, Neovim process launch and user plugins are outside the timings.
The OS can cache the generated files. This measures headless editor work,
including explicit redraws, and excludes terminal and GUI latency.

| Column | What it measures |
| --- | --- |
| setup | Load `orgplus` and call `setup` with the generated directory. |
| open | Open the first file with filetype plugins enabled, including lazy initialization and the first redraw. |
| load | Wait for the rest of the background agenda file load. Some work overlaps opening. Parsing can still happen on demand. |
| zones | Run the time zone annotation callback on the open buffer. |
| week | Open and render the week agenda for the first time. |
| redo | Refresh the unchanged agenda, including file discovery and rendering. |
| text | Insert text into a task heading with the buffer API. |
| tags | Change that task's tags through the Org mapping. |
| rezones | Recompute annotations on the edited file. |
| changed | Refresh the week with the unsaved edits. |
| RSS MiB | Resident memory of the whole worker at the end, in MiB. |

Timings are in milliseconds. Both edits include `TextChanged`, a turn of
scheduled callbacks and a redraw. The worker invokes annotation refresh
directly with its automatic timer disabled, so the 150 ms delay cannot spill
into another measurement. It checks file and annotation counts, agenda item
counts after each render, the tag edit and the updated title in the agenda.

`PROFILE=1` adds a separate process per case. It uses LuaJIT's sampling
profiler at a 1 ms interval and reports the four most frequent Org frames
per phase. Each sample goes to the nearest matching frame in the top 20
stack frames, or `(other)` if none match. This can include time spent in
native calls. Small sample counts are noisy. Profiled runs do not contribute
to the medians.

## Baseline on 2026-12-18

The baseline used the pre-optimization code with Neovim 0.13.0, LuaJIT
and Linux x86-64. The second command above produced these medians, rounded to one
decimal place. The results describe a dense synthetic agenda. Real files
can differ substantially in their proportions of dated and repeating items.

| Files × headings | setup | open | load | zones | text | tags | rezones |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 4 × 250 | 10.7 | 66.2 | 1.6 | 26.1 | 8.4 | 10.1 | 15.0 |
| 40 × 250 | 10.5 | 67.8 | 12.3 | 27.6 | 8.1 | 9.9 | 13.9 |
| 4 × 2,500 | 9.5 | 182.4 | 9.2 | 98.8 | 49.2 | 48.3 | 170.4 |
| 100 × 250 | 9.2 | 64.2 | 25.0 | 26.7 | 7.9 | 9.8 | 14.5 |

| Files × headings | Agenda entries | week | redo | changed | RSS MiB |
| --- | ---: | ---: | ---: | ---: | ---: |
| 4 × 250 | 300 | 203.5 | 89.3 | 109.6 | 39.6 |
| 40 × 250 | 3,000 | 1,996.0 | 795.5 | 839.8 | 178.1 |
| 4 × 2,500 | 3,000 | 2,458.3 | 1,211.0 | 1,626.5 | 196.2 |
| 100 × 250 | 7,500 | 5,094.9 | 2,019.4 | 2,215.4 | 411.1 |

Setup stayed near 10 ms. At 250 headings per file, increasing the
collection from four to 100 files had little effect on opening or editing
one file. The first week grew from 0.20 to 5.09 seconds. With the total
fixed at 10,000 headings, a tenfold increase in the size of the open file
raised text edit time about sixfold. Time zone refresh after editing rose
from 14 to 170 ms.

## Findings from the baseline

1. **Read priorities once per file during an agenda render.** In the
   4 × 2,500 case, 28% of samples during an unchanged refresh landed in
   `OrgFile:_get_own_directive`. Agenda sorting calls
   `Headline:get_priority_sort_value`, which asks the file for its priority
   range. In a separate run with call counters, that refresh requested
   the range 3,000 times. With no explicit priorities, each request looked
   for both `#+PRIORITIES` and `#+SETUPFILE`. The refresh made 6,005 calls
   to `Disk.stat` in total. Keep the disk checks for file loading. Reuse
   priority settings only for the current render so a later refresh can
   see changes in the file, an external setup file or the configuration.
2. **Reduce repeated date work.** With 100 files, the first week spent
   11% of samples in `OrgFile:parse` and 8% in `get_ts_captures`. A call to
   `parse` can reuse an existing tree. After the first render, date
   formatting was the largest sampled cost. In both 10,000-heading layouts,
   `OrgAgendaType:_get_agenda_days` built 35,000 candidate agenda items
   per week for 3,000 displayed entries. Consider indexing simple dates by
   day first. Preserve the existing logic for repeaters, ranges, time zone
   changes and overdue items.
3. **Limit work on an edited buffer.** `zone_times.annotations` visits
   every heading. After the two edits in a 2,500-heading buffer, refresh
   called `OrgFile:get_ts_captures` 751 times. Check whether a change
   affects a zoned entry before rebuilding all annotations. For foreground
   edits, measure fold highlighting separately. The text edit had 33 of
   48 samples in `OrgFoldtext:on_line`, too few to estimate a reliable
   percentage.

### Priority lookup experiment

A temporary worker wrapped `OrgFile:get_priority_range` and kept both return
values by file object for one render. Each case ran three control and
three experimental workers interleaved, with a separate pass for call
counts. The table shows medians in milliseconds for control → experiment.
The SHA-256 hashes of the agenda buffer text matched at each stage.
This check covers the generated documents and excludes highlights and
virtual text.

| Files × headings | First week | Unchanged refresh | Refresh after edits |
| --- | ---: | ---: | ---: |
| 4 × 2,500 | 2,519 → 1,972 | 1,269 → 847 | 1,656 → 1,115 |
| 40 × 250 | 1,984 → 1,916 | 823 → 754 | 881 → 804 |

## After the performance changes on 2026-12-18

The same four cases ran with the same command and environment as the
baseline. The worker and generated documents are unchanged. Medians are in
milliseconds, except for memory.

| Files × headings | setup | open | load | zones | text | tags | rezones |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 4 × 250 | 9.5 | 64.1 | 2.1 | 22.3 | 7.2 | 15.0 | 8.4 |
| 40 × 250 | 9.2 | 65.3 | 12.9 | 22.0 | 6.1 | 11.4 | 6.1 |
| 4 × 2,500 | 10.1 | 167.7 | 7.7 | 65.7 | 6.1 | 76.5 | 85.0 |
| 100 × 250 | 10.6 | 65.9 | 23.9 | 20.2 | 6.6 | 10.9 | 6.3 |

| Files × headings | week | redo | changed | RSS MiB |
| --- | ---: | ---: | ---: | ---: |
| 4 × 250 | 155.1 | 38.7 | 73.0 | 41.4 |
| 40 × 250 | 1,453.9 | 286.1 | 366.2 | 178.5 |
| 4 × 2,500 | 1,513.1 | 395.2 | 753.1 | 196.3 |
| 100 × 250 | 3,486.1 | 896.9 | 1,001.3 | 404.9 |

In the 4 × 2,500 case the first week took 38% less time, unchanged
refreshes took 67% less and refreshes after editing took 54% less.
A separate run with counters compared the optimized code with the earlier implementation.
The SHA-256 hashes of the agenda text matched on all three renders.
The comparison excludes highlights and virtual text.

* Each render reads the priority scale once per file. Disk checks on
  unchanged refresh fell from 6,005 to 13. The next render reads the
  settings again, including nested setup files.
* Checking simple timestamps against the viewer's calendar day reduced
  agenda item construction from 35,000 to 9,000 per week. Today still
  considers every candidate for warnings, habits and overdue work. Date
  ranges, repeaters and overnight arrivals retain their occurrence checks.
* Annotations reuse the previous refresh's results for unchanged entries,
  relative to their current positions. After the two edits,
  `OrgFile:get_ts_captures` calls fell from 751 to one. Refresh still
  parses the file, finds property drawers and redraws the marks.
* Fold highlighting waits for a pending parse before looking up new
  colors. Edits that preserve the line count also redraw bullets only
  around the changed lines. The large buffer's first text edit fell from
  49 to 6 ms. The tag command immediately following it rose from 48 to
  77 ms because it needs an up-to-date tree. The two medians together
  fell from 98 to 83 ms. This sequence has no typing pause in which the
  background parse could finish.
