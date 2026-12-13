#!/usr/bin/env zsh
#
# Isolated local-repo smoke test for zinit-svn-patch.
# Uses a temporary ZINIT[HOME_DIR]; never writes to a live zinit home.

emulate -L zsh
setopt extendedglob
unsetopt aliases

typeset -i FAIL=0 PASS=0
fail() { print -u2 -- "FAIL: $*"; FAIL+=1; }
pass() { print -- "PASS: $*"; PASS+=1 }
assert() {
  if eval "$1"; then
    pass "$2"
  else
    fail "$2"
  fi
}

PLUGIN_DIR="${0:A:h:h}"
typeset zinit_bin=${ZINIT_BIN:-}
if [[ -z $zinit_bin ]]; then
  for cand in \
    ${HOME}/.local/share/zinit/bin \
    ${XDG_DATA_HOME:-$HOME/.local/share}/zinit/bin \
    ${HOME}/.zinit/bin
  do
    [[ -f $cand/zinit.zsh ]] && { zinit_bin=$cand; break; }
  done
fi
if [[ ! -f $zinit_bin/zinit.zsh ]]; then
  print -u2 "Could not find zinit.zsh (set ZINIT_BIN)"
  exit 1
fi

TEST_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/zinit-svn-patch.XXXXXX")
trap 'command rm -rf -- "$TEST_ROOT"' EXIT

SRC="$TEST_ROOT/src"
BARE="$TEST_ROOT/bare.git"
HOME_DIR="$TEST_ROOT/zinit-home"
HTTP_ID="http://127.0.0.1:9/svn-patch-test.git"
SNIP_URL="$HTTP_ID/trunk/plugins/sample"
SUBFOLDER="plugins/sample"

export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
export GIT_CONFIG_COUNT=1
export GIT_CONFIG_KEY_0="url.file://${BARE}.insteadOf"
export GIT_CONFIG_VALUE_0="$HTTP_ID"

command mkdir -p "$SRC/$SUBFOLDER/lib" "$SRC/unrelated"
print -r -- 'echo sample-v1' > "$SRC/$SUBFOLDER/sample.plugin.zsh"
print -r -- 'dot-v1' > "$SRC/$SUBFOLDER/.dotfile"
print -r -- 'helper-v1' > "$SRC/$SUBFOLDER/lib/helper.zsh"
print -r -- 'other-v1' > "$SRC/unrelated/other.txt"

git -c init.defaultBranch=main init --quiet "$SRC"
git -C "$SRC" add -A
git -C "$SRC" commit --quiet -m 'initial'
git clone --quiet --bare "$SRC" "$BARE"
git -C "$BARE" config uploadpack.allowFilter true
git -C "$BARE" symbolic-ref HEAD refs/heads/main

typeset -gAH ZINIT
ZINIT[BIN_DIR]="$zinit_bin"
ZINIT[HOME_DIR]="$HOME_DIR"
source "$zinit_bin/zinit.zsh"
source "$PLUGIN_DIR/zinit-svn-patch.plugin.zsh"

# --- unsupported URL ---
.zinit-mirror-using-svn "http://127.0.0.1:9/no-trunk" "" "$TEST_ROOT/unused" &>/dev/null
bad_fn_rc=$?
assert '(( bad_fn_rc != 0 ))' "unsupported URL returns non-zero"

