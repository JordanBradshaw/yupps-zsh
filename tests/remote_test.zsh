#!/usr/bin/env -S zsh -f
#
# Tests for functions.d/26-functions-remote.zsh.
# Run: zsh -f tests/remote_test.zsh
#
# PATH holds only stubs. Tool stubs print their name and then one argument per
# line, so word splitting is visible in the output.

typeset -g REPO_DIR=${0:A:h:h}
typeset -g CONF=$REPO_DIR/functions.d/26-functions-remote.zsh
source $REPO_DIR/tests/lib.zsh

# load_conf [TOOL...]: stub TOOLs (default: all of them) and source the file.
load_conf() {
  path=($STUB_BIN)
  local t
  (( $# )) || set -- ssh waypipe xpra x11docker docker sshuttle
  for t in "$@"; do
    stub_cmd $t "printf '%s\n' $t \"\$@\""
  done
  unset WAYLAND_DISPLAY DISPLAY
  export XDG_RUNTIME_DIR=$SANDBOX
  rehash
  source $CONF
}

# joined OUTPUT: lines of OUTPUT joined with "|".
joined() { print -r -- ${(j:|:)${(f)1}} }

test_gui_waypipe_runs_command_through_ssh() {
  load_conf
  WAYLAND_DISPLAY=wayland-0
  local out=$(ssh-gui --waypipe me@box firefox --new-window 'a b')
  assert_eq "$(joined $out)" "waypipe|ssh|me@box|firefox|--new-window|'a b'"
}

test_gui_waypipe_tool_args_go_to_waypipe() {
  load_conf
  WAYLAND_DISPLAY=wayland-0
  local out=$(ssh-gui --waypipe box gedit -- --compress=zstd -d)
  assert_eq "$(joined $out)" "waypipe|--compress=zstd|-d|ssh|box|gedit"
}

test_gui_waypipe_needs_local_wayland() {
  load_conf
  local err
  err=$(ssh-gui --waypipe box gedit 2>&1 >/dev/null)
  assert_eq $? 1 status
  [[ $err == *Wayland* ]] || fail "no error: [$err]"
}

test_gui_proxy_uses_ssh_x11_forwarding() {
  load_conf
  DISPLAY=:0
  local out=$(ssh-gui --proxy box xclock -- -Y -i key)
  assert_eq "$(joined $out)" "ssh|-X|-Y|-i|key|box|xclock"
}

test_gui_proxy_needs_local_display() {
  load_conf
  local err
  err=$(ssh-gui --proxy box xclock 2>&1 >/dev/null)
  assert_eq $? 1 status
  [[ $err == *DISPLAY* ]] || fail "no error: [$err]"
}

test_gui_xpra_ends_with_the_command() {
  load_conf
  local out=$(ssh-gui --xpra me@box gimp 'my file.png' -- --speaker=off)
  assert_eq "$(joined $out)" \
    "xpra|start|ssh://me@box/|--start-child=gimp 'my file.png'|--exit-with-children=yes|--clipboard=no|--speaker=off"
}

test_gui_xpra_display_and_clipboard() {
  load_conf
  local out=$(ssh-gui --xpra --display :100 --clip box gimp)
  assert_eq "$(joined $out)" \
    "xpra|start|ssh://box/100|--start-child=gimp|--exit-with-children=yes|--clipboard=yes"
  out=$(ssh-gui --display=7 --xpra box gimp)
  [[ $out == *ssh://box/7* ]] || fail "--display=7: $out"
}

test_gui_xpra_keep_leaves_session_running() {
  load_conf
  local out=$(ssh-gui --xpra-keep --display 100 box gimp)
  assert_eq "$(joined $out)" "xpra|start|ssh://box/100|--start=gimp|--clipboard=no"
}

test_gui_xpra_keep_without_command_attaches() {
  load_conf
  local out=$(ssh-gui --xpra-keep --display 100 --clip box)
  assert_eq "$(joined $out)" "xpra|attach|ssh://box/100|--clipboard=yes"
}

test_gui_xpra_kill_stops_session() {
  load_conf
  local out=$(ssh-gui --xpra-kill --display 100 box)
  assert_eq "$(joined $out)" "xpra|stop|ssh://box/100"
}

test_gui_xpra_kill_takes_no_command() {
  load_conf
  ssh-gui --xpra-kill box gimp >/dev/null 2>&1
  assert_eq $? 2
}

test_gui_usage_errors() {
  load_conf
  local out
  out=$(ssh-gui 2>&1); assert_eq $? 2 "no host"
  [[ $out == *'usage: ssh-gui'* ]] || fail "no usage: [$out]"
  ssh-gui --xpra box >/dev/null 2>&1; assert_eq $? 2 "no command"
  ssh-gui --bogus box gimp >/dev/null 2>&1; assert_eq $? 2 "unknown option"
  ssh-gui --display x --xpra box gimp >/dev/null 2>&1; assert_eq $? 2 "bad display"
  ssh-gui --display >/dev/null 2>&1; assert_eq $? 2 "display without value"
}

test_gui_missing_tool() {
  load_conf ssh
  local err
  err=$(ssh-gui --xpra box gimp 2>&1 >/dev/null)
  assert_eq $? 127 status
  [[ $err == *xpra* ]] || fail "no error: [$err]"
}

# stub_docker STATE: docker inspect prints STATE ("true" for a running
# container, "false" for a stopped one), or fails when STATE is empty.
stub_docker() {
  if [[ -n $1 ]]; then
    stub_cmd docker "echo \"\$*\" >> $SANDBOX/docker.log; echo $1"
  else
    stub_cmd docker 'echo "Error: No such container: $7" >&2; exit 1'
  fi
}

test_gui_docker_running_container_uses_xpra_over_docker_exec() {
  load_conf
  stub_docker true
  local out=$(ssh-gui --docker --display 5 web gimp -- --speaker=off)
  assert_eq "$(joined $out)" \
    "xpra|start|ssh://web/5|--ssh=$REPO_DIR/bin/zc-docker-ssh|--start-child=gimp|--exit-with-children=yes|--clipboard=no|--speaker=off"
  assert_eq "$(<$SANDBOX/docker.log)" "inspect --type container -f {{.State.Running}} -- web"
}

test_gui_docker_image_uses_x11docker() {
  load_conf
  stub_docker ''
  local out=$(ssh-gui --docker x11docker/xfce xfce4-terminal --title 'a b')
  assert_eq "$(joined $out)" "x11docker|--|x11docker/xfce|xfce4-terminal|--title|a b"
}

test_gui_docker_stopped_container_counts_as_image() {
  load_conf
  stub_docker false
  local out=$(ssh-gui --docker web gimp)
  assert_eq "${${(f)out}[1]}" x11docker
}

test_gui_docker_image_options() {
  load_conf
  stub_docker ''
  local out=$(ssh-gui --docker --display 7 --net --clip img app -- --gpu)
  assert_eq "$(joined $out)" "x11docker|--display=7|--network|--clipboard|--gpu|--|img|app"
}

test_gui_docker_image_without_command() {
  load_conf
  stub_docker ''
  local out=$(ssh-gui --docker img)
  assert_eq "$(joined $out)" "x11docker|--|img"
}

test_gui_docker_needs_docker() {
  load_conf xpra x11docker
  local err
  err=$(ssh-gui --docker web gimp 2>&1 >/dev/null)
  assert_eq $? 127 status
  [[ $err == *docker* ]] || fail "no error: [$err]"
}

test_gui_docker_running_container_needs_command() {
  load_conf
  stub_docker true
  ssh-gui --docker web >/dev/null 2>&1
  assert_eq $? 2
}

# stub_probe TOOL...: ssh's tool probe on HOST finds TOOLs; other ssh calls
# print their arguments. $SANDBOX/down makes the probe fail.
stub_probe() {
  print -l -- "$@" >| $SANDBOX/remote
  stub_cmd ssh 'case "$*" in
  *"command -v"*) while read -r t; do echo "$t"; done < '$SANDBOX'/remote; [ ! -e '$SANDBOX'/down ] ;;
  *) printf "%s\n" ssh "$@" ;;
esac'
}

test_gui_auto_prefers_waypipe_on_wayland() {
  load_conf
  stub_probe waypipe xpra
  WAYLAND_DISPLAY=wayland-0
  local out err
  out=$(ssh-gui box gedit 2>$SANDBOX/err)
  assert_eq "$(joined $out)" "waypipe|ssh|box|gedit"
  [[ $(<$SANDBOX/err) == *'using waypipe'* ]] || fail "no notice: $(<$SANDBOX/err)"
}

test_gui_auto_uses_xpra_without_wayland() {
  load_conf
  stub_probe waypipe xpra
  DISPLAY=:0
  local out=$(ssh-gui --auto box gedit 2>/dev/null)
  assert_eq "${${(f)out}[1,2]}" "xpra start"
}

test_gui_auto_skips_tools_missing_here() {
  load_conf ssh xpra
  stub_probe waypipe xpra
  WAYLAND_DISPLAY=wayland-0
  local out=$(ssh-gui box gedit 2>/dev/null)
  assert_eq "${${(f)out}[1]}" xpra
}

test_gui_auto_skips_tools_missing_there() {
  load_conf
  stub_probe xpra
  WAYLAND_DISPLAY=wayland-0
  local out=$(ssh-gui box gedit 2>/dev/null)
  assert_eq "${${(f)out}[1]}" xpra
}

test_gui_auto_falls_back_to_ssh_x() {
  load_conf
  stub_probe
  DISPLAY=:0
  local out=$(ssh-gui box xclock -- -Y 2>/dev/null)
  assert_eq "$(joined $out)" "ssh|-X|-Y|box|xclock"
}

test_gui_auto_unreachable_host() {
  load_conf
  stub_probe waypipe xpra
  : >| $SANDBOX/down
  WAYLAND_DISPLAY=wayland-0
  local out err
  out=$(ssh-gui box gedit 2>$SANDBOX/err)
  assert_eq $? 1 status
  assert_eq "$out" "" "ran a tool"
  [[ $(<$SANDBOX/err) == *box* ]] || fail "no error: $(<$SANDBOX/err)"
}

# ssh-vpn: sshuttle's stub logs its arguments and, like the real one with
# --daemon, writes the pidfile: the pid of a sleep that stands for it.
stub_sshuttle() {
  stub_cmd sshuttle 'printf "%s\n" sshuttle "$@" > '$SANDBOX'/sshuttle.log
[ -e '$SANDBOX'/sshuttle-fails ] && exit 1
for a; do case $a in --pidfile=*) pf=${a#*=} ;; esac; done
/bin/sleep 30 >/dev/null 2>&1 &
echo $! > "$pf"'
}

test_vpn_routes_everything_through_host() {
  load_conf
  stub_sshuttle
  ssh-vpn me@box >/dev/null || fail "failed"
  assert_eq "$(joined "$(<$SANDBOX/sshuttle.log)")" \
    "sshuttle|--daemon|--pidfile=$SANDBOX/ssh-vpn-me@box.pid|-r|me@box|0/0"
  [[ -s $SANDBOX/ssh-vpn-me@box.pid ]] || fail "no pidfile"
  ssh-vpn -k me@box >/dev/null
}

test_vpn_subnets_dns_and_tool_args() {
  load_conf
  stub_sshuttle
  ssh-vpn --dns box 10.0.0.0/8 192.168.1.0/24 -- -x 10.0.0.1 -v >/dev/null || fail "failed"
  assert_eq "$(joined "$(<$SANDBOX/sshuttle.log)")" \
    "sshuttle|--daemon|--pidfile=$SANDBOX/ssh-vpn-box.pid|--dns|-r|box|-x|10.0.0.1|-v|10.0.0.0/8|192.168.1.0/24"
  ssh-vpn -k box >/dev/null
}

test_vpn_reuses_running_tunnel() {
  load_conf
  /bin/sleep 30 &
  local pid=$!
  print $pid >| $SANDBOX/ssh-vpn-box.pid
  local out=$(ssh-vpn box)
  assert_eq $? 0 status
  [[ ! -e $SANDBOX/sshuttle.log ]] || fail "started a second sshuttle"
  [[ $out == *$pid* ]] || fail "no notice: [$out]"
  kill $pid
}

test_vpn_stale_pidfile_starts_again() {
  load_conf
  stub_sshuttle
  print 999999999 >| $SANDBOX/ssh-vpn-box.pid
  ssh-vpn box >/dev/null || fail "failed"
  [[ -e $SANDBOX/sshuttle.log ]] || fail "sshuttle not run"
  ssh-vpn -k box >/dev/null
}

test_vpn_kill_stops_tunnel() {
  load_conf
  /bin/sleep 30 &
  local pid=$!
  print $pid >| $SANDBOX/ssh-vpn-box.pid
  ssh-vpn -k box >/dev/null || fail "failed"
  wait $pid 2>/dev/null
  kill -0 $pid 2>/dev/null && fail "still running"
  [[ ! -e $SANDBOX/ssh-vpn-box.pid ]] || fail "pidfile left"
}

test_vpn_kill_without_host_stops_all() {
  load_conf
  /bin/sleep 30 &
  local a=$!
  /bin/sleep 30 &
  local b=$!
  print $a >| $SANDBOX/ssh-vpn-one.pid
  print $b >| $SANDBOX/ssh-vpn-two.pid
  ssh-vpn -k >/dev/null || fail "failed"
  wait $a $b 2>/dev/null
  kill -0 $a 2>/dev/null && fail "one still running"
  kill -0 $b 2>/dev/null && fail "two still running"
  return 0
}

test_vpn_kill_without_tunnel() {
  load_conf
  ssh-vpn -k box 2>/dev/null; assert_eq $? 1 "named host"
  ssh-vpn -k 2>/dev/null; assert_eq $? 1 "all"
}

test_vpn_failed_tunnel() {
  load_conf
  stub_sshuttle
  : >| $SANDBOX/sshuttle-fails
  local err
  err=$(ssh-vpn box 2>&1 >/dev/null)
  assert_eq $? 1 status
  [[ $err == *box* ]] || fail "no error: [$err]"
}

test_vpn_usage_errors() {
  load_conf
  ssh-vpn 2>/dev/null; assert_eq $? 2 "no host"
  ssh-vpn --bogus box 2>/dev/null; assert_eq $? 2 "unknown option"
  [[ ! -e $SANDBOX/sshuttle.log ]] || fail "ran sshuttle"
}

test_vpn_needs_sshuttle() {
  load_conf ssh
  ssh-vpn box 2>/dev/null; assert_eq $? 127
}

test_zc_docker_ssh_runs_command_in_container() {
  load_conf
  local out=$($REPO_DIR/bin/zc-docker-ssh -l me -p 22 -T web -i key 'xpra _proxy :5')
  assert_eq "$(joined $out)" "docker|exec|-i|web|sh|-c|xpra _proxy :5"
}

test_zc_docker_ssh_usage() {
  load_conf
  $REPO_DIR/bin/zc-docker-ssh 'xpra _proxy' 2>/dev/null
  assert_eq $? 2
}

run_all
