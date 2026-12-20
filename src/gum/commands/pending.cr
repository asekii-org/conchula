module Gum::Commands
  {% for name in %w(Choose FilePicker Filter Format Pager Spin Write Completion Man) %}
    module {{name.id}}
      def self.run(v : CLI::Values) : Nil
        raise Error.new("not yet ported")
      end
    end
  {% end %}
end
