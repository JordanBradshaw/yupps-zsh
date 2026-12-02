# Completion: completions for this plugin's functions, generated completions
# for tools that don't ship one, and _zc_ssh_hosts (Host names from ssh
# configs). Completion zstyles are in ../zstyles.d.
#
# compdef calls run in a one-shot precmd hook, after ez-compinit's compinit,
# so `_comps` can be checked to avoid replacing real completions.

autoload -Uz add-zsh-hook

##? _zc_ssh_hosts FILE... - set $reply to Host names from ssh configs, following Include
function _zc_ssh_hosts() {
  emulate -L zsh
  setopt extended_glob

  reply=()
  local -a queue=("$@") seen=() words matches
  local file line inc

  while (( $#queue )); do
    file=$queue[1]
    shift queue
    [[ -r $file ]] && (( ! ${seen[(Ie)$file]} )) || continue
    seen+=($file)

    for line in "${(@f)$(<$file)}"; do
      words=(${=line%%\#*})
      (( $#words )) || continue
      case ${(L)words[1]} in
        host)
          reply+=(${words[2,-1]:#*[*?!]*})
          ;;
        include)
          for inc in $words[2,-1]; do
            inc=${inc/#\~/$HOME}
            [[ $inc == /* ]] || inc=$HOME/.ssh/$inc
            matches=(${~inc}(N))
            queue+=($matches)
          done
          ;;
      esac
    done
  done

  reply=(${(u)reply})
}

##? _zc_gencomp [-n NAME] CMD ARGS... - cache `CMD ARGS` completion output and source it
##? NAME is the command completed, when it isn't CMD (rustup prints cargo's).
function _zc_gencomp() {
  emulate -L zsh
  local name
  if [[ $1 == -n ]]; then
    name=$2
    shift 2
  fi
  : ${name:=$1}
  local bin=${commands[$1]}
  [[ -n $bin ]] || return 1

  # Not oh-my-zsh's $ZSH_CACHE_DIR/completions: that is on fpath, and these
  # scripts are meant to be sourced, not autoloaded.
  local dir=${XDG_CACHE_HOME:-$HOME/.cache}/zsh/gencomp
  local cache=$dir/_$name

  if [[ ! -s $cache || $bin -nt $cache ]]; then
    [[ -d $dir ]] || mkdir -p $dir
    if "$@" >| $cache.tmp 2>/dev/null && [[ -s $cache.tmp ]]; then
      mv -f $cache.tmp $cache
    else
      rm -f $cache.tmp
    fi
  fi

  [[ -s $cache ]] || return 1
  local script=$(<$cache) body
  # A bare function body (bat, rustup's cargo script) runs _arguments at
  # once when sourced; it only works as the body of _<name>. The #compdef
  # header doesn't count as a compdef call.
  body=${script#\#compdef*$'\n'}
  if [[ $body != *compdef* && $body != *funcstack* ]]; then
    functions[_$name]=$script
    compdef _$name $name
    return
  fi
  # eval, not source: shtab scripts (tldr) only register via compdef when
  # $zsh_eval_context ends in eval.
  eval "$script"

  # Autoload-style scripts (older cobra, e.g. depot) define _<cmd> but never
  # call compdef.
  if (( ! ${+_comps[$name]} && ${+functions[_$name]} )); then
    compdef _$name $name
  fi
}

function _zc_pathremove() {
  compadd -a path
}

# System and user units, for jfollow.
function _zc_units() {
  local -a units
  units=(${${(f)"$(systemctl list-units --all --plain --no-legend 2>/dev/null;
                   systemctl --user list-units --all --plain --no-legend 2>/dev/null)"}%% *})
  _describe -t units unit units
}

# Running Docker containers, described by image.
function _zc_docker_containers() {
  local -a containers
  containers=(${(f)"$(command docker ps --format '{{.Names}}:{{.Image}}' 2>/dev/null)"})
  _describe -t containers container containers
}

function _zc_run_in_container() {
  _arguments '1:container:_zc_docker_containers' '*:::command:_normal'
}

# Variable names in a process's environment (empty if unreadable).
function _zc_env_names() {
  local data
  local -a names
  { data=$(</proc/$1/environ) } 2>/dev/null
  names=(${(u)${${(0)data}%%=*}//:/\\:})
  _describe -t names 'environment variable' names
}

function _zc_printenv_pid() {
  _arguments '1:process:_pids' '*:environment variable:{_zc_env_names $words[2]}'
}

function _zc_printenv_process() {
  _arguments '-f[match full command lines]' '1:process name:_process_names' '*: :_nothing'
}

# tmux session names, for t.
function _zc_tmux_sessions() {
  local -a sessions
  sessions=(${(f)"$(command tmux list-sessions -F '#S' 2>/dev/null)"})
  _describe -t sessions 'tmux session' sessions
}

function _zc_tssh() {
  _arguments -S \
    '-s[tmux session on the host]:session' \
    '1:host:_ssh_hosts' \
    '*:ssh argument:_files'
}

# Hosts, or running containers after --docker.
function _zc_yuppssh_gui_hosts() {
  if (( ${words[(I)--docker]} )); then
    local -a names
    names=(${(f)"$(command docker ps --format '{{.Names}}' 2>/dev/null)"})
    _describe -t containers 'running container (or an image)' names
  else
    _ssh_hosts
  fi
}

function _zc_yuppssh_gui() {
  local modes='(--auto --waypipe --xpra --xpra-keep --xpra-kill --docker --proxy)'
  _arguments -S \
    '-i[ssh identity file]:key file:_files' \
    "$modes--auto[waypipe, else xpra, else ssh -X (default)]" \
    "$modes--waypipe[waypipe over ssh]" \
    "$modes--xpra[xpra session that ends with the command]" \
    "$modes--xpra-keep[xpra session that outlives the connection]" \
    "$modes--xpra-kill[stop the xpra session]" \
    "$modes--docker[a running container (xpra) or an image (x11docker)]" \
    "$modes--proxy[ssh -X forwarding]" \
    '--display=[X display number]:display number' \
    '--net[give the x11docker container a network]' \
    '--clip[share the clipboard]' \
    '1:host:_zc_yuppssh_gui_hosts' \
    '2:command:_command_names -e' \
    '*:argument:_files'
}

function _zc_yuppssh_code() {
  _arguments -S \
    '-i[ssh identity file]:key file:_files' \
    '--keep[session outlives the connection]' \
    '--display=[xpra display number]:display number' \
    '--clip[share the clipboard]' \
    '1:host:_ssh_hosts' \
    '*:path on the host'
}

function _zc_yuppssh_vpn() {
  _arguments -S \
    '-i[ssh identity file]:key file:_files' \
    '--dns[send DNS queries through the host]' \
    '-k[stop the tunnel via the host, or all of them]' \
    '1:host:_ssh_hosts' \
    '*:subnet (default 0/0)'
}

function _zc_yuppssh_browser() {
  _arguments -S \
    '-i[ssh identity file]:key file:_files' \
    '(-d -b)-n[tunnel only, no browser]' \
    '-p[local SOCKS port]:port' \
    '(-n)-d[browser profile dir]:directory:_directories' \
    '(-n)-b[browser]:browser:_command_names -e' \
    '-k[close the tunnel on the port]' \
    '1:host:_ssh_hosts' \
    '*:ssh argument:_files'
}

function _zc_yuppssh_share() {
  _arguments -S \
    '-i[ssh identity file]:key file:_files' \
    '-p[proxy port, here and on the host]:port' \
    '-k[stop the share on the port]' \
    '1:host:_ssh_hosts' \
    '*:ssh argument:_files'
}

function _zc_yuppssh_proxy_shell() {
  _arguments -S \
    '-i[ssh identity file]:key file:_files' \
    '-p[proxy port, here and on the host]:port' \
    '1:host:_ssh_hosts' \
    '*:ssh argument:_files'
}

function _zc_yuppssh_port() {
  _arguments -S \
    '-i[ssh identity file]:key file:_files' \
    '-L[local port]:port' \
    '-o[open it in the browser]' \
    '-k[close the tunnel on the local port, or all of them]' \
    '1:host:_ssh_hosts' \
    '2:port on the host (empty: pick from what listens there)' \
    '*:ssh argument:_files'
}

function _zc_yuppssh_time() {
  _arguments '-i[ssh identity file]:key file:_files' '1:host:_ssh_hosts' '*:ssh argument:_files'
}

function _zc_yuppssh_pcap() {
  _arguments -S \
    '-i[ssh identity file]:key file:_files' \
    '(--interface)-I[interface on the host (default any)]:interface' \
    '(-I)--interface=[interface on the host (default any)]:interface' \
    '-w[write a pcap file (- for stdout)]:file:_files' \
    '1:host:_ssh_hosts' \
    '*:tcpdump filter'
}

# Hosts, or after -k the mounts (dirs under ~/mnt).
function _zc_yuppssh_mount() {
  if [[ $words[2] == -k ]]; then
    local -a dirs=(${YUPPSSH_MNT:-$HOME/mnt}/*(N/:t))
    _describe -t mounts mount dirs
    return
  fi
  _arguments -S \
    '-i[ssh identity file]:key file:_files' \
    '-k[unmount HOST or DIR, or all]' \
    '1:host:_ssh_hosts' \
    '2:path on the host (default its home)' \
    '*:sshfs argument'
}

function _zc_yuppssh_ros() {
  _arguments -S \
    '-i[ssh identity file]:key file:_files' \
    '-d[ROS_DOMAIN_ID on the host (default 0)]:domain' \
    '-D[ROS_DOMAIN_ID here]:domain' \
    '(--deny)--allow=[bridge only names matching REGEX]:regex' \
    '(--allow)--deny=[bridge all but names matching REGEX]:regex' \
    '-p[port of the bridges link]:port' \
    '-k[close the link]' \
    '1:host:_ssh_hosts' \
    '*:ssh argument:_files'
}

function _zc_yuppssh_video() {
  _arguments -S \
    '-i[ssh identity file]:key file:_files' \
    '-p[UDP port of the stream]:port' \
    '-I[interface on the host (default any)]:interface' \
    '--record=[save the stream instead of playing it]:file:_files' \
    '1:host:_ssh_hosts' \
    '*:ssh argument:_files'
}

function _zc_yuppssh_cache() {
  local -a sub=(status git image)
  if (( CURRENT == 2 )); then
    _describe -t commands 'yuppssh-cache command' sub
    return
  fi
  case $words[2] in
    image) _arguments -S '--platform=[only this platform]:platform:(linux/amd64 linux/arm64 linux/arm/v7)' '*:image' ;;
    git) _message 'repository URL' ;;
  esac
}

# yuppssh COMMAND: the yuppssh-* functions, then COMMAND's own completion.
function _zc_yuppssh() {
  if (( CURRENT == 2 )); then
    (( ${+functions[_zc_help_index]} )) && _zc_help_index
    local name
    local -a cmds
    for name in ${(ok)functions[(I)yuppssh-*]}; do
      cmds+=("${${name#yuppssh-}//:/\\:}:${_zc_help_summary[$name]}")
    done
    _describe -t commands 'yuppssh command' cmds
    [[ $PREFIX == -* ]] && compadd -- --help
    return
  fi
  local fn=$_comps[yuppssh-$words[2]]
  [[ -n $fn ]] || return 1
  shift words
  (( CURRENT-- ))
  words[1]=yuppssh-$words[1]
  $fn
}

function _zc_completion_setup() {
  emulate -L zsh
  # compinit hasn't run yet; try again next prompt.
  (( ${+_comps} )) || return 0
  add-zsh-hook -d precmd _zc_completion_setup

  # Functions from this repo
  compdef _directories mkcd pathappend pathprepend
  compdef _files bak touchf tailf cdf lspath
  compdef _zc_pathremove pathremove
  compdef _zc_units jfollow
  compdef _zhelp zhelp
  compdef _zc_run_in_container run-in-container
  compdef _zc_printenv_pid printenv_pid
  compdef _zc_printenv_process printenv_process
  compdef _zc_tmux_sessions t
  compdef _zc_tssh tssh
  compdef _zc_yuppssh yuppssh
  compdef _zc_yuppssh_gui yuppssh-gui
  compdef _zc_yuppssh_code yuppssh-code
  compdef _zc_yuppssh_vpn yuppssh-vpn
  compdef _zc_yuppssh_browser yuppssh-browser
  compdef _zc_yuppssh_share yuppssh-share
  compdef _zc_yuppssh_proxy_shell yuppssh-proxy-shell
  compdef _zc_yuppssh_port yuppssh-port
  compdef _zc_yuppssh_time yuppssh-time
  compdef _zc_yuppssh_pcap yuppssh-pcap
  compdef _zc_yuppssh_mount yuppssh-mount
  compdef _zc_yuppssh_ros yuppssh-ros
  compdef _zc_yuppssh_video yuppssh-video
  compdef _zc_yuppssh_cache yuppssh-cache
  # systemd ships _journalctl only next to a system zsh; zssh bundles lack it.
  (( ${+_comps[journalctl]} )) && compdef sj=journalctl
  compdef _precommand ineachdir
  compdef whichall=whence
  if (( ${+functions[tree]} && ${+_comps[eza]} )); then
    compdef tree=eza
  elif (( ${+functions[tree]} && ${+_comps[lsd]} )); then
    compdef tree=lsd
  fi

  # Debian/Ubuntu install fd as fdfind
  if (( ${+commands[fdfind]} && ! ${+_comps[fdfind]} && ${+functions[_fd]} )); then
    compdef _fd fdfind
  fi

  # Tools that can print their own completion script
  local gen
  local -a cmd
  for gen in \
    'lazygit completion zsh' \
    'chezmoi completion zsh' \
    'sake completion zsh' \
    'depot completion zsh' \
    'opencode --completions zsh' \
    'pnpm completion zsh' \
    'uv generate-shell-completion zsh' \
    'just --completions zsh' \
    'kubectl completion zsh' \
    'helm completion zsh' \
    'tldr --print-completion zsh' \
    'gh completion -s zsh' \
    'tailscale completion zsh' \
    'rustup completions zsh rustup' \
    'bat --completion zsh' \
    'gitleaks completion zsh' \
    'dive completion zsh' \
    'snitch completion zsh' \
    'xfr --completions zsh' \
    'trip --generate zsh'; do
    cmd=(${=gen})
    if (( ${+commands[$cmd[1]]} && ! ${+_comps[$cmd[1]]} )); then
      _zc_gencomp $cmd
    fi
  done

  # rustup's cargo is a link to rustup, which prints cargo's completion.
  if [[ ${commands[cargo]:A:t} == rustup ]] && (( ! ${+_comps[cargo]} )); then
    _zc_gencomp -n cargo rustup completions zsh cargo
  fi

  # Everything else: options parsed from --help
  local tool
  for tool in duf btm micro eget lazydocker mlr gping bandwhich rustscan lsoff diskwatch; do
    if (( ${+commands[$tool]} && ! ${+_comps[$tool]} )); then
      compdef _gnu_generic $tool
    fi
  done
}
add-zsh-hook precmd _zc_completion_setup

# argcomplete tools (ros2) usually reach PATH mid-session, when a ROS
# setup.zsh is sourced, so check every prompt until one shows up.
function _zc_argcomplete_setup() {
  emulate -L zsh
  (( ${+_comps} && ${+commands[ros2]} )) || return 0
  add-zsh-hook -d precmd _zc_argcomplete_setup

  # ROS's setup.zsh registers its own completion.
  (( ${+_comps[ros2]} )) && return 0
  local reg=${commands[register-python-argcomplete]:-$commands[register-python-argcomplete3]}
  [[ -n $reg ]] || return 0
  local script
  script=$($reg ros2 2>/dev/null) || return 0
  # argcomplete < 3 prints a bash-only script.
  if [[ $script != *compdef* ]]; then
    autoload -Uz bashcompinit && bashcompinit
  fi
  eval "$script"
}
add-zsh-hook precmd _zc_argcomplete_setup
