set -g __cq_home $argv[1]
set -g __cq_in $argv[2]
set -g __cq_out $argv[3]
set -g __cq_line $argv[4]
set -e argv

function __cq_save
    begin
        echo "set -g fish_function_path "(string escape -- $fish_function_path | string join ' ')
        for __cq_n in (functions --all --names)
            string match -q '__cq_*' -- $__cq_n; and continue
            set -l __cq_d (functions --details -- $__cq_n)
            switch $__cq_d
                case embedded:functions/alias.fish
                case 'embedded:*'
                    continue
                case '/*'
                    contains -- (path dirname -- $__cq_d) $fish_function_path; and continue
            end
            functions -- $__cq_n
        end
        abbr --show
    end >$__cq_out/rc
    if not test -e $__cq_home/base
        set -l __cq_fish (status fish-path)
        command $__cq_fish --no-config -c 'set --names' >$__cq_home/base
    end
    set -l __cq_base (cat $__cq_home/base)
    for __cq_n in (set --global --names)
        string match -q '__cq_*' -- $__cq_n; and continue
        contains -- $__cq_n $__cq_base; and continue
        set -gxq $__cq_n; and continue
        echo "set -g $__cq_n "(string escape -- $$__cq_n | string join ' ')
    end >$__cq_out/vars 2>/dev/null
    begin
        functions --all --names
        builtin --names
    end >$__cq_out/words
    printf '%s\0' $PWD "$OLDPWD" >$__cq_out/dir
    /usr/bin/env -0 >$__cq_out/env
end

if test -z "$__cq_in"
    __cq_save
else
    begin
        source $__cq_in/rc
        source $__cq_in/vars
    end 2>/dev/null
    function __cq_exit --on-event fish_exit
        __cq_save
    end
    eval $__cq_line
end
