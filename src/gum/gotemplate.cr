module Gum
  # A port of Go's `text/template` for values without fields: nil, booleans, numbers and strings.
  module GoTemplate
    # Raised for template syntax and execution errors, with Go's message.
    class Error < Gum::Error
    end
  end
end

require "./gotemplate/strconv"
require "./gotemplate/lexer"
require "./gotemplate/node"
require "./gotemplate/parser"
require "./gotemplate/exec"
require "./gotemplate/builtins"
