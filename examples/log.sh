#!/usr/bin/env bash
# Leveled, structured log lines on stderr, as a script's progress report.
set -euo pipefail

conchula log --level info "starting backup"
conchula log --structured --level debug "reading config" path ~/.config/backup.toml
conchula log --structured --time kitchen --level warn "disk almost full" free 2GiB
conchula log --structured --level error "upload failed" host backup.local code 503
conchula log --structured --formatter json --level info "done" files 42
