[[ -o aliases ]] && __cq_aliases=1
\builtin unsetopt aliases
__cq_home=$1 __cq_in=$2 __cq_out=$3 __cq_line=$4
set --

__cq_save() {
  local __cq_opts="$(builtin setopt)"
  emulate -L zsh
  zmodload zsh/parameter
  local __cq_n
  local -A __cq_base
  {
    for __cq_n in ${(f)__cq_opts}; do
      case $__cq_n in
        (interactive|zle|monitor|shinstdin|privileged|login|singlecommand|norcs|noaliases|correct|correctall|noexec|xtrace|nohashdirs) ;;
        (*) print -r -- "setopt $__cq_n" ;;
      esac
    done
    zmodload -L
    typeset -p fpath
    typeset -f
    print -r -- 'unalias -a'
    alias -L
  } >| $__cq_out/rc
  if [[ ! -e $__cq_home/base ]]; then
    command ${__cq_shell:-zsh} -f -c 'zmodload zsh/parameter; print -rl -- ${(k)parameters}' >| $__cq_home/base
  fi
  for __cq_n in ${(f)"$(<$__cq_home/base)"}; do __cq_base[$__cq_n]=1; done
  for __cq_n in ${(k)parameters}; do
    (( ${+__cq_base[$__cq_n]} )) && continue
    [[ $__cq_n == __cq_* ]] && continue
    [[ ${parameters[$__cq_n]} == *(export|special|local)* ]] && continue
    typeset -p -- $__cq_n
  done >| $__cq_out/vars 2>/dev/null
  print -rl -- ${(k)aliases} ${(k)galiases} ${(k)functions} ${(k)builtins} ${(k)reswords} >| $__cq_out/words
  print -rn -- "$PWD"$'\0'"$OLDPWD"$'\0' >| $__cq_out/dir
  /usr/bin/env -0 >| $__cq_out/env
}

__cq_shell=$0
(( __cq_aliases )) && builtin setopt aliases
if [[ -z $__cq_in ]]; then
  __cq_save
else
  # zsh starts with OLDPWD at PWD, and `cd -` ignores an assignment to it.
  if [[ -s $__cq_in/dir ]]; then
    __cq_here=$PWD
    { builtin cd -q -- "${${(0)"$(<$__cq_in/dir)"}[2]}" && builtin cd -q -- "$__cq_here" } 2>/dev/null
  fi
  { . $__cq_in/rc; . $__cq_in/vars } 2>/dev/null
  builtin trap __cq_save EXIT
  builtin eval "$__cq_line"
fi
