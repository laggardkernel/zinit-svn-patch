#!/usr/bin/env zsh

(( ${+functions[.zinit-mirror-using-svn]} )) || builtin source "${ZINIT[BIN_DIR]}/zinit-install.zsh"
(( ${+functions[.zinit-update-or-status-snippet]} )) || builtin source "${ZINIT[BIN_DIR]}/zinit-autoload.zsh"

# FUNCTION: .zinit-two-paths (patched) [[[
# Obtains a snippet URL without specification if it is an SVN URL (points to
# directory) or regular URL (points to file), returns 2 possible paths for
# further examination.
#
# Recognize .git alongside .svn so .zinit-compute-ice keeps ICE[svn] during
# zinit update and zinit status of git-backed SVN snippets.
#
# $REPLY - two filepaths
.zinit-two-paths() {
  builtin emulate -LR zsh ${=${options[xtrace]:#off}:+-o xtrace}
  setopt extendedglob typesetsilent warncreateglobal noshortloops

  local dirnameA dirnameB local_dirA local_dirB svn_dirA url1 url2 url=$1
  local -a fileB_there

  # remove leading whitespace and trailing /
  url="${${url#"${url%%[! $'\t']*}"}%/}"
  url1=$url
  url2=$url

  .zinit-get-object-path snippet "$url1"
  local_dirA=$reply[-3] dirnameA=$reply[-2]
  [[ -d "$local_dirA/$dirnameA/.svn" ]] && svn_dirA=".svn"
  [[ -z $svn_dirA && -d "$local_dirA/$dirnameA/.git" ]] && svn_dirA=".git"
  if [[ -n $svn_dirA ]]; then
    if { .zinit-first % "$local_dirA/$dirnameA"; } {
      fileB_there=( ${reply[-1]} )
    }
  fi

  .zinit-get-object-path snippet "$url2"
  local_dirB=$reply[-3] dirnameB=$reply[-2]

  [[ -z $svn_dirA ]] && fileB_there=( "$local_dirB/$dirnameB"/*~*.(zwc|md|js|html)(.-DOnN[1]) )

  reply=( "$local_dirA/$dirnameA" "$svn_dirA" "$local_dirB/$dirnameB" "${fileB_there[1]##$local_dirB/$dirnameB/#}" )
} # ]]]

# FUNCTION: .zinit-mirror-using-svn (patched) [[[
# Used to clone subdirectories from Github. If in update mode
# (see $2), then invokes `git pull', in normal mode invokes
# `git clone' and `sparse-checkout'. In test mode only
# compares remote and local revision and outputs true if update
# is needed.
#
# $1 - URL
# $2 - mode, "" - normal, "-u" - update, "-t" - test
# $3 - subdirectory (not path) with working copy, needed for -t and -u
.zinit-mirror-using-svn() {
  setopt localoptions extendedglob warncreateglobal
  local url="${1%/}" update="$2" directory="$3"

  if [[ $url != */trunk/* ]]; then
    +zi-log "{error}[snippet]: Unsupported url: $url{rst}"
    return 1
  fi

  local git_url="${url%%/trunk*}" subfolder="${url#*/trunk/}"
  subfolder="${subfolder#/}"
  subfolder="${subfolder%/}"
  [[ -n $git_url && -n $subfolder && $subfolder != /* && $subfolder != *..* ]] || {
    +zi-log "{error}[snippet]: Unsupported url: $url{rst}"
    return 1
  }

  if [[ "$update" = "-t" ]]; then
    (
      .zinit-cd-quiet "$directory" || return 1
      [[ -d .git ]] || return 1
      local -a sc
      sc=( ${(f)"$(command git sparse-checkout list 2>/dev/null)"} )
      [[ -n ${sc[1]} ]] && subfolder="${${sc[1]#/}%/}"
      [[ -n $subfolder && $subfolder != /* && $subfolder != *..* ]] || return 1
      command git fetch --quiet || return 1
      command git diff-tree --quiet -r HEAD '@{u}' -- "$subfolder"
      (( $? == 1 ))
    )
    return $?
  fi

  if [[ "$update" = "-u" && -d "$directory" && -d "$directory/.git" ]]; then
    (
      .zinit-cd-quiet "$directory" || return 1
      local -a sc old_entries extracted
      sc=( ${(f)"$(command git sparse-checkout list 2>/dev/null)"} )
      [[ -n ${sc[1]} ]] && subfolder="${${sc[1]#/}%/}"
      [[ -n $subfolder && $subfolder != /* && $subfolder != *..* ]] || return 1
      old_entries=( ${(0)"$(command git ls-tree -z --name-only HEAD:"$subfolder" 2>/dev/null)"} )
      old_entries=( ${old_entries:#} )
      command git reset --hard --quiet HEAD || return $?
      command git pull --no-stat ${${OPTS[opt_-q,--quiet]:#0}:+--quiet} ${=ICE[pullopts]:---ff-only} ${ICE[ver]:+origin} ${ICE[ver]} |& \
        command grep -Ev '(FETCH_HEAD|up to date\.|From.*://)'
      (( pipestatus[1] )) && return ${pipestatus[1]}
      (( ${#old_entries} )) && command rm -rf -- "${old_entries[@]}"
      extracted=( "$subfolder"/*(DN) )
      (( ${#extracted} )) && { command mv -- "${extracted[@]}" . || return $?; }
      command rm -rf -- "${subfolder%%/*}"
      return 0
    )
  else
    local -a clone_args
    clone_args=( --filter=blob:none --no-checkout --depth ${ICE[depth]:-10} --config submodule.recurse=false )
    [[ -n ${ICE[ver]} ]] && clone_args+=( --branch "${ICE[ver]}" )
    clone_args+=( ${=ICE[cloneopts]} )
    if (( OPTS[opt_-q,--quiet] )); then
      command git clone --quiet "${clone_args[@]}" "$git_url" "$directory" || return $?
    else
      command git clone --progress "${clone_args[@]}" "$git_url" "$directory" |& \
        { command ${ZINIT[BIN_DIR]}/share/git-process-output.zsh || cat; }
      (( pipestatus[1] )) && return ${pipestatus[1]}
    fi
    (
      .zinit-cd-quiet "$directory" || return 1
      local -a extracted
      command git sparse-checkout set --no-cone "/$subfolder" && \
      command git checkout ${${OPTS[opt_-q,--quiet]:#0}:+--quiet} || return $?
      extracted=( "$subfolder"/*(DN) )
      (( ${#extracted} )) && { command mv -- "${extracted[@]}" . || return $?; }
      command rm -rf -- "${subfolder%%/*}"
      return 0
    )
  fi
  return $?
}
# ]]]

if (( ${ZINIT_SVN_PATCH_STATUS:-${ZINI_SVN_PATCH_STATUS:-1}} )); then
# FUNCTION: .zinit-update-or-status-snippet (patched) [[[
#
# Implements update or status operation for snippet given by URL.
#
# $1 - "status" or "update"
# $2 - snippet URL
.zinit-update-or-status-snippet() {
  local st="$1" URL="${2%/}" local_dir filename is_snippet
  (( ${#ICE[@]} > 0 )) && { ZINIT_SICE[$URL]=""; local nf="-nftid"; }
  local -A ICE2
  .zinit-compute-ice "$URL" "pack$nf" \
    ICE2 local_dir filename is_snippet || return 1

  integer retval

  if [[ "$st" = "status" ]]; then
    if (( ${+ICE2[svn]} )); then
      builtin print -r -- "${ZINIT[col-info]}Status for ${${${local_dir:h}:t}##*--}/${local_dir:t}${ZINIT[col-rst]}"
      (
        builtin cd -q "$local_dir" || return 1
        [[ -d .git ]] || return 1
        local -a sc lines
        local subfolder log_out
        sc=( ${(f)"$(command git sparse-checkout list 2>/dev/null)"} )
        subfolder="${${sc[1]#/}%/}"
        command git --no-pager log -1 --color --date=short --pretty=format:'%Cgreen%cd %h %Creset%s'
        builtin print
        command git fetch --quiet || return $?
        if [[ -n $subfolder && $subfolder != /* ]]; then
          log_out=$(command git --no-pager log --color --date=short --pretty=format:'%Cgreen%cd %h %Creset%s' 'HEAD..@{u}' -- "$subfolder") || return $?
          lines=( ${(f)log_out} )
        else
          lines=()
        fi
        if (( ${#lines} )); then
          builtin print -rl -- "${lines[@]}"
        else
          builtin print "Already up to date."
        fi
      )
      retval=$?
      builtin print
    else
      builtin print -r -- "${ZINIT[col-info]}Status for ${${local_dir:h}##*--}/$filename${ZINIT[col-rst]}"
      ( builtin cd -q "$local_dir"; command ls -lth $filename )
      retval=$?
      builtin print
    fi
  else
    (( ${+functions[.zinit-setup-plugin-dir]} )) || builtin source ${ZINIT[BIN_DIR]}"/zinit-install.zsh"
    ICE=( "${(kv)ICE2[@]}" )
    .zinit-update-snippet "${ICE2[teleid]:-$URL}"
    retval=$?
  fi

  ICE=()

  if (( PUPDATE && ZINIT[annex-multi-flag:pull-active] > 0 )) {
    builtin print ${ZINIT[annex-multi-flag:pull-active]} >! $PUFILE.ind
  }

  return $retval
}
# ]]]
fi

# vim: ft=zsh sw=2 ts=2 et foldmarker=[[[,]]] foldmethod=marker
