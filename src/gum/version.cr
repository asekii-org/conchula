module Gum
  VERSION = {{ `shards version "#{__DIR__}"`.chomp.stringify }}

  # The gum release whose commands, flags and output this port reproduces; `gum version-check` tests against it.
  UPSTREAM_VERSION = "2.0.2"
end
