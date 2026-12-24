shopt -q expand_aliases && __cq_aliases=1
\shopt -u expand_aliases
__cq_home=$1 __cq_in=$2 __cq_out=$3 __cq_line=$4
set --

__cq_save() {
  local __cq_n __cq_d IFS=$' \t\n'
  local -A __cq_base
  {
    builtin shopt -p
    builtin set +o | while read -r __cq_n; do
      case $__cq_n in
        *monitor | *histexpand | *history | *emacs | *vi | *noexec | *onecmd | *xtrace) ;;
        *) builtin printf '%s\n' "$__cq_n" ;;
      esac
    done
    builtin declare -f
    builtin printf '%s\n' 'unalias -a'
    builtin alias -p
    builtin printf '%s\n' 'shopt -s expand_aliases'
  } >| "$__cq_out/rc"
  if [[ ! -e $__cq_home/base ]]; then
    "$__cq_shell" --norc --noprofile -c 'f() { local -A x; compgen -v; }; f' >| "$__cq_home/base"
  fi
  while read -r __cq_n; do __cq_base[$__cq_n]=1; done < "$__cq_home/base"
  while read -r __cq_n; do
    [[ -n ${__cq_base[$__cq_n]} || $__cq_n == __cq_* ]] && continue
    __cq_d=$(builtin declare -p "$__cq_n") || continue
    [[ $__cq_d == 'declare -'*([!\ ])[xr]* ]] && continue
    builtin printf '%s\n' "$__cq_d"
  done < <(builtin compgen -v) >| "$__cq_out/vars" 2>/dev/null
  builtin compgen -A alias -A function -A builtin -A keyword >| "$__cq_out/words"
  builtin printf '%s\0' "$PWD" "$OLDPWD" >| "$__cq_out/dir"
  /usr/bin/env -0 >| "$__cq_out/env"
}

__cq_shell=$0
[[ -n $__cq_aliases ]] && shopt -s expand_aliases
if [[ -z $__cq_in ]]; then
  __cq_save
else
  { . "$__cq_in/rc"; . "$__cq_in/vars"; } 2>/dev/null
  builtin trap __cq_save EXIT
  builtin eval "$__cq_line"
fi
