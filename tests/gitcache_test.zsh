#!/usr/bin/env -S zsh -f
#
# Tests for bin/zc-git-cache against a local upstream (file:// prefix, key
# "local") and a real server process.
# Run: zsh -f tests/gitcache_test.zsh

typeset -g REPO_DIR=${0:A:h:h}
typeset -g CACHE_BIN=$REPO_DIR/bin/zc-git-cache
zmodload zsh/system
source $REPO_DIR/tests/lib.zsh

export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com
export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
export GIT_CONFIG_NOSYSTEM=1 YUPPSSH_GIT_FETCH_INTERVAL=0.1
unset YUPPSSH_GIT_MIRRORS GIT_SSH_COMMAND

# setup_upstream: bare repos app.git (with a submodule lib) and lib.git under
# $SANDBOX/up, plus server state under $SANDBOX/data.
setup_upstream() {
  export XDG_DATA_HOME=$SANDBOX/data
  UP=$SANDBOX/up
  PREFIX=file://$UP/
  mkdir -p $UP $SANDBOX/work
  local r
  for r in lib app; do
    git init -q --bare -b main $UP/$r.git
  done
  git -C $SANDBOX/work init -q -b main lib
  print one >| $SANDBOX/work/lib/f
  git -C $SANDBOX/work/lib add f
  git -C $SANDBOX/work/lib commit -qm lib1
  git -C $SANDBOX/work/lib push -q $UP/lib.git main
  git -C $SANDBOX/work init -q -b main app
  print app >| $SANDBOX/work/app/a
  git -C $SANDBOX/work/app add a
  git -C $SANDBOX/work/app commit -qm app1
  git -c protocol.file.allow=always -C $SANDBOX/work/app submodule -q add $UP/lib.git lib
  git -C $SANDBOX/work/app config -f .gitmodules submodule.lib.url ../lib.git
  git -C $SANDBOX/work/app add -A
  git -C $SANDBOX/work/app commit -qm sub
  git -C $SANDBOX/work/app push -q $UP/app.git main
}

# start_server: run the cache on a free port; sets PORT and SRV_PID.
start_server() {
  local out=$SANDBOX/srv.out i owner=$sysparams[pid]
  : >| $out
  python3 $CACHE_BIN --port 0 --root $SANDBOX/data/yuppssh/git \
    --log $SANDBOX/data/git-cache.log $PREFIX >| $out 2>&1 &!
  SRV_PID=$!
  # A trap here would fire when this function returns: watch the test's
  # subshell instead and stop the server when it exits.
  ( while kill -0 $owner 2>/dev/null; do sleep 0.2; done; kill $SRV_PID 2>/dev/null ) &!
  for i in {1..100}; do
    [[ -s $out ]] && break
    sleep 0.1
  done
  PORT=${${(s.:.)$(<$out)}[-1]}
  [[ $PORT == <1-> ]] || fail "server did not start: $(<$out)"
}

# cgit ARGS...: git with the session-only insteadOf config HOST gets.
cgit() {
  GIT_CONFIG_COUNT=2 \
  GIT_CONFIG_KEY_0="url.http://127.0.0.1:$PORT/local/.insteadOf" GIT_CONFIG_VALUE_0=$PREFIX \
  GIT_CONFIG_KEY_1="url.$PREFIX.pushInsteadOf" GIT_CONFIG_VALUE_1=$PREFIX \
  git "$@"
}

