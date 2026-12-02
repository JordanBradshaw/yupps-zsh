#!/usr/bin/env -S zsh -f
#
# Tests for functions.d/26-functions-remote.zsh.
# Run: zsh -f tests/remote_test.zsh
#
# PATH holds only stubs. Tool stubs print their name and then one argument per
# line, so word splitting is visible in the output.

typeset -g REPO_DIR=${0:A:h:h}
typeset -g CONF=$REPO_DIR/functions.d/26-functions-remote.zsh
typeset -g ZSH_BIN=$(whence -p zsh)
typeset -g REAL_ZOT=$(whence -p zot)
source $REPO_DIR/tests/lib.zsh

# load_conf [--no-stubs | TOOL...]: stub TOOLs (default: all of them) and
# source the file, with the help functions yuppssh --help reads.
load_conf() {
  path=($STUB_BIN)
  local t
  if [[ $1 == --no-stubs ]]; then
    set --
  elif (( ! $# )); then
    set -- ssh waypipe xpra x11docker docker sshuttle
  fi
  for t in "$@"; do
    stub_cmd $t "printf '%s\n' $t \"\$@\""
  done
  unset WAYLAND_DISPLAY DISPLAY YUPPSSH_REGISTRIES YUPPSSH_GIT_MIRRORS
  export XDG_RUNTIME_DIR=$SANDBOX
  rehash
  source $CONF
  source $REPO_DIR/functions.d/27-functions-help.zsh
}

# joined OUTPUT: lines of OUTPUT joined with "|".
joined() { print -r -- ${(j:|:)${(f)1}} }

test_gui_waypipe_runs_command_through_ssh() {
  load_conf
  WAYLAND_DISPLAY=wayland-0
  local out=$(yuppssh-gui --waypipe me@box firefox --new-window 'a b')
  assert_eq "$(joined $out)" "waypipe|ssh|me@box|firefox|--new-window|'a b'"
}

test_gui_waypipe_tool_args_go_to_waypipe() {
  load_conf
  WAYLAND_DISPLAY=wayland-0
  local out=$(yuppssh-gui --waypipe box gedit -- --compress=zstd -d)
  assert_eq "$(joined $out)" "waypipe|--compress=zstd|-d|ssh|box|gedit"
}

test_gui_waypipe_needs_local_wayland() {
  load_conf
  local err
  err=$(yuppssh-gui --waypipe box gedit 2>&1 >/dev/null)
  assert_eq $? 1 status
  [[ $err == *Wayland* ]] || fail "no error: [$err]"
}

test_gui_proxy_uses_ssh_x11_forwarding() {
  load_conf
  DISPLAY=:0
  local out=$(yuppssh-gui --proxy box xclock -- -Y -i key)
  assert_eq "$(joined $out)" "ssh|-X|-Y|-i|key|box|xclock"
}

test_gui_proxy_needs_local_display() {
  load_conf
  local err
  err=$(yuppssh-gui --proxy box xclock 2>&1 >/dev/null)
  assert_eq $? 1 status
  [[ $err == *DISPLAY* ]] || fail "no error: [$err]"
}

test_gui_xpra_ends_with_the_command() {
  load_conf
  local out=$(yuppssh-gui --xpra me@box gimp 'my file.png' -- --speaker=off)
  assert_eq "$(joined $out)" \
    "xpra|start|ssh://me@box/|--start-child=gimp 'my file.png'|--exit-with-children=yes|--clipboard=no|--speaker=off"
}

test_gui_xpra_display_and_clipboard() {
  load_conf
  local out=$(yuppssh-gui --xpra --display :100 --clip box gimp)
  assert_eq "$(joined $out)" \
    "xpra|start|ssh://box/100|--start-child=gimp|--exit-with-children=yes|--clipboard=yes"
  out=$(yuppssh-gui --display=7 --xpra box gimp)
  [[ $out == *ssh://box/7* ]] || fail "--display=7: $out"
}

test_gui_xpra_keep_leaves_session_running() {
  load_conf
  local out=$(yuppssh-gui --xpra-keep --display 100 box gimp)
  assert_eq "$(joined $out)" "xpra|start|ssh://box/100|--start=gimp|--clipboard=no"
}

test_gui_xpra_keep_without_command_attaches() {
  load_conf
  local out=$(yuppssh-gui --xpra-keep --display 100 --clip box)
  assert_eq "$(joined $out)" "xpra|attach|ssh://box/100|--clipboard=yes"
}

test_gui_xpra_kill_stops_session() {
  load_conf
  local out=$(yuppssh-gui --xpra-kill --display 100 box)
  assert_eq "$(joined $out)" "xpra|stop|ssh://box/100"
}

test_gui_xpra_kill_takes_no_command() {
  load_conf
  yuppssh-gui --xpra-kill box gimp >/dev/null 2>&1
  assert_eq $? 2
}

test_gui_usage_errors() {
  load_conf
  local out
  out=$(yuppssh-gui 2>&1); assert_eq $? 2 "no host"
  [[ $out == *'usage: yuppssh-gui'* ]] || fail "no usage: [$out]"
  yuppssh-gui --xpra box >/dev/null 2>&1; assert_eq $? 2 "no command"
  yuppssh-gui --bogus box gimp >/dev/null 2>&1; assert_eq $? 2 "unknown option"
  yuppssh-gui --display x --xpra box gimp >/dev/null 2>&1; assert_eq $? 2 "bad display"
  yuppssh-gui --display >/dev/null 2>&1; assert_eq $? 2 "display without value"
}

test_gui_missing_tool() {
  load_conf ssh
  local err
  err=$(yuppssh-gui --xpra box gimp 2>&1 >/dev/null)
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
  local out=$(yuppssh-gui --docker --display 5 web gimp -- --speaker=off)
  assert_eq "$(joined $out)" \
    "xpra|start|ssh://web/5|--ssh=$REPO_DIR/bin/zc-docker-ssh|--start-child=gimp|--exit-with-children=yes|--clipboard=no|--speaker=off"
  assert_eq "$(<$SANDBOX/docker.log)" "inspect --type container -f {{.State.Running}} -- web"
}

test_gui_docker_image_uses_x11docker() {
  load_conf
  stub_docker ''
  local out=$(yuppssh-gui --docker x11docker/xfce xfce4-terminal --title 'a b')
  assert_eq "$(joined $out)" "x11docker|--|x11docker/xfce|xfce4-terminal|--title|a b"
}

test_gui_docker_stopped_container_counts_as_image() {
  load_conf
  stub_docker false
  local out=$(yuppssh-gui --docker web gimp)
  assert_eq "${${(f)out}[1]}" x11docker
}

test_gui_docker_image_options() {
  load_conf
  stub_docker ''
  local out=$(yuppssh-gui --docker --display 7 --net --clip img app -- --gpu)
  assert_eq "$(joined $out)" "x11docker|--display=7|--network|--clipboard|--gpu|--|img|app"
}

test_gui_docker_image_without_command() {
  load_conf
  stub_docker ''
  local out=$(yuppssh-gui --docker img)
  assert_eq "$(joined $out)" "x11docker|--|img"
}

test_gui_docker_needs_docker() {
  load_conf xpra x11docker
  local err
  err=$(yuppssh-gui --docker web gimp 2>&1 >/dev/null)
  assert_eq $? 127 status
  [[ $err == *docker* ]] || fail "no error: [$err]"
}

test_gui_docker_running_container_needs_command() {
  load_conf
  stub_docker true
  yuppssh-gui --docker web >/dev/null 2>&1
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
  out=$(yuppssh-gui box gedit 2>$SANDBOX/err)
  assert_eq "$(joined $out)" "waypipe|ssh|box|gedit"
  [[ $(<$SANDBOX/err) == *'using waypipe'* ]] || fail "no notice: $(<$SANDBOX/err)"
}

test_gui_auto_uses_xpra_without_wayland() {
  load_conf
  stub_probe waypipe xpra
  DISPLAY=:0
  local out=$(yuppssh-gui --auto box gedit 2>/dev/null)
  assert_eq "${${(f)out}[1,2]}" "xpra start"
}

test_gui_auto_skips_tools_missing_here() {
  load_conf ssh xpra
  stub_probe waypipe xpra
  WAYLAND_DISPLAY=wayland-0
  local out=$(yuppssh-gui box gedit 2>/dev/null)
  assert_eq "${${(f)out}[1]}" xpra
}

test_gui_auto_skips_tools_missing_there() {
  load_conf
  stub_probe xpra
  WAYLAND_DISPLAY=wayland-0
  local out=$(yuppssh-gui box gedit 2>/dev/null)
  assert_eq "${${(f)out}[1]}" xpra
}

test_gui_auto_falls_back_to_ssh_x() {
  load_conf
  stub_probe
  DISPLAY=:0
  local out=$(yuppssh-gui box xclock -- -Y 2>/dev/null)
  assert_eq "$(joined $out)" "ssh|-X|-Y|box|xclock"
}

test_gui_auto_unreachable_host() {
  load_conf
  stub_probe waypipe xpra
  : >| $SANDBOX/down
  WAYLAND_DISPLAY=wayland-0
  local out err
  out=$(yuppssh-gui box gedit 2>$SANDBOX/err)
  assert_eq $? 1 status
  assert_eq "$out" "" "ran a tool"
  [[ $(<$SANDBOX/err) == *box* ]] || fail "no error: $(<$SANDBOX/err)"
}

# yuppssh-code: VS Code in an xpra session with its own profile in /tmp on
# HOST, so an instance already running there doesn't take the window.
# child_cmd OUT: the --start-child/--start command line from xpra's stub output.
child_cmd() {
  local line
  for line in "${(f)1}"; do
    [[ $line == --start(|-child)=* ]] && { print -r -- ${line#*=}; return }
  done
}

# run_child CMDLINE: run it as HOST's shell would, with a stub code that
# prints its arguments one per line.
run_child() {
  stub_cmd code 'printf "%s\n" code "$@"'
  stub_cmd id 'echo 1000'
  /bin/ln -sf /bin/sh $STUB_BIN/sh
  /bin/sh -c "PATH=$STUB_BIN; $1"
}

test_code_runs_vscode_in_xpra_with_tmp_profile() {
  load_conf
  local out=$(yuppssh-code me@box '/srv/my repo')
  assert_eq "${${(f)out}[1,3]}" "xpra start ssh://me@box/" "xpra start"
  [[ $out == *$'\n'--exit-with-children=yes$'\n'* ]] || fail "session doesn't end with VS Code: $out"
  assert_eq "$(joined "$(run_child "$(child_cmd $out)")")" \
    "code|--wait|--new-window|--user-data-dir|/tmp/yuppssh-code-1000|/srv/my repo"
}

test_code_without_path() {
  load_conf
  local out=$(yuppssh-code box)
  assert_eq "$(joined "$(run_child "$(child_cmd $out)")")" \
    "code|--wait|--new-window|--user-data-dir|/tmp/yuppssh-code-1000"
}

test_code_keep_display_clip_and_tool_args() {
  load_conf
  local out=$(yuppssh-code --keep --display 7 --clip box /src -- --speaker=off)
  assert_eq "${${(f)out}[1,3]}" "xpra start ssh://box/7" "xpra start"
  [[ $out != *--exit-with-children* ]] || fail "keep session ends with VS Code"
  [[ $out == *$'\n'--clipboard=yes$'\n'--speaker=off ]] || fail "options: $out"
  assert_eq "$(joined "$(run_child "$(child_cmd $out)")")" \
    "code|--wait|--new-window|--user-data-dir|/tmp/yuppssh-code-1000|/src"
}

test_code_usage_errors() {
  load_conf
  yuppssh-code 2>/dev/null; assert_eq $? 2 "no host"
  yuppssh-code --bogus box 2>/dev/null; assert_eq $? 2 "unknown option"
  yuppssh-code --display x box 2>/dev/null; assert_eq $? 2 "bad display"
}

# yuppssh-vpn: sshuttle's stub logs its arguments and, like the real one with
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
  yuppssh-vpn me@box >/dev/null || fail "failed"
  assert_eq "$(joined "$(<$SANDBOX/sshuttle.log)")" \
    "sshuttle|--daemon|--pidfile=$SANDBOX/yuppssh-vpn-me@box.pid|-r|me@box|0/0"
  [[ -s $SANDBOX/yuppssh-vpn-me@box.pid ]] || fail "no pidfile"
  yuppssh-vpn -k me@box >/dev/null
}

test_vpn_subnets_dns_and_tool_args() {
  load_conf
  stub_sshuttle
  yuppssh-vpn --dns box 10.0.0.0/8 192.168.1.0/24 -- -x 10.0.0.1 -v >/dev/null || fail "failed"
  assert_eq "$(joined "$(<$SANDBOX/sshuttle.log)")" \
    "sshuttle|--daemon|--pidfile=$SANDBOX/yuppssh-vpn-box.pid|--dns|-r|box|-x|10.0.0.1|-v|10.0.0.0/8|192.168.1.0/24"
  yuppssh-vpn -k box >/dev/null
}

test_vpn_reuses_running_tunnel() {
  load_conf
  /bin/sleep 30 &
  local pid=$!
  print $pid >| $SANDBOX/yuppssh-vpn-box.pid
  local out=$(yuppssh-vpn box)
  assert_eq $? 0 status
  [[ ! -e $SANDBOX/sshuttle.log ]] || fail "started a second sshuttle"
  [[ $out == *$pid* ]] || fail "no notice: [$out]"
  kill $pid
}

test_vpn_stale_pidfile_starts_again() {
  load_conf
  stub_sshuttle
  print 999999999 >| $SANDBOX/yuppssh-vpn-box.pid
  yuppssh-vpn box >/dev/null || fail "failed"
  [[ -e $SANDBOX/sshuttle.log ]] || fail "sshuttle not run"
  yuppssh-vpn -k box >/dev/null
}

test_vpn_kill_stops_tunnel() {
  load_conf
  /bin/sleep 30 &
  local pid=$!
  print $pid >| $SANDBOX/yuppssh-vpn-box.pid
  yuppssh-vpn -k box >/dev/null || fail "failed"
  wait $pid 2>/dev/null
  kill -0 $pid 2>/dev/null && fail "still running"
  [[ ! -e $SANDBOX/yuppssh-vpn-box.pid ]] || fail "pidfile left"
}

test_vpn_kill_without_host_stops_all() {
  load_conf
  /bin/sleep 30 &
  local a=$!
  /bin/sleep 30 &
  local b=$!
  print $a >| $SANDBOX/yuppssh-vpn-one.pid
  print $b >| $SANDBOX/yuppssh-vpn-two.pid
  yuppssh-vpn -k >/dev/null || fail "failed"
  wait $a $b 2>/dev/null
  kill -0 $a 2>/dev/null && fail "one still running"
  kill -0 $b 2>/dev/null && fail "two still running"
  return 0
}

test_vpn_kill_without_tunnel() {
  load_conf
  yuppssh-vpn -k box 2>/dev/null; assert_eq $? 1 "named host"
  yuppssh-vpn -k 2>/dev/null; assert_eq $? 1 "all"
}

test_vpn_failed_tunnel() {
  load_conf
  stub_sshuttle
  : >| $SANDBOX/sshuttle-fails
  local err
  err=$(yuppssh-vpn box 2>&1 >/dev/null)
  assert_eq $? 1 status
  [[ $err == *box* ]] || fail "no error: [$err]"
}

test_vpn_usage_errors() {
  load_conf
  yuppssh-vpn 2>/dev/null; assert_eq $? 2 "no host"
  yuppssh-vpn --bogus box 2>/dev/null; assert_eq $? 2 "unknown option"
  [[ ! -e $SANDBOX/sshuttle.log ]] || fail "ran sshuttle"
}

test_vpn_needs_sshuttle() {
  load_conf ssh
  yuppssh-vpn box 2>/dev/null; assert_eq $? 127
}

# yuppssh-browser: stub ssh logs its arguments; `-O check` succeeds only when
# $SANDBOX/up exists (a tunnel already running). Browsers log theirs.
stub_ssh_browser() {
  stub_cmd ssh 'echo "$*" >> '$SANDBOX'/ssh.log
case " $* " in
  *" -O check "*) [ -e '$SANDBOX'/up ] ;;
  *" -fN "*) [ ! -e '$SANDBOX'/ssh-fails ] ;;
esac'
  local b
  for b in "$@"; do
    stub_cmd $b "echo \"$b \$*\" >> $SANDBOX/browser.log"
  done
  export XDG_RUNTIME_DIR=$SANDBOX
}

# wait_line FILE PATTERN: wait up to 2s for a line of FILE matching PATTERN.
wait_line() {
  zmodload zsh/zselect
  integer i
  for (( i = 0; i < 100; i++ )); do
    [[ -r $1 && -n ${(M)${(f)"$(<$1)"}:#$~2} ]] && return 0
    zselect -t 2
  done
  return 1
}

test_ssh_browser_tunnel_then_browser_then_close() {
  stub_ssh_browser google-chrome-stable
  load_conf --no-stubs
  yuppssh-browser root@10.0.0.5 -i key >/dev/null || fail "failed"
  local sock=$SANDBOX/yuppssh-browser-1080.sock
  assert_eq "${${(f)"$(<$SANDBOX/ssh.log)"}[2]}" \
    "-fN -M -S $sock -o ExitOnForwardFailure=yes -D 127.0.0.1:1080 -i key root@10.0.0.5" tunnel
  wait_line $SANDBOX/browser.log '*' || fail "browser not started"
  assert_eq "$(<$SANDBOX/browser.log)" \
    "google-chrome-stable --user-data-dir=/tmp/chromium-ssh-proxy-1080 --proxy-server=socks5://127.0.0.1:1080 --no-first-run --new-window" browser
  wait_line $SANDBOX/ssh.log "-S $sock -O exit *" || fail "tunnel not closed after the browser"
}

test_ssh_browser_port_dir_and_browser_options() {
  stub_ssh_browser brave-browser google-chrome-stable
  load_conf --no-stubs
  yuppssh-browser -p 9050 -d /tmp/prof -b brave-browser me@host >/dev/null || fail "failed"
  [[ $(<$SANDBOX/ssh.log) == *"-D 127.0.0.1:9050 me@host"* ]] || fail "ssh: $(<$SANDBOX/ssh.log)"
  wait_line $SANDBOX/browser.log '*' || fail "browser not started"
  assert_eq "$(<$SANDBOX/browser.log)" \
    "brave-browser --user-data-dir=/tmp/prof --proxy-server=socks5://127.0.0.1:9050 --no-first-run --new-window"
}

test_ssh_browser_prefers_chromium() {
  stub_ssh_browser google-chrome-stable chromium
  load_conf --no-stubs
  yuppssh-browser host >/dev/null
  wait_line $SANDBOX/browser.log '*' || fail "browser not started"
  [[ $(<$SANDBOX/browser.log) == chromium\ * ]] || fail "got: $(<$SANDBOX/browser.log)"
}

test_ssh_browser_env_browser() {
  stub_ssh_browser chromium vivaldi
  YUPPSSH_BROWSER=vivaldi
  load_conf --no-stubs
  yuppssh-browser host >/dev/null
  wait_line $SANDBOX/browser.log '*' || fail "browser not started"
  [[ $(<$SANDBOX/browser.log) == vivaldi\ * ]] || fail "got: $(<$SANDBOX/browser.log)"
}

test_ssh_browser_no_browser_when_tunnel_fails() {
  stub_ssh_browser chromium
  touch $SANDBOX/ssh-fails
  load_conf --no-stubs
  yuppssh-browser host >/dev/null 2>&1 && fail "succeeded without a tunnel"
  [[ ! -e $SANDBOX/browser.log ]] || fail "browser started"
  return 0
}

# A tunnel already on the port (an earlier yuppssh-browser) is reused; only its
# owner closes it.
test_ssh_browser_reuses_running_tunnel() {
  stub_ssh_browser chromium
  touch $SANDBOX/up
  load_conf --no-stubs
  yuppssh-browser host >/dev/null || fail "failed"
  wait_line $SANDBOX/browser.log '*' || fail "browser not started"
  [[ $(<$SANDBOX/ssh.log) != *-fN* ]] || fail "second tunnel started"
  zselect -t 20
  [[ $(<$SANDBOX/ssh.log) != *"-O exit"* ]] || fail "closed a tunnel it doesn't own"
  return 0
}

test_ssh_browser_kill_closes_tunnel() {
  stub_ssh_browser chromium
  touch $SANDBOX/up
  load_conf --no-stubs
  yuppssh-browser -k -p 9050 >/dev/null || fail "failed"
  [[ $(<$SANDBOX/ssh.log) == *"-S $SANDBOX/yuppssh-browser-9050.sock -O exit"* ]] || fail "ssh: $(<$SANDBOX/ssh.log)"
}

test_ssh_browser_kill_without_tunnel() {
  stub_ssh_browser chromium
  load_conf --no-stubs
  yuppssh-browser -k 2>/dev/null && fail "succeeded without a tunnel"
  [[ $(<$SANDBOX/ssh.log) != *"-O exit"* ]] || fail "sent exit"
  return 0
}

test_ssh_browser_usage_errors() {
  stub_ssh_browser chromium
  load_conf --no-stubs
  yuppssh-browser 2>/dev/null; assert_eq $? 2 "no host"
  yuppssh-browser -p 99999 host 2>/dev/null; assert_eq $? 2 "bad port"
  yuppssh-browser -x host 2>/dev/null; assert_eq $? 2 "unknown option"
  [[ ! -e $SANDBOX/ssh.log ]] || fail "ran ssh"
}

test_ssh_browser_without_browser() {
  stub_ssh_browser
  load_conf --no-stubs
  yuppssh-browser host 2>/dev/null; assert_eq $? 127
  [[ ! -e $SANDBOX/ssh.log ]] || fail "ran ssh"
}

test_browser_tunnel_only_prints_proxy() {
  stub_ssh_browser
  load_conf --no-stubs
  local out
  out=$(yuppssh-browser -n -p 9050 me@host -i key) || fail "failed"
  [[ $(<$SANDBOX/ssh.log) == *"-D 127.0.0.1:9050 -i key me@host"* ]] || fail "ssh: $(<$SANDBOX/ssh.log)"
  [[ $out == *"proxy: socks5h://127.0.0.1:9050"* ]] || fail "no proxy URL: [$out]"
  [[ $out == *"close: yuppssh-browser -k -p 9050"* ]] || fail "no close command: [$out]"
  [[ $(<$SANDBOX/ssh.log) != *"-O exit"* ]] || fail "closed the tunnel"
  return 0
}

test_browser_tunnel_only_reuses_tunnel() {
  stub_ssh_browser
  touch $SANDBOX/up
  load_conf --no-stubs
  local out=$(yuppssh-browser -n host)
  [[ $(<$SANDBOX/ssh.log) != *-fN* ]] || fail "second tunnel started"
  [[ $out == *"close: yuppssh-browser -k"(|$'\n'*) ]] || fail "close: [$out]"
}

test_browser_tunnel_only_takes_no_browser_options() {
  stub_ssh_browser chromium
  load_conf --no-stubs
  yuppssh-browser -n -b chromium host 2>/dev/null; assert_eq $? 2 "-n -b"
  yuppssh-browser -n -d /tmp/x host 2>/dev/null; assert_eq $? 2 "-n -d"
  [[ ! -e $SANDBOX/ssh.log ]] || fail "ran ssh"
}

# yuppssh: help lists every yuppssh-* helper with its notes; COMMAND runs it.
test_yuppssh_help_lists_helpers_and_their_notes() {
  load_conf
  local out=$(yuppssh --help)
  local name
  for name in code gui vpn browser share proxy-shell port time pcap mount ros video; do
    [[ $out == *$'\n'"  $name "* ]] || fail "$name not listed: $out"
  done
  [[ $out == *'--xpra-keep  xpra session'* ]] || fail "no yuppssh-gui notes"
  [[ $out == *'-n  tunnel only'* ]] || fail "no yuppssh-browser notes"
  assert_eq "$(yuppssh)" "$out" "no arguments"
  assert_eq "$(yuppssh -h)" "$out" "-h"
}

# --help is colored on a terminal (not with NO_COLOR), plain in a pipe.
help_on_tty() {
  SHELL=/bin/sh /usr/bin/script -qec \
    "/usr/bin/env $1 $ZSH_BIN -fc 'source $CONF; source $REPO_DIR/functions.d/27-functions-help.zsh; $2'" /dev/null |
    /usr/bin/tr -d '\r'
}

test_help_colored_on_a_terminal() {
  [[ -x /usr/bin/script ]] || { print -u2 "    (skipped: no script)"; return 0 }
  load_conf
  local out=$(help_on_tty -uNO_COLOR 'yuppssh-port --help')
  [[ $out == $'\e[1;36myuppssh-port\e[0m \e[33m'* ]] || fail "port: ${(q+)out}"
  [[ $out == *$'\e[32m-i KEY\e[0m  ssh identity file'* ]] || fail "option: ${(q+)out}"
  out=$(help_on_tty -uNO_COLOR 'yuppssh --help')
  [[ $out == *$'\e[1;36myuppssh-gui\e[0m'* ]] || fail "yuppssh: ${(q+)out}"
  out=$(help_on_tty NO_COLOR=1 'yuppssh-port --help')
  [[ $out != *$'\e['* ]] || fail "NO_COLOR: ${(q+)out}"
  [[ $(yuppssh-port --help) != *$'\e['* ]] || fail "colored in a pipe"
}

test_yuppssh_runs_subcommand() {
  load_conf
  function yuppssh-vpn() { print -r -- "vpn ${(j:|:)@}" }
  assert_eq "$(yuppssh vpn --dns 'a b')" "vpn --dns|a b"
}

test_yuppssh_unknown_subcommand() {
  load_conf
  local err
  err=$(yuppssh nope 2>&1)
  assert_eq $? 2 status
  [[ $err == *'no command nope'*gui* ]] || fail "error: [$err]"
}

test_helpers_show_their_notes_on_help() {
  load_conf
  local name
  for name in code gui vpn browser share proxy-shell port time pcap mount ros video; do
    [[ $(yuppssh-$name --help) == "yuppssh-$name "*' - '* ]] || fail "$name --help: $(yuppssh-$name --help)"
  done
  [[ ! -e $SANDBOX/sshuttle.log ]] || fail "ran sshuttle"
  return 0
}

# yuppssh-share: gost's stub stands in for the proxy (a sleep, so it can be
# killed); ssh's logs its arguments, `-O check` succeeds once $SANDBOX/up
# exists.
stub_share() {
  stub_cmd gost 'echo "$*" > '$SANDBOX'/gost.log; [ -e '$SANDBOX'/gost-fails ] && exit 1; exec /bin/sleep 30'
  stub_cmd ssh 'echo "$*" >> '$SANDBOX'/ssh.log
case " $* " in
  *" -O check "*) [ -e '$SANDBOX'/up ] ;;
  *" -fN "*) [ ! -e '$SANDBOX'/ssh-fails ] ;;
esac'
}

test_share_starts_proxy_and_reverse_forward() {
  load_conf --no-stubs
  stub_share
  local out
  out=$(yuppssh-share me@box -J jump) || fail "failed"
  assert_eq "$(<$SANDBOX/gost.log)" "-L auto://127.0.0.1:3128" gost
  assert_eq "${${(f)"$(<$SANDBOX/ssh.log)"}[-1]}" \
    "-fN -M -S $SANDBOX/yuppssh-share-3128.sock -o ExitOnForwardFailure=yes -R 127.0.0.1:3128:127.0.0.1:3128 -J jump me@box" ssh
  [[ $out == *"export http_proxy=http://127.0.0.1:3128 https_proxy=http://127.0.0.1:3128"* ]] || fail "no exports: [$out]"
  [[ $out == *"export GIT_SSH_COMMAND='ssh -o ProxyCommand=\"nc -X 5 -x 127.0.0.1:3128 %h %p\"'"* ]] || fail "no git ssh: [$out]"
  [[ $out == *"sudo apt -o Acquire::http::Proxy=http://127.0.0.1:3128 -o Acquire::https::Proxy=http://127.0.0.1:3128 update"* ]] || fail "no apt: [$out]"
  [[ $out == *'Environment="HTTP_PROXY=http://127.0.0.1:3128" "HTTPS_PROXY=http://127.0.0.1:3128"'*"sudo tee /etc/systemd/system/docker.service.d/yuppssh-proxy.conf"* ]] || fail "no docker: [$out]"
  [[ $out == *"sudo rm /etc/systemd/system/docker.service.d/yuppssh-proxy.conf"* ]] || fail "no docker undo: [$out]"
  [[ $out == *"stop: yuppssh-share -k"(|$'\n'*) ]] || fail "no stop: [$out]"
  local pid=$(<$SANDBOX/yuppssh-share-3128.pid)
  kill -0 $pid 2>/dev/null || fail "gost not running"
  kill $pid
}

test_share_ignores_ambient_cache_fwd() {
  load_conf --no-stubs
  stub_share
  cache_fwd=(-R bogus)
  yuppssh-share box >/dev/null
  kill $(<$SANDBOX/yuppssh-share-3128.pid) 2>/dev/null
  [[ ${${(f)"$(<$SANDBOX/ssh.log)"}[-1]} != *bogus* ]] || fail "ssh: $(<$SANDBOX/ssh.log)"
}

test_share_kill_stops_forward_and_proxy() {
  load_conf --no-stubs
  stub_share
  /bin/sleep 30 &
  local pid=$!
  print $pid >| $SANDBOX/yuppssh-share-8080.pid
  : >| $SANDBOX/up
  yuppssh-share -k -p 8080 >/dev/null || fail "failed"
  [[ $(<$SANDBOX/ssh.log) == *"-S $SANDBOX/yuppssh-share-8080.sock -O exit"* ]] || fail "ssh: $(<$SANDBOX/ssh.log)"
  wait $pid 2>/dev/null
  kill -0 $pid 2>/dev/null && fail "gost still running"
  [[ ! -e $SANDBOX/yuppssh-share-8080.pid ]] || fail "pidfile left"
}

test_share_kill_without_share() {
  load_conf --no-stubs
  stub_share
  yuppssh-share -k 2>/dev/null; assert_eq $? 1
}

test_share_reuses_running_share() {
  load_conf --no-stubs
  stub_share
  : >| $SANDBOX/up
  local out
  out=$(yuppssh-share -p 8080 box) || fail "failed"
  [[ $out == *"already sharing on port 8080"* ]] || fail "no notice: [$out]"
  [[ $out == *"nc -X 5 -x 127.0.0.1:8080 %h %p"* ]] || fail "no hints for the port: [$out]"
  [[ $out == *"stop: yuppssh-share -k -p 8080" ]] || fail "no stop: [$out]"
  [[ ! -e $SANDBOX/gost.log ]] || fail "started gost"
  [[ $(<$SANDBOX/ssh.log) != *-fN* ]] || fail "second forward"
  return 0
}

test_share_gost_fails() {
  load_conf --no-stubs
  stub_share
  : >| $SANDBOX/gost-fails
  local err
  err=$(yuppssh-share box 2>&1 >/dev/null)
  assert_eq $? 1 status
  [[ $err == *'gost failed'* ]] || fail "error: [$err]"
  [[ $(<$SANDBOX/ssh.log 2>/dev/null) != *-fN* ]] || fail "started the forward"
  [[ ! -e $SANDBOX/yuppssh-share-3128.pid ]] || fail "pidfile left"
}

test_share_forward_fails_stops_proxy() {
  load_conf --no-stubs
  stub_share
  : >| $SANDBOX/ssh-fails
  yuppssh-share box >/dev/null 2>&1; assert_eq $? 1 status
  [[ ! -e $SANDBOX/yuppssh-share-3128.pid ]] || fail "pidfile left"
}

test_share_usage_and_missing_gost() {
  load_conf --no-stubs
  yuppssh-share 2>/dev/null; assert_eq $? 2 "no host"
  yuppssh-share -p 0 box 2>/dev/null; assert_eq $? 2 "bad port"
  yuppssh-share box 2>/dev/null; assert_eq $? 127 "no gost"
}

# yuppssh-proxy-shell: ssh's stub logs its arguments (all but the remote
# command) and, unless $SANDBOX/ssh-skip exists, runs the remote command with
# sh as the host would, HOME in the sandbox. sudo's stub drops the proxy
# variables like the real one; tool stubs print their arguments and proxy.
stub_proxy_shell() {
  stub_cmd gost 'echo "$*" > '$SANDBOX'/gost.log; exec /bin/sleep 30'
  stub_cmd ssh 'n=$#; i=0; args=; last=
for a; do i=$((i+1)); if [ $i -lt $n ]; then args="$args $a"; else last=$a; fi; done
echo "${args# }" > '$SANDBOX'/ssh.log
echo "${args# }" >> '$SANDBOX'/ssh-all.log
case " $args " in *" -R "*) [ -e '$SANDBOX'/shell-fails ] && exit 255 ;; esac
case "$last" in *"uname -m"*) if [ -e '$SANDBOX'/probe-fails ]; then exit 255; fi
  [ -e '$SANDBOX'/ssh-skip ] && printf "arch x86_64\nmissing\nexec yes\ntar yes\ngzip yes\n" && exit 0 ;; esac
[ -e '$SANDBOX'/ssh-skip ] && exit ${SSH_STATUS:-0}
HOME='$SANDBOX'/remote /bin/sh -c "$last"'
  stub_cmd sudo '[ "$1" = -n ] && shift
exec env -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY -u all_proxy -u ALL_PROXY "$@"'
  local t
  for t in apt curl make; do
    stub_cmd $t "echo \"$t \$* https_proxy=\${https_proxy:-}\""
  done
  stub_cmd git 'case "$1" in --exec-path) echo '$SANDBOX'/remote/git-core ;;
*) echo "git $* https_proxy=${https_proxy:-}" ;; esac'
  for t in sh bash mktemp mkdir chmod ln rm sed env dirname grep cat sleep ls date uname tar gzip cp; do
    /bin/ln -sf $(path=(/usr/bin /bin); whence -p $t) $STUB_BIN/$t
  done
  /bin/mkdir -p $SANDBOX/remote/git-core
  print '#!/bin/sh' >| $SANDBOX/remote/git-core/git-remote-https
  /bin/chmod +x $SANDBOX/remote/git-core/git-remote-https
  export YUPPSSH_TOOLS_CACHE=$SANDBOX/cache ZSSH_DEPLOY=$SANDBOX/no-deploy
}

test_proxy_shell_ssh_args_and_gost() {
  load_conf --no-stubs
  stub_proxy_shell
  : >| $SANDBOX/ssh-skip
  SSH_STATUS=3 yuppssh-proxy-shell me@box -J jump >/dev/null
  assert_eq $? 3 "ssh's status"
  assert_eq "$(<$SANDBOX/ssh.log)" \
    "-A -t -o ControlPath=none -o ExitOnForwardFailure=yes -R 127.0.0.1:3129:127.0.0.1:3129 -J jump me@box" ssh
  assert_eq "$(<$SANDBOX/gost.log)" "-L auto://127.0.0.1:3129" gost
  [[ ! -e $SANDBOX/yuppssh-proxy-shell-3129.pid ]] || fail "pidfile left"
}

test_proxy_shell_stops_gost_on_exit() {
  load_conf --no-stubs
  stub_proxy_shell
  : >| $SANDBOX/ssh-skip
  function _zc_yuppssh_gost() { /bin/sleep 30 &! ; REPLY=$!; print $REPLY >| $SANDBOX/gost.pid }
  yuppssh-proxy-shell -p 4000 box >/dev/null
  local pid=$(<$SANDBOX/gost.pid)
  zmodload zsh/zselect; zselect -t 20
  kill -0 $pid 2>/dev/null && { kill $pid; fail "gost still running" }
  [[ $(<$SANDBOX/ssh.log) == *"-R 127.0.0.1:4000:127.0.0.1:4000 box" ]] || fail "port: $(<$SANDBOX/ssh.log)"
}

test_proxy_shell_wraps_tools_and_cleans_up() {
  load_conf --no-stubs
  stub_proxy_shell
  local out
  out=$(print -l 'apt update' 'sudo apt install x' 'curl a' 'sudo curl b' 'git pull' \
    'echo "DIR=$_yp_dir"' 'echo "PS=$PS1"' exit | yuppssh-proxy-shell -p 3199 box 2>&1)
  local url=http://127.0.0.1:3199
  [[ $out == *"[yuppssh-proxy]"*" this shell reaches the internet through "*"($url)"* ]] || fail "no banner: $out"
  [[ $out == *"proxied, also under sudo: apt curl git"$'\n'* ]] || fail "tools: $out"
  [[ $out == *"[yuppssh-proxy] apt via its proxy options ($url)"$'\n'"apt -o Acquire::http::Proxy=$url -o Acquire::https::Proxy=$url update https_proxy=$url"* ]] || fail "apt: $out"
  [[ $out == *"apt -o Acquire::http::Proxy=$url -o Acquire::https::Proxy=$url install x https_proxy="$'\n'* ]] || fail "sudo apt: $out"
  [[ $out == *"[yuppssh-proxy] curl via https_proxy=$url"$'\n'"curl a https_proxy=$url"* ]] || fail "curl: $out"
  [[ $out == *"[yuppssh-proxy] curl via nothing: no proxy variables here (sudo drops them; use sudo -E)"* ]] || fail "sudo curl: $out"
  [[ $out == *"[yuppssh-proxy] git via https_proxy=$url"* ]] || fail "git: $out"
  [[ $out == *'PS=\[\e[1;33m\][yuppssh-proxy]\[\e[0m\] '* ]] || fail "prompt: $out"
  [[ $out == *"docker pull: no docker here"* ]] || fail "docker: $out"
  local d=${${(M)${(f)out}:#DIR=*}#DIR=}
  [[ $d == /tmp/yuppssh-proxy.* ]] || fail "dir: [$d]"
  [[ ! -e $d ]] || { /bin/rm -rf $d; fail "temp dir left" }
  [[ $out == *"yuppssh-proxy-shell: closed the proxy for box" ]] || fail "no close notice: $out"
}

# Fakes for _zc_yuppssh_tool: a make script, and a git.tar.gz laid out like the
# real one (./-prefixed members).
stub_ship_tools() {
  function _zc_yuppssh_tool() {
    local d=$SANDBOX/fake-tools
    /bin/mkdir -p $d/gitroot/bin $d/gitroot/share/yuppssh
    if [[ $1 == make ]]; then
      print -r -- $'#!/bin/sh\necho fake make' >| $d/make
      /bin/chmod 755 $d/make
      REPLY=$d/make
    else
      print -r -- $'#!/bin/sh\necho "fake git $* CA=${GIT_SSL_CAINFO:-}"' >| $d/gitroot/bin/git
      /bin/chmod 755 $d/gitroot/bin/git
      print cert >| $d/gitroot/share/yuppssh/cacert.pem
      /bin/tar -C $d/gitroot -czf $d/git.tar.gz ./bin ./share
      REPLY=$d/git.tar.gz
    fi
  }
}

ssh_calls() { print ${#${(f)"$(<$SANDBOX/ssh-all.log)"}} }

test_proxy_shell_ships_missing_tools() {
  load_conf --no-stubs
  stub_proxy_shell
  stub_ship_tools
  /bin/rm -f $STUB_BIN/git $STUB_BIN/make
  stub_cmd sudo 'exec env -u http_proxy -u https_proxy -u GIT_SSL_CAINFO PATH='$STUB_BIN' "$@"'
  local out
  out=$(print -l make 'git --version' 'sudo git --version' \
    'echo "DIR=$_yp_dir"' exit | yuppssh-proxy-shell box 2>&1)
  [[ $out == *"shipped: git, make (this session only)"* ]] || fail "banner: $out"
  [[ $out == *"fake make"* ]] || fail "make: $out"
  local d=${${(M)${(f)out}:#DIR=*}#DIR=} ca=
  local f
  for f in /etc/ssl/certs/ca-certificates.crt /etc/pki/tls/certs/ca-bundle.crt /etc/ssl/cert.pem; do
    [[ -e $f ]] && { ca=$f; break }
  done
  [[ -n $ca ]] || ca=$d/tools/share/yuppssh/cacert.pem
  [[ $out == *"[yuppssh-proxy] git via https_proxy="*$'\n'"fake git --version CA=$ca"$'\n'* ]] || fail "git: $out"
  [[ ${(S)out/*"fake git --version CA=$ca"$'\n'/} == *"fake git --version CA=$ca"$'\n'* ]] || fail "sudo git (want CA=$ca): $out"
  [[ $d == /tmp/yuppssh-proxy.* ]] || fail "dir: [$d]"
  [[ ! -e $d ]] || { /bin/rm -rf $d; fail "temp dir left" }
  local -a calls=("${(@f)$(<$SANDBOX/ssh-all.log)}")
  assert_eq ${#calls} 3 "ssh calls"
  [[ $calls[1] != *(-R|-A)* && $calls[2] != *(-R|-A)* ]] || fail "forwards on probe/upload: $calls"
}

test_proxy_shell_host_has_both_no_upload() {
  load_conf --no-stubs
  stub_proxy_shell
  local out
  out=$(print -l 'echo "DIR=$_yp_dir"' exit | yuppssh-proxy-shell box 2>&1)
  assert_eq $(ssh_calls) 2 "ssh calls"
  [[ $out != *"shipped:"* && $out != *"not shipping"* ]] || fail "output: $out"
  assert_eq "$(<$SANDBOX/ssh.log)" \
    "-A -t -o ControlPath=none -o ExitOnForwardFailure=yes -R 127.0.0.1:3129:127.0.0.1:3129 box" ssh
}

test_proxy_shell_shadows_git_without_https() {
  load_conf --no-stubs
  stub_proxy_shell
  stub_ship_tools
  /bin/rm -f $SANDBOX/remote/git-core/git-remote-https
  local out
  out=$(print -l 'git --version' make exit | yuppssh-proxy-shell box 2>&1)
  [[ $out == *"shipped: git (this host's has no https) (this session only)"* ]] || fail "banner: $out"
  [[ $out == *"fake git --version"* ]] || fail "git: $out"
  [[ $out == *"make  https_proxy="* ]] || fail "host make: $out"
  [[ $out != *"fake make"* ]] || fail "shipped make: $out"
}

test_proxy_shell_noexec_tmp_ships_nothing() {
  load_conf --no-stubs
  stub_proxy_shell
  stub_ship_tools
  /bin/rm -f $STUB_BIN/git $STUB_BIN/make
  stub_cmd chmod 'if [ "$1" = 700 ]; then exit 0; fi; exec /bin/chmod "$@"'
  local out err
  out=$(print -l exit | yuppssh-proxy-shell box 2>$SANDBOX/err)
  err=$(<$SANDBOX/err)
  [[ $err == *"yuppssh-proxy-shell: not shipping git, make: /tmp on box is noexec"* ]] || fail "stderr: $err"
  [[ $out == *"this shell reaches the internet"* ]] || fail "no shell: $out"
  assert_eq $(ssh_calls) 2 "ssh calls"
}

test_proxy_shell_build_fails_still_starts() {
  load_conf --no-stubs
  stub_proxy_shell
  /bin/rm -f $STUB_BIN/make
  function _zc_yuppssh_tool() { REPLY='the make build failed'; return 1 }
  local out err
  out=$(print -l exit | yuppssh-proxy-shell box 2>$SANDBOX/err)
  err=$(<$SANDBOX/err)
  [[ $err == *"yuppssh-proxy-shell: not shipping make: the make build failed"* ]] || fail "stderr: $err"
  [[ $out == *"this shell reaches the internet"* && $out != *"shipped:"* ]] || fail "out: $out"
}

test_proxy_shell_upload_fails_still_starts() {
  load_conf --no-stubs
  stub_proxy_shell
  stub_ship_tools
  /bin/rm -f $STUB_BIN/git $STUB_BIN/make
  stub_cmd tar 'case "$*" in *"-C /tmp/yuppssh-proxy."*) echo "$*" >> '$SANDBOX'/tar-dirs; exit 1 ;; esac; exec /bin/tar "$@"'
  local out err
  out=$(print -l 'echo "DIR=$_yp_dir"' exit | yuppssh-proxy-shell box 2>$SANDBOX/err)
  err=$(<$SANDBOX/err)
  [[ $err == *"yuppssh-proxy-shell: not shipping git, make: the upload failed"* ]] || fail "stderr: $err"
  local d=${${(M)${(f)out}:#DIR=*}#DIR=}
  [[ $d == /tmp/yuppssh-proxy.* && $out != *"shipped:"* ]] || fail "out: $out"
  [[ ! -e $d ]] || { /bin/rm -rf $d; fail "shell dir left" }
  local up=${${(M)${(s: :)"$(<$SANDBOX/tar-dirs)"}:#/tmp/yuppssh-proxy.*}[1]}
  [[ -n $up ]] || fail "no upload dir seen"
  [[ ! -e $up ]] || { /bin/rm -rf $up; fail "upload dir left: $up" }
}

test_proxy_shell_shell_fails_removes_shipped_dir() {
  load_conf --no-stubs
  stub_proxy_shell
  stub_ship_tools
  /bin/rm -f $STUB_BIN/git $STUB_BIN/make
  stub_cmd tar 'case "$*" in *"-C /tmp/yuppssh-proxy."*) echo "$*" >> '$SANDBOX'/tar-dirs ;; esac; exec /bin/tar "$@"'
  : >| $SANDBOX/shell-fails
  yuppssh-proxy-shell box </dev/null >/dev/null 2>&1
  assert_eq $? 255 status
  local -a calls=("${(@f)$(<$SANDBOX/ssh-all.log)}")
  assert_eq ${#calls} 4 "ssh calls"
  [[ $calls[1] != *-R* && $calls[3] == *-R* ]] || fail "calls: $calls"
  local up=${${(M)${(s: :)"$(<$SANDBOX/tar-dirs)"}:#/tmp/yuppssh-proxy.*}[1]}
  [[ -n $up ]] || fail "no upload dir seen"
  [[ ! -e $up ]] || { /bin/rm -rf $up; fail "shipped dir left: $up" }
}

test_proxy_shell_aux_ssh_calls_disable_forwarding() {
  load_conf --no-stubs
  stub_proxy_shell
  stub_ship_tools
  /bin/rm -f $STUB_BIN/git $STUB_BIN/make
  print exit | yuppssh-proxy-shell box -A -R 1:1:1 >/dev/null 2>&1
  local -a calls=("${(@f)$(<$SANDBOX/ssh-all.log)}")
  local c
  for c in $calls[1,2]; do
    [[ $c == *"-o ForwardAgent=no -o ClearAllForwardings=yes -A -R 1:1:1 -a -S none -o ControlPath=none box"* ]] || fail "call: $c"
  done
  [[ $calls[3] == "-A -t "* ]] || fail "shell call: $calls[3]"
}

test_proxy_shell_probe_failure_warns_and_starts() {
  load_conf --no-stubs
  stub_proxy_shell
  : >| $SANDBOX/probe-fails
  local out err
  out=$(print exit | yuppssh-proxy-shell box 2>$SANDBOX/err)
  err=$(<$SANDBOX/err)
  [[ $err == *"not shipping tools: could not probe box"* ]] || fail "stderr: $err"
  [[ $out == *"this shell reaches the internet"* ]] || fail "no shell: $out"
}

test_proxy_shell_login_noise_does_not_break_upload() {
  load_conf --no-stubs
  stub_proxy_shell
  stub_ship_tools
  /bin/rm -f $STUB_BIN/git $STUB_BIN/make
  stub_cmd tar 'case "$*" in *"-C /tmp/yuppssh-proxy."*) echo "$*" >> '$SANDBOX'/tar-dirs; echo "Welcome to the host" ;; esac; exec /bin/tar "$@"'
  local out
  out=$(print -l 'echo "DIR=$_yp_dir"' exit | yuppssh-proxy-shell box 2>&1)
  [[ $out == *"shipped: git, make"* ]] || fail "out: $out"
  local d=${${(M)${(f)out}:#DIR=*}#DIR=}
  local up=${${(M)${(s: :)"$(<$SANDBOX/tar-dirs)"}:#/tmp/yuppssh-proxy.*}[1]}
  [[ -n $up && $d == $up ]] || fail "shell dir [$d] is not the uploaded [$up]"
  [[ ! -e $up ]] || { /bin/rm -rf $up; fail "dir left: $up" }
}

test_proxy_shell_foreign_dir_record_is_ignored_and_kept() {
  load_conf --no-stubs
  stub_proxy_shell
  stub_ship_tools
  /bin/rm -f $STUB_BIN/git $STUB_BIN/make
  local foreign=$(/bin/mktemp -d /tmp/yuppssh-proxy.XXXXXX)
  stub_cmd tar 'case "$*" in *"-C /tmp/yuppssh-proxy."*) echo "$*" >> '$SANDBOX'/tar-dirs; echo "yuppssh-dir '$foreign'"; echo "yuppssh-dir 1 '$foreign'" ;; esac; exec /bin/tar "$@"'
  local out
  out=$(print -l 'echo "DIR=$_yp_dir"' exit | yuppssh-proxy-shell box 2>&1)
  local kept=0; [[ -d $foreign ]] && kept=1
  /bin/rm -rf $foreign
  assert_eq $kept 1 "foreign dir kept"
  [[ $out == *"shipped: git, make"* ]] || fail "out: $out"
}

test_proxy_shell_aux_flags_go_before_double_dash() {
  load_conf --no-stubs
  stub_proxy_shell
  print exit | yuppssh-proxy-shell box -A -- >/dev/null 2>&1
  local c=${${(f)"$(<$SANDBOX/ssh-all.log)"}[1]}
  [[ $c == *"-A -a -S none -o ControlPath=none -- box" ]] || fail "call: $c"
}

test_proxy_shell_aux_caller_S_cannot_restore_master() {
  load_conf --no-stubs
  stub_proxy_shell
  print exit | yuppssh-proxy-shell box -S /tmp/master >/dev/null 2>&1
  local c=${${(f)"$(<$SANDBOX/ssh-all.log)"}[1]}
  [[ $c == *"-S /tmp/master -a -S none -o ControlPath=none box" ]] || fail "call: $c"
}

test_proxy_shell_docker_needs_docker_proxy_on() {
  load_conf --no-stubs
  stub_proxy_shell
  stub_cmd docker 'echo "docker $*"'
  local out
  out=$(print -l 'docker pull x' 'type docker-proxy-on >/dev/null && echo HAS-ON' exit | yuppssh-proxy-shell box 2>&1)
  [[ $out == *"docker pull: docker-proxy-on (restarts docker"* ]] || fail "banner: $out"
  [[ $out == *"commands here: yuppssh-time"*", docker-proxy-on/off, yuppssh-proxy"* ]] || fail "commands: $out"
  [[ $out == *"[yuppssh-proxy] docker via nothing: the daemon pulls; run docker-proxy-on first"* ]] || fail "note: $out"
  [[ $out == *HAS-ON* ]] || fail "no docker-proxy-on"
}

test_proxy_shell_docker_login_is_session_scoped() {
  load_conf --no-stubs
  stub_proxy_shell
  stub_cmd docker 'echo "docker $* DOCKER_CONFIG=${DOCKER_CONFIG:-}"'
  local out
  out=$(print -l 'docker login r.azurecr.io' 'sudo docker pull r.azurecr.io/e/c:latest' \
    'echo "DIR=$_yp_dir"' exit | yuppssh-proxy-shell box 2>&1)
  local d=${${(M)${(f)out}:#DIR=*}#DIR=}
  [[ $d == /tmp/yuppssh-proxy.* ]] || fail "dir: [$d]"
  [[ $out == *"docker login r.azurecr.io DOCKER_CONFIG=$d/docker"* ]] || fail "login: $out"
  [[ $out == *"docker pull r.azurecr.io/e/c:latest DOCKER_CONFIG=$d/docker"* ]] || fail "sudo pull: $out"
  [[ $out == *"docker logins: this session only"* ]] || fail "banner: $out"
  [[ ! -e $d ]] || { /bin/rm -rf $d; fail "temp dir left" }
  [[ ! -e $SANDBOX/remote/.docker ]] || fail "wrote ~/.docker"
}

test_proxy_shell_gost_fails() {
  load_conf --no-stubs
  stub_proxy_shell
  stub_cmd gost 'exit 1'
  local err
  err=$(yuppssh-proxy-shell box 2>&1 >/dev/null)
  assert_eq $? 1 status
  [[ $err == *'yuppssh-proxy-shell: gost failed'* ]] || fail "error: [$err]"
  [[ ! -e $SANDBOX/ssh.log ]] || fail "ran ssh"
}

test_proxy_shell_usage_and_missing_gost() {
  load_conf --no-stubs
  yuppssh-proxy-shell 2>/dev/null; assert_eq $? 2 "no host"
  yuppssh-proxy-shell -p x box 2>/dev/null; assert_eq $? 2 "bad port"
  yuppssh-proxy-shell box 2>/dev/null; assert_eq $? 127 "no gost"
}

# docker-proxy-on/off: daemon.json and the drop-in live in the sandbox;
# systemctl's stub logs its arguments and, while $SANDBOX/restart-fails
# exists, fails one `restart` (and removes the file).
stub_docker_cache() {
  stub_proxy_shell
  stub_cmd docker 'echo "docker $*"'
  stub_cmd systemctl 'echo "$*" >> '$SANDBOX'/systemctl.log
case "$*" in restart*) [ -e '$SANDBOX'/restart-fails ] && { /bin/rm -f '$SANDBOX'/restart-fails; exit 1; } ;; esac
exit 0'
  local t
  for t in flock cp mv tee test head cut sed grep tr tail wc rmdir kill sleep readlink; do
    [[ -x /usr/bin/$t ]] && /bin/ln -sf /usr/bin/$t $STUB_BIN/$t
  done
  /bin/mkdir -p $SANDBOX/etc $SANDBOX/etc/yuppssh
  export YUPPSSH_DOCKER_JSON=$SANDBOX/etc/daemon.json YUPPSSH_DOCKER_DROPIN=$SANDBOX/etc/dropin.conf
  export YUPPSSH_OWNER_FILE=$SANDBOX/etc/yuppssh/journal YUPPSSH_LOCK=$SANDBOX/etc/lock YUPPSSH_LOCK_WAIT=1
}

# Run COMMANDS in a proxy shell on box, snapshotting daemon.json after each
# as $SANDBOX/snap.N (absent: no file).
cache_session() {
  local -a lines
  local c
  integer n=0
  for c in "$@"; do
    (( ++n ))
    lines+=("$c; echo rc$n=\$?" "cp \"\$YUPPSSH_DOCKER_JSON\" $SANDBOX/snap.$n 2>/dev/null")
  done
  print -l -- $lines exit | yuppssh-proxy-shell box 2>&1
}

test_docker_on_shows_registry_login() {
  load_conf --no-stubs
  stub_docker_cache
  local out=$(cache_session docker-proxy-on)
  [[ $out == *rc1=0* ]] || fail "status: $out"
  [[ $out == *"private registry login (this session only): printf '%s' \"\$TOKEN\" | docker login <registry>.azurecr.io -u <token-name> --password-stdin"* ]] || fail "hint: $out"
}

test_docker_on_without_cache_is_proxy_only() {
  load_conf --no-stubs
  stub_docker_cache
  print -r -- '{"debug":true}' >| $YUPPSSH_DOCKER_JSON
  local out=$(cache_session docker-proxy-on 'cat "$YUPPSSH_DOCKER_DROPIN" > '$SANDBOX'/dropin.1')
  [[ $out == *rc1=0* ]] || fail "status: $out"
  assert_eq "$(<$SANDBOX/snap.1)" '{"debug":true}' "untouched"
  [[ -s $SANDBOX/dropin.1 ]] || fail "no drop-in"
  [[ ! -e $YUPPSSH_DOCKER_JSON.yuppssh-proxy ]] || fail "backup made"
}

# daemon.json: an older session's cache entry is gone with its backup; this
# version never touches daemon.json itself.
test_docker_on_leaves_daemon_json_alone() {
  load_conf --no-stubs
  stub_docker_cache
  print -r -- '{"debug":true}' >| $YUPPSSH_DOCKER_JSON
  local out=$(cache_session docker-proxy-on 'cat "$YUPPSSH_DOCKER_DROPIN" > '$SANDBOX'/dropin.1')
  [[ $out == *rc1=0* ]] || fail "status: $out"
  assert_eq "$(<$SANDBOX/snap.1)" '{"debug":true}' "untouched"
  [[ -s $SANDBOX/dropin.1 ]] || fail "no drop-in"
  [[ ! -e $YUPPSSH_DOCKER_JSON.yuppssh-proxy ]] || fail "backup made"
  [[ $out != *"Docker Hub"* && $out != *"python3"* ]] || fail "old cache text: $out"
}

test_docker_on_recovers_stale_backup() {
  load_conf --no-stubs
  stub_docker_cache
  print -r -- '{"debug":true}' >| $YUPPSSH_DOCKER_JSON.yuppssh-proxy
  print -r -- '{"debug":true,"registry-mirrors":["http://127.0.0.1:3130"]}' >| $YUPPSSH_DOCKER_JSON
  print -r -- '[Service]' >| $YUPPSSH_DOCKER_DROPIN
  local out=$(cache_session docker-proxy-on)
  [[ $out == *rc1=0* ]] || fail "status: $out"
  assert_eq "$(<$SANDBOX/snap.1)" '{"debug":true}' "original back"
  [[ ! -e $YUPPSSH_DOCKER_JSON.yuppssh-proxy ]] || fail "backup left"
}

test_docker_on_recovers_stale_absent_backup() {
  load_conf --no-stubs
  stub_docker_cache
  print -r -- 'yuppssh-proxy: absent' >| $YUPPSSH_DOCKER_JSON.yuppssh-proxy
  print -r -- '{"registry-mirrors":["http://127.0.0.1:3130"]}' >| $YUPPSSH_DOCKER_JSON
  local out=$(cache_session docker-proxy-on)
  [[ $out == *rc1=0* ]] || fail "status: $out"
  [[ ! -e $SANDBOX/snap.1 && ! -e $YUPPSSH_DOCKER_JSON.yuppssh-proxy ]] || fail "not removed"
}

test_docker_off_recovers_stale_backup() {
  load_conf --no-stubs
  stub_docker_cache
  print -r -- '{"debug":true}' >| $YUPPSSH_DOCKER_JSON.yuppssh-proxy
  print -r -- '{"registry-mirrors":["http://127.0.0.1:3130"]}' >| $YUPPSSH_DOCKER_JSON
  local out=$(print -l 'docker-proxy-off; echo rc=$?' 'cat $YUPPSSH_DOCKER_JSON > '$SANDBOX'/json.off' exit | yuppssh-proxy-shell box 2>&1)
  [[ $out == *rc=0* ]] || fail "status: $out"
  assert_eq "$(<$SANDBOX/json.off)" '{"debug":true}' "restored"
  [[ ! -e $YUPPSSH_DOCKER_JSON.yuppssh-proxy ]] || fail "backup left"
}

test_docker_on_rolls_back_on_restart_failure() {
  load_conf --no-stubs
  stub_docker_cache
  : >| $SANDBOX/restart-fails
  local out=$(cache_session docker-proxy-on)
  [[ $out == *rc1=1* ]] || fail "status: $out"
  [[ $out == *"docker-proxy-on: docker did not restart"* ]] || fail "message: $out"
  [[ ! -e $YUPPSSH_DOCKER_DROPIN ]] || fail "drop-in left"
  assert_eq "$(grep -c '^restart docker' $SANDBOX/systemctl.log)" 2 restarts
}

test_docker_on_stale_then_failure_resets_docker() {
  load_conf --no-stubs
  stub_docker_cache
  print -r -- '{"debug":true}' >| $YUPPSSH_DOCKER_JSON.yuppssh-proxy
  print -r -- '{"debug":true,"registry-mirrors":["http://127.0.0.1:3130"]}' >| $YUPPSSH_DOCKER_JSON
  print -r -- '[Service]' >| $YUPPSSH_DOCKER_DROPIN
  : >| $SANDBOX/restart-fails
  local out=$(cache_session docker-proxy-on)
  [[ $out == *rc1=1* ]] || fail "status: $out"
  assert_eq "$(<$SANDBOX/snap.1)" '{"debug":true}' "original back"
  [[ ! -e $YUPPSSH_DOCKER_DROPIN ]] || fail "stale drop-in left"
  [[ $(<$SANDBOX/systemctl.log) == *"restart docker"* ]] || fail "docker not restarted off the stale config"
}

test_docker_exit_leaves_foreign_dropin() {
  load_conf --no-stubs
  stub_docker_cache
  print -r -- '[Service]' >| $YUPPSSH_DOCKER_DROPIN
  cache_session true >/dev/null
  [[ -e $YUPPSSH_DOCKER_DROPIN ]] || fail "removed a drop-in this shell did not write"
}

# stub_cp_fails PATTERN: cp, while $SANDBOX/cp-fails exists, fails once on a
# target matching PATTERN after writing part of it (a full disk).
test_docker_exit_leaves_other_sessions_backup() {
  load_conf --no-stubs
  stub_docker_cache
  print -r -- '{"debug":true}' >| $YUPPSSH_DOCKER_JSON.yuppssh-proxy
  print -r -- '{"registry-mirrors":["http://127.0.0.1:3130"]}' >| $YUPPSSH_DOCKER_JSON
  cache_session true >/dev/null
  assert_eq "$(<$YUPPSSH_DOCKER_JSON)" '{"registry-mirrors":["http://127.0.0.1:3130"]}' "other session's config"
  [[ -e $YUPPSSH_DOCKER_JSON.yuppssh-proxy ]] || fail "backup removed"
  [[ ! -e $SANDBOX/systemctl.log ]] || fail "restarted: $(<$SANDBOX/systemctl.log)"
}

# yuppssh-port: ssh's stub logs its arguments; `-O check` succeeds once
# $SANDBOX/up exists; a command with `ss -Hltnp` prints $SANDBOX/ss.out.
stub_port() {
  stub_cmd ssh 'echo "$*" >> '$SANDBOX'/ssh.log
case " $* " in
  *" -O check "*) [ -e '$SANDBOX'/up ] ;;
  *" -fN "*) [ ! -e '$SANDBOX'/ssh-fails ] ;;
  *"ss -Hltnp"*) cat '$SANDBOX'/ss.out ;;
esac'
  stub_cmd xdg-open 'echo "$*" > '$SANDBOX'/open.log'
  /bin/ln -sf /bin/cat $STUB_BIN/cat
}

test_port_forwards_and_prints_url() {
  load_conf --no-stubs
  stub_port
  local out
  out=$(yuppssh-port -o me@box 8080 -J jump) || fail "failed"
  assert_eq "${${(f)"$(<$SANDBOX/ssh.log)"}[-1]}" \
    "-fN -M -S $SANDBOX/yuppssh-port-8080.sock -o ExitOnForwardFailure=yes -L 127.0.0.1:8080:localhost:8080 -J jump me@box" ssh
  [[ $out == *"me@box:8080 is at http://localhost:8080"* ]] || fail "out: $out"
  assert_eq "$(<$SANDBOX/yuppssh-port-8080.info)" "me@box:8080" info
  zmodload zsh/zselect; zselect -t 20
  assert_eq "$(<$SANDBOX/open.log)" "http://localhost:8080" browser
}

test_port_low_ports_and_local_option() {
  load_conf --no-stubs
  stub_port
  yuppssh-port box 80 >/dev/null || fail "80"
  [[ $(<$SANDBOX/ssh.log) == *"-L 127.0.0.1:10080:localhost:80 box"* ]] || fail "80: $(<$SANDBOX/ssh.log)"
  yuppssh-port -L 9999 box 3000 >/dev/null || fail "-L"
  [[ $(<$SANDBOX/ssh.log) == *"-L 127.0.0.1:9999:localhost:3000 box"* ]] || fail "-L: $(<$SANDBOX/ssh.log)"
}

test_port_reuses_lists_and_closes() {
  load_conf --no-stubs
  stub_port
  : >| $SANDBOX/yuppssh-port-8080.sock
  print box:8080 >| $SANDBOX/yuppssh-port-8080.info
  : >| $SANDBOX/up
  local out=$(yuppssh-port box 8080)
  [[ $out == *"already a tunnel (box:8080)"* ]] || fail "reuse: $out"
  [[ $(<$SANDBOX/ssh.log) != *-fN* ]] || fail "second tunnel"
  assert_eq "$(yuppssh-port)" "localhost:8080  box:8080" list
  out=$(yuppssh-port -k 8080)
  [[ $out == "yuppssh-port: closed localhost:8080 (box:8080)" ]] || fail "close: $out"
  [[ $(<$SANDBOX/ssh.log) == *"-S $SANDBOX/yuppssh-port-8080.sock -O exit"* ]] || fail "no exit"
}

test_port_nothing_open() {
  load_conf --no-stubs
  stub_port
  yuppssh-port 2>/dev/null; assert_eq $? 1 list
  yuppssh-port -k 2>/dev/null; assert_eq $? 1 close
}

test_port_failed_forward() {
  load_conf --no-stubs
  stub_port
  : >| $SANDBOX/ssh-fails
  local err=$(yuppssh-port box 8080 2>&1)
  [[ $err == *"forward to box:8080 failed (localhost:8080 in use? try -L)"* ]] || fail "err: $err"
  [[ ! -e $SANDBOX/yuppssh-port-8080.info ]] || fail "info left"
}

# Without fzf on a terminal the ports are listed, one row per port.
test_port_lists_host_ports_without_a_terminal() {
  load_conf --no-stubs
  stub_port
  print -r -- 'LISTEN 0 4096 0.0.0.0:8080 0.0.0.0:* users:(("python3",pid=7,fd=3))
LISTEN 0 4096 [::]:8080 [::]:* users:(("python3",pid=7,fd=4))
LISTEN 0 128 127.0.0.1:631 0.0.0.0:*
LISTEN 0 128 10.0.0.5:9000 0.0.0.0:* users:(("node",pid=9,fd=5))' >| $SANDBOX/ss.out
  local out
  out=$(yuppssh-port box </dev/null)
  assert_eq $? 1 status
  local -a l=(${(f)out})
  assert_eq "$l[1]" "ports listening on box (yuppssh-port box PORT):"
  assert_eq "${(F)l[2,-1]}" "$(printf '%-6s %-22s %s\n' 631 127.0.0.1 - 8080 0.0.0.0 python3 9000 10.0.0.5 node)"
}

test_port_usage() {
  load_conf --no-stubs
  stub_port
  yuppssh-port box web 2>/dev/null; assert_eq $? 2 "bad port"
  yuppssh-port -L x box 80 2>/dev/null; assert_eq $? 2 "bad -L"
}

# yuppssh-time: ssh's stub answers `date +%s` with this machine's time plus
# $SANDBOX/offset and logs the -t command.
stub_time() {
  stub_cmd ssh 'case " $* " in
  *" -t "*) echo "$*" >> '$SANDBOX'/ssh-t.log ;;
  *) echo $(( $(/bin/date +%s) + $(cat '$SANDBOX'/offset) )) ;;
esac'
  /bin/ln -sf /bin/cat $STUB_BIN/cat
}

test_time_sets_clock_by_the_measured_offset() {
  load_conf --no-stubs
  stub_time
  print -- -300 >| $SANDBOX/offset
  local out=$(yuppssh-time me@box -p 2222)
  [[ $out == *"me@box is "(299|300|301)"s behind"* ]] || fail "out: $out"
  local log=$(<$SANDBOX/ssh-t.log)
  [[ $log == "-t -p 2222 me@box sudo date -s \"@\$(( \$(date +%s) - (-"(299|300|301)") ))\""* ]] || fail "ssh: $log"
  [[ $log == *"sudo hwclock -w"* ]] || fail "no hwclock: $log"
}

test_time_right_clock_left_alone() {
  load_conf --no-stubs
  stub_time
  print 0 >| $SANDBOX/offset
  [[ $(yuppssh-time box) == *"clock is right"* ]] || fail "not right"
  [[ ! -e $SANDBOX/ssh-t.log ]] || fail "set the clock"
}

# The proxy shell's banner warns about a wrong clock; yuppssh-time there
# uses the offset measured at login.
test_proxy_shell_warns_about_clock() {
  load_conf --no-stubs
  stub_proxy_shell
  /bin/rm -f $STUB_BIN/date
  stub_cmd date 'if [ "$1" = +%s ]; then echo $(( $(/bin/date +%s) - 7200 )); else echo "date $*" >&2; fi'
  local out
  out=$(print -l 'yuppssh-time' 'echo OFF=$_yp_offset' exit | yuppssh-proxy-shell box 2>&1)
  [[ $out == *"clock: "(7199|7200|7201)"s behind "*"; HTTPS will fail. Run yuppssh-time"* ]] || fail "banner: $out"
  [[ $out == *"commands here: yuppssh-time (set the clock from "*"), yuppssh-proxy (this again)"* ]] || fail "commands: $out"
  [[ $out == *"date -s @"* ]] || fail "no date -s: $out"
  [[ $out == *"OFF=0"* ]] || fail "offset not reset: $out"
}

test_proxy_shell_right_clock_no_warning() {
  load_conf --no-stubs
  stub_proxy_shell
  local out=$(print exit | yuppssh-proxy-shell box 2>&1)
  [[ $out == *"  clock: matches "* ]] || fail "no clock line: $out"
  [[ $out != *"HTTPS will fail"* ]] || fail "warned: $out"
}

# A local shell that loaded an older yuppssh-proxy-shell doesn't fill in the
# login time: no clock check, and no bash errors.
test_proxy_shell_without_login_time() {
  load_conf --no-stubs
  stub_proxy_shell
  functions[yuppssh-proxy-shell]=${functions[yuppssh-proxy-shell]//'@NOW@'/@XX@}
  local out=$(print 'yuppssh-time; echo rc=$?' exit | yuppssh-proxy-shell box 2>&1)
  [[ $out == *"clock: not checked"* ]] || fail "banner: $out"
  [[ $out != *"integer expected"* && $out != *"syntax error"* ]] || fail "bash errors: $out"
  [[ $out == *"yuppssh-time: "*"time is unknown here"*"rc=1"* ]] || fail "yuppssh-time: $out"
}

# yuppssh-pcap: ssh's stub answers the sudo probe with $SANDBOX/probe and
# runs the capture command with sh; tcpdump's stub prints its arguments.
stub_pcap() {
  stub_cmd ssh 'n=$#; i=0; last=; args=
for a; do i=$((i+1)); if [ $i -lt $n ]; then args="$args $a"; else last=$a; fi; done
case $last in
  *"echo password"*) cat '$SANDBOX'/probe 2>/dev/null ;;
  *) echo "${args# }" > '$SANDBOX'/ssh.log; cat > '$SANDBOX'/stdin; SSH_CONNECTION="1.2.3.4 5555 10.0.0.2 22" /bin/sh -c "$last" ;;
esac'
  stub_cmd tcpdump 'echo "tcpdump $*"'
  stub_cmd id 'echo 0'
  /bin/ln -sf /bin/cat $STUB_BIN/cat
  /bin/ln -sf /bin/sh $STUB_BIN/sh
  /bin/ln -sf /bin/sleep $STUB_BIN/sleep
}

test_pcap_writes_file_without_own_session() {
  load_conf --no-stubs
  stub_pcap
  yuppssh-pcap -I eth0 -i ~/k -w $SANDBOX/c.pcap me@box port 80 or port 443 -- -J jump 2>/dev/null || fail "failed"
  assert_eq "$(<$SANDBOX/c.pcap)" \
    "tcpdump -U -n -s 0 -i eth0 -w - (port 80 or port 443) and not (host 1.2.3.4 and tcp port 5555)"
  assert_eq "$(<$SANDBOX/ssh.log)" "-i $HOME/k -J jump me@box" ssh
}

test_pcap_interface_long_option() {
  load_conf --no-stubs
  stub_pcap
  yuppssh-pcap --interface=wlan0 -w $SANDBOX/a.pcap box 2>/dev/null
  [[ $(<$SANDBOX/a.pcap) == "tcpdump -U -n -s 0 -i wlan0 "* ]] || fail "=: $(<$SANDBOX/a.pcap)"
  yuppssh-pcap --interface eth1 -w $SANDBOX/b.pcap box 2>/dev/null
  [[ $(<$SANDBOX/b.pcap) == "tcpdump -U -n -s 0 -i eth1 "* ]] || fail "space: $(<$SANDBOX/b.pcap)"
}

test_pcap_no_filter_and_default_file() {
  load_conf --no-stubs
  stub_pcap
  unset DISPLAY WAYLAND_DISPLAY
  cd $SANDBOX
  local err=$(yuppssh-pcap box 2>&1)
  local -a f=($SANDBOX/box-<->-<->.pcap(N))
  (( $#f == 1 )) || { fail "no file: $err"; return }
  assert_eq "$(<$f[1])" "tcpdump -U -n -s 0 -i any -w - not (host 1.2.3.4 and tcp port 5555)"
  [[ $err == *"capturing on box (any) into box-"*".pcap; Ctrl-C stops"* ]] || fail "err: $err"
}

test_pcap_streams_to_wireshark() {
  load_conf --no-stubs
  stub_pcap
  stub_cmd wireshark 'echo "$*" > '$SANDBOX'/ws.args; cat > '$SANDBOX'/ws.in'
  DISPLAY=:0
  yuppssh-pcap box 2>/dev/null
  assert_eq "$(<$SANDBOX/ws.args)" "-k -i -" args
  [[ $(<$SANDBOX/ws.in) == "tcpdump -U -n -s 0 -i any -w - "* ]] || fail "stream: $(<$SANDBOX/ws.in)"
}

test_pcap_without_tcpdump() {
  load_conf --no-stubs
  stub_pcap
  /bin/rm $STUB_BIN/tcpdump
  rehash
  local err=$(yuppssh-pcap -w - box 2>&1 >/dev/null)
  [[ $err == *"yuppssh-pcap: no tcpdump on box"* ]] || fail "err: $err"
}

test_pcap_usage() {
  load_conf --no-stubs
  yuppssh-pcap 2>/dev/null; assert_eq $? 2
}

# yuppssh-mount: findmnt's stub prints $SANDBOX/mounts; sshfs and fusermount3
# log their arguments; stat fails for dirs listed in $SANDBOX/stale.
stub_mount() {
  stub_cmd findmnt 'cat '$SANDBOX'/mounts 2>/dev/null'
  stub_cmd sshfs 'echo "sshfs $*" >> '$SANDBOX'/mount.log'
  stub_cmd fusermount3 'echo "fusermount3 $*" >> '$SANDBOX'/mount.log'
  stub_cmd timeout 'shift; exec "$@"'
  stub_cmd stat 'for a; do :; done; ! grep -qxF -- "$a" '$SANDBOX'/stale 2>/dev/null'
  local t
  for t in cat grep mkdir rmdir; do /bin/ln -sf $(path=(/usr/bin /bin); whence -p $t) $STUB_BIN/$t; done
  export YUPPSSH_MNT=$SANDBOX/mnt
  rehash
}

typeset -g SSHFS_OPTS='-o ControlMaster=no,ControlPath=none -o reconnect,ServerAliveInterval=15,ServerAliveCountMax=3 -o idmap=user,auto_cache,Compression=no'

test_mount_home_and_path() {
  load_conf --no-stubs
  stub_mount
  local out=$(yuppssh-mount me@box -p 2222)
  [[ $out == *"me@box:~ at $SANDBOX/mnt/box; \`yuppssh-mount -k box\`"* ]] || fail "out: $out"
  yuppssh-mount box /var/log/ >/dev/null
  assert_eq "$(<$SANDBOX/mount.log)" "sshfs me@box: $SANDBOX/mnt/box $SSHFS_OPTS -p 2222
sshfs box:/var/log/ $SANDBOX/mnt/box-log $SSHFS_OPTS"
  [[ -d $SANDBOX/mnt/box-log ]] || fail "no dir"
}

test_mount_already_mounted_and_stale() {
  load_conf --no-stubs
  stub_mount
  /bin/mkdir -p $SANDBOX/mnt/box
  print -r -- "box: $SANDBOX/mnt/box" >| $SANDBOX/mounts
  [[ $(yuppssh-mount box) == *"already mounted at $SANDBOX/mnt/box" ]] || fail "not reused"
  [[ ! -e $SANDBOX/mount.log ]] || fail "mounted again"
  print -r -- $SANDBOX/mnt/box >| $SANDBOX/stale
  [[ $(yuppssh-mount box) == *"stale mount at $SANDBOX/mnt/box; remounting"* ]] || fail "not stale"
  assert_eq "$(<$SANDBOX/mount.log)" "fusermount3 -u -- $SANDBOX/mnt/box
sshfs box: $SANDBOX/mnt/box $SSHFS_OPTS"
}

test_mount_lists_and_unmounts() {
  load_conf --no-stubs
  stub_mount
  /bin/mkdir -p $SANDBOX/mnt/box $SANDBOX/mnt/pi-log
  print -r -- "box: $SANDBOX/mnt/box
pi:/var/log $SANDBOX/mnt/pi-log
other:/x /media/other" >| $SANDBOX/mounts
  print -r -- $SANDBOX/mnt/pi-log >| $SANDBOX/stale
  assert_eq "$(yuppssh-mount)" "$SANDBOX/mnt/box  box:
$SANDBOX/mnt/pi-log  pi:/var/log  (stale: yuppssh-mount -k pi-log)" list
  yuppssh-mount -k pi >/dev/null || fail "-k pi"
  assert_eq "$(<$SANDBOX/mount.log)" "fusermount3 -u -- $SANDBOX/mnt/pi-log" "-k pi"
  [[ ! -d $SANDBOX/mnt/pi-log ]] || fail "dir left"
  yuppssh-mount -k >/dev/null
  [[ $(<$SANDBOX/mount.log) == *$'\n'"fusermount3 -u -- $SANDBOX/mnt/box"$'\n'* ]] || fail "-k all: $(<$SANDBOX/mount.log)"
  [[ $(<$SANDBOX/mount.log) != */media/other* ]] || fail "unmounted a mount it doesn't own"
}

test_mount_nothing_and_no_sshfs() {
  load_conf --no-stubs
  stub_mount
  yuppssh-mount 2>/dev/null; assert_eq $? 1 "nothing"
  /bin/rm $STUB_BIN/sshfs
  rehash
  yuppssh-mount box 2>/dev/null; assert_eq $? 127 "no sshfs"
}

# -i KEY before HOST reaches ssh (or the tool's ssh) in every helper.
test_key_option_reaches_ssh() {
  load_conf
  local key=$SANDBOX/my\ key
  DISPLAY=:0 WAYLAND_DISPLAY=wayland-0
  assert_eq "$(joined "$(yuppssh-gui --waypipe -i $key box gedit)")" "waypipe|ssh|-i|$key|box|gedit" waypipe
  assert_eq "$(joined "$(yuppssh-gui --proxy -i$key box xclock)")" "ssh|-X|-i|$key|box|xclock" proxy
  [[ $(yuppssh-gui -i $key --xpra box gimp) == *$'\n'"--ssh=ssh -i ${(q)key}"$'\n'* ]] || fail "xpra"
  [[ $(yuppssh-code -i $key box) == *$'\n'"--ssh=ssh -i ${(q)key}"$'\n'* ]] || fail "code"
}

test_key_option_vpn_and_tunnels() {
  load_conf
  stub_sshuttle
  yuppssh-vpn -i /k box >/dev/null || fail vpn
  assert_eq "$(joined "$(<$SANDBOX/sshuttle.log)")" \
    "sshuttle|--daemon|--pidfile=$SANDBOX/yuppssh-vpn-box.pid|--ssh-cmd|ssh -i /k|-r|box|0/0" vpn
  yuppssh-vpn -k box >/dev/null
  stub_ssh_browser
  yuppssh-browser -n -i /k box -J j >/dev/null
  [[ $(<$SANDBOX/ssh.log) == *"-D 127.0.0.1:1080 -i /k -J j box"* ]] || fail "browser: $(<$SANDBOX/ssh.log)"
}

test_key_option_share_port_time_mount() {
  load_conf --no-stubs
  stub_share
  yuppssh-share -i /k box >/dev/null || fail share
  [[ $(<$SANDBOX/ssh.log) == *"-R 127.0.0.1:3128:127.0.0.1:3128 -i /k box" ]] || fail "share: $(<$SANDBOX/ssh.log)"
  kill $(<$SANDBOX/yuppssh-share-3128.pid)
  /bin/rm -f $SANDBOX/ssh.log
  stub_port
  yuppssh-port -i /k box 8080 >/dev/null || fail port
  [[ $(<$SANDBOX/ssh.log) == *"-L 127.0.0.1:8080:localhost:8080 -i /k box" ]] || fail "port: $(<$SANDBOX/ssh.log)"
  stub_time
  print 0 >| $SANDBOX/offset
  stub_cmd ssh 'echo "$*" >> '$SANDBOX'/time.log; echo $(/bin/date +%s)'
  yuppssh-time -i /k box >/dev/null
  assert_eq "$(<$SANDBOX/time.log)" "-i /k box date +%s" time
  stub_mount
  yuppssh-mount -i /k box >/dev/null
  [[ $(<$SANDBOX/mount.log) == *" -o IdentityFile=/k" ]] || fail "mount: $(<$SANDBOX/mount.log)"
}

test_proxy_shell_key_option() {
  load_conf --no-stubs
  stub_proxy_shell
  : >| $SANDBOX/ssh-skip
  yuppssh-proxy-shell -i /k box >/dev/null
  [[ $(<$SANDBOX/ssh.log) == *"-R 127.0.0.1:3129:127.0.0.1:3129 -i /k box" ]] || fail "ssh: $(<$SANDBOX/ssh.log)"
}

# An ssh option before HOST says where it goes.
test_usage_says_where_ssh_options_go() {
  load_conf --no-stubs
  local err=$(yuppssh-proxy-shell -J jump box 2>&1)
  [[ $err == *'usage: yuppssh-proxy-shell [-i KEY]'*'other ssh options after it'* ]] || fail "err: $err"
}

# yuppssh-ros: fake bridges in the sandbox cache; ssh's stub logs each call
# (stdin size for the upload) and plays the master, uname and mktemp parts.
stub_ros() {
  local a
  for a in x86_64 aarch64; do
    /bin/mkdir -p $XDG_CACHE_HOME/yuppssh-ros/1.10.2/$a
    print -r -- "bridge-$a" >| $XDG_CACHE_HOME/yuppssh-ros/1.10.2/$a/zenoh-bridge-ros2dds
    /bin/chmod +x $XDG_CACHE_HOME/yuppssh-ros/1.10.2/$a/zenoh-bridge-ros2dds
  done
  # The local bridge: logs its arguments, then stays up like the real one.
  print -r -- '#!/bin/sh
echo "$*" > '$SANDBOX'/local-bridge.args
exec /bin/sleep 30' >| $XDG_CACHE_HOME/yuppssh-ros/1.10.2/x86_64/zenoh-bridge-ros2dds
  stub_cmd ssh 'echo "$*" >> '$SANDBOX'/ssh.log
case " $* " in
  *" -O check "*) [ -e '$SANDBOX'/up ] ;;
  *" -O exit "*) /bin/rm -f '$SANDBOX'/up ;;
  *" -fNM "*) [ -e '$SANDBOX'/ssh-fails ] && exit 255; : > '$SANDBOX'/up ;;
  *" uname -m "*) echo aarch64 ;;
  *"mktemp -d /tmp/yuppssh-ros."*) cat > '$SANDBOX'/uploaded; echo /tmp/yuppssh-ros.abc123 ;;
  *) printf "%s" "$*" > '$SANDBOX'/run.cmd ;;
esac'
  stub_cmd uname 'echo x86_64'
  stub_cmd curl 'exit 1'
  /bin/ln -sf /bin/cat $STUB_BIN/cat
  /bin/ln -sf /usr/bin/tail $STUB_BIN/tail
  rehash
}

test_ros_starts_both_bridges() {
  load_conf --no-stubs
  stub_ros
  local out
  out=$(yuppssh-ros -i /k -d 0 -D 42 root@jet -J j) || fail "failed: $out"
  local -a log=(${(f)"$(<$SANDBOX/ssh.log)"})
  assert_eq "$log[2]" "-fNM -S $SANDBOX/yuppssh-ros-17447.sock -o ExitOnForwardFailure=yes -L 127.0.0.1:17447:127.0.0.1:17447 -i /k -J j root@jet" master
  assert_eq "$(<$SANDBOX/uploaded)" "bridge-aarch64" "uploaded the host's build"
  local run=$(<$SANDBOX/run.cmd)
  [[ $run == "-S $SANDBOX/yuppssh-ros-17447.sock root@jet sh -c "* ]] || fail "run: $run"
  [[ $run == *"/tmp/yuppssh-ros.abc123"* ]] || fail "dir: $run"
  [[ $run == *"-d 0 --ros-localhost-only"*"--no-multicast-scouting -l tcp/127.0.0.1:17447"* ]] || fail "remote args: $run"
  [[ $run == *'rm -rf'* ]] || fail "no cleanup: $run"
  zmodload zsh/zselect; zselect -t 30
  assert_eq "$(<$SANDBOX/local-bridge.args)" \
    "-c $SANDBOX/yuppssh-ros-17447.json5 -d 42 --ros-localhost-only --no-multicast-scouting -l tcp/127.0.0.1:17448 -e tcp/127.0.0.1:17447 -r 127.0.0.1:17449" local
  assert_eq "$(<$SANDBOX/yuppssh-ros-17447.json5)" "{}" config
  [[ $out == *"root@jet's ROS 2 (domain 0) is linked to domain 42 here"* ]] || fail "out: $out"
  [[ $out == *"export ROS_DOMAIN_ID=42 ROS_LOCALHOST_ONLY=1"* ]] || fail "env: $out"
  [[ $out == *"docker run --net=host --ipc=host -e ROS_DOMAIN_ID=42"* ]] || fail "docker: $out"
  [[ $out == *"ros2 in docker: alias ros2='docker run --rm -it --net=host --ipc=host -e ROS_DOMAIN_ID=42 -e ROS_LOCALHOST_ONLY=1"*" ros:humble-ros-base ros2'"* ]] || fail "alias: $out"
  kill $(<$SANDBOX/yuppssh-ros-17447.pid)
}

test_ros_status_and_close() {
  load_conf --no-stubs
  stub_ros
  yuppssh-ros box >/dev/null || fail start
  local out=$(yuppssh-ros)
  local -a l=(${(f)out})
  assert_eq "$l[1,2]" "yuppssh-ros: box domain 0 <-> domain ${ROS_DOMAIN_ID:-0} here, port 17447   bridge here: pid $(<$SANDBOX/yuppssh-ros-17447.pid)" status
  [[ $l[3] == "  ros2 in docker: alias ros2='docker run --rm -it"*"ROS_DOMAIN_ID=${ROS_DOMAIN_ID:-0} "* ]] || fail "status alias: $l[3]"
  [[ $(yuppssh-ros box) == "yuppssh-ros: a link is already up on port 17447;"* ]] || fail "reuse"
  local pid=$(<$SANDBOX/yuppssh-ros-17447.pid)
  out=$(yuppssh-ros -k)
  [[ $out == "yuppssh-ros: closed the link to box on port 17447; its bridge and files on box are gone" ]] || fail "close: $out"
  zmodload zsh/zselect; zselect -t 20
  kill -0 $pid 2>/dev/null && { kill $pid; fail "local bridge still running" }
  [[ ! -e $SANDBOX/up && ! -e $SANDBOX/yuppssh-ros-17447.info ]] || fail "left state"
  yuppssh-ros -k 2>/dev/null; assert_eq $? 1 "second close"
  yuppssh-ros 2>/dev/null; assert_eq $? 1 "status without link"
}

# Links on other ports are separate: one closes, the other stays.
test_ros_links_per_port() {
  load_conf --no-stubs
  stub_ros
  # The ssh stub's master marker per control socket.
  stub_cmd ssh 'echo "$*" >> '$SANDBOX'/ssh.log
sock=; prev=; for a; do [ "$prev" = -S ] && sock=$a; prev=$a; done
m='$SANDBOX'/up.${sock##*/}
case " $* " in
  *" -O check "*) [ -e "$m" ] ;;
  *" -O exit "*) /bin/rm -f "$m" ;;
  *" -fNM "*) : > "$m" ;;
  *" uname -m "*) echo aarch64 ;;
  *"mktemp -d /tmp/yuppssh-ros."*) cat > /dev/null; echo /tmp/yuppssh-ros.abc123 ;;
