#!/usr/bin/env fish
# The session-start.sh flow in fish: `| source` reads the exports, and `gum session stop` ends every way out.
gum session start --layout 'row(log, column(menu:12, info):40%)' | source

set branch (git branch --format='%(refname:short)' 2>/dev/null | GUM_PANE=menu gum choose --header Branch)
or begin
    gum session stop
    exit 130
end

GUM_PANE=info gum spin --title "pretending to build $branch" -- sleep 2
echo "built $branch" >$GUM_SESSION_LOG

if GUM_PANE=info gum confirm "Deploy $branch?"
    echo "deployed $branch" >$GUM_SESSION_LOG
end

gum session stop
