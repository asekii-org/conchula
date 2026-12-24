#!/usr/bin/env fish
# The session-start.sh flow in fish: `| source` reads the exports, and `conchula session stop` ends every way out.
conchula session start --layout 'row(log, column(menu:12, info):40%)' | source

set branch (git branch --format='%(refname:short)' 2>/dev/null | CONCHULA_PANE=menu conchula choose --header Branch)
or begin
    conchula session stop
    exit 130
end

CONCHULA_PANE=info conchula spin --title "pretending to build $branch" -- sleep 2
echo "built $branch" >$CONCHULA_SESSION_LOG

if CONCHULA_PANE=info conchula confirm "Deploy $branch?"
    echo "deployed $branch" >$CONCHULA_SESSION_LOG
end

conchula session stop