esac'
  yuppssh-ros a >/dev/null || fail "first"
  yuppssh-ros -p 27447 b >/dev/null || fail "second"
  local out=$(yuppssh-ros)
  [[ $out == *"a domain 0 <-> domain "*", port 17447"* && $out == *"b domain 0 <-> domain "*", port 27447"* ]] || fail "status: $out"
  local pid2=$(<$SANDBOX/yuppssh-ros-27447.pid)
  [[ $(yuppssh-ros -k -p 27447) == *"closed the link to b on port 27447"* ]] || fail "close second"
  out=$(yuppssh-ros)
  [[ $out == *"port 17447"* && $out != *"port 27447"* ]] || fail "first gone too: $out"
  zmodload zsh/zselect; zselect -t 20
  kill -0 $pid2 2>/dev/null && { kill $pid2; fail "second bridge still running" }
  [[ $(yuppssh-ros -k) == *"closed the link to a on port 17447"* ]] || fail "close all"
}

test_ros_allow_and_deny_config() {
  load_conf --no-stubs
  stub_ros
  yuppssh-ros --deny 'image|"x"\d' box >/dev/null || fail start
  local cfg=$(<$SANDBOX/yuppssh-ros-17447.json5)
  local re='".*(?:image|\"x\"\\d).*"'
  assert_eq "$cfg" "{ plugins: { ros2dds: { deny: { publishers: [$re], subscribers: [$re], service_servers: [$re], service_clients: [$re], action_servers: [$re], action_clients: [$re] } } } }" cfg
  [[ $(<$SANDBOX/run.cmd) == *'deny: { publishers'* ]] || fail "host config"
  yuppssh-ros -k >/dev/null
  yuppssh-ros --allow=/odom box >/dev/null || fail allow
  [[ $(<$SANDBOX/yuppssh-ros-17447.json5) == '{ plugins: { ros2dds: { allow: { publishers: [".*(?:/odom).*"],'* ]] || fail "allow: $(<$SANDBOX/yuppssh-ros-17447.json5)"
  yuppssh-ros -k >/dev/null
  yuppssh-ros --allow a --deny b box 2>/dev/null; assert_eq $? 2 "both"
}

