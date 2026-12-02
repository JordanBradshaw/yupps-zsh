#!/usr/bin/env -S zsh -f
#
# Tests for bin/zc-git-cache against a local upstream (file:// prefix, key
# "local") and a real server process.
# Run: zsh -f tests/gitcache_test.zsh

typeset -g REPO_DIR=${0:A:h:h}
typeset -g CACHE_BIN=$REPO_DIR/bin/zc-git-cache
zmodload zsh/system zsh/datetime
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

test_refresh_endpoint_reports_state() {
  setup_upstream; start_server
  local u=http://127.0.0.1:$PORT/.yuppssh/refresh
  assert_eq "$(curl -s $u/local/app)" cloned first
  sleep 0.3
  assert_eq "$(curl -s $u/local/app)" ok second
  assert_eq "$(curl -s -o /dev/null -w '%{http_code}' $u/nokey/app)" 404 unknown-key
  assert_eq "$(curl -s -o /dev/null -w '%{http_code}' $u/local/..%2Fx)" 404 encoded
  assert_eq "$(curl -s -o /dev/null -w '%{http_code}' $u/local/..)" 404 dotdot
  mv $UP $SANDBOX/up.gone
  sleep 0.3
  assert_eq "$(curl -s $u/local/app)" stale offline
  assert_eq "$(curl -s -o /dev/null -w '%{http_code}' $u/local/nosuch)" 502 uncached
}

test_refresh_confirm_waits_out_the_throttle_and_fetches() {
  setup_upstream; export YUPPSSH_GIT_FETCH_INTERVAL=1; start_server
  cd $SANDBOX
  local u=http://127.0.0.1:$PORT/.yuppssh/refresh
  assert_eq "$(curl -s $u/local/app)" cloned first
  print two >| work/app/a
  git -C work/app commit -qam app2
  git -C work/app push -q $UP/app.git main
  local t0=$EPOCHREALTIME
  assert_eq "$(curl -s "$u/local/app?confirm=1")" ok confirmed
  (( EPOCHREALTIME - t0 >= 0.5 )) || fail "did not wait the throttle out"
  assert_eq "$(git -C $SANDBOX/data/yuppssh/git/local/app.git log --format=%s -1 main)" app2 "fetched"
}

# A fetch that was already running when the confirmation arrived (it started
# before and ends during the wait) must not count: confirm_refresh waits again
# and makes its own attempt.
test_confirm_makes_its_own_attempt_when_another_refresh_finishes_meanwhile() {
  setup_upstream
  local out=$(python3 - $CACHE_BIN $SANDBOX/data/yuppssh/git $PREFIX <<'EOF' 2>&1
import importlib.machinery, importlib.util, sys, time
loader = importlib.machinery.SourceFileLoader("zcgit", sys.argv[1])
m = importlib.util.module_from_spec(importlib.util.spec_from_loader("zcgit", loader))
loader.exec_module(m)
m.FETCH_INTERVAL = 0.5
c = m.Cache(sys.argv[2], m.parse_mirrors([sys.argv[3]]), open("/dev/null", "a"))
assert c.refresh("local", "app") is None
fetches, real_run, real_sleep = [], c.run_git, time.sleep
def run_git(args, timeout):
    if "update" in args: fetches.append(time.time())
    return real_run(args, timeout)
c.run_git = run_git
hooked = []
def sleep(s):
    if not hooked:
        hooked.append(1)
        c.attempted["local/app"] = time.time()
        c.started["local/app"] = arrival - 1
    real_sleep(s)
m.time.sleep = sleep
arrival = time.time()
err, timed_out = c.confirm_refresh("local", "app", arrival)
print("RESULT", err, timed_out, [f >= arrival for f in fetches])
EOF
)
  [[ $out == *"RESULT None False [True]"* ]] || fail "$out"
}

