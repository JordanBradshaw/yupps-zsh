#!/usr/bin/env -S zsh -f
#
# Tests for zshrc.d/50-completion.zsh.
# Run: zsh -f tests/completion_test.zsh
#
# Each test runs in a subshell with a temporary HOME, cache dir, PATH stubs and
# fpath stubs, against a real compinit.

typeset -g REPO_DIR=${0:A:h:h}
typeset -g CONF=$REPO_DIR/zshrc.d/50-completion.zsh
source $REPO_DIR/tests/lib.zsh

load_conf() {
  rehash
  autoload -Uz compinit
  compinit -D -i
  source $CONF
}

# ---------------------------------------------------------------------------
# SSH hosts
# ---------------------------------------------------------------------------

test_ssh_hosts_skips_wildcards() {
  print -l 'Host zbox nuc' '  HostName 10.0.0.1' 'Host *' 'Host cuas*' 'host trillium' \
    >| $HOME/.ssh/config
  load_conf
  _zc_ssh_hosts $HOME/.ssh/config
  assert_eq "${(j: :)${(@o)reply}}" "nuc trillium zbox"
}

test_ssh_hosts_follow_includes() {
  mkdir -p $HOME/.ssh/config.d $HOME/other
  print -l 'Include config.d/*' 'Include ~/other/extra' 'Host main' >| $HOME/.ssh/config
  print -l 'Host work-a work-b' >| $HOME/.ssh/config.d/work
  print -l 'Host lab' 'Include ~/.ssh/config' >| $HOME/other/extra
  load_conf
  _zc_ssh_hosts $HOME/.ssh/config
  assert_eq "${(j: :)${(@o)reply}}" "lab main work-a work-b"
}

test_ssh_hosts_missing_config() {
  load_conf
  _zc_ssh_hosts $HOME/.ssh/config
  assert_eq "${#reply}" 0
}

# ---------------------------------------------------------------------------
# Docker containers
# ---------------------------------------------------------------------------

# _describe stand-in: put the candidate array (NAME of 4th argument) in $reply.
capture_describe() {
  function _describe() { reply=("${(@P)4}") }
}

test_docker_containers_names_with_image() {
  stub_cmd docker 'echo "$@" > '$SANDBOX'/docker.log; printf "web:nginx:1.27\ndb:postgres\n"'
  load_conf
  capture_describe
  _zc_docker_containers
  assert_eq "${(j:,:)reply}" "web:nginx:1.27,db:postgres"
  assert_eq "$(<$SANDBOX/docker.log)" "ps --format {{.Names}}:{{.Image}}"
}

# _zc_env_names PID: a process's variable names, for printenv_pid NAME.
test_env_names_of_process() {
  load_conf
  /usr/bin/env -i B=2 A=1 'C=x=y' /bin/sleep 30 &
  local pid=$!
  /bin/sleep 0.2
  capture_describe
  _zc_env_names $pid
  kill $pid
  assert_eq "${(j:,:)reply}" "B,A,C"
}

test_env_names_unreadable_process() {
  load_conf
  capture_describe
  _zc_env_names 999999999
  assert_eq "${#reply}" 0
}

test_docker_containers_daemon_down() {
  stub_cmd docker 'echo "Cannot connect to the Docker daemon" >&2; exit 1'
  load_conf
  capture_describe
  local err=$(_zc_docker_containers 2>&1)
  _zc_docker_containers 2>/dev/null
  assert_eq "${#reply}" 0
  assert_eq "$err" ""
}

# yuppssh COMMAND: the yuppssh-* functions with their summaries.
test_yuppssh_completes_commands() {
  load_conf
  function yuppssh-gui() { : }
  function yuppssh-vpn() { : }
  function _zc_help_index() { typeset -gA _zc_help_summary=(yuppssh-gui 'GUI apps' yuppssh-vpn 'a VPN') }
  capture_describe
  local -a words=(yuppssh '') ; integer CURRENT=2
  local PREFIX=
  _zc_yuppssh
  assert_eq "${(j:,:)reply}" "gui:GUI apps,vpn:a VPN"
}