test_ros_alias_with_and_without_big_buffers() {
  load_conf --no-stubs
  _zc_yuppssh_ros_alias 7
  local def=$(</proc/sys/net/core/rmem_default)
  if (( def < 4194304 )); then
    assert_eq "$REPLY" "alias ros2='docker run --rm -it --net=host --ipc=host -e ROS_DOMAIN_ID=7 -e ROS_LOCALHOST_ONLY=1 -v $REPO_DIR/share/yuppssh-ros/fastdds-big-buffers.xml:/yuppssh-fastdds.xml:ro -e FASTRTPS_DEFAULT_PROFILES_FILE=/yuppssh-fastdds.xml ros:humble-ros-base ros2'"
  else
    assert_eq "$REPLY" "alias ros2='docker run --rm -it --net=host --ipc=host -e ROS_DOMAIN_ID=7 -e ROS_LOCALHOST_ONLY=1 -e FASTDDS_BUILTIN_TRANSPORTS=LARGE_DATA ros:humble-ros-base ros2'"
  fi
  YUPPSSH_ROS_IMAGE=my/ros:jazzy _zc_yuppssh_ros_alias 7
  [[ $REPLY == *" my/ros:jazzy ros2'" ]] || fail "image: $REPLY"
}

test_ros_failures() {
  load_conf --no-stubs
  stub_ros
  yuppssh-ros -d 300 box 2>/dev/null; assert_eq $? 2 "bad domain"
  : >| $SANDBOX/ssh-fails
  local err=$(yuppssh-ros box 2>&1)
  [[ $err == *"ssh to box failed"* ]] || fail "ssh: $err"
  /bin/rm $SANDBOX/ssh-fails
  stub_cmd uname 'echo riscv64'
  err=$(yuppssh-ros box 2>&1)
  [[ $err == *"no bridge build for riscv64"* ]] || fail "arch: $err"
}