# A clone that started before the confirmation arrived and failed after it is
# not a fresh answer: the confirmation waits and clones again.
test_confirm_retries_a_clone_that_failed_after_arrival_but_started_before() {
  setup_upstream
  local out=$(python3 - $CACHE_BIN $SANDBOX/data/yuppssh/git $PREFIX <<'EOF' 2>&1
import importlib.machinery, importlib.util, sys, time
loader = importlib.machinery.SourceFileLoader("zcgit", sys.argv[1])
m = importlib.util.module_from_spec(importlib.util.spec_from_loader("zcgit", loader))
loader.exec_module(m)
m.FETCH_INTERVAL = 0.5
c = m.Cache(sys.argv[2], m.parse_mirrors([sys.argv[3]]), open("/dev/null", "a"))
arrival = time.time()
c.failed["local/nosuch"] = (arrival + 0.01, "stale failure", arrival - 1)
clones = []
real = c.run_git
def run_git(args, timeout):
    if "clone" in args: clones.append(time.time())
    return real(args, timeout)
c.run_git = run_git
err, timed_out = c.confirm_refresh("local", "nosuch", arrival)
print("RESULT", err != "stale failure", timed_out, [t >= arrival for t in clones])
EOF
)
  [[ $out == *"RESULT True False [True]"* ]] || fail "$out"
}