# After COMMAND, yuppssh-COMMAND's completion runs as if typed directly.
test_yuppssh_hands_off_to_command_completion() {
  load_conf
  typeset -gA _comps=(yuppssh-vpn _fake_vpn)
  function _fake_vpn() { print -r -- "${(j:,:)words} $CURRENT" }
  local -a words=(yuppssh vpn --dns '') ; integer CURRENT=4
  assert_eq "$(_zc_yuppssh)" "yuppssh-vpn,--dns, 3"
}

# ---------------------------------------------------------------------------
# Generated completions
# ---------------------------------------------------------------------------

stub_generator() {
  stub_cmd foo "echo run >> $SANDBOX/runs
cat <<'EOF'
#compdef foo
_foo() { return 0 }
compdef _foo foo
EOF"
}

test_gencomp_creates_cache_and_registers() {
  stub_generator
  load_conf
  _zc_gencomp foo completion zsh
  [[ -s $XDG_CACHE_HOME/zsh/gencomp/_foo ]] || fail "cache not written"
  assert_eq "$_comps[foo]" "_foo"
}

test_gencomp_reuses_fresh_cache() {
  stub_generator
  load_conf
  _zc_gencomp foo completion zsh
  _zc_gencomp foo completion zsh
  assert_eq "$(wc -l < $SANDBOX/runs | tr -d ' ')" 1
}

test_gencomp_regenerates_when_binary_newer() {
  stub_generator
  load_conf
  _zc_gencomp foo completion zsh
  touch -d '+1 minute' $STUB_BIN/foo
  _zc_gencomp foo completion zsh
  assert_eq "$(wc -l < $SANDBOX/runs | tr -d ' ')" 2
}

test_gencomp_skips_missing_command() {
  load_conf
  _zc_gencomp nosuchtool completion zsh 2>/dev/null
  [[ ! -e $XDG_CACHE_HOME/zsh/gencomp/_nosuchtool ]] || fail "cache written"
}

test_gencomp_drops_empty_output() {
  stub_cmd foo "exit 1"
  load_conf
  _zc_gencomp foo completion zsh 2>/dev/null
  [[ ! -e $XDG_CACHE_HOME/zsh/gencomp/_foo ]] || fail "empty cache kept"
}

# shtab-style scripts (tldr) only call compdef when eval'd; when sourced they
# run the completion function directly, which fails outside completion.
test_gencomp_registers_shtab_style_script() {
  stub_cmd foo "cat <<'EOF'
#compdef foo
_shtab_foo() { return 0 }
if [[ \$zsh_eval_context[-1] == eval ]]; then
  compdef _shtab_foo -N foo
else
  _shtab_foo
fi
EOF"
  load_conf
  _zc_gencomp foo --print-completion zsh
  assert_eq "$_comps[foo]" "_shtab_foo"
}