test_map_prefixes() {
  local out
  out=$(python3 $CACHE_BIN --map git@git.example.com:grp/repo.git 'git@git.example.com:' 'https://git.example.com/')
  assert_eq $out $'key=git.example.com\npath=grp/repo\nupstream=git@git.example.com:grp/repo.git' scp
  out=$(python3 $CACHE_BIN --map https://git.example.com/grp/sub/repo 'git@git.example.com:' 'https://git.example.com/')
  assert_eq $out $'key=git.example.com\npath=grp/sub/repo\nupstream=git@git.example.com:grp/sub/repo.git' https-no-suffix
  out=$(python3 $CACHE_BIN --map ssh://git@h.example.com/a/b.git 'ssh://git@h.example.com/')
  assert_eq $out $'key=h.example.com\npath=a/b\nupstream=ssh://git@h.example.com/a/b.git' ssh-url
  out=$(python3 $CACHE_BIN --map file:///tmp/x/r.git file:///tmp/x/)
  assert_eq $out $'key=local\npath=r\nupstream=file:///tmp/x/r.git' file
  python3 $CACHE_BIN --map https://other.example.org/a.git 'https://git.example.com/' 2>/dev/null \
    && fail "unmatched URL accepted"
  python3 $CACHE_BIN --map 'https://git.example.com/../etc/passwd' 'https://git.example.com/' 2>/dev/null \
    && fail "traversal accepted"
  return 0
}

test_mirrors_from_env() {
  local out
  out=$(YUPPSSH_GIT_MIRRORS='git@git.example.com: https://git.example.com/' \
    python3 $CACHE_BIN --map https://git.example.com/g/r.git)
  assert_eq $out $'key=git.example.com\npath=g/r\nupstream=git@git.example.com:g/r.git' env
}

test_clone_fetch_offline() {
  setup_upstream; start_server
  cd $SANDBOX
  cgit -c protocol.version=2 clone -q ${PREFIX}app.git c1 || fail "clone"
  assert_eq $(<c1/a) app clone-content
  assert_eq $(git -C c1 remote get-url origin) ${PREFIX}app.git "stored remote stays original"
  [[ -d $SANDBOX/data/yuppssh/git/local/app.git ]] || fail "no mirror dir"
  print two >| work/app/a
  git -C work/app commit -qam app2
  git -C work/app push -q $UP/app.git main
  sleep 0.3
  cgit -C c1 -c protocol.version=2 pull -q || fail "pull"
  assert_eq $(<c1/a) two fetch-new-commit
  # upstream gone: last copy still served
  mv $UP $SANDBOX/up.gone
  sleep 0.3
  cgit clone -q ${PREFIX}app.git c2 || fail "offline clone"
  assert_eq $(<c2/a) two offline-content
  cgit -C c2 fetch -q || fail "offline fetch"
  grep -q 'serving last copy' $SANDBOX/data/git-cache.log || fail "offline not logged"
}

test_protocol_v2() {
  setup_upstream; start_server
  GIT_TRACE_PACKET=1 cgit -c protocol.version=2 clone -q ${PREFIX}app.git $SANDBOX/c 2>$SANDBOX/trace
  grep -q 'git< version 2' $SANDBOX/trace || fail "not protocol v2"
}

test_submodule_relative() {
  setup_upstream; start_server
  cd $SANDBOX
  cgit clone -q --recurse-submodules ${PREFIX}app.git c || fail "recursive clone"
  assert_eq $(<c/lib/f) one submodule-content
  [[ -d $SANDBOX/data/yuppssh/git/local/lib.git ]] || fail "submodule not mirrored"
}

test_push_goes_to_real_remote() {
  setup_upstream; start_server
  cd $SANDBOX
  cgit clone -q ${PREFIX}app.git c || fail "clone"
  print pushed >| c/a
  git -C c commit -qam pushed
  cgit -C c push -q origin main || fail "push"
  assert_eq $(git -C $UP/app.git show main:a) pushed "push reached upstream"
}

test_receive_pack_refused() {
  setup_upstream; start_server
  local base=http://127.0.0.1:$PORT/local/app.git
  assert_eq $(curl -s -o /dev/null -w '%{http_code}' "$base/info/refs?service=git-receive-pack") 403 info-refs
  assert_eq $(curl -s -o /dev/null -w '%{http_code}' -X POST "$base/git-receive-pack") 403 post
  git push -q $base main 2>/dev/null && fail "push over cache succeeded"
  return 0
}

test_path_traversal_rejected() {
  setup_upstream; start_server
  local code
  for p in 'local/../../etc/x.git/info/refs' 'local/%2e%2e/x.git/info/refs' 'local/a/../../b.git/info/refs' 'other/app.git/info/refs'; do
    code=$(curl -s --path-as-is -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/$p")
    [[ $code == 404 ]] || fail "$p: expected 404, got $code"
  done
  [[ ! -e $SANDBOX/data/yuppssh/etc ]] || fail "escaped root"
}

test_clone_failure_is_502() {
  setup_upstream; start_server
  local code
  code=$(curl -s -o $SANDBOX/body -w '%{http_code}' "http://127.0.0.1:$PORT/local/missing.git/info/refs?service=git-upload-pack")
  assert_eq $code 502 status
  [[ -d $SANDBOX/data/yuppssh/git/local/missing.git.tmp ]] && fail "tmp clone left"
  return 0
}

test_gzip_post_body() {
  setup_upstream; start_server
  cd $SANDBOX
  cgit clone -q ${PREFIX}app.git c0 || fail "clone"
  local sha=$(git -C c0 rev-parse HEAD) base=http://127.0.0.1:$PORT/local/app.git
  local want="want $sha"$'\n'
  printf '%04x%s0000%s' $(( ${#want} + 4 )) $want 0009done$'\n' | gzip >| $SANDBOX/req.gz
  curl -s -H 'Content-Type: application/x-git-upload-pack-request' -H 'Content-Encoding: gzip' \
    --data-binary @$SANDBOX/req.gz -o $SANDBOX/resp $base/git-upload-pack
  grep -aq PACK $SANDBOX/resp || fail "gzip-encoded upload-pack request not served"
  # many haves: v0 fetch sends a large request
  cgit clone -q ${PREFIX}app.git c || fail "clone"
  local i
  for i in {1..30}; do
    print $i >| work/app/a
    git -C work/app commit -qam c$i
  done
  git -C work/app push -q $UP/app.git main
  sleep 0.3
  cgit -C c -c protocol.version=0 fetch -q || fail "v0 fetch"
  assert_eq $(git -C c rev-parse origin/main) $(git -C work/app rev-parse main) v0-fetch
}

run_all
