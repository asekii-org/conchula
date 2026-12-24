module Conchula
  # Go's `unicode` character classes the ports of Go formatting rely on.
  module GoUnicode
    # Format (Cf), private-use and surrogate ranges Go's `unicode.IsPrint` rejects besides controls and spaces.
    NON_PRINTABLE = [
      0x00AD..0x00AD, 0x0600..0x0605, 0x061C..0x061C, 0x06DD..0x06DD, 0x070F..0x070F,
      0x08E2..0x08E2, 0x180E..0x180E, 0x200B..0x200F, 0x202A..0x202E, 0x2060..0x2064,
      0x2066..0x206F, 0xD800..0xF8FF, 0xFEFF..0xFEFF, 0xFFF9..0xFFFB, 0x110BD..0x110BD,
      0x1BCA0..0x1BCA3, 0x1D173..0x1D17A, 0xE0001..0xE007F, 0xF0000..0x10FFFF,
    ]

    # Returns whether *c* is printable as Go's `unicode.IsPrint` defines it: no controls, no spaces but U+0020,
    # no format or private-use characters.
    def self.print?(c : Char) : Bool
      return true if c == ' '
      return false if c.control? || c.whitespace?
      o = c.ord
      NON_PRINTABLE.none? { |r| r.includes?(o) }
    end
  end
end
