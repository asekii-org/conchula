module Gum::Commands
  {% for name in %w(Format Pager Completion Man) %}
    module {{name.id}}
      def self.run(v : CLI::Values) : Nil
        raise Error.new("not yet ported")
      end
    end
  {% end %}
end
