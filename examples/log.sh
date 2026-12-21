#!/usr/bin/env bash
# Leveled, structured log lines on stderr, as a script's progress report.
set -euo pipefail

gum log --level info "starting backup"
gum log --structured --level debug "reading config" path ~/.config/backup.toml
gum log --structured --time kitchen --level warn "disk almost full" free 2GiB
gum log --structured --level error "upload failed" host backup.local code 503
gum log --structured --formatter json --level info "done" files 42
