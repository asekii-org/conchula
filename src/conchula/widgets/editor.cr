require "calamus"

module Conchula::Widgets
  # A modal text editor with multiple selections, undo, registers, macros,
  # search, completion and syntax colors.
  #
  # ```
  # editor = Conchula::Widgets::Editor.open("shard.yml")
  # editor.width = 80
  # editor.height = 24
  # editor.focus
  # ```
  #
  # Keys come from a `Keymap`, colors from the theme `CONCHULA_FORMAT_THEME` names (`pink` by default) unless
  # *theme* names another. Saving and quitting are up to the program that shows the editor.
  class Editor < Calamus::Widgets::Editor
    # Returns an editor of *session*, which the caller may share with other code.
    def initialize(session : TextEditUtil::View, *, keymap : Keymap = Keymap.modal, cursor : Cursor = Cursor.new,
                   theme : String = Markdown.document_theme)
      super(session, keymap: keymap, cursor: cursor, theme: theme)
    end

    # Returns an editor of *text*.
    def self.new(text : String, *, keymap : Keymap = Keymap.modal, theme : String = Markdown.document_theme) : self
      super(text, keymap: keymap, theme: theme)
    end

    # Returns an empty editor.
    def self.new(*, keymap : Keymap = Keymap.modal, theme : String = Markdown.document_theme) : self
      new("", keymap: keymap, theme: theme)
    end

    # Returns an editor of the file at *path*, empty when there is no such file yet. Raises when it cannot be read.
    def self.open(path : String | Path, *, keymap : Keymap = Keymap.modal,
                  theme : String = Markdown.document_theme) : self
      super(path, keymap: keymap, theme: theme)
    end
  end
end