# zc-udp-payload: a pcap made here; PCAP_LINK picks the link type.
# Datagrams: "a" to 5004 three times (bridge and two ports; the bridge's copy
# with no UDP checksum yet), "skip" to 9999, a 3000-byte one to 5004 in two
# fragments (second first), then "z".
make_pcap() {
  PCAP_LINK=${1:-276} /usr/bin/python3 - <<'PY'
import os, struct, sys
link = int(os.environ["PCAP_LINK"])
out = [struct.pack("<IHHiIII", 0xa1b2c3d4, 2, 4, 0, 0, 65535, link)]
def frame(ip):
    if link == 276:
        return struct.pack("!HHIHBB8s", 0x0800, 0, 2, 1, 4, 6, b"\0" * 8) + ip
    if link == 1:  # Ethernet with a VLAN tag
        return b"\0" * 12 + struct.pack("!HHH", 0x8100, 5, 0x0800) + ip
    return ip
def ipv4(ident, payload, frag=0, more=False):
    flags = (0x2000 if more else 0) | (frag // 8)
    return struct.pack("!BBHHHBBH4s4s", 0x45, 0, 20 + len(payload), ident, flags, 64, 17, 0,
                       bytes([192, 168, 55, 1]), bytes([239, 1, 2, 3])) + payload
def udp(port, data, csum=0x1234):
    return struct.pack("!HHHH", 40000, port, 8 + len(data), csum) + data
def rec(f):
    out.append(struct.pack("<IIII", 0, 0, len(f), len(f)) + f)
a = udp(5004, b"a")
rec(frame(ipv4(1, udp(5004, b"a", csum=0))))
rec(frame(ipv4(1, a)))
rec(frame(ipv4(1, a)))
rec(frame(ipv4(2, udp(9999, b"skip"))))
big = udp(5004, b"B" * 3000)
rec(frame(ipv4(3, big[1480:], frag=1480)))
rec(frame(ipv4(3, big[:1480], more=True)))
rec(frame(ipv4(4, udp(5004, b"z"))))
sys.stdout.buffer.write(b"".join(out))
PY
}

test_udp_payload_dedups_reassembles_and_filters() {
  local l
  for l in 276 1 101; do
    assert_eq "$(make_pcap $l | /usr/bin/python3 $REPO_DIR/bin/zc-udp-payload 5004)" "a${(l:3000::B:)}z" "link $l"
  done
}

test_udp_payload_rejects_non_pcap() {
  local err=$(print -r -- "this is not a capture file at all" | /usr/bin/python3 $REPO_DIR/bin/zc-udp-payload 5004 2>&1)
  [[ $err == *"not a pcap stream"* ]] || fail "err: $err"
}

# yuppssh-video: yuppssh-pcap is replaced by a function that logs its
# arguments and prints the test pcap; the player reads it.
stub_video() {
  function yuppssh-pcap() { print -r -- "$*" >| $SANDBOX/pcap.args; make_pcap }
  /bin/ln -sf /usr/bin/python3 $STUB_BIN/python3
  stub_cmd grep 'exec /usr/bin/grep "$@"'
  stub_cmd ffplay 'echo "$*" > '$SANDBOX'/player.args; /bin/cat > '$SANDBOX'/played'
  rehash
}

test_video_plays_the_stream() {
  load_conf --no-stubs
  stub_video
  yuppssh-video -i /k -p 5004 me@box -J j 2>$SANDBOX/err || fail "failed: $(<$SANDBOX/err)"
  assert_eq "$(<$SANDBOX/pcap.args)" \
    "-q -w - -I any -i /k me@box udp and (dst port 5004 or (ip[6:2] & 0x1fff != 0)) -- -J j" pcap
  assert_eq "$(<$SANDBOX/played)" "a${(l:3000::B:)}z" stream
  [[ $(<$SANDBOX/player.args) == *"-window_title me@box:5004 -i -" ]] || fail "player: $(<$SANDBOX/player.args)"
  [[ $(<$SANDBOX/err) == "yuppssh-video: UDP to port 5004 on me@box; Ctrl-C stops"* ]] || fail "msg: $(<$SANDBOX/err)"
}

test_video_records_and_default_port() {
  load_conf --no-stubs
  stub_video
  YUPPSSH_VIDEO_PORT=5004 yuppssh-video -I eth0 --record $SANDBOX/out.ts box 2>/dev/null || fail failed
  assert_eq "$(<$SANDBOX/out.ts)" "a${(l:3000::B:)}z" recorded
  [[ $(<$SANDBOX/pcap.args) == "-q -w - -I eth0 box udp and (dst port 5004 "* ]] || fail "pcap: $(<$SANDBOX/pcap.args)"
  [[ ! -e $SANDBOX/played ]] || fail "played while recording"
}

test_video_player_override_and_missing() {
  load_conf --no-stubs
  stub_video
  stub_cmd myplayer '/bin/cat > '$SANDBOX'/mine'
  YUPPSSH_VIDEO_PLAYER='myplayer --x' yuppssh-video -p 5004 box 2>/dev/null
  assert_eq "$(<$SANDBOX/mine)" "a${(l:3000::B:)}z" override
  /bin/rm $STUB_BIN/ffplay
  rehash
  yuppssh-video box 2>/dev/null; assert_eq $? 127 "no player"
  yuppssh-video -p x box 2>/dev/null; assert_eq $? 2 "bad port"
  yuppssh-video 2>/dev/null; assert_eq $? 2 "no host"
}

# _zc_yuppssh_tool: recipe stubs in $SANDBOX/deploy/portable/static; BODY runs
# with $1 = ARCH and $2 = OUT.
stub_recipe() {
  local name=$1
  /bin/mkdir -p $SANDBOX/deploy/portable/static
  print -r -- "#!/bin/sh
$2" >| $SANDBOX/deploy/portable/static/$name.sh
  /bin/chmod +x $SANDBOX/deploy/portable/static/$name.sh
  [[ -e $SANDBOX/deploy/portable/static/make.sh ]] || : >| $SANDBOX/deploy/portable/static/make.sh
  export ZSSH_DEPLOY=$SANDBOX/deploy YUPPSSH_TOOLS_CACHE=$SANDBOX/cache
}

test_tool_uses_cache() {
  load_conf --no-stubs
  stub_recipe make 'echo "$*" >> '$SANDBOX'/recipe.log'
  /bin/mkdir -p $SANDBOX/cache/aarch64
  : >| $SANDBOX/cache/aarch64/make
  _zc_yuppssh_tool make aarch64
  assert_eq $? 0 status
  assert_eq "$REPLY" $SANDBOX/cache/aarch64/make reply
  [[ ! -e $SANDBOX/recipe.log ]] || fail "recipe ran: $(<$SANDBOX/recipe.log)"
}

test_tool_builds_when_missing() {
  load_conf --no-stubs
  stub_recipe make 'echo fake > "$2"; echo "$*" >> '$SANDBOX'/recipe.log'
  local err
  _zc_yuppssh_tool make aarch64 2>$SANDBOX/err
  assert_eq $? 0 status
  assert_eq "$REPLY" $SANDBOX/cache/aarch64/make reply
  assert_eq "$(<$REPLY)" fake artifact
  [[ $(<$SANDBOX/recipe.log) == "aarch64 "* ]] || fail "log: $(<$SANDBOX/recipe.log)"
  [[ $(<$SANDBOX/err) == *"building make for aarch64"* ]] || fail "err: $(<$SANDBOX/err)"
  assert_eq "$(print $SANDBOX/cache/aarch64/*)" $SANDBOX/cache/aarch64/make "only the artifact"
}

test_tool_git_is_tarball() {
  load_conf --no-stubs
  stub_recipe git 'echo fake > "$2"'
  _zc_yuppssh_tool git x86_64 2>/dev/null
  assert_eq $? 0 status
  [[ $REPLY == */x86_64/git.tar.gz ]] || fail "reply: $REPLY"
  [[ -e $REPLY ]] || fail "no artifact"
}

test_tool_build_fails_leaves_nothing() {
  load_conf --no-stubs
  stub_recipe make 'echo partial > "$2"; exit 1'
  _zc_yuppssh_tool make aarch64 2>/dev/null
  assert_eq $? 1 status
  assert_eq "$REPLY" 'the make build failed' reason
  [[ -z $(print $SANDBOX/cache/aarch64/*(DN)) ]] || fail "left: $(print $SANDBOX/cache/aarch64/*(DN))"
}

test_tool_unsupported_arch() {
  load_conf --no-stubs
  stub_recipe make 'echo "no static build for mips" >&2; exit 1'
  _zc_yuppssh_tool make mips 2>/dev/null
  assert_eq $? 1 status
  assert_eq "$REPLY" 'no static build for mips' reason
  [[ -z $(print $SANDBOX/cache/mips/*(DN)) ]] || fail "left files"
}

# A recipe killed by a signal after writing OUT leaves no staging file. A real
# SIGINT to the function's shell would also abort this test runner, so the
# recipe kills itself instead; the always block covers both paths.
test_tool_killed_recipe_leaves_nothing() {
  load_conf --no-stubs
  stub_recipe make 'echo partial > "$2"; kill -TERM $$'
  _zc_yuppssh_tool make aarch64 2>/dev/null
  assert_eq $? 1 status
  assert_eq "$REPLY" 'the make build failed' reason
  [[ -z $(print $SANDBOX/cache/aarch64/*(DN)) ]] || fail "left: $(print $SANDBOX/cache/aarch64/*(DN))"
}

test_tool_no_deploy() {
  load_conf --no-stubs
  unset ZSSH_DEPLOY
  export XDG_DATA_HOME=$SANDBOX/none YUPPSSH_TOOLS_CACHE=$SANDBOX/cache
  _zc_yuppssh_tool make aarch64 2>/dev/null
  assert_eq $? 1 status
  assert_eq "$REPLY" 'no chezmoi-deploy checkout (set ZSSH_DEPLOY)' reason
}

test_deploy_from_chezmoi_source() {
  load_conf --no-stubs
  unset ZSSH_DEPLOY
  export XDG_DATA_HOME=$SANDBOX/none
  /bin/mkdir -p $SANDBOX/repos/chezmoi-deploy/portable/static
  : >| $SANDBOX/repos/chezmoi-deploy/portable/static/make.sh
  stub_cmd chezmoi 'echo '$SANDBOX'/repos/chezmoi/home'
  stub_cmd git 'echo '$SANDBOX'/repos/chezmoi'
  rehash
  _zc_yuppssh_deploy
  assert_eq $? 0 status
  assert_eq "$REPLY" $SANDBOX/repos/chezmoi-deploy reply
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

# Private registry cache. The laptop side runs the real openssl and jq; zot,
# socat, sudo and the docker credential helpers are stubs.
stub_registry_tools() {
  local t
  for t in openssl jq wc; do
    /bin/ln -sf /usr/bin/$t $STUB_BIN/$t
  done
  stub_cmd zot 'echo "$*" >> '$SANDBOX'/zot.log; /bin/sleep 30'
  export XDG_DATA_HOME=$SANDBOX/data DOCKER_CONFIG=$SANDBOX/docker
  export XDG_RUNTIME_DIR=$SANDBOX
  /bin/mkdir -p $DOCKER_CONFIG
  unset YUPPSSH_REGISTRY_PORT
  rehash
}
kill_registry() {
  local p
  { p=$(<$SANDBOX/yuppssh-registry.pid) } 2>/dev/null && kill $p 2>/dev/null
  true
}

test_registry_config_is_tls_cache_in_list_order() {
  load_conf --no-stubs
  local out=$(_zc_yuppssh_registry_config /d 5443 a.example.io b.example.io)
  out=${out//[[:space:]]/}
  [[ $out == *'"address":"127.0.0.1"'*'"port":"5443"'* ]] || fail "listen: $out"
  [[ $out == *'"compat":["docker2s2"]'* ]] || fail "compat: $out"
  [[ $out == *'"tls":{"cert":"/d/server.crt","key":"/d/server.key"}'* ]] || fail "tls: $out"
  [[ $out == *'"rootDirectory":"/d/zot"'* ]] || fail "storage: $out"
  [[ $out == *'"credentialsFile":"/d/credentials.json"'* ]] || fail "credentialsFile: $out"
  [[ $out == *'"registries":[{"urls":["https://a.example.io"],"onDemand":true,"tlsVerify":true},{"urls":["https://b.example.io"],"onDemand":true,"tlsVerify":true}]'* ]] || fail "registries: $out"
  [[ $out == *'"sync":{"enable":true'* ]] || fail "sync: $out"
  print -r -- $out | /usr/bin/jq -e . >/dev/null 2>&1 || fail "not JSON: $out"
}

test_registry_ca_made_once_and_cert_follows_hosts() {
  load_conf --no-stubs
  stub_registry_tools
  local base=$SANDBOX/data/yuppssh
  _zc_yuppssh_registry_ca $base a.example.io b.example.io
  assert_eq "$? $REPLY" "0 1" "first"
  assert_eq "$(/usr/bin/stat -c %a $base/ca/ca.key)" 600 "ca key mode"
  assert_eq "$(/usr/bin/stat -c %a $base/registry/server.key)" 600 "server key mode"
  local ca=$(<$base/ca/ca.crt) sum=$(/usr/bin/cksum <$base/registry/server.crt)
  local text=$(/usr/bin/openssl x509 -in $base/registry/server.crt -noout -text)
  [[ $text == *"DNS:a.example.io, DNS:b.example.io"* ]] || fail "SANs: $text"
  /usr/bin/openssl verify -CAfile $base/ca/ca.crt $base/registry/server.crt >/dev/null || fail "cert not signed by the CA"
  _zc_yuppssh_registry_ca $base a.example.io b.example.io
  assert_eq "$? $REPLY" "0 0" "same hosts"
  assert_eq "$(/usr/bin/cksum <$base/registry/server.crt)" $sum "cert kept"
  _zc_yuppssh_registry_ca $base a.example.io c.example.io
  assert_eq "$? $REPLY" "0 1" "new hosts"
  assert_eq "$(<$base/ca/ca.crt)" $ca "same CA"
  text=$(/usr/bin/openssl x509 -in $base/registry/server.crt -noout -text)
  [[ $text == *"DNS:c.example.io"* && $text != *b.example.io* ]] || fail "SANs after: $text"
}

test_registry_ca_leaves_umask() {
  load_conf --no-stubs
  stub_registry_tools
  umask 022
  _zc_yuppssh_registry_ca $SANDBOX/data/yuppssh a.example.io
  assert_eq "$(umask)" 022 "umask after ca"
  _zc_yuppssh_registry_creds t $SANDBOX/data/yuppssh/registry a.example.io 2>/dev/null
  assert_eq "$(umask)" 022 "umask after creds"
}

# docker_config JSON: the laptop's docker config for the credentials tests.
docker_config() { print -r -- $1 >| $DOCKER_CONFIG/config.json }
creds_json() { /usr/bin/jq -cS . $SANDBOX/data/yuppssh/registry/credentials.json }

test_registry_creds_from_cred_helpers_and_store() {
  load_conf --no-stubs
  stub_registry_tools
  stub_cmd docker-credential-acr 'read h; echo "{\"ServerURL\":\"$h\",\"Username\":\"acr-user\",\"Secret\":\"acr-secret\"}"'
  stub_cmd docker-credential-store 'read h; echo "{\"ServerURL\":\"$h\",\"Username\":\"store-user\",\"Secret\":\"store-secret\"}"'
  docker_config '{"credHelpers":{"a.example.io":"acr"},"credsStore":"store"}'
  _zc_yuppssh_registry_creds t $SANDBOX/data/yuppssh/registry a.example.io b.example.io
  assert_eq $? 0 status
  assert_eq "$REPLY" 1 changed
  assert_eq "$(creds_json)" '{"a.example.io":{"password":"acr-secret","username":"acr-user"},"b.example.io":{"password":"store-secret","username":"store-user"}}'
  assert_eq "$(/usr/bin/stat -c %a $SANDBOX/data/yuppssh/registry/credentials.json)" 600 mode
  _zc_yuppssh_registry_creds t $SANDBOX/data/yuppssh/registry a.example.io b.example.io
  assert_eq "$REPLY" 0 "unchanged"
}

test_registry_creds_from_auths() {
  load_conf --no-stubs
  stub_registry_tools
  local tok=$(print -rn -- 'u1:p:w\d' | /usr/bin/base64 -w0) idauth=$(print -rn -- 'me:ignored' | /usr/bin/base64 -w0)
  docker_config '{"auths":{"a.example.io":{"auth":"'$tok'"},"b.example.io":{"identitytoken":"refresh-tok"},"https://c.example.io":{"identitytoken":"t2","auth":"'$idauth'"}}}'
  _zc_yuppssh_registry_creds t $SANDBOX/data/yuppssh/registry a.example.io b.example.io c.example.io
  assert_eq "$(creds_json)" '{"a.example.io":{"password":"p:w\\d","username":"u1"},"b.example.io":{"password":"refresh-tok","username":"00000000-0000-0000-0000-000000000000"},"c.example.io":{"password":"t2","username":"me"}}'
}

test_registry_creds_none_warns_without_secrets() {
  load_conf --no-stubs
  stub_registry_tools
  docker_config '{"auths":{"b.example.io":{"auth":"'$(print -rn -- 'u:topsecret' | /usr/bin/base64 -w0)'"}}}'
  local err
  err=$(_zc_yuppssh_registry_creds t $SANDBOX/data/yuppssh/registry a.example.io b.example.io 2>&1 >/dev/null)
  [[ $err == *"t: no credentials for a.example.io"*"anonymously"*"docker login a.example.io"*"az acr login -n NAME"* ]] || fail "warning: $err"
  [[ $err != *b.example.io* && $err != *topsecret* ]] || fail "noise: $err"
  assert_eq "$(creds_json)" '{"b.example.io":{"password":"topsecret","username":"u"}}'
  /bin/rm -f $DOCKER_CONFIG/config.json
  _zc_yuppssh_registry_creds t $SANDBOX/data/yuppssh/registry a.example.io 2>/dev/null
  assert_eq "$(creds_json)" '{}' "no config"
}

test_registry_starts_zot_and_restarts_on_change() {
  load_conf --no-stubs
  stub_registry_tools
  docker_config '{"auths":{"a.example.io":{"auth":"'$(print -rn -- 'u:p1' | /usr/bin/base64 -w0)'"}}}'
  YUPPSSH_REGISTRIES="a.example.io" _zc_yuppssh_registry yuppssh-proxy-shell 2>/dev/null
  assert_eq "$? $REPLY" "0 5443" "start"
  local pid1=$(<$SANDBOX/yuppssh-registry.pid)
  assert_eq "$(<$SANDBOX/zot.log)" "serve $SANDBOX/data/yuppssh/registry/zot.json" args
  assert_eq "$(<$SANDBOX/yuppssh-registry.port)" 5443 "port file"
  local conf=$(<$SANDBOX/data/yuppssh/registry/zot.json)
  [[ ${conf//[[:space:]]/} == *'"port":"5443"'* ]] || fail "conf"
  YUPPSSH_REGISTRIES="a.example.io" _zc_yuppssh_registry yuppssh-proxy-shell 2>/dev/null
  assert_eq "$(<$SANDBOX/yuppssh-registry.pid)" $pid1 "unchanged: same zot"
  assert_eq "$(wc -l <$SANDBOX/zot.log)" 1 "unchanged: not restarted"
  docker_config '{"auths":{"a.example.io":{"auth":"'$(print -rn -- 'u:p2' | /usr/bin/base64 -w0)'"}}}'
  YUPPSSH_REGISTRIES="a.example.io" _zc_yuppssh_registry yuppssh-proxy-shell 2>/dev/null
  local pid2=$(<$SANDBOX/yuppssh-registry.pid)
  [[ $pid2 != $pid1 ]] || fail "credentials changed: not restarted"
  kill -0 $pid1 2>/dev/null && fail "old zot still running"
  YUPPSSH_REGISTRIES="a.example.io b.example.io" _zc_yuppssh_registry yuppssh-proxy-shell 2>/dev/null
  assert_eq "$(wc -l <$SANDBOX/zot.log)" 3 "hosts changed: restarted"
  YUPPSSH_REGISTRY_PORT=6443 YUPPSSH_REGISTRIES="a.example.io b.example.io" _zc_yuppssh_registry yuppssh-proxy-shell 2>/dev/null
  assert_eq "$REPLY" 6443 "port change"
  assert_eq "$(wc -l <$SANDBOX/zot.log)" 4 "port changed: restarted"
  kill_registry
}

test_registry_unusable_is_not_fatal() {
  load_conf --no-stubs
  stub_registry_tools
  local err
  YUPPSSH_REGISTRIES= _zc_yuppssh_registry n 2>&1; assert_eq $? 1 "unset"
  err=$(YUPPSSH_REGISTRIES="bad_host" _zc_yuppssh_registry n 2>&1)
  [[ $err == *"n: YUPPSSH_REGISTRIES: bad_host is not a host name (no ports: registries must be on 443); registry cache off"* ]] || fail "name: $err"
  err=$(YUPPSSH_REGISTRY_PORT=x YUPPSSH_REGISTRIES=a.example.io _zc_yuppssh_registry n 2>&1)
  [[ $err == *"n: YUPPSSH_REGISTRY_PORT=x is not a port; registry cache off"* ]] || fail "port: $err"
  /bin/rm -f $STUB_BIN/zot
  err=$(YUPPSSH_REGISTRIES=a.example.io _zc_yuppssh_registry n 2>&1)
  [[ $err == *"n: zot not found"*"registry cache off"* ]] || fail "zot: $err"
  stub_cmd zot 'exit 1'
  err=$(YUPPSSH_REGISTRIES=a.example.io _zc_yuppssh_registry n 2>&1)
  assert_eq $? 1 status
  [[ $err == *"n: the registry cache's zot failed to listen on 127.0.0.1:5443"*"registry cache off"* ]] || fail "start: $err"
  [[ ! -e $SANDBOX/yuppssh-registry.pid ]] || fail "pidfile left"
  /bin/rm -f $STUB_BIN/openssl
  err=$(YUPPSSH_REGISTRIES=a.example.io _zc_yuppssh_registry n 2>&1)
  [[ $err == *"n: openssl not found; registry cache off"* ]] || fail "openssl: $err"
}

# A proxy shell with the registry cache: the laptop side is a function; the
# CA is a fake PEM. HOST's hosts file, certs.d and pidfile live in the sandbox.
stub_registry_host() {
  stub_docker_cache
  local t
  for t in rmdir tail kill sleep tr sort cksum find base64 wc head cut sed grep cmp; do
    [[ -x /usr/bin/$t ]] && /bin/ln -sf /usr/bin/$t $STUB_BIN/$t
  done
  stub_cmd socat 'echo "$*" > '$SANDBOX'/socat.log
while :; do /bin/sleep 1; done'
  /bin/mkdir -p $SANDBOX/data/yuppssh/ca
  print -r -- 'FAKE CA PEM' >| $SANDBOX/data/yuppssh/ca/ca.crt
  export XDG_DATA_HOME=$SANDBOX/data
  export YUPPSSH_HOSTS_FILE=$SANDBOX/etc/hosts YUPPSSH_DOCKER_CERTS=$SANDBOX/etc/certs.d
  export YUPPSSH_REGISTRY_PIDFILE=$SANDBOX/etc/registry.pid
  export YUPPSSH_REGISTRIES="registry.example.io other.example.io"
  print -r -- $'127.0.0.1 localhost\n10.0.0.2 box' >| $YUPPSSH_HOSTS_FILE
  function _zc_yuppssh_registry() { REPLY=5443 }
}
# Everything the registry part touches, for before/after comparisons.
reg_state() {
  print -r -- "hosts:$(/usr/bin/cksum <$YUPPSSH_HOSTS_FILE)"
  print -r -- "certs:$(/usr/bin/find $YUPPSSH_DOCKER_CERTS 2>&1 | /usr/bin/sort | tr '\n' ' ')"
  print -r -- "pid:$([[ -e $YUPPSSH_REGISTRY_PIDFILE ]] && echo present)"
  print -r -- "owner:$([[ -e $YUPPSSH_OWNER_FILE ]] && echo present)"
}

test_registry_proxy_shell_forwards_and_ships_ca() {
  load_conf --no-stubs
  stub_registry_host
  local out=$(print -l 'echo "CA=$(cat $_yp_dir/registry-ca.crt)"' 'echo "REGS=$_yp_registries PORT=$_yp_reg_port"' exit | yuppssh-proxy-shell -p 4000 box 2>&1)
  [[ $out == *"CA=FAKE CA PEM"* ]] || fail "CA: $out"
  [[ $out == *"REGS=registry.example.io other.example.io PORT=4001"* ]] || fail "vars: $out"
  [[ $out == *"registry cache: registry.example.io other.example.io via zot on "*"(127.0.0.1:4001;"* ]] || fail "banner: $out"
  [[ $(<$SANDBOX/ssh.log) == *"-R 127.0.0.1:4000:127.0.0.1:4000 -R 127.0.0.1:4001:127.0.0.1:5443 box" ]] || fail "ssh: $(<$SANDBOX/ssh.log)"
}

test_registry_proxy_shell_unset_changes_nothing() {
  load_conf --no-stubs
  stub_registry_host
  unset YUPPSSH_REGISTRIES
  function _zc_yuppssh_registry() { fail "started the registry cache" }
  local out=$(print -l 'echo "CA=$(ls $_yp_dir)"' 'echo "REGS=[$_yp_registries] PORT=[$_yp_reg_port]"' exit | yuppssh-proxy-shell -p 4000 box 2>&1)
  [[ $out == *"REGS=[] PORT=[]"* && $out != *registry-ca* && $out != *"registry cache"* ]] || fail "output: $out"
  [[ $(<$SANDBOX/ssh.log) == *"-R 127.0.0.1:4000:127.0.0.1:4000 box" ]] || fail "ssh: $(<$SANDBOX/ssh.log)"
}

test_registry_proxy_shell_port_too_high_warns() {
  load_conf --no-stubs
  stub_registry_host
  local out=$(print -l exit | yuppssh-proxy-shell -p 65535 box 2>&1)
  [[ $out == *"yuppssh-proxy-shell: PORT+1 is not a port; registry cache off"* ]] || fail "warning: $out"
  [[ $(<$SANDBOX/ssh.log) != *"-R 127.0.0.1:65536"* ]] || fail "forward"
}

test_registry_proxy_shell_failure_still_opens_shell() {
  load_conf --no-stubs
  stub_registry_host
  function _zc_yuppssh_registry() { return 1 }
  local out=$(print -l 'echo "PORT=[$_yp_reg_port]"' exit | yuppssh-proxy-shell -p 4000 box 2>&1)
  [[ $out == *"PORT=[]"* ]] || fail "shell: $out"
  [[ $(<$SANDBOX/ssh.log) != *4001* ]] || fail "forwarded anyway"
}

test_registry_on_and_off_leave_host_as_before() {
  load_conf --no-stubs
  stub_registry_host
  /bin/mkdir -p $YUPPSSH_DOCKER_CERTS/other.example.io
  print -r -- keep >| $YUPPSSH_DOCKER_CERTS/other.example.io/mine.crt
  local before=$(reg_state)
  local out=$(cache_session docker-proxy-on \
    'cp $YUPPSSH_HOSTS_FILE '$SANDBOX'/hosts.on; cp $YUPPSSH_DOCKER_CERTS/registry.example.io/yuppssh-proxy.crt '$SANDBOX'/crt.on; cp $YUPPSSH_REGISTRY_PIDFILE '$SANDBOX'/pid.on; cat $YUPPSSH_DOCKER_DROPIN > '$SANDBOX'/dropin.on' \
    docker-proxy-off)
  [[ $out == *rc1=0* && $out == *rc3=0* ]] || fail "status: $out"
  [[ $out == *"registry cache: registry.example.io other.example.io pull from the cache"* ]] || fail "message: $out"
  [[ $(<$SANDBOX/hosts.on) == $'127.0.0.1 localhost\n10.0.0.2 box\n127.0.0.1 registry.example.io other.example.io # yuppssh-proxy yuppssh-proxy.'?????? ]] || fail "hosts: $(<$SANDBOX/hosts.on)"
  assert_eq "$(<$SANDBOX/crt.on)" "FAKE CA PEM" crt
  assert_eq "$(<$SANDBOX/socat.log)" "TCP-LISTEN:443,bind=127.0.0.1,reuseaddr,fork TCP:127.0.0.1:3130" socat
  [[ $(<$SANDBOX/dropin.on) == *'"NO_PROXY=localhost,127.0.0.1,registry.example.io,other.example.io"'* ]] || fail "NO_PROXY: $(<$SANDBOX/dropin.on)"
  local pid=$(<$SANDBOX/pid.on)
  kill -0 $pid 2>/dev/null && { kill $pid; fail "socat still running after off" }
  assert_eq "$(reg_state)" "$before" "state restored"
  [[ -e $YUPPSSH_DOCKER_CERTS/other.example.io/mine.crt ]] || fail "user's cert removed"
}

test_registry_exit_undoes_it() {
  load_conf --no-stubs
  stub_registry_host
  local before=$(reg_state)
  local out=$(cache_session docker-proxy-on)
  [[ $out == *rc1=0* ]] || fail "status: $out"
  assert_eq "$(reg_state)" "$before" "state after exit"
  [[ ! -e $YUPPSSH_DOCKER_DROPIN ]] || fail "drop-in left"
}

# owner_line PID DIR: the first record of a live (or, with START, other) owner.
relay_pid() { local l=$(<$YUPPSSH_REGISTRY_PIDFILE); print -r -- ${l%% *} }
owner_start() { /usr/bin/sed 's/.*) //' /proc/$1/stat | /usr/bin/cut -d' ' -f20 }

test_registry_on_recovers_state_of_a_dead_owner() {
  load_conf --no-stubs
  stub_registry_host
  # What a dropped session left: records, hosts line, certs, a running relay.
  local line='127.0.0.1 registry.example.io # yuppssh-proxy'
  print -r -- $line >> $YUPPSSH_HOSTS_FILE
  /bin/mkdir -p $YUPPSSH_DOCKER_CERTS/registry.example.io $YUPPSSH_DOCKER_CERTS/mine.example.io
  print old >| $YUPPSSH_DOCKER_CERTS/registry.example.io/yuppssh-proxy.crt
  print keep >| $YUPPSSH_DOCKER_CERTS/mine.example.io/yuppssh-proxy.crt
  print keep >| $YUPPSSH_DOCKER_CERTS/mine.example.io/other.crt
  $STUB_BIN/socat TCP-LISTEN:443,bind=127.0.0.1,reuseaddr,fork TCP:127.0.0.1:4001 &!
  local stale=$!
  /bin/sleep 0.3
  print -r -- "$stale $(owner_start $stale)" >| $YUPPSSH_REGISTRY_PIDFILE
  print -r -- "owner 99999999 1 $SANDBOX/gone
certsroot $YUPPSSH_DOCKER_CERTS
certdir $YUPPSSH_DOCKER_CERTS/registry.example.io
certfile $YUPPSSH_DOCKER_CERTS/registry.example.io/yuppssh-proxy.crt
hostsline $line
relay 4001
dropin 1" >| $YUPPSSH_OWNER_FILE
  print '[Service]' >| $YUPPSSH_DOCKER_DROPIN
  local out=$(cache_session docker-proxy-on 'cp $YUPPSSH_HOSTS_FILE '$SANDBOX'/hosts.on; echo "STALE=$(cat $YUPPSSH_REGISTRY_PIDFILE)"; echo "OWNER=$(head -n1 $YUPPSSH_OWNER_FILE)"')
  [[ $out == *rc1=0* ]] || fail "status: $out"
  assert_eq "$(grep -c yuppssh-proxy $SANDBOX/hosts.on)" 1 "one hosts line"
  [[ $out == *"STALE=$stale"* ]] && fail "pidfile not replaced"
  [[ $out == *"OWNER=owner "[0-9]*" "[0-9]*" /tmp/yuppssh-proxy."* ]] || fail "new owner: $out"
  /bin/sleep 0.2
  kill -0 $stale 2>/dev/null && { kill $stale; fail "stale socat still running" }
  assert_eq "$(grep -c yuppssh-proxy $YUPPSSH_HOSTS_FILE)" 0 "hosts clean after exit"
  [[ ! -d $YUPPSSH_DOCKER_CERTS/registry.example.io ]] || fail "emptied cert dir left"
  [[ -e $YUPPSSH_DOCKER_CERTS/mine.example.io/yuppssh-proxy.crt && -e $YUPPSSH_DOCKER_CERTS/mine.example.io/other.crt ]] || fail "unrecorded certs removed"
  [[ ! -e $YUPPSSH_OWNER_FILE && ! -e $YUPPSSH_REGISTRY_PIDFILE && ! -e $YUPPSSH_DOCKER_DROPIN ]] || fail "record, pidfile or drop-in left"
}

test_registry_on_with_dead_owner_by_start_time_or_dir() {
  load_conf --no-stubs
  stub_registry_host
  /bin/sleep 30 &!
  local other=$!
  # Same pid, other start time (pid reuse); and a live pid whose session dir is gone.
  print -r -- "owner $other 1 $SANDBOX" >| $YUPPSSH_OWNER_FILE
  local out=$(cache_session docker-proxy-on)
  [[ $out == *rc1=0* ]] || fail "start time: $out"
  print -r -- "owner $other $(owner_start $other) $SANDBOX/gone" >| $YUPPSSH_OWNER_FILE
  out=$(cache_session docker-proxy-on)
  kill $other 2>/dev/null
  [[ $out == *rc1=0* ]] || fail "dir: $out"
}

test_registry_live_owner_is_left_alone() {
  load_conf --no-stubs
  stub_registry_host
  /bin/sleep 30 &!
  local other=$!
  local rec="owner $other $(owner_start $other) $SANDBOX"
  local line='127.0.0.1 registry.example.io # yuppssh-proxy'
  print -r -- $line >> $YUPPSSH_HOSTS_FILE
  print -r -- "$rec
hostsline $line
dropin 1" >| $YUPPSSH_OWNER_FILE
  print '[Service]' >| $YUPPSSH_DOCKER_DROPIN
  local h=$(/usr/bin/cksum <$YUPPSSH_HOSTS_FILE) o=$(/usr/bin/cksum <$YUPPSSH_OWNER_FILE)
  local out=$(cache_session docker-proxy-on docker-proxy-off)
  kill $other 2>/dev/null
  [[ $out == *rc1=1* && $out == *rc2=1* ]] || fail "status: $out"
  [[ $out == *"docker-proxy-on: another yuppssh-proxy session ($SANDBOX, pid $other) has the docker daemon set up"* ]] || fail "on message: $out"
  [[ $out == *"docker-proxy-off: another yuppssh-proxy session ($SANDBOX, pid $other) set docker up; left as it is"* ]] || fail "off message: $out"
  assert_eq "$(/usr/bin/cksum <$YUPPSSH_HOSTS_FILE)" $h "hosts"
  assert_eq "$(/usr/bin/cksum <$YUPPSSH_OWNER_FILE)" $o "record"
  [[ -e $YUPPSSH_DOCKER_DROPIN ]] || fail "drop-in removed"
  [[ ! -e $SANDBOX/systemctl.log ]] || fail "restarted docker"
}

test_registry_exit_after_losing_ownership_undoes_nothing() {
  load_conf --no-stubs
  stub_registry_host
  /bin/sleep 30 &!
  local other=$!
  local rec="owner $other $(owner_start $other) $SANDBOX"
  local out=$(cache_session docker-proxy-on "printf '%s\n' '$rec' >| \$YUPPSSH_OWNER_FILE")
  kill $other 2>/dev/null
  [[ $out == *rc1=0* ]] || fail "status: $out"
  assert_eq "$(grep -c '# yuppssh-proxy ' $YUPPSSH_HOSTS_FILE)" 1 "the other session's hosts line"
  [[ -e $YUPPSSH_DOCKER_DROPIN && -e $YUPPSSH_OWNER_FILE ]] || fail "undid another session's setup"
  local p=$(relay_pid)
  kill -0 $p 2>/dev/null || fail "relay killed"
  kill $p
}

test_registry_relay_that_is_not_ours_is_not_killed() {
  load_conf --no-stubs
  stub_registry_host
  /bin/sleep 30 &!
  local other=$!
  $STUB_BIN/socat TCP-LISTEN:443,bind=127.0.0.1,reuseaddr,fork TCP:127.0.0.1:9999 &!
  local lookalike=$!
  /bin/sleep 0.3
  local pf
  for pf in $other $lookalike; do
    print -r -- $pf >| $YUPPSSH_REGISTRY_PIDFILE
    print -r -- "owner 99999999 1 $SANDBOX/gone
relay 4001" >| $YUPPSSH_OWNER_FILE
    local out=$(cache_session docker-proxy-on)
    [[ $out == *rc1=0* ]] || fail "status: $out"
    kill -0 $pf 2>/dev/null || fail "killed $pf, which is not our relay"
  done
  kill $other $lookalike 2>/dev/null
}

test_registry_relay_pidfile_failure_kills_the_relay() {
  load_conf --no-stubs
  stub_registry_host
  stub_cmd socat 'echo $$ > '$SANDBOX'/socat.pid
while :; do /bin/sleep 1; done'
  export YUPPSSH_REGISTRY_PIDFILE=$SANDBOX/etc/no-such-dir/relay.pid
  local before=$(reg_state)
  local out=$(cache_session docker-proxy-on)
  [[ $out == *rc1=0* && $out == *"registry cache skipped"* ]] || fail "status: $out"
  /bin/sleep 0.3
  local p=$(<$SANDBOX/socat.pid)
  kill -0 $p 2>/dev/null && { kill $p; fail "relay left running" }
  assert_eq "$(reg_state)" "$before" "state"
}

test_registry_failed_cert_copy_leaves_no_dirs() {
  load_conf --no-stubs
  stub_registry_host
  stub_cmd cp 'for a; do last=$a; done
case "$last" in *yuppssh-proxy.crt) exit 1 ;; esac
exec /usr/bin/cp "$@"'
  local before=$(reg_state)
  local out=$(cache_session docker-proxy-on 'cp $YUPPSSH_HOSTS_FILE '$SANDBOX'/hosts.on')
  [[ $out == *rc1=0* && $out == *"registry cache skipped: could not write the CA"* ]] || fail "status: $out"
  [[ ! -e $YUPPSSH_DOCKER_CERTS ]] || fail "dirs left: $(/usr/bin/find $YUPPSSH_DOCKER_CERTS)"
  assert_eq "$(grep -c yuppssh-proxy $SANDBOX/hosts.on)" 0 "hosts"
  assert_eq "$(reg_state)" "$before" "state"
}

test_registry_hosts_restored_byte_for_byte() {
  load_conf --no-stubs
  stub_registry_host
  local f
  for f in $'127.0.0.1 localhost' $'127.0.0.1 localhost\n' $'127.0.0.1 localhost\n10.9.9.9 mine # yuppssh-proxy\n' $'127.0.0.1 registry.example.io other.example.io\n127.0.0.1 registry.example.io other.example.io # yuppssh-proxy yuppssh-proxy.OLD123\n' ''; do
    printf '%s' $f >| $YUPPSSH_HOSTS_FILE
    /bin/cp $YUPPSSH_HOSTS_FILE $SANDBOX/hosts.orig
    local out=$(cache_session docker-proxy-on 'cp $YUPPSSH_HOSTS_FILE '$SANDBOX'/hosts.on' docker-proxy-off)
    [[ $out == *rc1=0* && $out == *rc3=0* ]] || fail "status for [$f]: $out"
    [[ $(tail -n1 $SANDBOX/hosts.on) == '127.0.0.1 registry.example.io other.example.io # yuppssh-proxy yuppssh-proxy.'?????? ]] || fail "not added to [$f]"
    /usr/bin/cmp $YUPPSSH_HOSTS_FILE $SANDBOX/hosts.orig || fail "not byte for byte after [$f]: $(/usr/bin/od -c $YUPPSSH_HOSTS_FILE | head -3)"
  done
}

test_registry_port_in_use_on_host_drops_the_forward() {
  load_conf --no-stubs
  stub_registry_host
  [[ -x /usr/bin/python3 ]] || { print -u2 "    (skipped: no python3)"; return 0 }
  function _zc_yuppssh_registry() { fail "started the registry cache" }
  /usr/bin/python3 -c 'import socket,time
s = socket.socket(); s.bind(("127.0.0.1", 47311)); s.listen(); time.sleep(20)' &!
  local l=$!
  /bin/sleep 0.5
  local out=$(print -l 'echo "PORT=[$_yp_reg_port]"' exit | yuppssh-proxy-shell -p 47310 box 2>&1)
  kill $l
  [[ $out == *"yuppssh-proxy-shell: port 47311 on box is in use; registry cache off"* ]] || fail "warning: $out"
  [[ $out == *"PORT=[]"* ]] || fail "shell: $out"
  [[ $(<$SANDBOX/ssh.log) == *"-R 127.0.0.1:47310:127.0.0.1:47310 box" ]] || fail "ssh: $(<$SANDBOX/ssh.log)"
}

test_registry_port_free_on_host_keeps_the_forward() {
  load_conf --no-stubs
  stub_registry_host
  print -l exit | yuppssh-proxy-shell -p 47310 box >/dev/null 2>&1
  [[ $(<$SANDBOX/ssh.log) == *"-R 47310:127.0.0.1:47310"* || $(<$SANDBOX/ssh.log) == *"127.0.0.1:47311:127.0.0.1:5443 box" ]] || fail "ssh: $(<$SANDBOX/ssh.log)"
}

test_registry_relay_with_other_start_time_is_not_killed() {
  load_conf --no-stubs
  stub_registry_host
  $STUB_BIN/socat TCP-LISTEN:443,bind=127.0.0.1,reuseaddr,fork TCP:127.0.0.1:4001 &!
  local relay=$!
  /bin/sleep 0.3
  local start=$(owner_start $relay)
  print -r -- "$relay $(( start + 1 ))" >| $YUPPSSH_REGISTRY_PIDFILE
  print -r -- "owner 99999999 1 $SANDBOX/gone
relay 4001" >| $YUPPSSH_OWNER_FILE
  local out=$(cache_session docker-proxy-on)
  local alive=0
  kill -0 $relay 2>/dev/null && alive=1
  [[ $out == *rc1=0* ]] || fail "status: $out"
  [[ $alive == 1 ]] || fail "killed a process with another start time (pid reuse)"
  print -r -- "$relay $start" >| $YUPPSSH_REGISTRY_PIDFILE
  print -r -- "owner 99999999 1 $SANDBOX/gone
relay 4001" >| $YUPPSSH_OWNER_FILE
  out=$(cache_session docker-proxy-on)
  /bin/sleep 0.2
  kill -0 $relay 2>/dev/null && { kill $relay; fail "relay with the recorded start time not killed" }
  true
}

test_registry_zot_with_other_start_time_is_not_reused_or_killed() {
  load_conf --no-stubs
  stub_registry_tools
  YUPPSSH_REGISTRIES=a.example.io _zc_yuppssh_registry n 2>/dev/null
  local first=$(<$SANDBOX/yuppssh-registry.pid) start=$(<$SANDBOX/yuppssh-registry.start)
  [[ $start == <-> ]] || fail "no start time recorded: [$start]"
  print -r -- $(( start + 1 )) >| $SANDBOX/yuppssh-registry.start
  YUPPSSH_REGISTRIES=a.example.io _zc_yuppssh_registry n 2>/dev/null
  local second=$(<$SANDBOX/yuppssh-registry.pid)
  local alive=0
  kill -0 $first 2>/dev/null && alive=1
  kill $first $second 2>/dev/null
  [[ $second != $first ]] || fail "reused a pid whose start time differs"
  [[ $alive == 1 ]] || fail "killed a pid whose start time differs"
}

test_registry_chmod_failure_is_not_ignored() {
  load_conf --no-stubs
  stub_registry_tools
  local base=$SANDBOX/data/yuppssh
  docker_config '{}'
  YUPPSSH_REGISTRIES=a.example.io _zc_yuppssh_registry n 2>/dev/null
  kill $(<$SANDBOX/yuppssh-registry.pid) 2>/dev/null
  /bin/rm -f $SANDBOX/yuppssh-registry.pid
  : >| $SANDBOX/zot.log
  zmodload -F zsh/files b:zf_chmod
  zf_chmod() { [[ $* == *credentials.json* ]] && return 1; builtin zf_chmod "$@" }
  _zc_yuppssh_registry_creds n $base/registry a.example.io 2>/dev/null
  assert_eq $? 1 "unchanged credentials, chmod of credentials.json fails"
  local err
  err=$(YUPPSSH_REGISTRIES=a.example.io _zc_yuppssh_registry n 2>&1)
  assert_eq $? 1 "registry"
  [[ $err == *"n: could not "*"registry cache off"* ]] || fail "warning: $err"
  [[ ! -s $SANDBOX/zot.log && ! -e $SANDBOX/yuppssh-registry.pid ]] || fail "zot started"
}

# A flock like BusyBox's: -n, -s, -x, -u only; -w is an error.
stub_busybox_flock() {
  stub_cmd flock 'case "$1" in -w*) echo "flock: unrecognized option: w" >&2; exit 1 ;; esac
[ "$1" = -n ] && shift
exec /usr/bin/flock -n "$@"'
}

test_registry_no_flock_refuses_the_docker_parts() {
  load_conf --no-stubs
  stub_registry_host
  /bin/rm -f $STUB_BIN/flock
  local before=$(reg_state)
  local out=$(cache_session docker-proxy-on docker-proxy-off 'echo SHELL-OK')
  [[ $out == *rc1=1* && $out == *rc2=1* && $out == *SHELL-OK* ]] || fail "status: $out"
  [[ $out == *"no flock on this host"* ]] || fail "message: $out"
  assert_eq "$(reg_state)" "$before" "state"
  [[ ! -e $YUPPSSH_DOCKER_DROPIN && ! -e $SANDBOX/systemctl.log ]] || fail "touched docker"
}

test_registry_contention_held_throughout_fails_after_the_wait_naming_the_holder() {
  [[ -x /usr/bin/flock ]] || { print -u2 "    (skipped: no flock)"; return 0 }
  load_conf --no-stubs
  stub_registry_host
  stub_busybox_flock
  /bin/sleep 30 &!
  local other=$!
  print -r -- "owner $other $(owner_start $other) $SANDBOX" >| $YUPPSSH_OWNER_FILE
  : >| $YUPPSSH_LOCK
  /usr/bin/flock $YUPPSSH_LOCK /bin/sleep 6 &!
  /bin/sleep 0.3
  zmodload zsh/datetime
  local before=$(reg_state) t0=$EPOCHSECONDS
  local out=$(cache_session docker-proxy-on)
  kill $other 2>/dev/null
  [[ $out == *rc1=1* ]] || fail "status: $out"
  (( EPOCHSECONDS - t0 >= 1 )) || fail "did not wait"
  [[ $out == *"another session ($SANDBOX, pid $other) is changing docker's setup"* ]] || fail "holder: $out"
  assert_eq "$(reg_state)" "$before" "state"
  /bin/sleep 5.5
}

test_registry_contention_released_during_the_wait_succeeds() {
  [[ -x /usr/bin/flock ]] || { print -u2 "    (skipped: no flock)"; return 0 }
  load_conf --no-stubs
  stub_registry_host
  stub_busybox_flock
  export YUPPSSH_LOCK_WAIT=5
  : >| $YUPPSSH_LOCK
  /usr/bin/flock $YUPPSSH_LOCK /bin/sleep 2 &!
  /bin/sleep 0.3
  local out=$(cache_session docker-proxy-on docker-proxy-off)
  [[ $out == *rc1=0* && $out == *rc2=0* ]] || fail "waiting command did not get the lock: $out"
}

test_registry_lock_wait_must_be_an_integer() {
  [[ -x /usr/bin/flock ]] || { print -u2 "    (skipped: no flock)"; return 0 }
  load_conf --no-stubs
  stub_registry_host
  local w out
  for w in 0.5 abc ''; do
    export YUPPSSH_LOCK_WAIT=$w
    : >| $YUPPSSH_LOCK
    /usr/bin/flock $YUPPSSH_LOCK /bin/sleep 4 &!
    /bin/sleep 0.1
    out=$(cache_session docker-proxy-on docker-proxy-off)
    [[ $out == *rc1=0* && $out == *rc2=0* ]] || fail "[$w]: $out"
    [[ $out != *"integer expected"* && $out != *"syntax error"* ]] || fail "[$w] loop errors: $out"
  done
}

test_registry_relay_does_not_hold_the_lock() {
  [[ -x /usr/bin/flock ]] || { print -u2 "    (skipped: no flock)"; return 0 }
  load_conf --no-stubs
  stub_registry_host
  stub_busybox_flock
  local out=$(cache_session docker-proxy-on 'flock -n '$YUPPSSH_LOCK' cat /dev/null; echo "LOCKFREE=$?"')
  [[ $out == *rc1=0* ]] || fail "on: $out"
  [[ $out == *LOCKFREE=0* ]] || fail "lock still held while the relay runs: $out"
}

# A session killed hard (no exit trap), then a reboot: the /run files and the
# relay are gone, the journal and the changes in /etc stay.
test_registry_recovers_after_a_hard_kill_and_reboot() {
  load_conf --no-stubs
  stub_registry_host
  local before=$(reg_state)
  print -l 'docker-proxy-on' 'kill -9 $$' | yuppssh-proxy-shell box >/dev/null 2>&1
  [[ -s $YUPPSSH_OWNER_FILE ]] || fail "no journal left"
  grep -q '# yuppssh-proxy ' $YUPPSSH_HOSTS_FILE || fail "no hosts line left"
  local p=$(relay_pid)
  kill $p 2>/dev/null
  /bin/rm -f $YUPPSSH_REGISTRY_PIDFILE $YUPPSSH_LOCK
  /bin/sed -i 's/^boot .*/boot 00000000-0000-0000-0000-000000000000/' $YUPPSSH_OWNER_FILE
  local out=$(cache_session docker-proxy-on docker-proxy-off)
  [[ $out == *rc1=0* && $out == *rc2=0* ]] || fail "status: $out"
  assert_eq "$(reg_state)" "$before" "state"
  [[ ! -e $YUPPSSH_DOCKER_DROPIN ]] || fail "drop-in left"
}

test_registry_boot_id_tells_a_reused_pid_after_reboot() {
  load_conf --no-stubs
  stub_registry_host
  /bin/sleep 30 &!
  local other=$!
  /bin/mkdir -p $SANDBOX/gone-dir
  print -r -- "owner $other $(owner_start $other) $SANDBOX
boot 00000000-0000-0000-0000-000000000000" >| $YUPPSSH_OWNER_FILE
  local out=$(cache_session docker-proxy-on)
  kill $other 2>/dev/null
  [[ $out == *rc1=0* ]] || fail "refused after a reboot: $out"
}

test_registry_journal_dir_is_created_and_removed() {
  load_conf --no-stubs
  stub_registry_host
  export YUPPSSH_OWNER_FILE=$SANDBOX/etc/newdir/journal
  local out=$(cache_session 'docker-proxy-on' 'ls -d $(dirname $YUPPSSH_OWNER_FILE) >/dev/null; echo DIR=$?' docker-proxy-off)
  [[ $out == *rc1=0* && $out == *DIR=0* && $out == *rc3=0* ]] || fail "status: $out"
  [[ ! -e $SANDBOX/etc/newdir ]] || fail "journal dir left"
}

test_docker_off_keeps_the_journal_until_docker_restarted() {
  load_conf --no-stubs
  stub_registry_host
  local out=$(cache_session docker-proxy-on ': > '$SANDBOX'/restart-fails' docker-proxy-off \
    'cp $YUPPSSH_OWNER_FILE '$SANDBOX'/journal.1; echo "DROPIN=$(ls $YUPPSSH_DOCKER_DROPIN 2>&1 | head -c 20)"' \
    docker-proxy-off)
  [[ $out == *rc3=1* ]] || fail "first off should fail: $out"
  [[ $out == *"docker-proxy-off: docker did not restart"* ]] || fail "message: $out"
  [[ $(tail -n1 $SANDBOX/journal.1) == "restart 1" ]] || fail "no pending restart in the journal: $(<$SANDBOX/journal.1)"
  [[ $out == *"DROPIN=ls:"* || $out == *"No such file"* ]] || fail "drop-in still there: $out"
  [[ $out == *rc5=0* ]] || fail "retry should work: $out"
  [[ ! -e $YUPPSSH_OWNER_FILE ]] || fail "journal left after a restart that worked"
  assert_eq "$(grep -c '^restart docker' $SANDBOX/systemctl.log)" 3 "on, failed off, retried off"
  assert_eq "$(grep -c yuppssh-proxy $YUPPSSH_HOSTS_FILE)" 0 hosts
}

test_docker_exit_retries_a_failed_restart() {
  load_conf --no-stubs
  stub_registry_host
  local out=$(cache_session docker-proxy-on ': > '$SANDBOX'/restart-fails' docker-proxy-off)
  [[ $out == *rc3=1* ]] || fail "off should fail: $out"
  [[ ! -e $YUPPSSH_OWNER_FILE ]] || fail "exit did not retry: $(<$YUPPSSH_OWNER_FILE)"
}

test_docker_on_after_a_failed_restart_picks_it_up() {
  load_conf --no-stubs
  stub_registry_host
  print -r -- "owner 99999999 1 $SANDBOX/gone
boot $(</proc/sys/kernel/random/boot_id)
restart 1" >| $YUPPSSH_OWNER_FILE
  local out=$(cache_session docker-proxy-on)
  [[ $out == *rc1=0* ]] || fail "status: $out"
  [[ -s $SANDBOX/systemctl.log ]] || fail "docker not restarted"
  [[ ! -e $YUPPSSH_OWNER_FILE ]] || fail "journal left"
}

test_docker_on_keeps_the_old_journal_until_docker_restarted() {
  load_conf --no-stubs
  stub_registry_host
  print -r -- "owner 99999999 1 $SANDBOX/gone
boot $(</proc/sys/kernel/random/boot_id)
dropin 1" >| $YUPPSSH_OWNER_FILE
  print '[Service]' >| $YUPPSSH_DOCKER_DROPIN
  local out=$(cache_session ': > '$SANDBOX'/restart-fails' docker-proxy-on 'cp $YUPPSSH_OWNER_FILE '$SANDBOX'/journal.1' )
  [[ $out == *rc2=1* ]] || fail "on should fail: $out"
  [[ -s $SANDBOX/journal.1 && $(tail -n1 $SANDBOX/journal.1) == "restart 1" && $(head -n1 $SANDBOX/journal.1) == "owner 99999999 1 "* ]] || fail "journal lost: $(<$SANDBOX/journal.1)"
  out=$(cache_session docker-proxy-on)
  [[ $out == *rc1=0* ]] || fail "next attempt: $out"
  [[ ! -e $YUPPSSH_OWNER_FILE ]] || fail "journal left"
}

test_registry_without_socat_skips_the_registry_part() {
  load_conf --no-stubs
  stub_registry_host
  /bin/rm -f $STUB_BIN/socat
  local before=$(reg_state)
  local out=$(cache_session docker-proxy-on 'cat $YUPPSSH_DOCKER_DROPIN > '$SANDBOX'/dropin.on; cp $YUPPSSH_HOSTS_FILE '$SANDBOX'/hosts.on')
  [[ $out == *rc1=0* ]] || fail "status: $out"
  [[ $out == *"registry cache skipped: needs socat on this host"* ]] || fail "message: $out"
  [[ $(<$SANDBOX/dropin.on) == *'"NO_PROXY=localhost,127.0.0.1"'* ]] || fail "NO_PROXY: $(<$SANDBOX/dropin.on)"
  assert_eq "$(grep -c yuppssh-proxy $SANDBOX/hosts.on)" 0 "hosts"
  assert_eq "$(reg_state)" "$before" "state"
}

test_registry_socat_that_dies_rolls_back() {
  load_conf --no-stubs
  stub_registry_host
  stub_cmd socat 'exit 1'
  local before=$(reg_state)
  local out=$(cache_session docker-proxy-on 'cp $YUPPSSH_HOSTS_FILE '$SANDBOX'/hosts.on; cat $YUPPSSH_DOCKER_DROPIN > '$SANDBOX'/dropin.on')
  [[ $out == *rc1=0* ]] || fail "status: $out"
  [[ $out == *"registry cache skipped: socat could not listen on 127.0.0.1:443"* ]] || fail "message: $out"
  assert_eq "$(grep -c yuppssh-proxy $SANDBOX/hosts.on)" 0 "hosts"
  [[ $(<$SANDBOX/dropin.on) == *'"NO_PROXY=localhost,127.0.0.1"'* ]] || fail "NO_PROXY"
  assert_eq "$(reg_state)" "$before" "state"
}

test_registry_hosts_without_trailing_newline() {
  load_conf --no-stubs
  stub_registry_host
  printf '127.0.0.1 localhost' >| $YUPPSSH_HOSTS_FILE
  local out=$(cache_session docker-proxy-on 'cp $YUPPSSH_HOSTS_FILE '$SANDBOX'/hosts.on')
  [[ $(<$SANDBOX/hosts.on) == $'127.0.0.1 localhost\n127.0.0.1 registry.example.io other.example.io # yuppssh-proxy yuppssh-proxy.'?????? ]] || fail "hosts: $(<$SANDBOX/hosts.on)"
}

test_registry_docker_wrapper_notes_the_cache() {
  load_conf --no-stubs
  stub_registry_host
  local out=$(print -l 'docker-proxy-on >/dev/null' 'docker ps' exit | yuppssh-proxy-shell -p 4000 box 2>&1)
  [[ $out == *"[yuppssh-proxy] docker via the docker daemon's proxy (docker-proxy-off undoes it); registry.example.io other.example.io from the registry cache"* ]] || fail "note: $out"
}

test_registry_config_denies_writes_in_config() {
  load_conf --no-stubs
  stub_registry_tools
  local out=$(_zc_yuppssh_registry_config /d 5443 a.example.io)
  print -r -- $out | /usr/bin/jq -e '.http.accessControl.repositories["**"].anonymousPolicy == ["read"]' >/dev/null || fail "access control: $out"
}

# Real zot: pulls and listing work, writes are refused.
test_registry_real_zot_is_read_only() {
  [[ -x $REAL_ZOT && -x /usr/bin/curl && -x /usr/bin/python3 ]] || { print -u2 "    (skipped: no zot, curl or python3)"; return 0 }
  load_conf --no-stubs
  stub_registry_tools
  local base=$SANDBOX/data/yuppssh port=$(/usr/bin/python3 -c 'import socket
s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
  _zc_yuppssh_registry_ca $base a.example.io
  _zc_yuppssh_registry_config $base/registry $port a.example.io >| $base/registry/zot.json
  $REAL_ZOT serve $base/registry/zot.json </dev/null >/dev/null 2>&1 &!
  local zp=$! n
  local -a c=(/usr/bin/curl -s -o /dev/null -w '%{http_code}' --cacert $base/ca/ca.crt --resolve a.example.io:$port:127.0.0.1)
  local u=https://a.example.io:$port/v2
  for n in {1..50}; do [[ $($c $u/ 2>/dev/null) == 200 ]] && break; /bin/sleep 0.1; done
  local get=$($c $u/) cat=$($c $u/_catalog) post=$($c -X POST $u/evil/blobs/uploads/)
  local del=$($c -X DELETE $u/evil/manifests/sha256:0000000000000000000000000000000000000000000000000000000000000000)
  local put=$($c -X PUT -H 'Content-Type: application/vnd.oci.image.manifest.v1+json' -d '{}' $u/evil/manifests/x)
  kill $zp
  assert_eq "$get $cat" "200 200" "reads"
  assert_eq "$post $del $put" "401 401 401" "writes"
}

test_registry_config_encodes_json_strings() {
  load_conf --no-stubs
  stub_registry_tools
  local d=$'/tmp/we"ird\\dir'
  local out=$(_zc_yuppssh_registry_config $d 5443 a.example.io)
  assert_eq "$(print -r -- $out | /usr/bin/jq -r '.storage.rootDirectory')" "$d/zot" path
  assert_eq "$(print -r -- $out | /usr/bin/jq -r '.log.output')" "$d/zot.log" log
  _zc_yuppssh_registry_config $'/tmp/new\nline' 5443 a.example.io >/dev/null 2>&1
  local rc=$?
  [[ $rc == 0 ]] || fail "newline escaped, not refused: $rc"
  _zc_yuppssh_registry_config $'/tmp/bell\a' 5443 a.example.io >/dev/null 2>&1
  assert_eq $? 1 "control character"
}

test_registry_host_names_are_validated() {
  load_conf --no-stubs
  local h
  for h in registry.example.io a-b.example.io localhost r1 ${(l:63::a:)}.example.io; do
    _zc_yuppssh_valid_host $h || fail "refused $h"
  done
  for h in a..example a..example.io -a.example a-.example .example a. a.example:443 a.example:5000 a_b.example 'a b' '' ${(l:64::a:)}.example ${(l:62::a:)}.${(l:62::a:)}.${(l:62::a:)}.${(l:62::a:)}.${(l:62::a:)}; do
    _zc_yuppssh_valid_host $h && fail "accepted [$h]"
  done
  true
}

test_registry_cert_has_fixed_cn_and_names_in_sans() {
  load_conf --no-stubs
  stub_registry_tools
  local base=$SANDBOX/data/yuppssh
  local long=${(l:60::a:)}.${(l:60::b:)}.${(l:60::c:)}.example.io
  _zc_yuppssh_registry_ca $base $long a.example.io
  assert_eq $? 0 "long name"
  local text=$(/usr/bin/openssl x509 -in $base/registry/server.crt -noout -subject -ext subjectAltName)
  [[ $text == *"CN=yuppssh-proxy registry cache"* ]] || fail "CN: $text"
  [[ $text == *"DNS:$long, DNS:a.example.io"* ]] || fail "SANs: $text"
}

test_registry_cert_reissued_when_ca_is_regenerated() {
  load_conf --no-stubs
  stub_registry_tools
  local base=$SANDBOX/data/yuppssh
  _zc_yuppssh_registry_ca $base a.example.io
  local old=$(/usr/bin/cksum <$base/registry/server.crt)
  /bin/rm -f $base/ca/ca.key $base/ca/ca.crt
  _zc_yuppssh_registry_ca $base a.example.io
  assert_eq "$? $REPLY" "0 1" "reissued"
  [[ $(/usr/bin/cksum <$base/registry/server.crt) != $old ]] || fail "same cert"
  /usr/bin/openssl verify -CAfile $base/ca/ca.crt $base/registry/server.crt >/dev/null || fail "new CA does not verify the cert"
  _zc_yuppssh_registry_ca $base a.example.io
  assert_eq "$REPLY" 0 "stable once consistent"
}

test_registry_private_files_get_mode_600() {
  load_conf --no-stubs
  stub_registry_tools
  local base=$SANDBOX/data/yuppssh f
  _zc_yuppssh_registry_ca $base a.example.io
  stub_cmd docker-credential-s 'read h; echo "{\"Username\":\"u\",\"Secret\":\"s\"}"'
  rehash
  docker_config '{"credsStore":"s"}'
  _zc_yuppssh_registry_creds t $base/registry a.example.io
  for f in $base/ca/ca.key $base/registry/server.key $base/registry/credentials.json; do /bin/chmod 644 $f; done
  _zc_yuppssh_registry_ca $base a.example.io
  _zc_yuppssh_registry_creds t $base/registry a.example.io
  assert_eq "$REPLY" 0 "unchanged"
  for f in $base/ca/ca.key $base/registry/server.key $base/registry/credentials.json; do
    assert_eq "$(/usr/bin/stat -c %a $f)" 600 "$f"
  done
  /bin/chmod 644 $base/registry/credentials.json
  docker_config '{"credsStore":"other-none"}'
  _zc_yuppssh_registry_creds t $base/registry a.example.io 2>/dev/null
  assert_eq "$(/usr/bin/stat -c %a $base/registry/credentials.json)" 600 "rewritten"
  [[ -z $(print $base/registry/*.new.*(N)) ]] || fail "temp files left"
}

test_registry_write_private_is_atomic_and_checked() {
  load_conf --no-stubs
  _zc_yuppssh_write_private $SANDBOX/x secret
  assert_eq "$(<$SANDBOX/x) $(/usr/bin/stat -c %a $SANDBOX/x)" "secret 600"
  _zc_yuppssh_write_private $SANDBOX/no-such-dir/x other
  assert_eq $? 1 "missing dir"
  assert_eq "$(<$SANDBOX/x)" secret "untouched"
  /bin/mkdir $SANDBOX/d
  _zc_yuppssh_write_private $SANDBOX/d other 2>/dev/null
  [[ -z $(print $SANDBOX/x.new.*(N) $SANDBOX/d.new.*(N)) ]] || fail "temp left"
}

test_registry_foreign_pid_is_not_reused_or_killed() {
  load_conf --no-stubs
  stub_registry_tools
  /bin/sleep 30 &!
  local other=$!
  print -r -- $other >| $SANDBOX/yuppssh-registry.pid
  print -r -- 5443 >| $SANDBOX/yuppssh-registry.port
  YUPPSSH_REGISTRIES=a.example.io _zc_yuppssh_registry n 2>/dev/null
  assert_eq "$? $REPLY" "0 5443" "started its own"
  assert_eq "$(wc -l <$SANDBOX/zot.log)" 1 "zot started"
  local mine=$(<$SANDBOX/yuppssh-registry.pid)
  [[ $mine != $other ]] || fail "reused the foreign pid"
  local alive=0
  kill -0 $other 2>/dev/null && alive=1
  kill $other $mine 2>/dev/null
  [[ $alive == 1 ]] || fail "killed the foreign process"
}

# Git cache. The laptop side runs the real python3, git and bin/zc-git-cache;
# HOST is the stub ssh's local sh. XDG_RUNTIME_DIR is the sandbox.
stub_git_cache_tools() {
  stub_proxy_shell
  local t
  for t in python3 git; do /bin/ln -sf $(path=(/usr/bin /bin); whence -p $t) $STUB_BIN/$t; done
  export XDG_DATA_HOME=$SANDBOX/data GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
  unset YUPPSSH_GIT_PORT YUPPSSH_GIT_MIRRORS GIT_SSH_COMMAND
}
free_port() { python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])' }
kill_gitcache() {
  local p
  { p=$(<$SANDBOX/yuppssh-git-cache.pid) } 2>/dev/null && kill $p 2>/dev/null
}

test_gitcache_unset_and_bad_config() {
  load_conf --no-stubs
  stub_git_cache_tools
  local err
  _zc_yuppssh_gitcache n; assert_eq $? 1 unset
  err=$(YUPPSSH_GIT_MIRRORS='git@git.example.com:' YUPPSSH_GIT_PORT=x _zc_yuppssh_gitcache n 2>&1)
  [[ $err == *"n: YUPPSSH_GIT_PORT=x is not a port; git cache off"* ]] || fail "port: $err"
  err=$(YUPPSSH_GIT_MIRRORS='https://git.example.com/;x' _zc_yuppssh_gitcache n 2>&1)
  [[ $err == *"n: YUPPSSH_GIT_MIRRORS: unsupported characters in a prefix; git cache off"* ]] || fail "chars: $err"
  err=$(YUPPSSH_GIT_MIRRORS='nohost' _zc_yuppssh_gitcache n 2>&1)
  [[ $err == *"n: YUPPSSH_GIT_MIRRORS: a prefix has no host"*"git cache off"* ]] || fail "host: $err"
  /bin/rm -f $STUB_BIN/python3
  err=$(YUPPSSH_GIT_MIRRORS='git@git.example.com:' _zc_yuppssh_gitcache n 2>&1)
  [[ $err == *"n: python3 and git (with git http-backend) are needed here; git cache off"* ]] || fail "python3: $err"
}

test_gitcache_lifecycle() {
  load_conf --no-stubs
  stub_git_cache_tools
  local port=$(free_port) pid1 pid2 st=$SANDBOX/yuppssh-git-cache
  export YUPPSSH_GIT_PORT=$port
  YUPPSSH_GIT_MIRRORS='git@git.example.com: https://git.example.com/ file:///srv/up/' _zc_yuppssh_gitcache n || fail "start"
  assert_eq $REPLY $port port
  assert_eq "${(j: :)reply}" 'git.example.com=git@git.example.com: git.example.com=https://git.example.com/ local=file:///srv/up/' keys
  pid1=$(<$st.pid)
  assert_eq $(<$st.port) $port portfile
  [[ -d $XDG_DATA_HOME/yuppssh/git ]] || fail "no cache root"
  YUPPSSH_GIT_MIRRORS='git@git.example.com: https://git.example.com/ file:///srv/up/' _zc_yuppssh_gitcache n || fail "reuse"
  assert_eq $(<$st.pid) $pid1 "same process reused"
  YUPPSSH_GIT_MIRRORS='git@git.example.com:' _zc_yuppssh_gitcache n || fail "restart"
  pid2=$(<$st.pid)
  [[ $pid2 != $pid1 ]] || fail "not restarted for new prefixes"
  kill -0 $pid1 2>/dev/null && fail "old cache still running"
  kill_gitcache
}

test_gitcache_foreign_pid_not_killed() {
  load_conf --no-stubs
  stub_git_cache_tools
  /bin/ln -sf /usr/bin/sleep $STUB_BIN/sleep
  command sleep 30 &!
  local other=$!
  print -r -- $other >| $SANDBOX/yuppssh-git-cache.pid
  print -r -- 1 >| $SANDBOX/yuppssh-git-cache.start
  export YUPPSSH_GIT_PORT=$(free_port)
  YUPPSSH_GIT_MIRRORS='file:///srv/up/' _zc_yuppssh_gitcache n || { kill $other; fail "start" }
  local alive=0
  kill -0 $other 2>/dev/null && alive=1
  kill $other 2>/dev/null; kill_gitcache
  [[ $alive == 1 ]] || fail "killed the foreign process"
}

test_gitcache_failure_to_listen_warns() {
  load_conf --no-stubs
  stub_git_cache_tools
  local port=$(free_port)
  python3 -c 'import socket,time
s = socket.socket(); s.bind(("127.0.0.1", '$port')); s.listen(); time.sleep(20)' &!
  local l=$!
  /bin/sleep 0.5
  local err=$(YUPPSSH_GIT_PORT=$port YUPPSSH_GIT_MIRRORS='file:///srv/up/' _zc_yuppssh_gitcache n 2>&1)
  kill $l
  [[ $err == *"n: the git cache failed to listen on 127.0.0.1:$port"*"git cache off"* ]] || fail "warning: $err"
  [[ ! -e $SANDBOX/yuppssh-git-cache.pid ]] || fail "pidfile left"
}

stub_git_proxy_shell() {
  stub_git_cache_tools
  function _zc_yuppssh_gitcache() { REPLY=5052; reply=(git.example.com=git@git.example.com: git.example.com=https://git.example.com/) }
}

test_gitcache_proxy_shell_forwards_and_sets_git_config() {
  load_conf --no-stubs
  stub_git_proxy_shell
  mkdir -p $SANDBOX/remote
  print -r -- 'export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=user.name GIT_CONFIG_VALUE_0=bashrc' >| $SANDBOX/remote/.bashrc
  export YUPPSSH_GIT_MIRRORS='git@git.example.com: https://git.example.com/'
  local out=$(print -l 'git --version' 'env | grep "^GIT_CONFIG_"' exit | yuppssh-proxy-shell -p 4000 box 2>&1)
  local -a cfg=(${(M)${(f)out}:#GIT_CONFIG_*})
  cfg=(${(o)cfg:#GIT_CONFIG_NOSYSTEM=*})
  assert_eq "${(j:|:)cfg}" 'GIT_CONFIG_COUNT=5|GIT_CONFIG_KEY_0=user.name|GIT_CONFIG_KEY_1=url.http://127.0.0.1:4002/git.example.com/.insteadOf|GIT_CONFIG_KEY_2=url.git@git.example.com:.pushInsteadOf|GIT_CONFIG_KEY_3=url.http://127.0.0.1:4002/git.example.com/.insteadOf|GIT_CONFIG_KEY_4=url.https://git.example.com/.pushInsteadOf|GIT_CONFIG_VALUE_0=bashrc|GIT_CONFIG_VALUE_1=git@git.example.com:|GIT_CONFIG_VALUE_2=git@git.example.com:|GIT_CONFIG_VALUE_3=https://git.example.com/|GIT_CONFIG_VALUE_4=https://git.example.com/' "git config after the bashrc's"
  [[ $out == *"git cache: git@git.example.com: https://git.example.com/ fetch via the cache on "*"(127.0.0.1:4002; pushes go to the real remote; not under sudo)"* ]] || fail "banner: $out"
  [[ $out == *"[yuppssh-proxy] git via https_proxy=http://127.0.0.1:4000; fetches via the git cache on "* ]] || fail "wrapper note: $out"
  [[ $(<$SANDBOX/ssh.log) == *"-R 127.0.0.1:4000:127.0.0.1:4000 -R 127.0.0.1:4002:127.0.0.1:5052 box" ]] || fail "ssh: $(<$SANDBOX/ssh.log)"
}

test_gitcache_proxy_shell_unset_changes_nothing() {
  load_conf --no-stubs
  stub_git_proxy_shell
  function _zc_yuppssh_gitcache() { fail "started the git cache" }
  local out=$(print -l 'git --version' 'echo "N=[${GIT_CONFIG_COUNT-unset}] P=[$_yp_git_port]"' exit | yuppssh-proxy-shell -p 4000 box 2>&1)
  [[ $out == *"N=[unset] P=[]"* && $out != *"git cache"* && $out != *"git cache on"* ]] || fail "output: $out"
  [[ $(<$SANDBOX/ssh.log) == *"-R 127.0.0.1:4000:127.0.0.1:4000 box" ]] || fail "ssh: $(<$SANDBOX/ssh.log)"
}

test_gitcache_proxy_shell_failure_still_opens_shell() {
  load_conf --no-stubs
  stub_git_proxy_shell
  function _zc_yuppssh_gitcache() { return 1 }
  export YUPPSSH_GIT_MIRRORS='git@git.example.com:'
  local out=$(print -l 'echo "N=[${GIT_CONFIG_COUNT-unset}]"' exit | yuppssh-proxy-shell -p 4000 box 2>&1)
  [[ $out == *"N=[unset]"* ]] || fail "shell: $out"
  [[ $(<$SANDBOX/ssh.log) != *4002* ]] || fail "forwarded anyway"
}

test_gitcache_port_too_high_warns() {
  load_conf --no-stubs
  stub_git_proxy_shell
  function _zc_yuppssh_gitcache() { fail "started the git cache" }
  export YUPPSSH_GIT_MIRRORS='git@git.example.com:'
  local out=$(print -l exit | yuppssh-proxy-shell -p 65534 box 2>&1)
  [[ $out == *"yuppssh-proxy-shell: PORT+2 is not a port; git cache off"* ]] || fail "warning: $out"
}

test_gitcache_port_in_use_on_host_drops_only_that_forward() {
  load_conf --no-stubs
  stub_git_proxy_shell
  stub_cmd zot true
  local t
  for t in tr cut; do /bin/ln -sf /usr/bin/$t $STUB_BIN/$t; done
  function _zc_yuppssh_registry() { REPLY=5443 }
  /bin/mkdir -p $SANDBOX/data/yuppssh/ca; print -r -- PEM >| $SANDBOX/data/yuppssh/ca/ca.crt
  export YUPPSSH_GIT_MIRRORS='git@git.example.com:' YUPPSSH_REGISTRIES=registry.example.io
  local p=$(free_port); while (( p > 65000 )); do p=$(free_port); done
  /usr/bin/python3 -c 'import socket,time
s = socket.socket(); s.bind(("127.0.0.1", '$(( p + 2 ))')); s.listen(); time.sleep(20)' &!
  local l=$!
  /bin/sleep 0.5
  function _zc_yuppssh_gitcache() { fail "started the git cache" }
  local out=$(print -l exit | yuppssh-proxy-shell -p $p box 2>&1)
  kill $l
  [[ $out == *"yuppssh-proxy-shell: port $(( p + 2 )) on box is in use; git cache off"* ]] || fail "warning: $out"
  [[ $(<$SANDBOX/ssh.log) == *"-R 127.0.0.1:$(( p + 1 )):127.0.0.1:5443 box" ]] || fail "registry forward lost: $(<$SANDBOX/ssh.log)"
}

test_gitcache_one_probe_for_both_ports() {
  load_conf --no-stubs
  stub_git_proxy_shell
  stub_cmd zot true
  function _zc_yuppssh_registry() { REPLY=5443 }
  /bin/mkdir -p $SANDBOX/data/yuppssh/ca; print -r -- PEM >| $SANDBOX/data/yuppssh/ca/ca.crt
  export YUPPSSH_GIT_MIRRORS='git@git.example.com:' YUPPSSH_REGISTRIES=registry.example.io
  print -l exit | yuppssh-proxy-shell -p 4000 box >/dev/null 2>&1
  local both=$(/usr/bin/grep -c ClearAllForwardings=yes $SANDBOX/ssh-all.log)
  /bin/rm -f $SANDBOX/ssh-all.log
  unset YUPPSSH_GIT_MIRRORS
  print -l exit | yuppssh-proxy-shell -p 4000 box >/dev/null 2>&1
  assert_eq $(/usr/bin/grep -c ClearAllForwardings=yes $SANDBOX/ssh-all.log) $both "extra ssh call for the git port"
}

# End to end: the real cache, a real git and a local file:// upstream stand in
# for the private server; HOST is the stub ssh's local shell, so the cache
# listens on PORT+2 itself instead of through the -R forward.
test_gitcache_end_to_end_clone_via_cache_push_to_origin() {
  load_conf --no-stubs
  stub_git_cache_tools
  /bin/ln -sf $(path=(/usr/bin /bin); whence -p git) $STUB_BIN/git
  local up=$SANDBOX/up port=$(free_port) i
  while (( port > 65000 )); do port=$(free_port); done
  /bin/mkdir -p $up $SANDBOX/work
  git init -q --bare -b main $up/app.git
  git -C $SANDBOX/work init -q -b main app
  print one >| $SANDBOX/work/app/f
  git -C $SANDBOX/work/app add f
  git -C $SANDBOX/work/app commit -qm one
  git -C $SANDBOX/work/app push -q $up/app.git main
  export YUPPSSH_GIT_PORT=$(( port + 2 )) YUPPSSH_GIT_MIRRORS=file://$up/
  local out=$(print -l "cd $SANDBOX && git clone -q file://$up/app.git c && echo CLONED=\$(cat c/f)" \
    'echo ORIGIN=$(git -C c config --get remote.origin.url)' \
    'echo PUSHURL=$(git -C c remote get-url --push origin)' \
    'echo more > c/g; git -C c add g; git -C c commit -qm two; git -C c push -q origin main && echo PUSHED-$((6*7))' \
    exit | yuppssh-proxy-shell -p $port box 2>&1)
  kill_gitcache
  [[ $out == *"CLONED=one"* ]] || fail "clone: $out"
  assert_eq "$(print -r -- $out | /usr/bin/grep -c "^ORIGIN=file://$up/app.git\$")" 1 "stored remote is the original"
  [[ $out == *"PUSHURL=file://$up/app.git"* ]] || fail "push url: $out"
  [[ $out == *PUSHED-42* ]] || fail "push: $out"
  [[ -d $XDG_DATA_HOME/yuppssh/git/local/app.git ]] || fail "clone did not go through the cache"
  assert_eq "$(git -C $up/app.git log --format=%s -1 main)" two "push reached the original"
}

listening() { python3 -c 'import socket,sys; socket.create_connection(("127.0.0.1", int(sys.argv[1])), 2)' $1 2>/dev/null }

test_gitcache_concurrent_launches_leave_one_working_cache() {
  load_conf --no-stubs
  stub_git_cache_tools
  local port=$(free_port) i
  export YUPPSSH_GIT_PORT=$port YUPPSSH_GIT_MIRRORS=file:///srv/up/
  for i in 1 2 3; do
    ( _zc_yuppssh_gitcache n 2>/dev/null; print -r -- $? >| $SANDBOX/rc.$i ) &
  done
  wait
  for i in 1 2 3; do assert_eq "$(<$SANDBOX/rc.$i)" 0 "launch $i status"; done
  local pid=$(<$SANDBOX/yuppssh-git-cache.pid 2>/dev/null)
  local n=$(/usr/bin/pgrep -fc -- "zc-git-cache .*--port $port ")
  [[ -n $pid ]] && kill -0 $pid 2>/dev/null || { /usr/bin/pkill -f -- "zc-git-cache .*--port $port "; fail "pidfile ($pid) names no live process" }
  local up=0; listening $port && up=1
  /usr/bin/pkill -f -- "zc-git-cache .*--port $port "
  assert_eq $n 1 "caches running"
  assert_eq $up 1 "published cache listens"
}

test_gitcache_live_but_not_listening_is_restarted() {
  load_conf --no-stubs
  stub_git_cache_tools
  local port=$(free_port) fake=$SANDBOX/zc-git-cache
  print -r -- $'import time\ntime.sleep(30)' >| $fake
  python3 $fake &!
  local other=$!
  /bin/sleep 0.3
  print -r -- $other >| $SANDBOX/yuppssh-git-cache.pid
  print -r -- $port >| $SANDBOX/yuppssh-git-cache.port
  print -r -- $(_zc_yuppssh_starttime $other) >| $SANDBOX/yuppssh-git-cache.start
  /bin/mkdir -p $XDG_DATA_HOME/yuppssh
  print -r -- 'file:///srv/up/' >| $XDG_DATA_HOME/yuppssh/git-cache.mirrors
  export YUPPSSH_GIT_PORT=$port
  YUPPSSH_GIT_MIRRORS='file:///srv/up/' _zc_yuppssh_gitcache n 2>/dev/null || { kill $other; fail "start" }
  local up=0; listening $port && up=1
  kill $other 2>/dev/null; kill_gitcache
  assert_eq $up 1 "a cache that does not answer was reused"
}

test_gitcache_runs_in_its_own_session() {
  load_conf --no-stubs
  stub_git_cache_tools
  export YUPPSSH_GIT_PORT=$(free_port)
  YUPPSSH_GIT_MIRRORS='file:///srv/up/' _zc_yuppssh_gitcache n || fail "start"
  local pid=$(<$SANDBOX/yuppssh-git-cache.pid) st
  st=$(</proc/$pid/stat); st=(${(s: :)${st##*) }})
  kill_gitcache
  assert_eq $st[4] $pid "session id is the server's own pid"
}

test_gitcache_leading_zero_count_in_bashrc() {
  load_conf --no-stubs
  stub_git_proxy_shell
  mkdir -p $SANDBOX/remote
  print -r -- 'export GIT_CONFIG_COUNT=08' >| $SANDBOX/remote/.bashrc
  export YUPPSSH_GIT_MIRRORS='git@git.example.com:'
  local out=$(print -l 'env | grep "^GIT_CONFIG_COUNT="' exit | yuppssh-proxy-shell -p 4000 box 2>&1)
  [[ $out == *"GIT_CONFIG_COUNT=12"* ]] || fail "count: $out"
  [[ $out != *"value too great"* && $out != *"syntax error"* ]] || fail "bash error: $out"
}

test_gitcache_push_with_explicit_pushurl_goes_to_origin() {
  load_conf --no-stubs
  stub_git_cache_tools
  /bin/ln -sf $(path=(/usr/bin /bin); whence -p git) $STUB_BIN/git
  local up=$SANDBOX/up port=$(free_port)
  while (( port > 65000 )); do port=$(free_port); done
  /bin/mkdir -p $up $SANDBOX/work
  git init -q --bare -b main $up/app.git
  git -C $SANDBOX/work init -q -b main app
  print one >| $SANDBOX/work/app/f
  git -C $SANDBOX/work/app add f
  git -C $SANDBOX/work/app commit -qm one
  git -C $SANDBOX/work/app push -q $up/app.git main
  export YUPPSSH_GIT_PORT=$(( port + 2 )) YUPPSSH_GIT_MIRRORS=file://$up/
  local out=$(print -l "cd $SANDBOX && git clone -q file://$up/app.git c" \
    'git -C c config remote.origin.pushurl file://'$up'/app.git' \
    'echo a > c/a; git -C c add a; git -C c commit -qm explicit' \
    'git -C c push -q origin main && echo PUSH1-$((6*7))' \
    'echo b > c/b; git -C c add b; git -C c commit -qm second' \
    'git -c push.default=simple -C c push -q origin main && echo PUSH2-$((6*7))' \
    'git -C c config --unset remote.origin.pushurl; echo c > c/c; git -C c add c; git -C c commit -qm implicit' \
    'git -C c push -q origin main && echo PUSH3-$((6*7))' \
    'git -C c fetch -q && echo FETCHED-$((6*7))' \
    'echo "BASE=${YUPPSSH_GIT_CONFIG_BASE-unset} N=$GIT_CONFIG_COUNT"' \
    exit | yuppssh-proxy-shell -p $port box 2>&1)
  kill_gitcache
  [[ $out == *PUSH1-42* && $out == *PUSH2-42* && $out == *PUSH3-42* ]] || fail "pushes: $out"
  [[ $out == *FETCHED-42* ]] || fail "fetch: $out"
  [[ $out == *"BASE=0 N=2"* ]] || fail "wrapper left the shell's config changed: $out"
  assert_eq "$(git -C $up/app.git log --format=%s -1 main)" implicit "push reached the original"
}

# Under a terminal with job control (an interactive zsh puts a background job
# in its own process group, where setsid() fails) the server must still get
# its own session and no controlling tty.
test_gitcache_detaches_under_job_control() {
  load_conf --no-stubs
  stub_git_cache_tools
  export YUPPSSH_GIT_PORT=$(free_port) YUPPSSH_GIT_MIRRORS=file:///srv/up/
  print -r -- "source $CONF; _zc_yuppssh_gitcache n; print -r -- rc=\$?" >| $SANDBOX/drv.zsh
  python3 -c 'import pty,sys; pty.spawn(sys.argv[1:])' $ZSH_BIN -fi $SANDBOX/drv.zsh </dev/null >$SANDBOX/drv.out 2>&1
  local pid=$(<$SANDBOX/yuppssh-git-cache.pid) st
  st=$(</proc/$pid/stat); st=(${(s: :)${st##*) }})
  kill_gitcache
  assert_eq $st[4] $pid "session id"
  assert_eq $st[5] 0 "controlling tty"
}

test_gitcache_health_token_required_for_reuse() {
  load_conf --no-stubs
  stub_git_cache_tools
  local port=$(free_port) fake=$SANDBOX/zc-git-cache
  print -r -- $'import socket, time\ns = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)\ns.bind(("127.0.0.1", '$port$')); s.listen()\nwhile True:\n    c, _ = s.accept(); c.close()' >| $fake
  python3 $fake &!
  local other=$!
  /bin/sleep 0.4
  print -r -- $other >| $SANDBOX/yuppssh-git-cache.pid
  print -r -- $port >| $SANDBOX/yuppssh-git-cache.port
  print -r -- $(_zc_yuppssh_starttime $other) >| $SANDBOX/yuppssh-git-cache.start
  print -r -- tok >| $SANDBOX/yuppssh-git-cache.token
  /bin/mkdir -p $XDG_DATA_HOME/yuppssh
  print -r -- 'file:///srv/up/' >| $XDG_DATA_HOME/yuppssh/git-cache.mirrors
  export YUPPSSH_GIT_PORT=$port
  YUPPSSH_GIT_MIRRORS='file:///srv/up/' _zc_yuppssh_gitcache n 2>/dev/null || { kill $other; fail "start" }
  local now=$(<$SANDBOX/yuppssh-git-cache.pid) alive=0
  kill -0 $other 2>/dev/null && alive=1
  kill $other 2>/dev/null
  local body=$(/usr/bin/curl -s http://127.0.0.1:$port/.yuppssh/health)
  kill_gitcache
  assert_eq $alive 0 "listener that fails the health check kept"
  [[ $now != $other && $body == *"\"pid\": $now,"* ]] || fail "not replaced by a real cache: $now $body"
}

test_gitcache_state_dir_fallback_is_private() {
  load_conf --no-stubs
  stub_git_cache_tools
  unset XDG_RUNTIME_DIR
  export TMPDIR=$SANDBOX/tmp YUPPSSH_GIT_PORT=$(free_port)
  /bin/mkdir -p $TMPDIR
  local d=$TMPDIR/yuppssh-$UID
  YUPPSSH_GIT_MIRRORS='file:///srv/up/' _zc_yuppssh_gitcache n || fail "start"
  [[ -e $d/yuppssh-git-cache.pid ]] || fail "state not in $d"
  assert_eq "$(/usr/bin/stat -c %a $d)" 700 mode
  kill $(<$d/yuppssh-git-cache.pid)
  /bin/chmod 755 $d
  local err=$(YUPPSSH_GIT_MIRRORS='file:///srv/up/' _zc_yuppssh_gitcache n 2>&1)
  [[ $err == *"n: $d is not a private directory of yours; git cache off"* ]] || fail "loose mode: $err"
}

test_gitcache_unready_child_is_killed() {
  load_conf --no-stubs
  stub_git_cache_tools
  # a "server" that records its pid and never becomes ready
  local bin=$SANDBOX/bin2; /bin/mkdir -p $bin
  print -r -- $'import os, sys, time\nr = sys.argv[sys.argv.index("--ready") + 1]\nopen(r + ".pid", "w").write(str(os.getpid()))\ntime.sleep(60)' >| $bin/zc-git-cache
  _zc_remote_bin=$bin
  export YUPPSSH_GIT_PORT=$(free_port) YUPPSSH_GIT_READY_TIMEOUT=1
  local err=$(YUPPSSH_GIT_MIRRORS='file:///srv/up/' _zc_yuppssh_gitcache n 2>&1)
  [[ $err == *"git cache off"* ]] || fail "warning: $err"
  local left=$(/usr/bin/pgrep -fc -- "$bin/zc-git-cache")
  /usr/bin/pkill -f -- "$bin/zc-git-cache"
  assert_eq $left 0 "unready child left running"
  [[ ! -e $SANDBOX/yuppssh-git-cache.pid ]] || fail "state published"
}

test_gitcache_push_option_values_and_appended_config() {
  load_conf --no-stubs
  stub_git_cache_tools
  /bin/ln -sf $(path=(/usr/bin /bin); whence -p git) $STUB_BIN/git
  local up=$SANDBOX/up alt=$SANDBOX/alt port=$(free_port)
  while (( port > 65000 )); do port=$(free_port); done
  /bin/mkdir -p $up $alt $SANDBOX/work
  git init -q --bare -b main $up/app.git
  git init -q --bare -b main $alt/app.git
  git -C $SANDBOX/work init -q -b main app
  print one >| $SANDBOX/work/app/f
  git -C $SANDBOX/work/app add f
  git -C $SANDBOX/work/app commit -qm one
  git -C $SANDBOX/work/app push -q $up/app.git main
  export YUPPSSH_GIT_PORT=$(( port + 2 )) YUPPSSH_GIT_MIRRORS=file://$up/
  local out=$(print -l "cd $SANDBOX && git clone -q file://$up/app.git c" \
    'git -C c config remote.origin.pushurl file://'$up'/app.git' \
    'echo a > c/a; git -C c add a; git -C c commit -qm spaced' \
    'git -C c --attr-source HEAD push -q origin main && echo PUSH1-$((6*7))' \
    'echo b > c/b; git -C c add b; git -C c commit -qm appended' \
    'n=$GIT_CONFIG_COUNT; export GIT_CONFIG_COUNT=$((n+1)) GIT_CONFIG_KEY_$n=url.file://'$alt'/.insteadOf GIT_CONFIG_VALUE_$n=file://'$up'/' \
    'git -C c push -q origin main && echo PUSH2-$((6*7))' \
    exit | yuppssh-proxy-shell -p $port box 2>&1)
  kill_gitcache
  [[ $out == *PUSH1-42* ]] || fail "--attr-source push: $out"
  [[ $out == *PUSH2-42* ]] || fail "push with appended config: $out"
  assert_eq "$(git -C $alt/app.git log --format=%s -1 main 2>/dev/null)" appended "the shell's own insteadOf survived the push"
}

test_gitcache_port_with_leading_zero() {
  load_conf --no-stubs
  stub_git_cache_tools
  local port=$(free_port)
  export YUPPSSH_GIT_PORT=0$port
  YUPPSSH_GIT_MIRRORS='file:///srv/up/' _zc_yuppssh_gitcache n || fail "start"
  assert_eq $REPLY $port "canonical port"
  assert_eq $(<$SANDBOX/yuppssh-git-cache.port) $port portfile
  kill_gitcache
}

test_gitcache_port_taken_warning_says_how_to_find_it() {
  load_conf --no-stubs
  stub_git_cache_tools
  local port=$(free_port)
  python3 -c 'import socket,time
s = socket.socket(); s.bind(("127.0.0.1", '$port')); s.listen(); time.sleep(20)' &!
  local l=$!
  /bin/sleep 0.5
  local err=$(YUPPSSH_GIT_PORT=$port YUPPSSH_GIT_MIRRORS='file:///srv/up/' _zc_yuppssh_gitcache n 2>&1)
  kill $l
  [[ $err == *"ss -ltnp 'sport = :$port'"* && $err == *"pkill -f 'zc-git-cache .*--port $port'"* ]] || fail "hint: $err"
}

test_help_mentions_git_and_registry_variables() {
  load_conf --no-stubs
  local out=$(yuppssh-proxy-shell --help)
  [[ $out == *YUPPSSH_GIT_MIRRORS* && $out == *YUPPSSH_GIT_PORT* && $out == *YUPPSSH_REGISTRIES* ]] || fail "help: $out"
}

# yuppssh-cache. Real git, python3, curl, zc-git-cache (a file:// upstream
# with a relative submodule) and real zot for images.
stub_cache_tools() {
  stub_git_cache_tools
  local t
  for t in curl mktemp head rm du openssl jq wc basename dirname sed cat uname expr; do
    /bin/ln -sf $(path=(/usr/bin /bin); whence -p $t) $STUB_BIN/$t
  done
  export DOCKER_CONFIG=$SANDBOX/docker
  /bin/mkdir -p $DOCKER_CONFIG
  rehash
}

test_cache_resolve_relative_submodule_urls() {
  load_conf --no-stubs
  assert_eq "$(_zc_yuppssh_cache_resolve git@h.example:grp/app.git ../lib.git)" "git@h.example:grp/lib.git" scp
  assert_eq "$(_zc_yuppssh_cache_resolve git@h.example:grp/sub/app.git ../../x/y.git)" "git@h.example:grp/x/y.git" scp-up2
  assert_eq "$(_zc_yuppssh_cache_resolve https://h.example/grp/app.git ./lib.git)" "https://h.example/grp/app.git/lib.git" https-dot
  assert_eq "$(_zc_yuppssh_cache_resolve https://h.example/grp/app ../lib)" "https://h.example/grp/lib" https
  assert_eq "$(_zc_yuppssh_cache_resolve file:///srv/up/app.git ../lib.git)" "file:///srv/up/lib.git" file
  assert_eq "$(_zc_yuppssh_cache_resolve https://h.example/grp/app.git https://o.example/z.git)" "https://o.example/z.git" absolute
}

test_cache_git_mirrors_submodules_and_reports_unknown() {
  load_conf --no-stubs
  stub_cache_tools
  local up=$SANDBOX/up r
  /bin/mkdir -p $up $SANDBOX/work
  for r in lib app; do git init -q --bare -b main $up/$r.git; done
  git -C $SANDBOX/work init -q -b main lib
  print one >| $SANDBOX/work/lib/f
  git -C $SANDBOX/work/lib add f
  git -C $SANDBOX/work/lib commit -qm lib1
  git -C $SANDBOX/work/lib push -q $up/lib.git main
  git -C $SANDBOX/work init -q -b main app
  print a >| $SANDBOX/work/app/a
  git -C $SANDBOX/work/app add a
  git -C $SANDBOX/work/app commit -qm app1
  git -c protocol.file.allow=always -C $SANDBOX/work/app submodule -q add $up/lib.git lib
  git -C $SANDBOX/work/app config -f .gitmodules submodule.lib.url ../lib.git
  git -C $SANDBOX/work/app add -A
  git -C $SANDBOX/work/app commit -qm sub
  git -C $SANDBOX/work/app push -q $up/app.git main
  export YUPPSSH_GIT_PORT=$(free_port) YUPPSSH_GIT_MIRRORS=file://$up/
  local out rc
  out=$(yuppssh-cache git file://$up/app.git 2>&1); rc=$?
  assert_eq $rc 0 "rc: $out"
  [[ $out == *"ok    file://$up/app.git"* && $out == *"ok    file://$up/lib.git"* ]] || { kill_gitcache; fail "out: $out" }
  assert_eq "$(print -r -- $out | /usr/bin/grep -c '^ok ')" 2 "each once"
  [[ -d $XDG_DATA_HOME/yuppssh/git/local/lib.git ]] || { kill_gitcache; fail "submodule not mirrored" }
  # a repeat and a duplicate argument do not repeat work
  out=$(yuppssh-cache git file://$up/app.git file://$up/app.git 2>&1)
  assert_eq "$(print -r -- $out | /usr/bin/grep -c '^ok .*app.git')" 1 "deduped"
  local st=$(yuppssh-cache status 2>&1)
  kill_gitcache
  [[ $st == *"git cache: up, 127.0.0.1:$YUPPSSH_GIT_PORT"* && $st == *"local/app  fetched 20"* && $st == *"local/lib  fetched 20"* ]] || fail "status: $st"
  out=$(YUPPSSH_GIT_MIRRORS=file://$up/ yuppssh-cache git https://other.example/x.git 2>&1); rc=$?
  kill_gitcache
  assert_eq $rc 1 "unknown rc"
  [[ $out == *"skip  https://other.example/x.git (not under YUPPSSH_GIT_MIRRORS)"* ]] || fail "unknown: $out"
}

test_cache_git_and_image_need_their_variables() {
  load_conf --no-stubs
  stub_cache_tools
  local err
  err=$(yuppssh-cache git x 2>&1); assert_eq $? 1 "git rc"
  [[ $err == *"YUPPSSH_GIT_MIRRORS is empty"* ]] || fail "git: $err"
  err=$(yuppssh-cache image r.example/x 2>&1); assert_eq $? 1 "image rc"
  [[ $err == *"YUPPSSH_REGISTRIES is empty"* ]] || fail "image: $err"
  err=$(YUPPSSH_REGISTRIES=a.example.io yuppssh-cache image b.example.io/x 2>&1); assert_eq $? 1 "foreign rc"
  [[ $err == *"b.example.io/x is not on a registry in YUPPSSH_REGISTRIES"* ]] || fail "foreign: $err"
  yuppssh-cache bogus 2>/dev/null; assert_eq $? 2 "bad command"
  yuppssh-cache git 2>/dev/null; assert_eq $? 2 "no urls"
  yuppssh-cache image 2>/dev/null; assert_eq $? 2 "no refs"
}

test_cache_status_when_down() {
  load_conf --no-stubs
  stub_cache_tools
  local out=$(YUPPSSH_REGISTRIES=a.example.io YUPPSSH_GIT_MIRRORS='git@g.example:' yuppssh-cache 2>&1)
  [[ $out == *"registry cache: down, 127.0.0.1:5443, for a.example.io, -"* ]] || fail "registry: $out"
  [[ $out == *"git cache: down, 127.0.0.1:5052, for git@g.example:, -"* ]] || fail "git: $out"
  out=$(YUPPSSH_GIT_MIRRORS='git@g.example: https://g.example/' yuppssh-cache 2>&1)
  [[ $out == *"git cache: down, 127.0.0.1:5052, for git@g.example:, https://g.example/, -"* ]] || fail "two prefixes: $out"
}

# Push a two-platform image index to the plain-http upstream zot at PORT as
# NAME:TAG; prints nothing.
push_test_image() {
  python3 - $1 $2 $3 ${4:-plain} <<'EOF'
import hashlib, http.client, json, sys
port, name, tag, mode = int(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4]
def put(path, data, ctype):
    c = http.client.HTTPConnection("127.0.0.1", port)
    c.request("PUT", path, body=data, headers={"Content-Type": ctype})
    r = c.getresponse(); r.read()
    assert r.status in (201, 202), (path, r.status)
def blob(data):
    d = "sha256:" + hashlib.sha256(data).hexdigest()
    c = http.client.HTTPConnection("127.0.0.1", port)
    c.request("POST", "/v2/%s/blobs/uploads/?digest=%s" % (name, d), body=data, headers={"Content-Type": "application/octet-stream"})
    r = c.getresponse(); r.read()
    assert r.status in (201, 202), r.status
    if r.status == 202:
        loc = r.getheader("Location")
        c = http.client.HTTPConnection("127.0.0.1", port)
        c.request("PUT", loc + ("&" if "?" in loc else "?") + "digest=" + d, body=data, headers={"Content-Type": "application/octet-stream"})
        r = c.getresponse(); r.read(); assert r.status == 201, r.status
    return {"digest": d, "size": len(data)}
M = "application/vnd.oci.image.manifest.v1+json"
descs = []
for arch in ("amd64", "arm64"):
    cfg = blob(json.dumps({"architecture": arch, "os": "linux", "rootfs": {"type": "layers", "diff_ids": []}}).encode())
    cfg["mediaType"] = "application/vnd.oci.image.config.v1+json"
    lay = blob(("layer " + arch).encode() * 100)
    lay["mediaType"] = "application/vnd.oci.image.layer.v1.tar"
    m = json.dumps({"schemaVersion": 2, "mediaType": M, "config": cfg, "layers": [lay]}).encode()
    put("/v2/%s/manifests/%s" % (name, hashlib.sha256(m).hexdigest().join(["sha256:", ""])), m, M)
    descs.append({"mediaType": M, "digest": "sha256:" + hashlib.sha256(m).hexdigest(), "size": len(m), "platform": {"os": "linux", "architecture": arch}})
I = "application/vnd.oci.image.index.v1+json"
descs.append({"mediaType": M, "digest": descs[0]["digest"], "size": descs[0]["size"], "platform": {"os": "unknown", "architecture": "unknown"}})
idx = json.dumps({"schemaVersion": 2, "mediaType": I, "manifests": descs}).encode()
def pushblob(data, ctype):
    return dict(blob(data), mediaType=ctype)
def pushman(cfgtype, cfgdata, **extra):
    cfg = pushblob(cfgdata, cfgtype)
    m = json.dumps({"schemaVersion": 2, "mediaType": M, "config": cfg, "layers": []}).encode()
    dg = "sha256:" + hashlib.sha256(m).hexdigest()
    put("/v2/%s/manifests/%s" % (name, dg), m, M)
    return dict({"mediaType": M, "digest": dg, "size": len(m)}, **extra)
if mode == "labelednest":
    inner = json.dumps({"schemaVersion": 2, "mediaType": I, "manifests": [dict(descs[1], platform={"os": "linux", "architecture": "arm64", "variant": "v8"})]}).encode()
    idg = "sha256:" + hashlib.sha256(inner).hexdigest()
    put("/v2/%s/manifests/%s" % (name, idg), inner, I)
    idx = json.dumps({"schemaVersion": 2, "mediaType": I, "manifests": [{"mediaType": I, "digest": idg, "size": len(inner), "platform": {"os": "linux", "architecture": "arm64"}}]}).encode()
if mode == "artifact":
    art = pushman("application/vnd.example.opaque.v1+json", b"opaque")
    idx = json.dumps({"schemaVersion": 2, "mediaType": I, "manifests": [art, descs[1]]}).encode()
if mode == "unlabeled":
    for dd in descs[:2]:
        dd.pop("platform")
    idx = json.dumps({"schemaVersion": 2, "mediaType": I, "manifests": descs[:1]}).encode()
if mode == "nested":
    put("/v2/%s/manifests/sha256:%s" % (name, hashlib.sha256(idx).hexdigest()), idx, I)
    idx = json.dumps({"schemaVersion": 2, "mediaType": I, "manifests": [{"mediaType": I, "digest": "sha256:" + hashlib.sha256(idx).hexdigest(), "size": len(idx)}]}).encode()
put("/v2/%s/manifests/%s" % (name, tag), idx, I)
EOF
}

# start_image_cache: upstream zot (plain http, $UPPORT) and the TLS cache zot
# ($CP) registered as _zc_yuppssh_registry would; sets UPPID CPID CA.
start_image_cache() {
  local base=$SANDBOX/data/yuppssh n
  UPPORT=$(free_port) CP=$(free_port) CA=$base/ca/ca.crt
  /bin/mkdir -p $SANDBOX/upstream
  print -r -- '{"distSpecVersion":"1.1.1","storage":{"rootDirectory":"'$SANDBOX'/upstream"},"http":{"address":"127.0.0.1","port":"'$UPPORT'"},"log":{"level":"error"}}' >| $SANDBOX/upstream.json
  $REAL_ZOT serve $SANDBOX/upstream.json </dev/null >/dev/null 2>&1 &!
  UPPID=$!
  for n in {1..50}; do /usr/bin/curl -sf http://127.0.0.1:$UPPORT/v2/ >/dev/null && break; /bin/sleep 0.1; done
  _zc_yuppssh_registry_ca $base reg.example.io
  /bin/mkdir -p $base/registry
  _zc_yuppssh_registry_config $base/registry $CP reg.example.io |
    /usr/bin/sed 's|https://reg.example.io|http://127.0.0.1:'$UPPORT'|; s|"tlsVerify": true|"tlsVerify": false|; /credentialsFile/d' >| $base/registry/zot.json
  $REAL_ZOT serve $base/registry/zot.json </dev/null >/dev/null 2>&1 &!
  CPID=$!
  print -r -- $CPID >| $SANDBOX/yuppssh-registry.pid
  print -r -- $CP >| $SANDBOX/yuppssh-registry.port
  print -r -- $(_zc_yuppssh_starttime $CPID) >| $SANDBOX/yuppssh-registry.start
  for n in {1..50}; do /usr/bin/curl -sf --cacert $CA --resolve reg.example.io:$CP:127.0.0.1 https://reg.example.io:$CP/v2/ >/dev/null && break; /bin/sleep 0.1; done
  export YUPPSSH_REGISTRIES=reg.example.io
  function _zc_yuppssh_registry() { REPLY=$CP }
}

test_cache_image_pulls_index_manifests_and_blobs_through_tls_zot() {
  [[ -x $REAL_ZOT && -x /usr/bin/curl && -x /usr/bin/python3 && -x /usr/bin/openssl ]] || { print -u2 "    (skipped: no zot, curl, python3 or openssl)"; return 0 }
  load_conf --no-stubs
  stub_cache_tools
  start_image_cache
  push_test_image $UPPORT team/app 1.0 || { kill $UPPID $CPID; fail "push" }
  local out rc
  out=$(yuppssh-cache image --platform linux/arm64 reg.example.io/team/app:1.0 2>&1); rc=$?
  local st=$(_zc_yuppssh_cache_status 2>&1)
  # cold cache: upstream gone (before anything but the filtered prefill ran), every object still comes from the cache
  kill $UPPID
  /bin/sleep 0.3
  local cold=$(python3 - $CP $CA <<'EOF'
import hashlib, json, socket, ssl, sys, http.client
port, ca = int(sys.argv[1]), sys.argv[2]
ctx = ssl.create_default_context(cafile=ca)
def get(path):
    raw = socket.create_connection(("127.0.0.1", port), timeout=20)
    c = http.client.HTTPSConnection("reg.example.io", timeout=20)
    c.sock = ctx.wrap_socket(raw, server_hostname="reg.example.io")
    c.request("GET", path, headers={"Accept": "application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json"})
    r = c.getresponse(); b = r.read()
    assert r.status == 200, (path, r.status)
    return b
idx = json.loads(get("/v2/team/app/manifests/1.0"))
arm = [d for d in idx["manifests"] if d["platform"]["architecture"] == "arm64"][0]
raw = get("/v2/team/app/manifests/" + arm["digest"])
assert "sha256:" + hashlib.sha256(raw).hexdigest() == arm["digest"], "manifest digest"
n = 0
for d in [json.loads(raw)["config"]] + json.loads(raw)["layers"]:
    b = get("/v2/team/app/blobs/" + d["digest"])
    assert len(b) == d["size"] and "sha256:" + hashlib.sha256(b).hexdigest() == d["digest"], d
    n += 1
print("COLD-OK", n)
EOF
  2>&1)
  local out2 rc2
  out2=$(yuppssh-cache image reg.example.io/team/missing 2>&1); rc2=$?
  kill $CPID
  assert_eq $rc 0 "rc: $out"
  [[ $out == *"team/app:1.0"* && $out == *"linux/arm64"* && $out != *"linux/amd64"* ]] || fail "platform filter: $out"
  [[ $out == *"skipped 1 unknown/unknown"* ]] || fail "attestation count: $out"
  assert_eq "$(print -r -- $out | /usr/bin/grep -c '^ *ok ')" 2 "config + layer: $out"
  [[ $cold != *amd64* ]] || fail "cold: $cold"
  [[ $out != *FAIL* ]] || fail "failure: $out"
  [[ $st == *"registry cache: up, 127.0.0.1:$CP"* && $st == *"team/app 1.0"* ]] || fail "status: $st"
  assert_eq $rc2 1 "missing image rc"
  [[ $out2 == *"FAIL manifest"* ]] || fail "a failure: $out2"
  [[ $cold == *"COLD-OK 2"* ]] || fail "cold cache: $cold"
}

test_cache_image_platform_must_match_and_nested_indexes_are_followed() {
  [[ -x $REAL_ZOT && -x /usr/bin/curl && -x /usr/bin/python3 && -x /usr/bin/openssl ]] || { print -u2 "    (skipped)"; return 0 }
  load_conf --no-stubs
  stub_cache_tools
  start_image_cache
  push_test_image $UPPORT team/app 1.0 || { kill $UPPID $CPID; fail "push" }
  push_test_image $UPPORT team/nest 1.0 nested || { kill $UPPID $CPID; fail "push nested" }
  local none nested rc1 rc2
  none=$(yuppssh-cache image --platform linux/s390x reg.example.io/team/app:1.0 2>&1); rc1=$?
  nested=$(yuppssh-cache image --platform linux/arm64 reg.example.io/team/nest:1.0 2>&1); rc2=$?
  kill $UPPID $CPID
  assert_eq $rc1 1 "no platform match is a failure"
  [[ $none == *"no image matches platform linux/s390x"* ]] || fail "msg: $none"
  assert_eq $rc2 0 "nested rc: $nested"
  [[ $nested == *"linux/arm64"* && $nested != *"linux/amd64"* && $nested == *"skipped 1 unknown/unknown"* ]] || fail "nested: $nested"
  assert_eq "$(print -r -- $nested | /usr/bin/grep -c '^ *ok ')" 2 "nested blobs"
}

test_cache_prefetch_blob_size_and_digest_are_checked() {
  load_conf --no-stubs
  stub_cache_tools
  local out=$(python3 - <<EOF 2>&1
import hashlib
src = open("$REPO_DIR/bin/zc-registry-prefetch").read().replace("\nmain()\n", "\n")
g = {}
exec(compile(src, "p", "exec"), g)
good = b"hello"
d = "sha256:" + hashlib.sha256(good).hexdigest()
class C:
    def __init__(s, body): s.body = body
    def get(s, path, headers=None, sink=None):
        return 200, (len(s.body), hashlib.sha256(s.body).hexdigest())
print("good", g["blob"](C(good), "r", {"digest": d, "size": 5}, ""))
print("short", g["blob"](C(good[:3]), "r", {"digest": d, "size": 5}, ""))
print("bad", g["blob"](C(b"HELLO"), "r", {"digest": d, "size": 5}, ""))
EOF
)
  [[ $out == *"good True"* && $out == *"short False"* && $out == *"short/long read: 3 of 5"* && $out == *"bad False"* && $out == *"digest mismatch"* ]] || fail "$out"
}

test_cache_status_reports_registry_inventory_errors() {
  load_conf --no-stubs
  stub_cache_tools
  local base=$SANDBOX/data/yuppssh
  /bin/mkdir -p $base/ca $base/registry
  print x >| $base/ca/ca.crt
  /bin/sleep 30 &!
  local sp=$!
  print -r -- $sp >| $SANDBOX/yuppssh-registry.pid
  print -r -- 9 >| $SANDBOX/yuppssh-registry.port
  function _zc_yuppssh_is_zot() { true }
  local out=$(YUPPSSH_REGISTRIES=a.example.io _zc_yuppssh_cache_status 2>&1)
  kill $sp
  [[ $out == *"registry cache: up, 127.0.0.1:9"* && $out == *"cannot list cached images:"* ]] || fail "status: $out"
}

# mk_up NAME [FILES...]: bare $SANDBOX/up/NAME.git with one commit holding
# the files FILE=CONTENT.
mk_up() {
  local n=$1 f w=$SANDBOX/work/$1
  shift
  /bin/mkdir -p $SANDBOX/up $w
  git init -q --bare -b main "$SANDBOX/up/$n.git"
  git -C $w init -q -b main
  print x >| $w/x
  for f in "$@"; do print -r -- "${f#*=}" >| $w/${f%%=*}; done
  git -C $w add -A
  git -C $w commit -qm c
  git -C $w push -q "$SANDBOX/up/$n.git" main
}

test_cache_git_redacts_credentials_handles_spaces_and_bad_gitmodules() {
  load_conf --no-stubs
  stub_cache_tools
  local up=$SANDBOX/up
  mk_up 'my lib'
  mk_up app '.gitmodules=[submodule "a"]
	path = a
	url = ../my lib.git
[submodule "b"]
	path = b
	url = https://user:s3cret@h.example/x.git'
  mk_up bad '.gitmodules=[submodule "a'
  export YUPPSSH_GIT_PORT=$(free_port) YUPPSSH_GIT_MIRRORS=file://$up/
  local out rc
  out=$(yuppssh-cache git file://$up/app.git 2>&1); rc=$?
  local out2 rc2
  out2=$(yuppssh-cache git file://$up/bad.git 2>&1); rc2=$?
  local out3=$(YUPPSSH_GIT_MIRRORS="https://user:s3cret@h.example/ file://$up/" yuppssh-cache status 2>&1)
  kill_gitcache
  [[ $out != *s3cret* && $out2 != *s3cret* && $out3 != *s3cret* ]] || fail "password leaked: $out $out3"
  [[ $out == *"ok    file://$up/my lib.git"* ]] || fail "space url not mirrored: $out"
  [[ $out == *"skip  https://h.example/x.git (not under"* ]] || fail "redacted skip: $out"
  assert_eq $rc 1 "skip rc"
  assert_eq $rc2 1 "bad .gitmodules rc"
  [[ $out2 == *"bad .gitmodules on main"* ]] || fail "malformed: $out2"
  [[ $out3 == *"for https://h.example/"* ]] || fail "status prefix: $out3"
}

test_cache_git_stale_upstream_fails() {
  load_conf --no-stubs
  stub_cache_tools
  local up=$SANDBOX/up
  mk_up app
  export YUPPSSH_GIT_PORT=$(free_port) YUPPSSH_GIT_MIRRORS=file://$up/ YUPPSSH_GIT_FETCH_INTERVAL=0.1
  local out rc
  out=$(yuppssh-cache git file://$up/app.git 2>&1); rc=$?
  assert_eq $rc 0 "first: $out"
  /bin/mv $up $SANDBOX/up.gone
  /bin/sleep 0.3
  out=$(yuppssh-cache git file://$up/app.git 2>&1); rc=$?
  kill_gitcache
  assert_eq $rc 1 "stale rc"
  [[ $out == *"stale: upstream unreachable"* ]] || fail "stale: $out"
}

test_cache_image_unlabeled_leaf_platform_comes_from_its_config() {
  [[ -x $REAL_ZOT && -x /usr/bin/curl && -x /usr/bin/python3 && -x /usr/bin/openssl ]] || { print -u2 "    (skipped)"; return 0 }
  load_conf --no-stubs
  stub_cache_tools
  start_image_cache
  push_test_image $UPPORT team/un 1.0 unlabeled || { kill $UPPID $CPID; fail "push" }
  local no yes rc1 rc2
  no=$(yuppssh-cache image --platform linux/arm64 reg.example.io/team/un:1.0 2>&1); rc1=$?
  yes=$(yuppssh-cache image --platform linux/amd64 reg.example.io/team/un:1.0 2>&1); rc2=$?
  kill $UPPID $CPID
  assert_eq $rc1 1 "unlabeled amd64 leaf is not arm64: $no"
  [[ $no == *"no image matches platform linux/arm64"* ]] || fail "msg: $no"
  assert_eq $rc2 0 "amd64 rc: $yes"
  [[ $yes == *"linux/amd64"* ]] || fail "amd64: $yes"
}

test_cache_prefetch_retry_starts_with_a_fresh_hash_and_count() {
  load_conf --no-stubs
  stub_cache_tools
  local out=$(python3 - <<EOF 2>&1
import hashlib, types
src = open("$REPO_DIR/bin/zc-registry-prefetch").read().replace("\nmain()\n", "\n")
g = {}
exec(compile(src, "p", "exec"), g)
body = b"0123456789" * 10
calls = []
class R:
    status = 200
    def __init__(s, reset): s.reset, s.chunks = reset, [body[:40], body[40:]]
    def read(s, n=None):
        if not s.chunks: return b""
        c = s.chunks.pop(0)
        if s.reset and not s.chunks: raise ConnectionResetError("mid-stream")
        return c
class Conn:
    def __init__(s, *a, **k): pass
    def request(s, *a, **k): pass
    def getresponse(s):
        calls.append(1); return R(len(calls) == 1)
g["http"].client.HTTPSConnection = Conn
g["socket"] = types.SimpleNamespace(create_connection=lambda *a, **k: object())
c = g["Client"].__new__(g["Client"])
c.port, c.server, c.conn = 1, "x", None
c.ctx = types.SimpleNamespace(wrap_socket=lambda raw, server_hostname=None: raw)
d = "sha256:" + hashlib.sha256(body).hexdigest()
print("result", g["blob"](c, "r", {"digest": d, "size": len(body)}, ""), len(calls))
EOF
)
  [[ $out == *"result True 2"* && $out == *"ok  "* ]] || fail "$out"
}

test_cache_status_reports_a_failing_tag_listing() {
  [[ -x $REAL_ZOT && -x /usr/bin/curl && -x /usr/bin/python3 && -x /usr/bin/openssl ]] || { print -u2 "    (skipped)"; return 0 }
  load_conf --no-stubs
  stub_cache_tools
  local out=$(python3 - <<EOF 2>&1
import json
src = open("$REPO_DIR/bin/zc-registry-prefetch").read().replace("\nmain()\n", "\n")
g = {}
exec(compile(src, "p", "exec"), g)
class C:
    def __init__(s, *a): pass
    def get(s, path, headers=None, sink=False):
        if path.startswith("/v2/_catalog"): return 200, json.dumps({"repositories": ["a", "b"]}).encode()
        if path == "/v2/a/tags/list": return 200, json.dumps({"tags": ["1"]}).encode()
        return 500, b""
g["Client"] = C
import sys
sys.argv = ["x", "--port", "1", "--cacert", "x", "--server", "x", "--list"]
try:
    g["main"]()
except SystemExit as e:
    print("exit", e.code)
EOF
)
  [[ $out == *"a 1"* && $out == *"b (tags: HTTP 500)"* && $out == *"exit 1"* ]] || fail "$out"
}

# mirror_of NAME: a --mirror clone of $SANDBOX/up/NAME.git as the cache keeps it.
mirror_of() {
  local d=$XDG_DATA_HOME/yuppssh/git/local
  /bin/mkdir -p ${d:h}/local
  git clone -q --mirror "$SANDBOX/up/$1.git" "$d/$1.git"
}

# A curl that always answers refresh with ok and logs its arguments.
stub_refresh_curl() {
  stub_cmd curl 'for a; do [ "$p" = -o ] && o=$a; p=$a; done; echo "$@" >> '$SANDBOX'/curl.log; echo ok > "$o"; printf 200'
}

test_cache_git_unreadable_tree_is_an_error_not_no_submodules() {
  load_conf --no-stubs
  stub_cache_tools
  mk_up app
  mirror_of app
  stub_refresh_curl
  local gd=$XDG_DATA_HOME/yuppssh/git/local/app.git
  local c=$(print -r -- $'tree 0000000000000000000000000000000000000001\nauthor a <a@b> 1 +0000\ncommitter a <a@b> 1 +0000\n\nbroken' | git -C $gd hash-object -t commit -w --literally --stdin)
  git -C $gd update-ref refs/heads/broken $c
  local out rc
  out=$(YUPPSSH_GIT_MIRRORS=file://$SANDBOX/up/ _zc_yuppssh_cache_git 1 file://$SANDBOX/up/app.git 2>&1); rc=$?
  assert_eq $rc 1 "rc: $out"
  [[ $out == *"cannot read broken"* ]] || fail "msg: $out"
}

test_cache_git_url_path_is_fully_encoded_and_globbing_off() {
  load_conf --no-stubs
  stub_cache_tools
  mk_up 'a#b c[1]'
  mirror_of 'a#b c[1]'
  stub_refresh_curl
  local out rc
  out=$(YUPPSSH_GIT_MIRRORS=file://$SANDBOX/up/ _zc_yuppssh_cache_git 1 "file://$SANDBOX/up/a#b c[1].git" 2>&1); rc=$?
  assert_eq $rc 0 "rc: $out"
  local log=$(<$SANDBOX/curl.log)
  [[ $log == *" -gsS "* || $log == "-gsS "* ]] || fail "no globoff: $log"
  [[ $log == *"/.yuppssh/refresh/local/a%23b%20c%5B1%5D?confirm=1"* ]] || fail "url: $log"
}

test_cache_git_confirmed_prefill_runs_a_real_refresh() {
  load_conf --no-stubs
  stub_cache_tools
  mk_up app
  export YUPPSSH_GIT_PORT=$(free_port) YUPPSSH_GIT_MIRRORS=file://$SANDBOX/up/ YUPPSSH_GIT_FETCH_INTERVAL=1
  local out rc
  out=$(yuppssh-cache git file://$SANDBOX/up/app.git 2>&1); rc=$?
  assert_eq $rc 0 "first: $out"
  print two >| $SANDBOX/work/app/x
  git -C $SANDBOX/work/app commit -qam two
  git -C $SANDBOX/work/app push -q "$SANDBOX/up/app.git" main
  out=$(yuppssh-cache git file://$SANDBOX/up/app.git 2>&1); rc=$?
  kill_gitcache
  assert_eq $rc 0 "second: $out"
  assert_eq "$(git -C $XDG_DATA_HOME/yuppssh/git/local/app.git log --format=%s -1 main)" two "mirror has it"
}

test_cache_image_labeled_nested_index_is_followed_by_its_leaf_platform() {
  [[ -x $REAL_ZOT && -x /usr/bin/curl && -x /usr/bin/python3 && -x /usr/bin/openssl ]] || { print -u2 "    (skipped)"; return 0 }
  load_conf --no-stubs
  stub_cache_tools
  start_image_cache
  push_test_image $UPPORT team/ln 1.0 labelednest || { kill $UPPID $CPID; fail "push" }
  local out rc
  out=$(yuppssh-cache image --platform linux/arm64/v8 reg.example.io/team/ln:1.0 2>&1); rc=$?
  kill $UPPID $CPID
  assert_eq $rc 0 "rc: $out"
  [[ $out == *"linux/arm64/v8"* ]] || fail "leaf: $out"
}

test_cache_image_opaque_artifact_is_skipped_not_fatal() {
  [[ -x $REAL_ZOT && -x /usr/bin/curl && -x /usr/bin/python3 && -x /usr/bin/openssl ]] || { print -u2 "    (skipped)"; return 0 }
  load_conf --no-stubs
  stub_cache_tools
  start_image_cache
  push_test_image $UPPORT team/art 1.0 artifact || { kill $UPPID $CPID; fail "push" }
  local out rc
  out=$(yuppssh-cache image --platform linux/arm64 reg.example.io/team/art:1.0 2>&1); rc=$?
  kill $UPPID $CPID
  assert_eq $rc 0 "rc: $out"
  [[ $out == *"linux/arm64"* && $out == *"skipped 1 non-image artifact"* ]] || fail "out: $out"
}

# Final-review fixes.
test_proxy_shell_login_time_is_taken_after_shipping() {
  load_conf --no-stubs
  stub_proxy_shell
  zmodload zsh/datetime
  function _zc_yuppssh_ship() { /bin/sleep 2; REPLY=; reply=() }
  local t0=$EPOCHSECONDS
  local out=$(print 'echo N:$_yp_now:' exit | yuppssh-proxy-shell box 2>&1)
  [[ $out =~ 'N:([0-9]+):' ]] || fail "no login time: $out"
  local now=$match[1]
  [[ $now == <-> ]] && (( now >= t0 + 2 )) || fail "login time $now not after shipping (t0 $t0): $out"
}

test_proxy_shell_probes_ports_after_shipping() {
  load_conf --no-stubs
  stub_proxy_shell
  function _zc_yuppssh_ship() { print SHIP >> $SANDBOX/order; REPLY=; reply=() }
  function _zc_yuppssh_ports_taken() { print PROBE >> $SANDBOX/order; reply=() }
  print exit | yuppssh-proxy-shell box >/dev/null 2>&1
  assert_eq "$(print -r -- $(<$SANDBOX/order))" "SHIP PROBE" order
}

test_docker_proxy_without_flock_or_registries_still_works() {
  load_conf --no-stubs
  stub_docker_cache
  /bin/rm -f $STUB_BIN/flock
  unset YUPPSSH_REGISTRIES
  local out=$(cache_session docker-proxy-on 'test -e "$YUPPSSH_DOCKER_DROPIN" && echo DROPIN-THERE' docker-proxy-off 'test -e "$YUPPSSH_DOCKER_DROPIN" || echo DROPIN-GONE')
  [[ $out == *rc1=0* && $out == *DROPIN-THERE* && $out == *rc3=0* && $out == *DROPIN-GONE* ]] || fail "$out"
  [[ $out != *"no flock"* ]] || fail "complained: $out"
}

test_rc_unresolved_tokens_count_as_empty() {
  load_conf --no-stubs
  local rcf=$SANDBOX/rc.bash
  /usr/bin/sed 's/@PORT@/3129/g; s/@ORIGIN@/box/g; s/@NOW@/1/g; s/@GITMIRRORS@//g; s/@GITPORT@//g' $REPO_DIR/share/yuppssh-proxy/rc.bash >| $rcf
  local out=$(print 'echo R=[$_yp_registries] P=[$_yp_reg_port] S=[$_yp_shipped]' exit |
    /usr/bin/env -i HOME=$SANDBOX PATH=/usr/bin:/bin /usr/bin/bash --rcfile $rcf -i 2>&1)
  [[ $out == *"R=[] P=[] S=[]"* ]] || fail "$out"
}

test_dispatcher_help_limits_the_key_option_to_host_commands() {
  load_conf
  local out=$(yuppssh --help)
  [[ $out != *"every command takes -i KEY"* && $out == *"commands that take a HOST accept -i KEY"* ]] || fail "$out"
}

run_all
