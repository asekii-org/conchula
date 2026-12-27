# Changelog

All notable changes to this project are documented in this file.

## [0.32.0] - 2026-12-27

### Added

- tui: forward text cursors and desktop drags through panes

### Fixed

- deps: raise tuiutil to 0.3 and calamus to 0.4.2
- deps: raise calamus to 0.5

## [0.31.0] - 2026-12-27

### Added

- add charm themes and yaml theme files

## [0.30.0] - 2026-12-27

### Breaking

- build the editor and pager on calamus

## [0.29.4] - 2026-12-27

### Fixed

- update treesitter and restore completion fixtures

## [0.29.1] - 2026-12-27

### Fixed

- restore generated completion fixtures

## [0.29.0] - 2026-12-27

### Breaking

- use vtutil for terminal emulation

## [0.28.0] - 2026-12-26

### Added

- shell: put prompt inline with output

## [0.27.0] - 2026-12-25

### Added

- call prompts and output commands from crystal
- call spin and term from crystal
- run sessions from crystal

## [0.26.0] - 2026-12-25

### Added

- declare script flags with args and send events across panes

## [0.25.0] - 2026-12-25

### Added

- show shift+enter as the new line key in shell and write

## [0.24.1] - 2026-12-25

### Fixed

- draw commands inside the shell holding their session pane

## [0.24.0] - 2026-12-24

### Added

- draw pane titles with rounded ends and join split frames

## [0.23.0] - 2026-12-24

### Added

- add terminal mode and split shells to conchula shell
- show held pane prefix and mouse pointer shapes

## [0.22.0] - 2026-12-24

### Added

- shell: keep shell state, open full-screen programs, complete
- resize panes, add buttons with hover and a status line

## [0.21.1] - 2026-12-24

### Fixed

- map ctrl+i, ctrl+m and ctrl+[ as tab, enter and esc

## [0.21.0] - 2026-12-24

### Added

- add per-run key maps

## [0.20.0] - 2026-12-24

### Breaking

- replace go templates with style segments

## [0.19.0] - 2026-12-24

### Added

- read split keys and kitty key reports, add word keys

## [0.18.0] - 2026-12-24

### Breaking

- fold panes and stack them under title rows

## [0.17.1] - 2026-12-24

### Fixed

- fail prompts that have no terminal instead of hanging

## [0.17.0] - 2026-12-24

### Breaking

- add mouse support to prompts

## [0.16.0] - 2026-12-24

### Added

- session: add boxes, gaps, padding and size limits to layouts

## [0.15.0] - 2026-12-24

### Added

- add modal editor widget
- add edit command

## [0.14.0] - 2026-12-24

### Breaking

- rename gum to conchula

## [0.13.1] - 2026-12-24

### Fixed

- keep prompt undo, make drafts and history private, write safe underline colors

## [0.13.0] - 2026-12-24

### Added

- add undo to write and the shell prompt, keep all styles in terminal panes

## [0.12.6] - 2026-12-24

### Fixed

- filter: hold --selected to the limit
- filter: keep the cursor in view at the ends with --reverse
- input: keep scrolling when the prompt fills the window
- input: measure placeholders by cell width
- spin: report a missing command when stdout is not a terminal

## [0.12.5] - 2026-12-23

### Fixed

- file: keep the picker in its window and escape file names

## [0.12.4] - 2026-12-21

### Fixed

- file: show the cursor row and honor --height

## [0.12.3] - 2026-12-21

### Fixed

- redraw inline prompts after resizes, keep filter height, order clipboard

## [0.12.2] - 2026-12-21

### Fixed

- filter on pasted text, submit with enter typed ahead

## [0.12.1] - 2026-12-21

### Fixed

- escape fish completions, toggle choose with space, fix resize redraw

## [0.12.0] - 2026-12-21

### Breaking

- shell: run programs on terminals in the shell and sessions

## [0.11.0] - 2026-12-21

### Added

- table: add an inner border to table --print

## [0.10.0] - 2026-12-21

### Added

- session: run session commands in the server through a C client

## [0.9.0] - 2026-12-21

### Added

- add --quiet-empty to choose and filter

## [0.8.0] - 2026-12-21

### Breaking

- shell: take / commands at the shell prompt

## [0.7.0] - 2026-12-21

### Breaking

- shell: show each command as a foldable block

## [0.6.0] - 2026-12-21

### Breaking

- pager: run the pager on calamus with code block modes

### Added

- add pane layouts, gum shell and gum session

## [0.5.0] - 2026-12-21

### Added

- pager: add raw view and help pane, keep the footer on screen

## [0.4.0] - 2026-12-21

### Added

- pager: open files, toggle wrapping, scroll sideways and use the mouse

## [0.3.0] - 2026-12-21

### Added

- pager: render documents at the pager's width

## [0.2.0] - 2026-12-21

### Added

- format: detect and render reStructuredText, man pages and AsciiDoc

## [0.1.0] - 2026-12-21

### Added

- port gum v2.0.2 to Crystal
