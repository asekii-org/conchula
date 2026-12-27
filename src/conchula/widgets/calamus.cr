require "calamus"

module Conchula
  # Key binding helpers for the editor's keymap.
  alias Editing = TextEditUtil::Keys
end

module Conchula::Widgets
  # Shared with calamus, whose editor and pager take and send these.
  alias Binding = Calamus::Widgets::Binding
  alias Help = Calamus::Widgets::Help
  alias Viewport = Calamus::Widgets::Viewport
  alias Cursor = Calamus::Widgets::Cursor
  alias Clipboard = Calamus::Widgets::Clipboard
end