zinit ice svn id-as"bad-url"
bad_out=$(zinit snippet http://127.0.0.1:9/no-trunk 2>&1) || true
assert '[[ $bad_out == *"Unsupported url"* ]]' "unsupported URL prints an error"

# --- install ---
zinit ice svn id-as"sample"
zinit snippet "$SNIP_URL"
install_rc=$?
assert '(( install_rc == 0 ))' "install snippet succeeds"

.zinit-get-object-path snippet sample
SNIP_DIR="$REPLY"
assert '[[ -d $SNIP_DIR ]]' "snippet directory exists"

assert '[[ -f $SNIP_DIR/sample.plugin.zsh ]]' "regular file extracted to snippet root"
assert '[[ -f $SNIP_DIR/.dotfile ]]' "dotfile extracted to snippet root"
assert '[[ -d $SNIP_DIR/lib && -f $SNIP_DIR/lib/helper.zsh ]]' "subdirectory extracted to snippet root"
assert '[[ ! -e $SNIP_DIR/plugins ]]' "no leftover top-level subfolder prefix"

promisor=$(command git -C "$SNIP_DIR" config --get remote.origin.promisor || true)
filter=$(command git -C "$SNIP_DIR" config --get remote.origin.partialclonefilter || true)
assert '[[ $promisor == true && $filter == blob:none ]]' "partial clone (promisor/blob:none) is set"

sc_pat=$(command git -C "$SNIP_DIR" sparse-checkout list)
assert '[[ $sc_pat == /plugins/sample ]]' "anchored sparse-checkout pattern is set"

head1=$(command git -C "$SNIP_DIR" rev-parse HEAD)

# --- check update: unrelated folder should not trigger ---
print -r -- 'other-v2' > "$SRC/unrelated/other.txt"
git -C "$SRC" add unrelated/other.txt
git -C "$SRC" commit --quiet -m 'unrelated change'
git -C "$SRC" push --quiet "$BARE" main

zinit ice svn id-as"sample"
zinit update sample
unrel_rc=$?
head2=$(command git -C "$SNIP_DIR" rev-parse HEAD)
assert '(( unrel_rc == 0 ))' "update with unrelated commit succeeds"
assert '[[ $head1 == $head2 ]]' "unrelated folder commit does not pull"

# --- check update: subfolder add/mod/del ---
print -r -- 'echo sample-v2' > "$SRC/$SUBFOLDER/sample.plugin.zsh"
print -r -- 'new-v1' > "$SRC/$SUBFOLDER/added.txt"
command rm -f "$SRC/$SUBFOLDER/.dotfile"
git -C "$SRC" add -A "$SUBFOLDER"
git -C "$SRC" commit --quiet -m 'subfolder add/mod/del'
git -C "$SRC" push --quiet "$BARE" main

print -r -- 'keep' > "$SNIP_DIR/._zinit/keep-me"
print -r -- 'zwc' > "$SNIP_DIR/keep.zwc"

zinit ice svn id-as"sample"
zinit update sample
assert '[[ $(<$SNIP_DIR/sample.plugin.zsh) == *sample-v2* ]]' "update applies modification"
assert '[[ -f $SNIP_DIR/added.txt ]]' "update applies addition"
assert '[[ ! -e $SNIP_DIR/.dotfile ]]' "update applies deletion"
assert '[[ -f $SNIP_DIR/._zinit/keep-me ]]' "update preserves ._zinit artifacts"
assert '[[ -f $SNIP_DIR/keep.zwc ]]' "update preserves .zwc files"
assert '[[ $(command git -C $SNIP_DIR rev-parse HEAD) != $head2 ]]' "update advances HEAD"

# --- quiet update without explicit ice svn (.zinit-two-paths .git detect) ---
print -r -- 'echo sample-v3' > "$SRC/$SUBFOLDER/sample.plugin.zsh"
git -C "$SRC" add "$SUBFOLDER/sample.plugin.zsh"
git -C "$SRC" commit --quiet -m 'subfolder quiet update'
git -C "$SRC" push --quiet "$BARE" main

quiet_out=$(zinit update -q sample 2>&1)
assert '[[ $(<$SNIP_DIR/sample.plugin.zsh) == *sample-v3* ]]' "quiet update without ice svn applies changes"
assert '[[ $quiet_out != *"HEAD is now at"* ]]' "quiet update does not print HEAD is now at"
assert '[[ $quiet_out != *"Enumerating objects"* ]]' "quiet update does not print Enumerating objects"

# --- status: already up to date ---
stat_clean=$(zinit status sample 2>&1)
stat_clean_rc=$?
assert '(( stat_clean_rc == 0 ))' "status when clean succeeds"
assert '[[ $stat_clean == *"Already up to date."* ]]' "status when clean prints Already up to date"
assert '[[ $stat_clean == *"quiet update"* ]]' "status prints current commit"

# --- status: incoming subfolder commit ---
print -r -- 'echo sample-v4' > "$SRC/$SUBFOLDER/sample.plugin.zsh"
git -C "$SRC" add "$SUBFOLDER/sample.plugin.zsh"
git -C "$SRC" commit --quiet -m 'incoming-subfolder'
git -C "$SRC" push --quiet "$BARE" main

stat_in=$(zinit status sample 2>&1)
stat_in_rc=$?
assert '(( stat_in_rc == 0 ))' "status with incoming subfolder commit succeeds"
assert '[[ $stat_in == *incoming-subfolder* ]]' "status prints incoming subfolder commit"

zinit update -q sample

# --- status: ignore unrelated incoming commit ---
print -r -- 'other-v3' > "$SRC/unrelated/other.txt"
git -C "$SRC" add unrelated/other.txt
git -C "$SRC" commit --quiet -m 'incoming-unrelated'
git -C "$SRC" push --quiet "$BARE" main

stat_un=$(zinit status sample 2>&1)
stat_un_rc=$?
assert '(( stat_un_rc == 0 ))' "status after unrelated commit succeeds"
assert '[[ $stat_un == *"Already up to date."* ]]' "status ignores unrelated incoming commit"
assert '[[ $stat_un != *incoming-unrelated* ]]' "status does not print unrelated commit"

# --- ICE[ver] non-default branch ---
git -C "$SRC" branch dev
git -C "$SRC" push --quiet "$BARE" dev
zinit ice svn ver"dev" id-as"sample-dev"
zinit snippet "$SNIP_URL"
.zinit-get-object-path snippet sample-dev
DEV_DIR="$REPLY"
assert '[[ -f $DEV_DIR/sample.plugin.zsh ]]' "ver ice install succeeds"

git -C "$SRC" checkout --quiet dev
print -r -- 'echo sample-dev-v2' > "$SRC/$SUBFOLDER/sample.plugin.zsh"
git -C "$SRC" add "$SUBFOLDER/sample.plugin.zsh"
git -C "$SRC" commit --quiet -m 'dev-update'
git -C "$SRC" push --quiet "$BARE" dev
git -C "$SRC" checkout --quiet main

zinit update -q sample-dev
assert '[[ $(<$DEV_DIR/sample.plugin.zsh) == *sample-dev-v2* ]]' "update with ICE[ver] pulls the branch"

# --- ZINIT_SVN_PATCH_STATUS=0 still patches .zinit-two-paths ---
print -r -- 'echo sample-v5' > "$SRC/$SUBFOLDER/sample.plugin.zsh"
git -C "$SRC" add "$SUBFOLDER/sample.plugin.zsh"
git -C "$SRC" commit --quiet -m 'status0-update'
git -C "$SRC" push --quiet "$BARE" main

ZINIT_SVN_PATCH_STATUS=0 TEST_ZINIT_BIN="$zinit_bin" TEST_ZINIT_HOME="$HOME_DIR" TEST_PLUGIN_DIR="$PLUGIN_DIR" \
  zsh -f -c '
    emulate -L zsh
    typeset -gAH ZINIT
    ZINIT[BIN_DIR]="$TEST_ZINIT_BIN"
    ZINIT[HOME_DIR]="$TEST_ZINIT_HOME"
    source "$TEST_ZINIT_BIN/zinit.zsh"
    source "$TEST_PLUGIN_DIR/zinit-svn-patch.plugin.zsh"
    zinit update -q sample
  '
assert '[[ $(<$SNIP_DIR/sample.plugin.zsh) == *sample-v5* ]]' "ZINIT_SVN_PATCH_STATUS=0 update without ice svn applies"

print -- ""
print -- "Passed: $PASS  Failed: $FAIL"
(( FAIL == 0 ))
