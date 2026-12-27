require "tuiutil/style"

module Conchula
  alias Ansi = TUIUtil::Ansi
  alias Border = TUIUtil::Border
  alias Color = TUIUtil::Color
  alias Pos = TUIUtil::Pos
  alias Position = TUIUtil::Position
  alias Style = TUIUtil::Style
  alias Table = TUIUtil::Table
  alias Term = TUIUtil::Term

  {% for name in %w[join_horizontal join_vertical overlay side_by_side place place_horizontal place_vertical style_ranges] %}
    # Forwards to `TUIUtil.{{name.id}}`.
    def self.{{name.id}}(*args, **options) : String
      TUIUtil.{{name.id}}(*args, **options)
    end
  {% end %}
end
