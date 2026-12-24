__cq_out=$3 __cq_line=$4
set --
__cq_save() {
  printf '%s\0' "$PWD" "$OLDPWD" >| "$__cq_out/dir"
  /usr/bin/env -0 >| "$__cq_out/env"
}
trap __cq_save EXIT
eval "$__cq_line"
