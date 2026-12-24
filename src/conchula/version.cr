module Conchula
  VERSION = {{ `shards version "#{__DIR__}"`.chomp.stringify }}

  # The compatibility version, which stands for the set of commands and flags; `conchula version-check` tests against it.
  UPSTREAM_VERSION = "2.0.2"
end