test_confirms_over_the_limit_get_503_and_the_server_keeps_serving() {
  setup_upstream
  export YUPPSSH_GIT_FETCH_INTERVAL=3 YUPPSSH_GIT_MAX_CONFIRM=2
  start_server
  cd $SANDBOX
  local u=http://127.0.0.1:$PORT/.yuppssh/refresh i
  assert_eq "$(curl -s $u/local/app)" cloned first
  for i in 1 2 3 4 5; do
    curl -s -o /dev/null -w '%{http_code}\n' "$u/local/app?confirm=1" >| $SANDBOX/c$i &
  done
  sleep 0.5
  local info=$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/local/app/info/refs?service=git-upload-pack")
  wait
  local codes=$(cat $SANDBOX/c? | sort | tr '\n' ' ')
  assert_eq $info 200 "info/refs while confirms wait"
  assert_eq "$codes" "200 200 503 503 503 " "codes"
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

# restart_server PREFIX: stop the server and start one with another prefix.
restart_server() {
  kill $SRV_PID 2>/dev/null
  sleep 0.3
  PREFIX=$1
  start_server
}

test_encoded_dotdot_not_mirrored() {
  setup_upstream; start_server
  git init -q --bare -b main $SANDBOX/secret.git
  git -C $SANDBOX/work/app push -q $SANDBOX/secret.git main
  local code
  code=$(curl -s --path-as-is -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/local/%252e%252e/secret.git/info/refs?service=git-upload-pack")
  [[ $code == 200 ]] && fail "out-of-prefix repo served"
  [[ -e $SANDBOX/data/yuppssh/git/local/%2e%2e ]] && fail "out-of-prefix repo mirrored"
  python3 $CACHE_BIN --map "${PREFIX}%2e%2e/secret.git" $PREFIX 2>/dev/null && fail "%-escape accepted by --map"
  python3 $CACHE_BIN --map "${PREFIX}-x/r.git" $PREFIX 2>/dev/null && fail "leading dash accepted"
  return 0
}

test_symlink_out_of_root_rejected() {
  setup_upstream; start_server
  cd $SANDBOX
  cgit clone -q ${PREFIX}app.git c || fail "clone"
  local d=$SANDBOX/data/yuppssh/git/local
  mv $d/app.git $SANDBOX/outside.git
  ln -s $SANDBOX/outside.git $d/app.git
  local code
  code=$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/local/app.git/info/refs?service=git-upload-pack")
  [[ $code == 200 ]] && fail "symlinked mirror served"
  return 0
}

test_prefix_change_reclones() {
  setup_upstream; start_server
  cd $SANDBOX
  cgit clone -q ${PREFIX}app.git c || fail "clone"
  local up2=$SANDBOX/up2
  mkdir -p $up2 w2
  git clone -q --bare $UP/app.git $up2/app.git
  git -C $SANDBOX/work/app checkout -q -b other
  print other >| $SANDBOX/work/app/a
  git -C $SANDBOX/work/app commit -qam other
  git -C $SANDBOX/work/app push -q -f $up2/app.git other:main
  restart_server file://$up2/
  sleep 0.3
  cgit clone -q ${PREFIX}app.git c2 || fail "clone after prefix change"
  assert_eq $(<c2/a) other "mirror from new upstream"
  restart_server file://$SANDBOX/nowhere/
  sleep 0.3
  local code
  code=$(curl -s -o $SANDBOX/body -w '%{http_code}' "http://127.0.0.1:$PORT/local/app.git/info/refs?service=git-upload-pack")
  assert_eq $code 502 "stale mirror not served when upstream changed and unreachable"
}

http_status_raw() {
  python3 - $PORT "$1" <<'P'
import socket, sys
s = socket.create_connection(("127.0.0.1", int(sys.argv[1])))
s.sendall(sys.argv[2].encode().decode("unicode_escape").encode("latin-1"))
if len(sys.argv) < 4:
    s.shutdown(socket.SHUT_WR)
parts = s.recv(100).split(b" ")
print(parts[1].decode() if len(parts) > 1 else "none")
P
}

test_chunked_framing() {
  setup_upstream; start_server
  cd $SANDBOX
  cgit clone -q ${PREFIX}app.git c || fail "clone"
  local head='POST /local/app.git/git-upload-pack HTTP/1.1\r\nHost: x\r\nContent-Type: application/x-git-upload-pack-request\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n'
  assert_eq $(http_status_raw "${head}zz\r\n") 400 bad-size
  assert_eq $(http_status_raw "${head}$(printf 'f%.0s' {1..5000})\r\n") 400 huge-size-line
  assert_eq $(http_status_raw "${head}4\r\nabcdXX") 400 missing-chunk-crlf
  local sha=$(git -C c rev-parse HEAD) want
  want="want $sha"$'\n'
  printf '%04x%s0000%s' $(( ${#want} + 4 )) $want 0009done$'\n' >| $SANDBOX/req
  curl -s -H 'Transfer-Encoding: chunked' -H 'Content-Type: application/x-git-upload-pack-request' \
    --data-binary @$SANDBOX/req -o $SANDBOX/resp http://127.0.0.1:$PORT/local/app.git/git-upload-pack
  grep -aq PACK $SANDBOX/resp || fail "valid chunked request not served"
}

test_hanging_upstream() {
  setup_upstream
  PREFIX=ssh://git@hang.example.com/
  local pids=$SANDBOX/hang.pids
  print -r -- "#!/bin/sh
echo \$\$ >> $pids
sleep 3141 &
echo \$! >> $pids
wait" >| $SANDBOX/hang
  chmod +x $SANDBOX/hang
  export GIT_SSH_COMMAND=$SANDBOX/hang YUPPSSH_GIT_CLONE_TIMEOUT=1 YUPPSSH_GIT_FETCH_INTERVAL=5
  start_server
  local u="http://127.0.0.1:$PORT/hang.example.com/g/r.git/info/refs?service=git-upload-pack" t1 t2 c1 c2
  c1=$(curl -s -o $SANDBOX/b1 -w '%{http_code} %{time_total}' $u)
  c2=$(curl -s -o $SANDBOX/b2 -w '%{http_code} %{time_total}' $u)
  sleep 0.3
  local left=0 pid
  for pid in $(<$pids); do
    kill -0 $pid 2>/dev/null && { (( left++ )); kill -9 $pid 2>/dev/null }
  done
  [[ -s $pids ]] || fail "fixture never ran"
  assert_eq ${c1%% *} 502 first-status
  assert_eq ${c2%% *} 502 second-status
  grep -q timeout $SANDBOX/b1 || fail "reason not 'timeout': $(<$SANDBOX/b1)"
  (( ${c2##* } < 0.5 )) || fail "second request waited again: $c2"
  assert_eq $left 0 "orphaned descendants"
}

test_encoded_service_refused() {
  setup_upstream; start_server
  local base=http://127.0.0.1:$PORT/local/app.git
  assert_eq $(curl -s -o /dev/null -w '%{http_code}' "$base/info/refs?service=git%2Dreceive%2Dpack") 403 encoded-service
  assert_eq $(curl -s -o /dev/null -w '%{http_code}' "$base/info/refs?service=git-upload-archive") 403 other-service
  assert_eq $(curl -s -o /dev/null -w '%{http_code}' -X POST "$base/git%2Dreceive%2Dpack") 403 encoded-post
}

test_objects_in_namespace() {
  setup_upstream
  git init -q --bare -b main $UP/team/objects/project.git
  git -C $SANDBOX/work/app push -q $UP/team/objects/project.git main
  start_server
  cd $SANDBOX
  cgit clone -q ${PREFIX}team/objects/project.git c || fail "clone of team/objects/project"
  assert_eq $(<c/a) app content
}

test_no_git_stderr_or_query_leaked() {
  setup_upstream; start_server
  curl -s -o $SANDBOX/body "http://127.0.0.1:$PORT/local/missing.git/info/refs?service=git-upload-pack&x=secret123"
  grep -q 'not found' $SANDBOX/body || fail "no controlled reason: $(<$SANDBOX/body)"
  grep -q 'fatal' $SANDBOX/body && fail "git stderr in body"
  grep -q $UP $SANDBOX/body && fail "upstream path in body"
  sleep 0.2
  grep -q secret123 $SANDBOX/data/git-cache.log && fail "query in log"
  grep -q 'fatal' $SANDBOX/data/git-cache.log && fail "git stderr in log"
  return 0
}

test_identity_checked_on_every_request() {
  setup_upstream; start_server
  cd $SANDBOX
  cgit clone -q ${PREFIX}app.git c || fail "clone"
  local up2=$SANDBOX/up2; mkdir -p $up2
  git clone -q --bare $UP/app.git $up2/app.git
  restart_server file://$up2/
  local base=http://127.0.0.1:$PORT/local/app.git
  assert_eq $(curl -s -o /dev/null -w '%{http_code}' "$base/HEAD") 502 head
  assert_eq $(curl -s -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/x-git-upload-pack-request' --data-binary 0000 "$base/git-upload-pack") 502 upload-pack
  assert_eq $(curl -s -o /dev/null -w '%{http_code}' "$base/info/refs?service=git-upload-pack") 200 "discovery re-clones"
  assert_eq $(curl -s -o /dev/null -w '%{http_code}' "$base/HEAD") 200 "after re-clone"
}

test_chunked_strict() {
  setup_upstream; start_server
  cd $SANDBOX
  cgit clone -q ${PREFIX}app.git c || fail "clone"
  local h='POST /local/app.git/git-upload-pack HTTP/1.1\r\nHost: x\r\nContent-Type: application/x-git-upload-pack-request\r\nConnection: close\r\n'
  local te='Transfer-Encoding: chunked\r\n'
  assert_eq $(http_status_raw "${h}${te}\r\n+4\r\nabcd\r\n0\r\n\r\n") 400 plus
  assert_eq $(http_status_raw "${h}${te}\r\n0x4\r\nabcd\r\n0\r\n\r\n") 400 0x
  assert_eq $(http_status_raw "${h}${te}\r\n4 \r\nabcd\r\n0\r\n\r\n") 400 space
  assert_eq $(http_status_raw "${h}${te}\r\n4_0\r\nabcd\r\n0\r\n\r\n") 400 underscore
  assert_eq $(http_status_raw "${h}${te}\r\n4\nabcd\r\n0\r\n\r\n") 400 bare-lf-size
  assert_eq $(http_status_raw "${h}${te}\r\n4\r\nabcd\n0\r\n\r\n") 400 bare-lf-data
  assert_eq $(http_status_raw "${h}${te}\r\n4\r\nabcd\r\n0\r\n") 400 eof-before-final-crlf
  assert_eq $(http_status_raw "${h}${te}Content-Length: 4\r\n\r\n4\r\nabcd\r\n0\r\n\r\n") 400 te-and-cl
  assert_eq $(http_status_raw "${h}Transfer-Encoding: gzip, chunked\r\n\r\n") 501 other-te
  assert_eq $(http_status_raw "${h}${te}Transfer-Encoding: gzip\r\n\r\n0\r\n\r\n") 501 te-chunked-then-gzip
  assert_eq $(http_status_raw "${h}Transfer-Encoding: gzip\r\n${te}\r\n0\r\n\r\n") 501 te-gzip-then-chunked
  local padded=$(http_status_raw "${h}Content-Length: $(printf '0%.0s' {1..5000})5\r\n\r\nhello")
  [[ $padded == (none|400|413|501) ]] && fail "zero-padded Content-Length 5 not handled normally: $padded"
  assert_eq $(http_status_raw "${h}Content-Length: 5\r\nContent-Length: 5\r\n\r\nhello") 400 duplicate-content-length
  assert_eq $(http_status_raw "${h}Content-Length: $(printf '1%.0s' {1..5000})\r\n\r\n") 413 huge-content-length
  local bws=$(http_status_raw "${h}${te}\r\n4 ;ext\r\nabcd\r\n0\r\n\r\n")
  [[ $bws == (400|413|501|none) ]] && fail "BWS before chunk extension rejected: $bws"
  local code=$(http_status_raw "${h}${te}\r\n4;ext=1\r\nabcd\r\n0\r\nX-T: 1\r\n\r\n")
  [[ $code == (400|413|501) ]] && fail "valid chunked request with extension and trailer rejected: $code"
  return 0
}

test_body_limits() {
  setup_upstream
  start_server
  cd $SANDBOX
  cgit clone -q ${PREFIX}app.git c || fail "clone"
  export YUPPSSH_GIT_MAX_BODY=100 YUPPSSH_GIT_MAX_SPOOL=1
  restart_server $PREFIX
  local h='POST /local/app.git/git-upload-pack HTTP/1.1\r\nHost: x\r\nContent-Type: application/x-git-upload-pack-request\r\nConnection: close\r\n'
  assert_eq $(http_status_raw "${h}Content-Length: 1000\r\n\r\n") 413 content-length
  assert_eq $(http_status_raw "${h}Transfer-Encoding: chunked\r\n\r\nc8\r\n") 413 chunked-size
  assert_eq $(http_status_raw "${h}Transfer-Encoding: chunked\r\n\r\n40\r\n$(printf 'a%.0s' {1..64})\r\n40\r\n") 413 chunked-total
  # a slow upload holds the only slot
  python3 - $PORT <<'P' &!
import socket, sys, time
s = socket.create_connection(("127.0.0.1", int(sys.argv[1])))
s.sendall(b"POST /local/app.git/git-upload-pack HTTP/1.1\r\nHost: x\r\nContent-Length: 50\r\n\r\nabc")
time.sleep(4)
P
  sleep 0.7
  assert_eq $(http_status_raw "${h}Content-Length: 5\r\n\r\nhello") 503 concurrent-cap
}

test_route_forms() {
  setup_upstream
  git init -q --bare -b main $UP/team.git/sub/repo.git
  git -C $SANDBOX/work/app push -q $UP/team.git/sub/repo.git main
  start_server
  cd $SANDBOX
  cgit clone -q ${PREFIX}app c1 || fail "suffixless clone"
  assert_eq $(<c1/a) app suffixless
  cgit clone -q ${PREFIX}team.git/sub/repo.git c2 || fail "namespace ending in .git"
  assert_eq $(<c2/a) app namespace
}

test_malformed_request_line() {
  setup_upstream; start_server
  local c2=$(http_status_raw 'GET /a b c\r\n\r\n')
  [[ $c2 != none ]] || fail "no response to malformed request line"
  sleep 0.3
  grep -q Traceback $SANDBOX/srv.out && fail "traceback on malformed request: $(grep -A3 Traceback $SANDBOX/srv.out | tail -2)"
  return 0
}

test_ready_file_and_detach() {
  setup_upstream
  local ready=$SANDBOX/ready i
  python3 $CACHE_BIN --port 0 --detach --ready $ready --root $SANDBOX/data/yuppssh/git \
    --log $SANDBOX/data/git-cache.log $PREFIX >/dev/null 2>&1 &!
  for i in {1..100}; do [[ -s $ready ]] && break; sleep 0.1; done
  local line=$(<$ready) st pid
  [[ $line == "listening 127.0.0.1:"<1->" pid="<1->" token="?* ]] || fail "ready file: [$line]"
  pid=${${line#* pid=}%% *}
  st=$(</proc/$pid/stat); st=(${(s: :)${st##*) }})
  local port=${${line#listening 127.0.0.1:}%% *} token=${line##* token=}
  local body=$(curl -s http://127.0.0.1:$port/.yuppssh/health)
  kill $pid
  assert_eq $st[4] $pid "own session"
  assert_eq $body "{\"pid\": $pid, \"token\": \"$token\"}" health
}

test_detach_reports_bind_failure() {
  setup_upstream
  local port=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')
  python3 -c 'import socket,time
s = socket.socket(); s.bind(("127.0.0.1", '$port')); s.listen(); time.sleep(20)' &!
  local l=$!
  sleep 0.5
  local err rc
  err=$(python3 $CACHE_BIN --detach --port $port --root $SANDBOX/data/yuppssh/git --log $SANDBOX/data/git-cache.log $PREFIX 2>&1 >/dev/null)
  rc=$?
  kill $l
  (( rc != 0 )) || fail "exit status 0 although the port was taken"
  [[ $err == *"Address already in use"* ]] || fail "no error message: [$err]"
}

test_detach_without_ready_waits_for_the_bind() {
  setup_upstream
  local port=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')
  python3 $CACHE_BIN --detach --port $port --root $SANDBOX/data/yuppssh/git --log $SANDBOX/data/git-cache.log $PREFIX || fail "start failed"
  local body=$(curl -s http://127.0.0.1:$port/.yuppssh/health)
  [[ $body == '{"pid": '* ]] || fail "not listening when the parent returned: [$body]"
  kill ${${body#*: }%%,*}
}

run_all