# Older cobra scripts (depot) have a #compdef header but never call compdef;
# they only work when autoloaded.
test_gencomp_registers_autoload_only_script() {
  stub_cmd foo "cat <<'EOF'
#compdef foo
_foo() { print called >> $SANDBOX/called }
if [ \"\$funcstack[1]\" = \"_foo\" ]; then
  _foo
fi
EOF"
  load_conf
  _zc_gencomp foo completion zsh
  assert_eq "$_comps[foo]" "_foo"
  _foo
  assert_eq "$(<$SANDBOX/called)" "called" "autoloaded body runs"
}

# A bare function body (bat, rustup's cargo) can't be sourced: it would run
# _arguments at once. It becomes the body of _NAME.
test_gencomp_bare_body_becomes_function() {
  stub_cmd foo "cat <<'EOF'
#compdef foo
local ret=1
_arguments '--x[x]' && ret=0
return ret
EOF"
  load_conf
  _zc_gencomp foo --completion zsh 2>$SANDBOX/err
  assert_eq "$(<$SANDBOX/err)" "" stderr
  assert_eq "$_comps[foo]" "_foo"
  [[ $functions[_foo] == *_arguments* ]] || fail "body not in _foo"
}

test_gencomp_name_for_other_command() {
  stub_cmd rustup '[ "$*" = "completions zsh cargo" ] || exit 1
echo "#compdef cargo"
echo "_arguments --release"'
  load_conf
  _zc_gencomp -n cargo rustup completions zsh cargo
  [[ -s $XDG_CACHE_HOME/zsh/gencomp/_cargo ]] || fail "cache not named _cargo"
  assert_eq "$_comps[cargo]" "_cargo"
  assert_eq "${+_comps[rustup]}" 0 rustup
}

# ---------------------------------------------------------------------------
# Post-compinit setup
# ---------------------------------------------------------------------------

test_setup_registers_repo_functions() {
  load_conf
  _zc_completion_setup
  assert_eq "$_comps[mkcd]" "_directories" mkcd
  assert_eq "$_comps[pathappend]" "_directories" pathappend
  assert_eq "$_comps[pathprepend]" "_directories" pathprepend
  assert_eq "$_comps[bak]" "_files" bak
  assert_eq "$_comps[touchf]" "_files" touchf
  assert_eq "$_comps[tailf]" "_files" tailf
  assert_eq "$_comps[cdf]" "_files" cdf
  assert_eq "$_comps[lspath]" "_files" lspath
  assert_eq "$_comps[pathremove]" "_zc_pathremove" pathremove
  assert_eq "$_comps[ineachdir]" "_precommand" ineachdir
  assert_eq "$_comps[whichall]" "$_comps[whence]" whichall
  assert_eq "$_comps[zhelp]" "_zhelp" zhelp
  assert_eq "$_comps[run-in-container]" "_zc_run_in_container" run-in-container
  assert_eq "$_comps[printenv_pid]" "_zc_printenv_pid" printenv_pid
  assert_eq "$_comps[printenv_process]" "_zc_printenv_process" printenv_process
  assert_eq "$_comps[t]" "_zc_tmux_sessions" t
  assert_eq "$_comps[tssh]" "_zc_tssh" tssh
  assert_eq "$_comps[yuppssh]" "_zc_yuppssh" yuppssh
  assert_eq "$_comps[yuppssh-gui]" "_zc_yuppssh_gui" yuppssh-gui
  assert_eq "$_comps[yuppssh-code]" "_zc_yuppssh_code" yuppssh-code
  assert_eq "$_comps[yuppssh-vpn]" "_zc_yuppssh_vpn" yuppssh-vpn
  assert_eq "$_comps[yuppssh-browser]" "_zc_yuppssh_browser" yuppssh-browser
  assert_eq "$_comps[yuppssh-share]" "_zc_yuppssh_share" yuppssh-share
  assert_eq "$_comps[yuppssh-proxy-shell]" "_zc_yuppssh_proxy_shell" yuppssh-proxy-shell
  local c
  for c in port time pcap mount ros video cache; do
    assert_eq "$_comps[yuppssh-$c]" "_zc_yuppssh_$c" yuppssh-$c
  done
}

test_setup_tree_prefers_eza_completion() {
  stub_comp _eza eza
  stub_comp _lsd lsd
  function tree() { : }
  load_conf
  _zc_completion_setup
  assert_eq "$_comps[tree]" "_eza"
}

test_setup_tree_uses_lsd_completion() {
  stub_comp _lsd lsd
  function tree() { : }
  load_conf
  unset '_comps[eza]'  # the host's eza completion may be on fpath
  _zc_completion_setup
  assert_eq "$_comps[tree]" "_lsd"
}

test_setup_jfollow_completes_units() {
  load_conf
  _zc_completion_setup
  assert_eq "$_comps[jfollow]" "_zc_units"
}

test_setup_sj_uses_journalctl_completion() {
  stub_comp _journalctl journalctl
  load_conf
  _zc_completion_setup
  assert_eq "$_comps[sj]" "$_comps[journalctl]"
}

# zsh-bin on a host without zsh (zssh bundles) has no _journalctl: systemd
# ships it only alongside a system zsh.
test_setup_skips_sj_without_journalctl_completion() {
  load_conf
  unset '_comps[journalctl]'
  _zc_completion_setup 2>$SANDBOX/err
  assert_eq "$(<$SANDBOX/err)" "" stderr
  assert_eq "${+_comps[sj]}" 0
}

test_setup_maps_fdfind_to_fd() {
  stub_cmd fdfind
  stub_comp _fd fd
  load_conf
  _zc_completion_setup
  assert_eq "$_comps[fdfind]" "_fd"
}

test_setup_gnu_generic_for_uncovered_tools() {
  stub_cmd duf
  load_conf
  _zc_completion_setup
  assert_eq "$_comps[duf]" "_gnu_generic"
}

test_setup_keeps_existing_completion() {
  stub_cmd btm
  stub_comp _btm btm
  load_conf
  _zc_completion_setup
  assert_eq "$_comps[btm]" "_btm"
}

test_setup_generates_tldr_completion() {
  stub_cmd tldr '[ "$1" = --print-completion ] || exit 1
echo "#compdef tldr"
echo "_tldr_gen() { return 0 }"
echo "compdef _tldr_gen tldr"'
  load_conf
  _zc_completion_setup
  assert_eq "$_comps[tldr]" "_tldr_gen"
}

# stub_gen CMD EXPECTED_ARGS: CMD prints a cobra-style script for itself
# only when called with EXPECTED_ARGS.
stub_gen() {
  stub_cmd $1 "[ \"\$*\" = \"$2\" ] || exit 1
echo '#compdef $1'
echo '_$1() { return 0 }'
echo 'compdef _$1 $1'"
}

test_setup_generates_new_tool_completions() {
  stub_gen gh 'completion -s zsh'
  stub_gen tailscale 'completion zsh'
  stub_gen rustup 'completions zsh rustup'
  stub_gen gitleaks 'completion zsh'
  stub_gen dive 'completion zsh'
  stub_gen snitch 'completion zsh'
  stub_gen xfr '--completions zsh'
  stub_gen trip '--generate zsh'
  stub_cmd bat '[ "$*" = "--completion zsh" ] || exit 1
echo "#compdef bat"
echo "_arguments --plain"'
  load_conf
  local t
  for t in gh tailscale rustup gitleaks dive snitch xfr trip bat; do
    unset "_comps[$t]"  # the host's own completions may be on fpath
  done
  _zc_completion_setup
  for t in gh tailscale rustup gitleaks dive snitch xfr trip bat; do
    assert_eq "$_comps[$t]" "_$t" $t
  done
}

test_setup_cargo_from_rustup_link() {
  stub_cmd rustup '[ "$*" = "completions zsh cargo" ] || exit 1
echo "#compdef cargo"
echo "_arguments --release"'
  ln -s rustup $STUB_BIN/cargo
  load_conf
  unset '_comps[cargo]' '_comps[rustup]'
  _zc_completion_setup
  assert_eq "$_comps[cargo]" "_cargo"
}

test_setup_skips_cargo_not_from_rustup() {
  stub_cmd rustup 'echo "$*" >> '$SANDBOX'/rustup.log; exit 1'
  stub_cmd cargo
  load_conf
  unset '_comps[cargo]'
  _zc_completion_setup
  [[ $(<$SANDBOX/rustup.log) != *cargo* ]] || fail "asked rustup for cargo"
  assert_eq "${+_comps[cargo]}" 0
}

test_setup_gnu_generic_for_new_tools() {
  local t
  for t in gping bandwhich rustscan lsoff diskwatch; do stub_cmd $t; done
  load_conf
  for t in gping bandwhich rustscan lsoff diskwatch; do unset "_comps[$t]"; done
  _zc_completion_setup
  for t in gping bandwhich rustscan lsoff diskwatch; do
    assert_eq "$_comps[$t]" "_gnu_generic" $t
  done
}

test_setup_skips_uninstalled_tools() {
  load_conf
  (( ! $+commands[eget] )) || fail "eget unexpectedly on sandbox PATH"
  _zc_completion_setup
  assert_eq "${_comps[eget]-unset}" "unset"
}

test_setup_runs_once() {
  load_conf
  (( ${precmd_functions[(I)_zc_completion_setup]:-0} )) || fail "hook not registered"
  _zc_completion_setup
  (( ! ${precmd_functions[(I)_zc_completion_setup]:-0} )) || fail "hook not removed"
}

# ---------------------------------------------------------------------------
# argcomplete tools (ros2): may appear on PATH mid-session via ROS setup.zsh
# ---------------------------------------------------------------------------

# argcomplete >= 3 prints a script that calls compdef itself under zsh.
stub_argcomplete() {
  stub_cmd ${1:-register-python-argcomplete} "echo \"\$@\" >> $SANDBOX/reg
echo '_python_argcomplete() { return 0 }'
echo \"compdef _python_argcomplete \$1\""
}

test_argcomplete_registers_ros2() {
  stub_cmd ros2
  stub_argcomplete
  load_conf
  _zc_argcomplete_setup
  assert_eq "$_comps[ros2]" "_python_argcomplete"
  assert_eq "$(<$SANDBOX/reg)" "ros2" "register args"
}

test_argcomplete_waits_for_ros2_on_path() {
  stub_argcomplete
  load_conf
  _zc_argcomplete_setup
  (( ${precmd_functions[(I)_zc_argcomplete_setup]:-0} )) || fail "hook removed early"
  # Like sourcing /opt/ros/*/setup.zsh
  mkdir $SANDBOX/ros
  print '#!/bin/sh' >| $SANDBOX/ros/ros2
  chmod +x $SANDBOX/ros/ros2
  path=($SANDBOX/ros $path)
  _zc_argcomplete_setup
  assert_eq "$_comps[ros2]" "_python_argcomplete"
  (( ! ${precmd_functions[(I)_zc_argcomplete_setup]:-0} )) || fail "hook not removed"
}

test_argcomplete_keeps_ros_setup_completion() {
  stub_cmd ros2
  stub_argcomplete
  load_conf
  compdef _ros_own ros2
  _zc_argcomplete_setup
  assert_eq "$_comps[ros2]" "_ros_own"
  [[ ! -e $SANDBOX/reg ]] || fail "register-python-argcomplete ran"
  (( ! ${precmd_functions[(I)_zc_argcomplete_setup]:-0} )) || fail "hook not removed"
}

test_argcomplete_uses_register3_name() {
  stub_cmd ros2
  stub_argcomplete register-python-argcomplete3
  path=($STUB_BIN)  # hide the host's register-python-argcomplete
  load_conf
  _zc_argcomplete_setup
  assert_eq "$_comps[ros2]" "_python_argcomplete"
}

# argcomplete < 3 prints a bash-only script.
test_argcomplete_bash_script_uses_bashcompinit() {
  stub_cmd ros2
  stub_cmd register-python-argcomplete "cat <<'EOF'
_python_argcomplete() { return 0 }
complete -o nospace -o default -F _python_argcomplete ros2
EOF"
  load_conf
  _zc_argcomplete_setup 2>$SANDBOX/err
  assert_eq "$(<$SANDBOX/err)" "" stderr
  assert_eq "$_comps[ros2]" "_bash_complete -o nospace -o default -F _python_argcomplete"
}

test_argcomplete_without_register_tool() {
  stub_cmd ros2
  path=($STUB_BIN)
  load_conf
  _zc_argcomplete_setup 2>$SANDBOX/err
  assert_eq "$(<$SANDBOX/err)" "" stderr
  assert_eq "${+_comps[ros2]}" 0
  (( ! ${precmd_functions[(I)_zc_argcomplete_setup]:-0} )) || fail "hook not removed"
}

test_argcomplete_waits_for_compinit() {
  stub_cmd ros2
  stub_argcomplete
  source $CONF
  _zc_argcomplete_setup
  [[ ! -e $SANDBOX/reg ]] || fail "ran before compinit"
  (( ${precmd_functions[(I)_zc_argcomplete_setup]:-0} )) || fail "hook removed early"
}

# ---------------------------------------------------------------------------
# zstyles are configuration: they live in the dotfiles (zstyles.d), not here.
# ---------------------------------------------------------------------------

test_sets_no_zstyles() {
  rehash
  autoload -Uz compinit
  compinit -D -i
  local before=$(zstyle -L)
  source $CONF
  _zc_completion_setup
  [[ -z $(zstyle -L | grep -vxF -f <(print -r -- $before)) ]] ||
    fail "zstyles set: $(zstyle -L | grep -vxF -f <(print -r -- $before) | head -3)"
  [[ -z $(zstyle -L ':fzf-tab:*') ]] || fail "fzf-tab previews set"
}

# ---------------------------------------------------------------------------

run_all
