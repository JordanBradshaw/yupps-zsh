# yuppssh-*: remote helpers over ssh. GUI apps from other machines and
# containers, a VPN, a SOCKS tunnel with a browser, and sharing this
# machine's internet with an offline host. `yuppssh --help` lists them;
# `yuppssh NAME ARGS...` runs yuppssh-NAME.

# This plugin's bin/, for zc-docker-ssh; share/yuppssh-proxy, the files
# yuppssh-proxy-shell sends to the host; share/yuppssh-ros.
typeset -g _zc_remote_bin=${${(%):-%x}:A:h:h}/bin
typeset -g _zc_remote_proxy=${${(%):-%x}:A:h:h}/share/yuppssh-proxy
typeset -g _zc_remote_ros=${${(%):-%x}:A:h:h}/share/yuppssh-ros

##? _zc_yuppssh_notes NAME - print NAME's ##? notes (from zhelp's index)
function _zc_yuppssh_notes() {
    (( ${+functions[_zc_help_index]} )) && _zc_help_index
    if (( ${+_zc_help_notes[$1]} )) && (( ${+functions[_zc_help_render]} )); then
        _zc_help_render "$_zc_help_notes[$1]"
    elif (( ${+_zc_help_notes[$1]} )); then
        print -r -- "$_zc_help_notes[$1]"
    else
        print -r -- "$1: no notes"
    fi
}

##? _zc_yuppssh_usage USAGE - print USAGE and where ssh options go, to stderr
function _zc_yuppssh_usage() {
    print -u2 -r -- $1
    print -u2 -r -- "  (-i KEY goes before HOST; other ssh options after it, e.g. HOST -J jump -p 2222)"
}

##? yuppssh [-h|--help] [COMMAND [ARGS...]] - list the yuppssh-* helpers with their options, or run yuppssh-COMMAND
function yuppssh() {
    emulate -L zsh
    local -a names=(${(ok)functions[(I)yuppssh-*]})
    if (( ! $# )) || [[ $1 == (-h|--help|help) ]]; then
        (( ${+functions[_zc_help_index]} )) && _zc_help_index
        local name
        integer width=0
        for name in $names; do
            (( $#name - 8 > width )) && width=$(( $#name - 8 ))
        done
        print -r -- "usage: yuppssh COMMAND [ARGS...] runs yuppssh-COMMAND; yuppssh-COMMAND --help shows one"
        print -r -- "the commands that take a HOST accept -i KEY (an ssh identity file) before it"
        print -r -- ""
        local c= n=
        (( ${+functions[_zc_help_color]} )) && _zc_help_color && c=$'\e[1;36m' n=$'\e[0m'
        for name in $names; do
            printf '  %s%-*s%s  %s\n' "$c" $width ${name#yuppssh-} "$n" "${_zc_help_summary[$name]}"
        done
        for name in $names; do
            print -r -- ""
            _zc_yuppssh_notes $name
        done
        return 0
    fi
    if (( ! ${+functions[yuppssh-$1]} )); then
        print -u2 -r -- "yuppssh: no command $1 (one of: ${(j:, :)${names#yuppssh-}}; see yuppssh --help)"
        return 2
    fi
    yuppssh-$1 "${@[2,-1]}"
}

##? yuppssh-gui [-i KEY] [MODE] [--display N] [--net] [--clip] [user@]HOST [COMMAND [ARGS...]] [-- TOOL_ARGS...] - run a GUI COMMAND on HOST with its window here
##? -i KEY  ssh identity file (other ssh options go after HOST)
##? Modes:
##?   --auto       (default) waypipe if this is a Wayland session and both ends
##?                have it, else xpra if both ends have it, else --proxy
##?   --waypipe    waypipe ssh HOST COMMAND (Wayland apps; needs WAYLAND_DISPLAY)
##?   --xpra       xpra session for COMMAND; it ends when COMMAND exits
##?   --xpra-keep  xpra session that outlives the connection; without COMMAND,
##?                attach to it again (detach with the tray menu or Ctrl-C)
##?   --xpra-kill  stop the xpra session (pick it with --display)
##?   --docker     HOST is a container: a running one gets an xpra session over
##?                docker exec (bin/zc-docker-ssh); otherwise HOST is an image
##?                run with x11docker
##?   --proxy      ssh -X: sshd's X11 proxy display (needs xauth on HOST and a
##?                local X display: Xwayland on Wayland)
##? --display N  X display number for xpra and x11docker (:N or N)
##? --net        give the x11docker container a network (default none)
##? --clip       share the clipboard (xpra, x11docker); waypipe and ssh -X
##?              always share it
##? TOOL_ARGS go to the tool: waypipe, xpra, x11docker, or ssh for --proxy
##? (e.g. `yuppssh-gui --proxy host xclock -- -Y -i key`).
function yuppssh-gui() {
    emulate -L zsh
    [[ $1 == (-h|--help) ]] && { _zc_yuppssh_notes $0; return 0 }
    local usage='usage: yuppssh-gui [-i KEY] [--auto|--waypipe|--xpra|--xpra-keep|--xpra-kill|--docker|--proxy] [--display N] [--net] [--clip] [user@]HOST [COMMAND [ARGS...]] [-- TOOL_ARGS...]'
    local mode=auto display= key=
    integer net=0 clip=0
    while (( $# )); do
        case $1 in
            -i)
                (( $# > 1 )) || { _zc_yuppssh_usage $usage; return 2 }
                key=$2
                shift ;;
            -i?*) key=${1#-i} ;;
            --auto|--waypipe|--xpra|--xpra-keep|--xpra-kill|--docker|--proxy)
                mode=${1#--} ;;
            --display=*) display=${1#*=} ;;
            --display)
                (( $# > 1 )) || { _zc_yuppssh_usage $usage; return 2 }
                display=$2
                shift ;;
            --net) net=1 ;;
            --clip) clip=1 ;;
            --) shift; break ;;
            -*) _zc_yuppssh_usage $usage; return 2 ;;
            *) break ;;
        esac
        shift
    done
    display=${display#:}
    if (( ! $# )) || [[ -n $display && $display != <-> ]]; then
        _zc_yuppssh_usage $usage
        return 2
    fi
    local host=$1
    shift
    integer sep=${@[(i)--]}
    local -a cmd=("${@[1,sep-1]}") tool=("${@[sep+1,-1]}")
    if { [[ $mode == xpra-kill ]] && (( $#cmd )) } ||
       { [[ $mode != (xpra-keep|xpra-kill|docker) ]] && (( ! $#cmd )) }; then
        _zc_yuppssh_usage $usage
        return 2
    fi

    # The command line for HOST's shell, which splits it again.
    local -a qcmd=(${(q-)cmd}) sshkey xprassh
    if [[ -n $key ]]; then
        sshkey=(-i $key)
        xprassh=(--ssh="ssh -i ${(q)key:a}")
    fi
    local need
    if [[ $mode == auto ]]; then
        if (( ! ${+commands[ssh]} )); then
            print -u2 "yuppssh-gui: ssh not found"
            return 127
        fi
        local -a there
        there=(${(f)"$(command ssh $sshkey $host 'for t in waypipe xpra; do command -v $t >/dev/null 2>&1 && echo $t; done; true')"}) || {
            print -u2 "yuppssh-gui: cannot reach $host"
            return 1
        }
        if [[ -n $WAYLAND_DISPLAY ]] && (( ${+commands[waypipe]} && ${there[(I)waypipe]} )); then
            mode=waypipe
        elif (( ${+commands[xpra]} && ${there[(I)xpra]} )); then
            mode=xpra
        else
            mode=proxy
        fi
        print -u2 "yuppssh-gui: using $mode"
    fi
    if [[ $mode == docker ]]; then
        if (( ! ${+commands[docker]} )); then
            print -u2 "yuppssh-gui: docker not found"
            return 127
        fi
        # A running container gets xpra over docker exec; anything else is
        # an image for x11docker.
        if [[ $(command docker inspect --type container \
                    -f '{{.State.Running}}' -- $host 2>/dev/null) == true ]]; then
            mode=docker-exec
            if (( ! $#cmd )); then
                print -u2 "yuppssh-gui: $host is a running container; give a COMMAND"
                return 2
            fi
        else
            mode=x11docker
        fi
    fi
    case $mode in
        waypipe|x11docker) need=$mode ;;
        proxy) need=ssh ;;
        *) need=xpra ;;
    esac
    if (( ! ${+commands[$need]} )); then
        print -u2 "yuppssh-gui: $need not found"
        return 127
    fi

    local url=ssh://$host/$display clipboard=--clipboard=${${clip/1/yes}/0/no}
    case $mode in
        waypipe)
            if [[ -z $WAYLAND_DISPLAY ]]; then
                print -u2 "yuppssh-gui: waypipe needs a local Wayland session (WAYLAND_DISPLAY)"
                return 1
            fi
            command waypipe "${tool[@]}" ssh $sshkey $host $qcmd ;;
        proxy)
            if [[ -z $DISPLAY ]]; then
                print -u2 "yuppssh-gui: ssh -X needs a local X display (DISPLAY); on Wayland start Xwayland"
                return 1
            fi
            command ssh -X $sshkey "${tool[@]}" $host $qcmd ;;
        xpra)
            command xpra start $url $xprassh --start-child="$qcmd" \
                --exit-with-children=yes $clipboard "${tool[@]}" ;;
        xpra-keep)
            if (( $#cmd )); then
                command xpra start $url $xprassh --start="$qcmd" $clipboard "${tool[@]}"
            else
                command xpra attach $url $xprassh $clipboard "${tool[@]}"
            fi ;;
        xpra-kill)
            command xpra stop $url $xprassh "${tool[@]}" ;;
        docker-exec)
            command xpra start $url --ssh=$_zc_remote_bin/zc-docker-ssh \
                --start-child="$qcmd" --exit-with-children=yes $clipboard "${tool[@]}" ;;
        x11docker)
            local -a opts
            [[ -n $display ]] && opts+=(--display=$display)
            (( net )) && opts+=(--network)
            (( clip )) && opts+=(--clipboard)
            # Not quoted: x11docker runs the command itself.
            command x11docker $opts "${tool[@]}" -- $host "${cmd[@]}" ;;
    esac
}

##? _zc_yuppssh_pid FILE - print the pid in FILE if that process is alive
function _zc_yuppssh_pid() {
    local p
    { p=$(<$1) } 2>/dev/null
    [[ $p == <1-> ]] && kill -0 $p 2>/dev/null && print -r -- $p
}

##? yuppssh-code [-i KEY] [--keep] [--display N] [--clip] [user@]HOST [PATH...] [-- XPRA_ARGS...] - VS Code from HOST in an xpra window here, with its own throwaway profile
##? -i KEY  ssh identity file (other ssh options go after HOST)
##? The profile is /tmp/yuppssh-code-UID on HOST, so a VS Code already running
##? there (which would take the window) is left alone; settings and state
##? don't persist across reboots. Extensions are shared (~/.vscode/extensions).
##? The session ends when the VS Code window closes; Ctrl-C here only detaches
##? (stop it with `yuppssh-gui --xpra-kill --display N HOST`).
##? --keep     the session outlives the connection; reattach with
##?            `yuppssh-gui --xpra-keep --display N HOST`
##? --display  xpra display number (:N or N)
##? --clip     share the clipboard
function yuppssh-code() {
    emulate -L zsh
    [[ $1 == (-h|--help) ]] && { _zc_yuppssh_notes $0; return 0 }
    local usage='usage: yuppssh-code [-i KEY] [--keep] [--display N] [--clip] [user@]HOST [PATH...] [-- XPRA_ARGS...]'
    local mode=--xpra
    local -a opts
    while (( $# )); do
        case $1 in
            --keep) mode=--xpra-keep ;;
            --clip) opts+=(--clip) ;;
            -i)
                (( $# > 1 )) || { _zc_yuppssh_usage $usage; return 2 }
                opts+=(-i $2)
                shift ;;
            -i?*) opts+=($1) ;;
            --display=*) opts+=($1) ;;
            --display)
                (( $# > 1 )) || { _zc_yuppssh_usage $usage; return 2 }
                opts+=(--display=$2)
                shift ;;
            -*) _zc_yuppssh_usage $usage; return 2 ;;
            *) break ;;
        esac
        shift
    done
    if (( ! $# )) || [[ -n ${opts[(r)--display=*]} && ${${opts[(r)--display=*]}#--display=} != (:|)<-> ]]; then
        _zc_yuppssh_usage $usage
        return 2
    fi
    local host=$1
    shift
    integer sep=${@[(i)--]}
    local -a paths=("${@[1,sep-1]}") tool=("${@[sep+1,-1]}")
    # sh on HOST expands the uid. --wait keeps the launcher (the session's
    # child) running until the window closes.
    yuppssh-gui $mode $opts $host sh -c \
        'exec code --wait --new-window --user-data-dir "/tmp/yuppssh-code-$(id -u)" "$@"' \
        code "${paths[@]}" -- "${tool[@]}"
}

##? yuppssh-vpn [-i KEY] [--dns] [user@]HOST [SUBNET...] [-- TOOL_ARGS...] - route SUBNETs (default 0/0: everything) through HOST with sshuttle, in the background
##? -i KEY  ssh identity file (other ssh options go after HOST)
##? --dns  send DNS queries through HOST too
##? TOOL_ARGS go to sshuttle, e.g. `yuppssh-vpn box 10.0.0.0/8 -- -x 10.0.0.1`.
##? sshuttle asks for sudo to set up the firewall; HOST needs only python.
##? A tunnel already up via HOST is left as is. `yuppssh-vpn -k [HOST]` stops the
##? one via HOST, or all of them.
function yuppssh-vpn() {
    emulate -L zsh
    [[ $1 == (-h|--help) ]] && { _zc_yuppssh_notes $0; return 0 }
    setopt extended_glob
    local usage='usage: yuppssh-vpn [-i KEY] [--dns] [user@]HOST [SUBNET...] [-- TOOL_ARGS...] | yuppssh-vpn -k [HOST]'
    local -a dns sshcmd
    integer kill=0
    while (( $# )); do
        case $1 in
            --dns) dns=(--dns) ;;
            -i)
                (( $# > 1 )) || { _zc_yuppssh_usage $usage; return 2 }
                sshcmd=(--ssh-cmd "ssh -i ${(q)2:a}")
                shift ;;
            -i?*) sshcmd=(--ssh-cmd "ssh -i ${(q)${1#-i}:a}") ;;
            -k) kill=1 ;;
            --) shift; break ;;
            -*) _zc_yuppssh_usage $usage; return 2 ;;
            *) break ;;
        esac
        shift
    done
    local dir=${XDG_RUNTIME_DIR:-/tmp} host=$1 pid pidfile
    if (( kill )); then
        local -a files=($dir/yuppssh-vpn-*.pid(N))
        [[ -n $host ]] && files=($dir/yuppssh-vpn-${host//[^A-Za-z0-9._@-]/_}.pid(N))
        integer stopped=0
        for pidfile in $files; do
            pid=$(_zc_yuppssh_pid $pidfile) || continue
            kill $pid || continue
            (( ++stopped ))
            print -r -- "yuppssh-vpn: stopped ${${pidfile:t:r}#yuppssh-vpn-} (pid $pid)"
        done
        zmodload -F zsh/files b:zf_rm
        (( $#files )) && zf_rm -f -- $files
        if (( ! stopped )); then
            print -u2 -r -- "yuppssh-vpn: no tunnel${host:+ via $host}"
            return 1
        fi
        return 0
    fi

    if [[ -z $host ]]; then
        _zc_yuppssh_usage $usage
        return 2
    fi
    shift
    integer sep=${@[(i)--]}
    local -a subnets=("${@[1,sep-1]}") tool=("${@[sep+1,-1]}")
    (( $#subnets )) || subnets=(0/0)
    if (( ! ${+commands[sshuttle]} )); then
        print -u2 "yuppssh-vpn: sshuttle not found"
        return 127
    fi
    pidfile=$dir/yuppssh-vpn-${host//[^A-Za-z0-9._@-]/_}.pid
    if pid=$(_zc_yuppssh_pid $pidfile); then
        print -r -- "yuppssh-vpn: already up via $host (pid $pid)"
        return 0
    fi
    command sshuttle --daemon --pidfile=$pidfile $dns $sshcmd -r $host "${tool[@]}" $subnets || {
        print -u2 -r -- "yuppssh-vpn: sshuttle via $host failed"
        return 1
    }
    print -r -- "yuppssh-vpn: routing ${(j:, :)subnets} via $host; \`yuppssh-vpn -k $host\` stops it"
}

##? yuppssh-browser [-i KEY] [-n | [-d DIR] [-b BROWSER]] [-p PORT] [user@]HOST [SSH_ARGS...] - browse through HOST: SOCKS tunnel (ssh -D) plus a browser window that uses it; closing the browser closes the tunnel
##? -i KEY  ssh identity file (other ssh options go after HOST)
##? -n  tunnel only, no browser: prints the proxy URL; it stays up until -k
##? -p  local SOCKS port (default 1080)
##? -d  browser profile dir (default /tmp/chromium-ssh-proxy-PORT)
##? -b  browser (default $YUPPSSH_BROWSER, else chromium, google-chrome-stable, google-chrome, brave-browser, chromium-browser)
##? SSH_ARGS go to ssh before HOST, e.g. `yuppssh-browser root@10.0.0.5 -i ~/.ssh/key -J jump`.
##? A tunnel already on PORT is reused and left open. `yuppssh-browser -k [-p PORT]` closes it.
function yuppssh-browser() {
    emulate -L zsh
    [[ $1 == (-h|--help) ]] && { _zc_yuppssh_notes $0; return 0 }
    local -A opts
    local usage='usage: yuppssh-browser [-i KEY] [-n | [-d DIR] [-b BROWSER]] [-p PORT] [-k] [user@]HOST [SSH_ARGS...]'
    zparseopts -D -F -A opts p: d: b: k n i: 2>/dev/null || { _zc_yuppssh_usage $usage; return 2 }

    local port=${opts[-p]:-1080}
    if [[ $port != <1-65535> ]] || { (( ${+opts[-n]} )) && (( ${+opts[-d]} || ${+opts[-b]} )) }; then
        _zc_yuppssh_usage $usage
        return 2
    fi
    # Control socket: lets later calls find, reuse and close the tunnel.
    local sock=${XDG_RUNTIME_DIR:-/tmp}/yuppssh-browser-$port.sock
    local kill_cmd="yuppssh-browser -k${${port:#1080}:+ -p $port}"

    if (( ${+opts[-k]} )); then
        if ! command ssh -S $sock -O check yuppssh-browser >/dev/null 2>&1; then
            print -u2 "yuppssh-browser: no tunnel on port $port"
            return 1
        fi
        command ssh -S $sock -O exit yuppssh-browser
        return
    fi

    if (( ! $# )); then
        _zc_yuppssh_usage $usage
        return 2
    fi
    local host=$1
    shift

    local browser b
    if (( ! ${+opts[-n]} )); then
        browser=${opts[-b]:-$YUPPSSH_BROWSER}
        if [[ -z $browser ]]; then
            # chromium-browser last: on Ubuntu it is a stub for the snap.
            for b in chromium google-chrome-stable google-chrome brave-browser chromium-browser; do
                (( ${+commands[$b]} )) && { browser=$b; break }
            done
        fi
        if [[ -z $browser ]] || (( ! ${+commands[$browser]} )); then
            print -u2 "yuppssh-browser: no browser found${browser:+: $browser} (set -b or YUPPSSH_BROWSER; -n for the tunnel only)"
            return 127
        fi
    fi

    integer owner=0
    if command ssh -S $sock -O check yuppssh-browser >/dev/null 2>&1; then
        print "yuppssh-browser: reusing the tunnel on 127.0.0.1:$port"
    else
        command ssh -fN -M -S $sock -o ExitOnForwardFailure=yes \
            -D 127.0.0.1:$port ${opts[-i]:+-i} ${opts[-i]} "$@" $host || {
            print -u2 "yuppssh-browser: tunnel to $host failed"
            return 1
        }
        owner=1
        if (( ${+opts[-n]} )); then
            print "yuppssh-browser: SOCKS on 127.0.0.1:$port via $host"
        else
            print "yuppssh-browser: SOCKS on 127.0.0.1:$port via $host; close the browser to close it"
        fi
    fi

    if (( ${+opts[-n]} )); then
        print -r -- "proxy: socks5h://127.0.0.1:$port"
        print -r -- "close: $kill_cmd"
        return 0
    fi

    local dir=${opts[-d]:-/tmp/chromium-ssh-proxy-$port}
    {
        command $browser --user-data-dir=$dir \
            --proxy-server=socks5://127.0.0.1:$port \
            --no-first-run --new-window
        (( owner )) && command ssh -S $sock -O exit yuppssh-browser
    } </dev/null >/dev/null 2>&1 &!
}

##? yuppssh-share [-i KEY] [-p PORT] [user@]HOST [SSH_ARGS...] - give HOST (no internet of its own) this machine's internet: a gost HTTP and SOCKS5 proxy here, reached from HOST's 127.0.0.1:PORT over ssh -R
##? -i KEY  ssh identity file (other ssh options go after HOST)
##? -p  port, here and on HOST (default 3128)
##? Prints what to run on HOST to use it: proxy variables (curl, pip, podman,
##? git over https), GIT_SSH_COMMAND for git over ssh (needs nc on HOST),
##? sudo apt, and a systemd drop-in for docker pull (the daemon ignores the
##? shell's variables; restarting it restarts its containers) with its undo.
##? SSH_ARGS go to ssh before HOST. A share already on PORT is left as is.
##? `yuppssh-share -k [-p PORT]` stops it. Needs gost here; HOST needs only sshd.
function yuppssh-share() {
    emulate -L zsh
    [[ $1 == (-h|--help) ]] && { _zc_yuppssh_notes $0; return 0 }
    local -A opts
    local usage='usage: yuppssh-share [-i KEY] [-p PORT] [-k] [user@]HOST [SSH_ARGS...]'
    zparseopts -D -F -A opts p: k i: 2>/dev/null || { _zc_yuppssh_usage $usage; return 2 }
    local port=${opts[-p]:-3128}
    if [[ $port != <1-65535> ]]; then
        _zc_yuppssh_usage $usage
        return 2
    fi
    local dir=${XDG_RUNTIME_DIR:-/tmp}
    local sock=$dir/yuppssh-share-$port.sock pidfile=$dir/yuppssh-share-$port.pid pid
    local kill_cmd="yuppssh-share -k${${port:#3128}:+ -p $port}"

    if (( ${+opts[-k]} )); then
        integer stopped=0
        if command ssh -S $sock -O check yuppssh-share >/dev/null 2>&1; then
            command ssh -S $sock -O exit yuppssh-share 2>/dev/null && stopped=1
        fi
        if pid=$(_zc_yuppssh_pid $pidfile); then
            kill $pid && stopped=1
        fi
        zmodload -F zsh/files b:zf_rm
        zf_rm -f -- $pidfile
        if (( ! stopped )); then
            print -u2 "yuppssh-share: nothing shared on port $port"
            return 1
        fi
        print -r -- "yuppssh-share: stopped the share on port $port"
        return 0
    fi

    if (( ! $# )); then
        _zc_yuppssh_usage $usage
        return 2
    fi
    local host=$1
    shift
    if (( ! ${+commands[gost]} )); then
        print -u2 "yuppssh-share: gost not found (https://github.com/go-gost/gost)"
        return 127
    fi
    if command ssh -S $sock -O check yuppssh-share >/dev/null 2>&1; then
        print -r -- "yuppssh-share: already sharing on port $port"
        _zc_yuppssh_share_hints $host $port "$kill_cmd"
        return 0
    fi

    if ! pid=$(_zc_yuppssh_pid $pidfile); then
        _zc_yuppssh_gost $0 $port $pidfile || return 1
        pid=$REPLY
    fi
    command ssh -fN -M -S $sock -o ExitOnForwardFailure=yes \
        -R 127.0.0.1:$port:127.0.0.1:$port ${opts[-i]:+-i} ${opts[-i]} "$@" $host || {
        kill $pid 2>/dev/null
        zmodload -F zsh/files b:zf_rm
        zf_rm -f -- $pidfile
        print -u2 "yuppssh-share: forward to $host failed"
        return 1
    }
    print -r -- "yuppssh-share: $host reaches the internet through this machine on its 127.0.0.1:$port"
    _zc_yuppssh_share_hints $host $port "$kill_cmd"
}

##? _zc_yuppssh_gost NAME PORT PIDFILE - start gost's HTTP and SOCKS5 proxy on 127.0.0.1:PORT; $REPLY is its pid, kept in PIDFILE
function _zc_yuppssh_gost() {
    # auto: one listener for HTTP and SOCKS. Loopback only; the host reaches
    # it through the ssh forward.
    command gost -L auto://127.0.0.1:$2 </dev/null >/dev/null 2>&1 &!
    REPLY=$!
    print -r -- $REPLY >| $3
    zmodload zsh/zselect
    zselect -t 30
    if ! kill -0 $REPLY 2>/dev/null; then
        zmodload -F zsh/files b:zf_rm
        zf_rm -f -- $3
        print -u2 "$1: gost failed to listen on 127.0.0.1:$2 (port in use? try -p)"
        return 1
    fi
}

##? _zc_yuppssh_deploy - find the chezmoi-deploy checkout (ZSSH_DEPLOY, next to the chezmoi repo, or in the data dir); $REPLY is its path
function _zc_yuppssh_deploy() {
    emulate -L zsh
    local d src top
    local -a cands=()
    [[ -n $ZSSH_DEPLOY ]] && cands+=($ZSSH_DEPLOY)
    if (( ${+commands[chezmoi]} )); then
        src=$(command chezmoi source-path 2>/dev/null)
        if [[ -n $src ]] && top=$(command git -C $src rev-parse --show-toplevel 2>/dev/null) && [[ -n $top ]]; then
            cands+=(${top:h}/chezmoi-deploy)
        fi
    fi
    cands+=(${XDG_DATA_HOME:-$HOME/.local/share}/chezmoi-deploy)
    for d in $cands; do
        if [[ -f $d/portable/static/make.sh ]]; then
            REPLY=$d
            return 0
        fi
    done
    REPLY=
    return 1
}

##? _zc_yuppssh_tool NAME ARCH - path of the cached static NAME (make or git) for ARCH, built with chezmoi-deploy when missing; $REPLY is the path, or on failure the reason
function _zc_yuppssh_tool() {
    emulate -L zsh
    zmodload -F zsh/files b:zf_mkdir b:zf_mv b:zf_rm
    local name=$1 arch=$2 deploy line log=
    local file=$name
    [[ $name == git ]] && file=git.tar.gz
    local dir=${YUPPSSH_TOOLS_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/yuppssh/tools}/$arch
    if [[ -e $dir/$file ]]; then
        REPLY=$dir/$file
        return 0
    fi
    if ! _zc_yuppssh_deploy; then
        REPLY='no chezmoi-deploy checkout (set ZSSH_DEPLOY)'
        return 1
    fi
    deploy=$REPLY
    zf_mkdir -p -- $dir || { REPLY="the $name build failed"; return 1 }
    local tmp=$dir/.$file.$$.$RANDOM
    print -u2 "yuppssh-proxy-shell: building $name for $arch with $deploy (the first build takes minutes)"
    {
        # stdout goes to the terminal's stderr; the recipe's stderr is shown and kept.
        command $deploy/portable/static/$name.sh $arch $tmp 2>&1 >&2 | while IFS= read -r line; do
            print -ru2 -- $line
            log+=$line$'\n'
        done
        if (( pipestatus[1] == 0 )) && [[ -s $tmp ]] && zf_mv -f -- $tmp $dir/$file; then
            REPLY=$dir/$file
            return 0
        fi
        if [[ $log == *"no static build for $arch"* ]]; then
            REPLY="no static build for $arch"
        else
            REPLY="the $name build failed"
        fi
        return 1
    } always {
        zf_rm -f -- $tmp
    }
}

##? _zc_yuppssh_aux HOST CMD SSH_OPTS... - run CMD on HOST with ssh and no forwarding, no shared connection; the flags go before a caller's `--`
function _zc_yuppssh_aux() {
    local host=$1 cmd=$2
    shift 2
    local -a pre post
    local i=${@[(i)--]}
    pre=("$@[1,i-1]") post=("$@[i,-1]")
    (( i > $# )) && post=()
    command ssh -o ForwardAgent=no -o ClearAllForwardings=yes $pre -a -S none -o ControlPath=none $post $host $cmd
}

##? _zc_yuppssh_probe HOST SSH_OPTS... - ask HOST (with sh) for its arch, the tools it lacks, a git without https, and whether /tmp runs files, tar and gzip; $REPLY is the lines
function _zc_yuppssh_probe() {
    local host=$1 script
    shift
    script='echo "arch $(uname -m)"
m=
for t in git make; do command -v "$t" >/dev/null 2>&1 || m="$m $t"; done
echo "missing$m"
if command -v git >/dev/null 2>&1; then
    e=$(git --exec-path 2>/dev/null)
    [ -x "$e/git-remote-https" ] || echo "shadow git"
fi
x=$(mktemp -d /tmp/yuppssh-proxy.XXXXXX) && {
    trap '\''rm -rf "$x"'\'' EXIT HUP INT TERM
    printf "#!/bin/sh\nexit 0\n" >"$x/t" && chmod 700 "$x/t"
    if "$x/t" >/dev/null 2>&1; then echo "exec yes"; else echo "exec no"; fi
} || echo "exec no"
for t in tar gzip; do
    if command -v "$t" >/dev/null 2>&1; then echo "$t yes"; else echo "$t no"; fi
done'
    REPLY=$(_zc_yuppssh_aux $host "sh -c ${(qq)script}" "$@" </dev/null)
}

##? _zc_yuppssh_stage STAGE NAME FILE - add the cached static NAME (make or git) in FILE to STAGE/tools
function _zc_yuppssh_stage() {
    emulate -L zsh
    zmodload -F zsh/files b:zf_mkdir
    zf_mkdir -p -- $1/tools/bin || return 1
    if [[ $2 == make ]]; then
        command cp -- $3 $1/tools/bin/make
    else
        command tar -C $1/tools -xf $3
    fi
}

##? _zc_yuppssh_ship HOST SSH_OPTS... - upload the static git and make that HOST lacks (or a git without https) to a temp dir there; $REPLY is that dir (empty: nothing shipped), $reply the names, _zc_yuppssh_shadow=1 when git replaces one without https. Never fails
function _zc_yuppssh_ship() {
    emulate -L zsh
    zmodload -F zsh/files b:zf_rm
    local host=$1 line n stage d i z=
    shift
    local -a w names ok files
    local -A p
    typeset -g _zc_yuppssh_shadow=
    REPLY= reply=()
    if _zc_yuppssh_probe $host "$@"; then
        for line in ${(f)REPLY}; do
            w=(${=line})
            p[$w[1]]=${w[2,-1]}
        done
    fi
    REPLY=
    if [[ -z $p[arch] || -z $p[exec] ]]; then
        print -u2 "yuppssh-proxy-shell: not shipping tools: could not probe $host"
        return 0
    fi
    [[ $p[missing] == *git* || -n $p[shadow] ]] && names+=git
    [[ $p[missing] == *make* ]] && names+=make
    (( $#names )) || return 0
    if [[ $p[exec] != yes ]]; then
        print -u2 "yuppssh-proxy-shell: not shipping ${(j:, :)names}: /tmp on $host is noexec"
        return 0
    elif [[ $p[tar] != yes ]]; then
        print -u2 "yuppssh-proxy-shell: not shipping ${(j:, :)names}: $host has no tar"
        return 0
    fi
    for n in $names; do
        if _zc_yuppssh_tool $n $p[arch]; then
            ok+=$n files+=$REPLY
        else
            print -u2 "yuppssh-proxy-shell: not shipping $n: $REPLY"
        fi
    done
    REPLY=
    (( $#ok )) || return 0
    [[ $p[gzip] == yes ]] && z=z
    # Run by sh on HOST: unpack the stream into a new temp dir and print it.
    local unpack='d=$(mktemp -d /tmp/yuppssh-proxy.XXXXXX) || exit 1
if tar -x@Z@f - -C "$d"; then echo "yuppssh-dir @N@ $d"; else rm -rf "$d"; exit 1; fi'
    stage=$(command mktemp -d "${TMPDIR:-/tmp}/yuppssh-stage.XXXXXX") || {
        print -u2 "yuppssh-proxy-shell: not shipping ${(j:, :)ok}: could not make a staging dir"
        return 0
    }
    local out rline nonce=$RANDOM$RANDOM$RANDOM$RANDOM
    local -a st
    {
        for i in {1..$#ok}; do
            _zc_yuppssh_stage $stage $ok[i] $files[i] || {
                print -u2 "yuppssh-proxy-shell: not shipping ${(j:, :)ok}: could not unpack $ok[i]"
                return 0
            }
        done
        command tar -C $stage -c${z}f - tools |
            _zc_yuppssh_aux $host "sh -c ${(qq)${${unpack//@Z@/$z}//@N@/$nonce}}" "$@" >| $stage/out
        st=(${pipestatus})
        out=$(<$stage/out)
        local -a dirs
        local x='[A-Za-z0-9]'
        dirs=(${${(M)${(f)out}:#yuppssh-dir $nonce /tmp/yuppssh-proxy.${~x}${~x}${~x}${~x}${~x}${~x}}#yuppssh-dir $nonce })
        d=
        (( $#dirs == 1 )) && d=$dirs[1]
        if (( $#dirs && (st[1] || st[2] || $#dirs > 1) )); then
            _zc_yuppssh_aux $host "rm -rf ${(j: :)${(@q)dirs}}" "$@" </dev/null >/dev/null 2>&1
            d=
        fi
    } always {
        zf_rm -rf -- $stage
    }
    if [[ -z $d ]]; then
        print -u2 "yuppssh-proxy-shell: not shipping ${(j:, :)ok}: the upload failed"
        return 0
    fi
    REPLY=$d reply=($ok)
    [[ -n $p[shadow] && $ok[(Ie)git] -gt 0 ]] && _zc_yuppssh_shadow=1
    return 0
}

##? _zc_yuppssh_jstr STRING - $REPLY is STRING as a JSON string, quotes included; fails on other control characters
function _zc_yuppssh_jstr() {
    local s=$1
    s=${s//\\/\\\\}
    s=${s//\"/\\\"}
    s=${s//$'\n'/\\n}
    s=${s//$'\t'/\\t}
    s=${s//$'\r'/\\r}
    [[ $s == *[[:cntrl:]]* ]] && return 1
    REPLY=\"$s\"
}

##? _zc_yuppssh_valid_host NAME - succeed for a DNS name: labels of 1-63 letters, digits and -, not starting or ending with -, 253 characters at most; no port (the registries are on 443)
function _zc_yuppssh_valid_host() {
    emulate -L zsh
    local h=$1 l
    (( $#h && $#h <= 253 )) || return 1
    [[ $h == (.*|*.|*..*) ]] && return 1
    for l in "${(@s:.:)h}"; do
        [[ $l =~ '^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$' ]] || return 1
    done
}

##? _zc_yuppssh_write_private FILE TEXT - write TEXT to FILE (mode 600) through a temp file next to it; FILE is untouched on a failure
function _zc_yuppssh_write_private() {
    emulate -L zsh
    zmodload -F zsh/files b:zf_chmod b:zf_mv b:zf_rm
    local tmp=$1.new.$$
    ( umask 077; print -r -- $2 >| $tmp ) && zf_chmod 600 $tmp && zf_mv -f -- $tmp $1 && return 0
    zf_rm -f -- $tmp
    return 1
}

##? _zc_yuppssh_registry_config DIR PORT HOST... - print the config for zot on 127.0.0.1:PORT over TLS: a read-only (anonymous pulls only) on-demand cache of the registries HOST..., in that order, stored in DIR/zot
function _zc_yuppssh_registry_config() {
    emulate -L zsh
    local dir=$1 port=$2 h regs= root cert key log creds
    shift 2
    _zc_yuppssh_jstr $dir/zot && root=$REPLY &&
        _zc_yuppssh_jstr $dir/server.crt && cert=$REPLY &&
        _zc_yuppssh_jstr $dir/server.key && key=$REPLY &&
        _zc_yuppssh_jstr $dir/zot.log && log=$REPLY &&
        _zc_yuppssh_jstr $dir/credentials.json && creds=$REPLY || return 1
    for h in "$@"; do
        _zc_yuppssh_jstr https://$h || return 1
        regs+=${regs:+,}'
        { "urls": ['$REPLY'], "onDemand": true, "tlsVerify": true }'
    done
    # docker2s2: keep the registries' Docker-format manifests (and digests) as is.
    # accessControl: anyone on this machine may read; nothing may write (the
    # cache fills itself through sync, which does not go through it).
    print -r -- '{
  "distSpecVersion": "1.1.1",
  "storage": { "rootDirectory": '$root' },
  "http": {
    "address": "127.0.0.1",
    "port": "'$port'",
    "compat": ["docker2s2"],
    "tls": { "cert": '$cert', "key": '$key' },
    "accessControl": { "repositories": { "**": { "anonymousPolicy": ["read"] } } }
  },
  "log": { "level": "warn", "output": '$log' },
  "extensions": {
    "sync": {
      "enable": true,
      "credentialsFile": '$creds',
      "registries": ['$regs'
      ]
    }
  }
}'
}

##? _zc_yuppssh_registry_ca BASE HOST... - make the local CA (BASE/ca, once) and a server cert for HOST... (BASE/registry), again when the list changes or the CA no longer verifies it; $REPLY is 1 if the cert is new, else 0
function _zc_yuppssh_registry_ca() {
    emulate -L zsh
    local base=$1 ca=$1/ca reg=$1/registry t h old=
    shift
    local want=${(j: :)@}
    (( ${+commands[openssl]} )) || return 1
    zmodload -F zsh/files b:zf_mkdir b:zf_rm b:zf_mv b:zf_chmod
    local um=$(umask)
    umask 077
    {
        zf_mkdir -p -- $ca $reg || return 1
        zf_chmod 700 $ca $reg || return 1
        if [[ ! -s $ca/ca.key || ! -s $ca/ca.crt ]]; then
            t=$ca/new.$$
            {
                command openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj /CN=yuppssh-proxy-ca \
                    -addext basicConstraints=critical,CA:TRUE -addext keyUsage=critical,keyCertSign,cRLSign \
                    -keyout $t.key -out $t.crt >/dev/null 2>&1 &&
                    zf_chmod 600 $t.key $t.crt && zf_mv -f -- $t.key $ca/ca.key && zf_mv -f -- $t.crt $ca/ca.crt
            } || { zf_rm -f -- $t.key $t.crt $ca/ca.key $ca/ca.crt; return 1 }
            zf_rm -f -- $ca/ca.srl
        fi
        zf_chmod 600 $ca/ca.key || return 1
        { old=$(<$reg/hosts) } 2>/dev/null
        REPLY=0
        if [[ $old == $want && -s $reg/server.crt && -s $reg/server.key ]] &&
            command openssl verify -CAfile $ca/ca.crt $reg/server.crt >/dev/null 2>&1; then
            zf_chmod 600 $reg/server.key || return 1
            return 0
        fi
        t=$reg/new.$$
        local -a san
        for h in "$@"; do san+=(DNS:$h); done
        print -r -- "subjectAltName=${(j:,:)san}
extendedKeyUsage=serverAuth
basicConstraints=CA:FALSE" >| $t.ext
        {
            command openssl req -newkey rsa:2048 -nodes -subj '/CN=yuppssh-proxy registry cache' \
                -keyout $t.key -out $t.csr >/dev/null 2>&1 &&
                command openssl x509 -req -in $t.csr -CA $ca/ca.crt -CAkey $ca/ca.key -CAcreateserial \
                    -days 3650 -extfile $t.ext -out $t.crt >/dev/null 2>&1 &&
                zf_chmod 600 $t.key $t.crt && zf_mv -f -- $t.key $reg/server.key && zf_mv -f -- $t.crt $reg/server.crt &&
                _zc_yuppssh_write_private $reg/hosts $want
        } || { zf_rm -f -- $t.key $t.crt $t.csr $t.ext $reg/hosts; return 1 }
        zf_rm -f -- $t.csr $t.ext
        REPLY=1
    } always {
        umask $um
    }
}

##? _zc_yuppssh_registry_creds NAME DIR HOST... - write DIR/credentials.json (mode 600) for zot's sync from docker's config; warns for a HOST with none; $REPLY is 1 if the file changed, else 0
function _zc_yuppssh_registry_creds() {
    emulate -L zsh
    local name=$1 dir=$2 cfg=${DOCKER_CONFIG:-$HOME/.docker}/config.json
    shift 2
    local h helper user pass out= got old= zero=00000000-0000-0000-0000-000000000000 k
    zmodload -F zsh/files b:zf_mkdir b:zf_chmod
    zf_mkdir -p -- $dir || return 1
    zf_chmod 700 $dir || return 1
    for h in "$@"; do
        user= pass= helper=
        if [[ -r $cfg ]] && (( ${+commands[jq]} )); then
            helper=$(command jq -r --arg h $h '.credHelpers[$h] // .credsStore // empty' $cfg 2>/dev/null)
            if [[ $helper =~ '^[A-Za-z0-9._-]+$' ]] && (( ${+commands[docker-credential-$helper]} )); then
                got=$(print -r -- $h | command docker-credential-$helper get 2>/dev/null)
                user=$(print -r -- $got | command jq -r '.Username // empty' 2>/dev/null)
                pass=$(print -r -- $got | command jq -r '.Secret // empty' 2>/dev/null)
            fi
            if [[ -z $user || -z $pass ]]; then
                user= pass=
                for k in $h https://$h; do
                    got=$(command jq -c --arg k $k '(.auths[$k] // {}) | if (.identitytoken // "") != "" then
                        ((.auth // "") | (try @base64d catch "") | split(":") | .[0] // "") as $u |
                        {u: (if $u == "" then "'$zero'" else $u end), p: .identitytoken}
                      elif (.auth // "") != "" then (.auth | @base64d | capture("^(?<u>[^:]*):(?<p>.*)$"))
                      else empty end' $cfg 2>/dev/null)
                    if [[ -n $got ]]; then
                        user=$(print -r -- $got | command jq -r '.u // .Username // empty')
                        pass=$(print -r -- $got | command jq -r '.p // .Secret // empty')
                        break
                    fi
                done
            fi
        fi
        if [[ -z $user || -z $pass ]]; then
            print -u2 "$name: no credentials for $h in ${cfg/#$HOME/~}; syncing anonymously (docker login $h; for Azure: az acr login -n NAME)"
            continue
        fi
        out+=$(U=$user P=$pass command jq -nc --arg h $h '{($h): {username: env.U, password: env.P}}')$'\n'
    done
    if (( ${+commands[jq]} )); then
        out=$(print -r -- $out | command jq -s 'add // {}')
    else
        out='{}'
    fi
    { old=$(<$dir/credentials.json) } 2>/dev/null
    REPLY=0
    if [[ $old == $out ]]; then
        zf_chmod 600 $dir/credentials.json || return 1
        return 0
    fi
    _zc_yuppssh_write_private $dir/credentials.json $out || return 1
    REPLY=1
}

##? _zc_yuppssh_starttime PID - print when PID started (field 22 of /proc/PID/stat); fails if there is no such process
function _zc_yuppssh_starttime() {
    emulate -L zsh
    local st
    { st=$(</proc/$1/stat) } 2>/dev/null || return 1
    st=(${(s: :)${st##*) }})
    [[ -n $st[20] ]] && print -r -- $st[20]
}

##? _zc_yuppssh_is_zot PID CONF STARTFILE - succeed if PID is the process that STARTFILE names (by start time) and runs `zot serve CONF`
function _zc_yuppssh_is_zot() {
    emulate -L zsh
    local -a cl
    local a want now
    { want=$(<$3) } 2>/dev/null
    now=$(_zc_yuppssh_starttime $1) || return 1
    [[ -n $want && $want == $now ]] || return 1
    { while IFS= read -r -d '' a; do cl+=($a); done </proc/$1/cmdline } 2>/dev/null
    (( $#cl >= 3 )) && [[ $cl[-2] == serve && $cl[-1] == $2 && ( $cl[1]:t == zot || $cl[2]:t == zot ) ]]
}

##? _zc_yuppssh_ports_taken HOST "PORT..." SSH_OPTS... - ask HOST (one ssh call, bash's /dev/tcp) which of the PORTs something listens on at 127.0.0.1; $reply is those ports (unknown counts as free)
function _zc_yuppssh_ports_taken() {
    emulate -L zsh
    local host=$1 ports=$2 out
    shift 2
    reply=()
    [[ -n $ports ]] || return 0
    local probe="for p in $ports; do (exec 3<>/dev/tcp/127.0.0.1/\$p) 2>/dev/null && echo \"yuppssh-port-taken \$p\"; done"
    out=$(_zc_yuppssh_aux $host "bash -c ${(qq)probe}" "$@" </dev/null 2>/dev/null)
    local l
    for l in ${(f)out}; do
        [[ $l == "yuppssh-port-taken "<1-> ]] && reply+=(${l#yuppssh-port-taken })
    done
}

##? _zc_yuppssh_registry NAME - start zot over TLS as a cache of the registries in YUPPSSH_REGISTRIES (see _zc_yuppssh_registry_config), restarting it when its cert, credentials or config changed; $REPLY is its port. It stays up for later shells. Fails with a warning, never fatally
function _zc_yuppssh_registry() {
    emulate -L zsh
    local name=$1 port=${YUPPSSH_REGISTRY_PORT:-5443} rt=${XDG_RUNTIME_DIR:-/tmp}
    local base=${XDG_DATA_HOME:-$HOME/.local/share}/yuppssh pid h
    local dir=$base/registry pidfile=$rt/yuppssh-registry.pid portfile=$rt/yuppssh-registry.port startfile=$rt/yuppssh-registry.start
    local -a hosts=(${=YUPPSSH_REGISTRIES})
    (( $#hosts )) || return 1
    if [[ $port != <1-65535> ]]; then
        print -u2 "$name: YUPPSSH_REGISTRY_PORT=$port is not a port; registry cache off"
        return 1
    fi
    for h in $hosts; do
        if ! _zc_yuppssh_valid_host $h; then
            print -u2 "$name: YUPPSSH_REGISTRIES: $h is not a host name (no ports: registries must be on 443); registry cache off"
            return 1
        fi
    done
    local cert_new creds_new
    if (( ! ${+commands[zot]} )); then
        print -u2 "$name: zot not found (https://github.com/project-zot/zot); registry cache off"
        return 1
    fi
    if (( ! ${+commands[openssl]} )); then
        print -u2 "$name: openssl not found; registry cache off"
        return 1
    fi
    _zc_yuppssh_registry_ca $base $hosts || {
        print -u2 "$name: could not make or secure the registry cache's certificate; registry cache off"
        return 1
    }
    cert_new=$REPLY
    _zc_yuppssh_registry_creds $name $dir $hosts || {
        print -u2 "$name: could not set up the registry cache's credentials file in $dir; registry cache off"
        return 1
    }
    creds_new=$REPLY
    local conf old=
    conf=$(_zc_yuppssh_registry_config $dir $port $hosts) || {
        print -u2 "$name: could not make the registry cache's config; registry cache off"
        return 1
    }
    { old=$(<$dir/zot.json) } 2>/dev/null
    zmodload -F zsh/files b:zf_mkdir b:zf_rm
    # A pid in the file that is not our zot (the pid was reused) is neither
    # reused nor killed.
    if pid=$(_zc_yuppssh_pid $pidfile) && _zc_yuppssh_is_zot $pid $dir/zot.json $startfile; then
        if [[ $cert_new == 0 && $creds_new == 0 && $old == $conf ]]; then
            REPLY=$port
            return 0
        fi
        kill $pid 2>/dev/null
        zmodload zsh/zselect
        integer n
        for (( n = 0; n < 50; n++ )); do
            kill -0 $pid 2>/dev/null || break
            zselect -t 10
        done
    fi
    zf_rm -f -- $pidfile $portfile $startfile
    zf_mkdir -p -- $dir/zot || return 1
    print -r -- $conf >| $dir/zot.json || return 1
    command zot serve $dir/zot.json </dev/null >/dev/null 2>&1 &!
    pid=$!
    print -r -- $pid >| $pidfile
    print -r -- $port >| $portfile
    print -r -- $(_zc_yuppssh_starttime $pid) >| $startfile
    zmodload zsh/zselect
    zselect -t 30
    if ! kill -0 $pid 2>/dev/null; then
        zf_rm -f -- $pidfile $portfile $startfile
        print -u2 "$name: the registry cache's zot failed to listen on 127.0.0.1:$port (port in use? see $dir/zot.log; YUPPSSH_REGISTRY_PORT moves it); registry cache off"
        return 1
    fi
    REPLY=$port
}

##? _zc_yuppssh_is_gitcache PID STARTFILE - succeed if PID is the process that STARTFILE names (by start time) and runs zc-git-cache
function _zc_yuppssh_is_gitcache() {
    emulate -L zsh
    local -a cl
    local a want now
    { want=$(<$2) } 2>/dev/null
    now=$(_zc_yuppssh_starttime $1) || return 1
    [[ -n $want && $want == $now ]] || return 1
    { while IFS= read -r -d '' a; do cl+=($a); done </proc/$1/cmdline } 2>/dev/null
    (( $#cl >= 2 )) && [[ $cl[1]:t == zc-git-cache || $cl[2]:t == zc-git-cache ]]
}

##? _zc_yuppssh_rundir - $REPLY is the directory for runtime state: $XDG_RUNTIME_DIR, else a private per-user one under ${TMPDIR:-/tmp} (created mode 700; refused, with status 1, if it is not a real directory of yours with that mode)
function _zc_yuppssh_rundir() {
    emulate -L zsh
    if [[ -n $XDG_RUNTIME_DIR ]]; then
        REPLY=$XDG_RUNTIME_DIR
        return 0
    fi
    zmodload -F zsh/stat b:zstat 2>/dev/null
    local d=${TMPDIR:-/tmp}/yuppssh-$UID
    [[ -e $d || -L $d ]] || command mkdir -m 700 -- $d 2>/dev/null
    [[ -d $d && ! -L $d && -O $d && $(zstat -s +mode $d 2>/dev/null) == drwx------ ]] || return 1
    REPLY=$d
}

##? _zc_yuppssh_gitcache_healthy PORT PID TOKEN - succeed if the server on 127.0.0.1:PORT answers its health request (within 1 s per read) with that pid and token
function _zc_yuppssh_gitcache_healthy() {
    emulate -L zsh
    local port=$1 pid=$2 token=$3 fd l body
    [[ -n $token ]] || return 1
    zmodload zsh/net/tcp 2>/dev/null || return 1
    ztcp 127.0.0.1 $port 2>/dev/null || return 1
    fd=$REPLY
    {
        print -nu $fd -- $'GET /.yuppssh/health HTTP/1.0\r\nHost: 127.0.0.1\r\n\r\n'
        while read -r -t 1 -u $fd l; do body+=$l; done
    } always {
        ztcp -c $fd
    }
    [[ $body == *"\"pid\": $pid,"* && $body == *"\"token\": \"$token\"}"* ]]
}

##? _zc_yuppssh_gitcache_run - the locked part of _zc_yuppssh_gitcache; reads that function's variables (zsh dynamic scope)
function _zc_yuppssh_gitcache_run() {
    local pid oldport old= ready n line token cpid ok=
    { old=$(<$stored) } 2>/dev/null
    if pid=$(_zc_yuppssh_pid $pidfile) && _zc_yuppssh_is_gitcache $pid $startfile; then
        { oldport=$(<$portfile); token=$(<$tokenfile) } 2>/dev/null
        if [[ $old == "$mirrors" && $oldport == $port ]] && _zc_yuppssh_gitcache_healthy $port $pid $token; then
            REPLY=$port
            return 0
        fi
        kill $pid 2>/dev/null
        zmodload zsh/zselect
        for (( n = 0; n < 50; n++ )); do
            kill -0 $pid 2>/dev/null || break
            zselect -t 10
        done
    fi
    zf_rm -f -- $pidfile $portfile $startfile $stored $tokenfile
    zf_mkdir -p -- $base/git || { print -u2 "$name: cannot create $base/git; git cache off"; return 1 }
    ready=$rt/yuppssh-git-cache.ready.$$.$RANDOM
    zf_rm -f -- $ready $ready.pid
    command python3 $_zc_remote_bin/zc-git-cache --detach --ready $ready --port $port --root $base/git --log $base/git-cache.log $mirrors </dev/null >/dev/null 2>&1 &!
    zmodload zsh/zselect
    {
        for (( n = 0; n < ${YUPPSSH_GIT_READY_TIMEOUT:-5} * 100; n++ )); do
            [[ -s $ready ]] && break
            zselect -t 10
        done
        { line=$(<$ready) } 2>/dev/null
        if [[ $line == "listening 127.0.0.1:$port pid="<1->" token="?* ]]; then
            cpid=${${line#* pid=}%% *} token=${line##* token=} ok=1
        fi
    } always {
        # Failure or Ctrl-C before the server is published: stop it.
        if [[ -z $ok ]]; then
            { cpid=$(<$ready.pid) } 2>/dev/null
            [[ $cpid == <1-> ]] && kill $cpid 2>/dev/null
        fi
        zf_rm -f -- $ready $ready.pid
    }
    if [[ -z $ok ]]; then
        print -u2 "$name: the git cache failed to listen on 127.0.0.1:$port (port in use? find it with: ss -ltnp 'sport = :$port'; an old cache: pkill -f 'zc-git-cache .*--port $port'; YUPPSSH_GIT_PORT moves it); git cache off"
        return 1
    fi
    print -r -- $cpid >| $pidfile
    print -r -- $port >| $portfile
    print -r -- $(_zc_yuppssh_starttime $cpid) >| $startfile
    print -r -- $token >| $tokenfile
    print -r -- "$mirrors" >| $stored
    REPLY=$port
}

##? _zc_yuppssh_gitcache NAME - start the git cache (bin/zc-git-cache) for the prefixes in YUPPSSH_GIT_MIRRORS, restarting it when they changed or it does not answer; $REPLY is its port, $reply the KEY=PREFIX pairs. It stays up for later shells (a per-user lock serializes launches). Fails with a warning, never fatally
function _zc_yuppssh_gitcache() {
    emulate -L zsh
    local name=$1 port=${YUPPSSH_GIT_PORT:-5052} rt
    local base=${XDG_DATA_HOME:-$HOME/.local/share}/yuppssh p line

    local stored=$base/git-cache.mirrors
    local -a mirrors=(${=YUPPSSH_GIT_MIRRORS}) keys
    reply=()
    (( $#mirrors )) || return 1
    if [[ $port != <1-65535> ]]; then
        print -u2 "$name: YUPPSSH_GIT_PORT=$port is not a port; git cache off"
        return 1
    fi
    port=$(( 10#$port ))
    for p in $mirrors; do
        if [[ ! $p =~ '^[A-Za-z0-9@._:/~+,-]+$' ]]; then
            print -u2 "$name: YUPPSSH_GIT_MIRRORS: unsupported characters in a prefix; git cache off"
            return 1
        fi
    done
    if (( ! ${+commands[python3]} )) || (( ! ${+commands[git]} )) || [[ ! -x $(command git --exec-path 2>/dev/null)/git-http-backend ]]; then
        print -u2 "$name: python3 and git (with git http-backend) are needed here; git cache off"
        return 1
    fi
    keys=(${(f)"$(command python3 $_zc_remote_bin/zc-git-cache --keys $mirrors 2>/dev/null)"}) || true
    if (( $#keys != $#mirrors )); then
        print -u2 "$name: YUPPSSH_GIT_MIRRORS: a prefix has no host (git@host:, https://host/, ssh://user@host/); git cache off"
        return 1
    fi
    reply=()
    for line in $keys; do reply+=(${line%% *}=${line#* }); done
    local -a keep=($reply)
    local pidfile portfile startfile tokenfile
    _zc_yuppssh_rundir || {
        print -u2 "$name: ${TMPDIR:-/tmp}/yuppssh-$UID is not a private directory of yours; git cache off"
        reply=()
        return 1
    }
    rt=$REPLY pidfile=$REPLY/yuppssh-git-cache.pid portfile=$REPLY/yuppssh-git-cache.port startfile=$REPLY/yuppssh-git-cache.start tokenfile=$REPLY/yuppssh-git-cache.token
    zmodload -F zsh/files b:zf_mkdir b:zf_rm
    zmodload zsh/system
    integer lockfd rc
    : >>$rt/yuppssh-git-cache.lock
    zsystem flock -t 15 -f lockfd $rt/yuppssh-git-cache.lock || {
        print -u2 "$name: another yuppssh-proxy-shell holds the git cache lock; git cache off"
        reply=()
        return 1
    }
    {
        _zc_yuppssh_gitcache_run
        rc=$?
    } always {
        exec {lockfd}>&-
    }
    (( rc )) && reply=() || reply=($keep)
    return rc
}

##? yuppssh-proxy-shell [-i KEY] [-p PORT] [user@]HOST [SSH_ARGS...] - a shell on HOST (no internet of its own) that reaches the internet through this machine; exit it to close the proxy
##? -i KEY  ssh identity file (other ssh options go after HOST)
##? -p  port, here and on HOST (default 3129; yuppssh-share uses 3128)
##? The shell is bash, with your ~/.bashrc, plus: the proxy variables; apt,
##? apt-get, git, curl, wget, pip, pip3, podman and docker (those HOST has)
##? wrapped so they print a [yuppssh-proxy] line saying how they connect, also
##? under sudo, which keeps apt's proxy options but drops the variables;
##? GIT_SSH_COMMAND through OpenBSD nc or socat; docker-proxy-on/off for docker
##? pull (a systemd drop-in, undone on exit); a [yuppssh-proxy] prompt and a
##? banner (`yuppssh-proxy` prints it again). Nothing stays on HOST: the files
##? are in a temp dir removed on exit. Needs gost here, bash on HOST.
##? docker login (e.g. to a private registry, pulled over the proxy) keeps its
##? credentials in the temp dir (DOCKER_CONFIG), so they go on exit.
##? The shell forwards your ssh agent (-A) so git over ssh can use your keys.
##? SSH_ARGS go to ssh before HOST, after -A: pass -a to turn agent forwarding off.
##? git or make missing on HOST (or a git without https) are shipped into the
##? session dir from ~/.cache/yuppssh/tools/ARCH, built once with chezmoi-deploy;
##? nothing stays on HOST.
##? With YUPPSSH_GIT_MIRRORS (space-separated URL prefixes of a private git
##? server, e.g. "git@git.example.com: https://git.example.com/"), python3 and
##? git here, git fetch/clone/pull/submodules on HOST go through a read-only
##? mirror cache here (127.0.0.1:${YUPPSSH_GIT_PORT:-5052}, left running; PORT+2
##? on HOST; mirrors in ~/.local/share/yuppssh/git), so they keep working when
##? this machine is offline once fetched. Remote URLs stay as they are (session-
##? only GIT_CONFIG_* insteadOf); pushes go to the real remote. Not under
##? sudo git (it drops the variables); git LFS objects are not cached.
##? With YUPPSSH_REGISTRIES (space-separated private registry host names, e.g.
##? registry.example.io) and zot and openssl here, docker-proxy-on also makes
##? HOST's docker pull from those registries through a TLS zot cache here
##? (127.0.0.1:${YUPPSSH_REGISTRY_PORT:-5443}, left running; PORT+1 on HOST):
##? the names point at 127.0.0.1 in HOST's /etc/hosts, a local CA is trusted in
##? /etc/docker/certs.d, and socat (needed on HOST) takes its port 443 there.
##? Images pulled once stay available offline. The cache logs in with your
##? docker config (docker login NAME; az acr login -n NAME) as the zot here.
function yuppssh-proxy-shell() {
    emulate -L zsh
    [[ $1 == (-h|--help) ]] && { _zc_yuppssh_notes $0; return 0 }
    local -A opts
    local usage='usage: yuppssh-proxy-shell [-i KEY] [-p PORT] [user@]HOST [SSH_ARGS...]'
    zparseopts -D -F -A opts p: i: 2>/dev/null || { _zc_yuppssh_usage $usage; return 2 }
    local port=${opts[-p]:-3129}
    if [[ $port != <1-65535> ]] || (( ! $# )); then
        _zc_yuppssh_usage $usage
        return 2
    fi
    local host=$1
    shift
    if (( ! ${+commands[gost]} )); then
        print -u2 "yuppssh-proxy-shell: gost not found (https://github.com/go-gost/gost)"
        return 127
    fi
    local rc wrap
    { rc=$(<$_zc_remote_proxy/rc.bash) && wrap=$(<$_zc_remote_proxy/wrap.sh) } 2>/dev/null || {
        print -u2 "yuppssh-proxy-shell: missing $_zc_remote_proxy"
        return 1
    }
    zmodload -F zsh/datetime p:EPOCHSECONDS
    rc=${rc//@PORT@/$port} wrap=${wrap//@PORT@/$port}
    local pidfile=${XDG_RUNTIME_DIR:-/tmp}/yuppssh-proxy-shell-$port.pid pid
    _zc_yuppssh_gost $0 $port $pidfile || return 1
    pid=$REPLY
    # Ctrl-C while shipping (a build can take minutes) must not leave gost up.
    local shipdir shipped= n
    zmodload -F zsh/files b:zf_rm
    {
        _zc_yuppssh_ship $host ${opts[-i]:+-i} ${opts[-i]} "$@"
        shipdir=$REPLY
    } always {
        if (( TRY_BLOCK_ERROR )); then
            kill $pid 2>/dev/null
            zf_rm -f -- $pidfile
        fi
    }
    for n in $reply; do
        [[ $n == git && -n $_zc_yuppssh_shadow ]] && n+=" (this host's has no https)"
        shipped+=${shipped:+, }$n
    done
    # Optional caches, each on its own HOST port: PORT+1 forwards to the TLS
    # zot for the private registries, PORT+2 to the git cache. One ssh call
    # asks which of those ports HOST already uses.
    local regs= regpem= reg_port gitmirrors= git_port want=
    local -a reg_fwd git_fwd taken
    local want_reg= want_git=
    [[ -n ${YUPPSSH_REGISTRIES//[[:space:]]/} ]] && want_reg=1
    [[ -n ${YUPPSSH_GIT_MIRRORS//[[:space:]]/} ]] && want_git=1
    if [[ -n $want_reg ]] && (( port > 65534 )); then
        print -u2 "$0: PORT+1 is not a port; registry cache off (use a lower -p)"
        want_reg=
    fi
    if [[ -n $want_git ]] && (( port > 65533 )); then
        print -u2 "$0: PORT+2 is not a port; git cache off (use a lower -p)"
        want_git=
    fi
    [[ -n $want_reg ]] && want+=" $(( port + 1 ))"
    [[ -n $want_git ]] && want+=" $(( port + 2 ))"
    _zc_yuppssh_ports_taken $host "${want# }" ${opts[-i]:+-i} ${opts[-i]} "$@"
    taken=($reply)
    if [[ -n $want_reg ]]; then
        if (( ${taken[(Ie)$(( port + 1 ))]} )); then
            print -u2 "$0: port $(( port + 1 )) on $host is in use; registry cache off (try another -p)"
        elif _zc_yuppssh_registry $0; then
            reg_port=$REPLY regs=${(j: :)${=YUPPSSH_REGISTRIES}}
            regpem=$(<${XDG_DATA_HOME:-$HOME/.local/share}/yuppssh/ca/ca.crt)
            reg_fwd=(-R 127.0.0.1:$(( port + 1 )):127.0.0.1:$reg_port)
        fi
    fi
    if [[ -n $want_git ]]; then
        if (( ${taken[(Ie)$(( port + 2 ))]} )); then
            print -u2 "$0: port $(( port + 2 )) on $host is in use; git cache off (try another -p)"
        elif _zc_yuppssh_gitcache $0; then
            git_port=$REPLY gitmirrors=${(j: :)reply}
            git_fwd=(-R 127.0.0.1:$(( port + 2 )):127.0.0.1:$git_port)
        fi
    fi
    # Fixed tokens first, then what comes from the user's configuration.
    rc=${${${rc//@REGPORT@/${regs:+$(( port + 1 ))}}//@GITPORT@/${gitmirrors:+$(( port + 2 ))}}//@SHIPPED@/$shipped}
    # The login time as late as can be: shipping can take minutes, and the
    # shell on HOST reads the delay as clock skew.
    rc=${rc//@NOW@/$EPOCHSECONDS}
    rc=${${${rc//@REGISTRIES@/$regs}//@GITMIRRORS@/$gitmirrors}//@ORIGIN@/${HOST%%.*}}
    wrap=${${${wrap//@REGISTRIES@/$regs}//@GITMIRRORS@/$gitmirrors}//@ORIGIN@/${HOST%%.*}}
    local dline='d=$(mktemp -d /tmp/yuppssh-proxy.XXXXXX) || exit 1'
    [[ -n $shipdir ]] && dline="d=${(qq)shipdir}"
    # Run by sh on HOST: the files in a temp dir, links for the tools HOST
    # has, then the shell; the dir goes when it ends, however it ends.
    local remote=$dline'
trap '\''rm -rf "$d"'\'' EXIT HUP INT TERM
mkdir "$d/bin" "$d/docker" &&
printf "%s\n" '${(qq)rc}' >"$d/rc" &&
printf "%s\n" '${(qq)wrap}' >"$d/bin/.wrap" &&
'${regpem:+'printf "%s\n" '${(qq)regpem}' >"$d/registry-ca.crt" &&
'}'chmod 755 "$d/bin/.wrap" || exit 1
if [ -d "$d/tools/bin" ]; then PATH="$d/tools/bin:$PATH"; export PATH; fi
for t in apt apt-get git curl wget pip pip3 podman docker; do
    command -v "$t" >/dev/null 2>&1 && ln -s .wrap "$d/bin/$t"
done
command -v bash >/dev/null 2>&1 || { echo "yuppssh-proxy-shell: no bash here" >&2; exit 1; }
bash --rcfile "$d/rc" -i'
    print -r -- "yuppssh-proxy-shell: shell on $host with internet through this machine (127.0.0.1:$port); exit it to close the proxy"
    integer status_
    # Its own connection: on a shared one (ControlMaster) the -R forward
    # would outlive this shell.
    command ssh -A -t -o ControlPath=none -o ExitOnForwardFailure=yes \
        -R 127.0.0.1:$port:127.0.0.1:$port $reg_fwd $git_fwd ${opts[-i]:+-i} ${opts[-i]} "$@" $host "sh -c ${(qq)remote}"
    status_=$?
    if (( status_ == 255 )) && [[ -n $shipdir ]]; then
        _zc_yuppssh_aux $host "rm -rf ${(q)shipdir}" ${opts[-i]:+-i} ${opts[-i]} "$@" </dev/null >/dev/null 2>&1
    fi
    kill $pid 2>/dev/null
    zf_rm -f -- $pidfile
    print -r -- "yuppssh-proxy-shell: closed the proxy for $host"
    return status_
}

##? _zc_yuppssh_share_hints HOST PORT STOP - print what to run on HOST to use a share on PORT
function _zc_yuppssh_share_hints() {
    local host=$1 port=$2 url=http://127.0.0.1:$2
    local dropin=/etc/systemd/system/docker.service.d/yuppssh-proxy.conf
    print -r -- "on $host:"
    print -r -- "  shell (curl, pip, podman, git over https):"
    print -r -- "    export http_proxy=$url https_proxy=$url HTTP_PROXY=$url HTTPS_PROXY=$url all_proxy=socks5h://127.0.0.1:$port no_proxy=localhost,127.0.0.1"
    print -r -- "  git over ssh (needs nc on $host):"
    print -r -- "    export GIT_SSH_COMMAND='ssh -o ProxyCommand=\"nc -X 5 -x 127.0.0.1:$port %h %p\"'"
    print -r -- "  sudo apt:"
    print -r -- "    sudo apt -o Acquire::http::Proxy=$url -o Acquire::https::Proxy=$url update"
    print -r -- "  docker pull (restarts the daemon and its containers):"
    print -r -- "    sudo mkdir -p ${dropin:h} && printf '[Service]\\nEnvironment=\"HTTP_PROXY=$url\" \"HTTPS_PROXY=$url\" \"NO_PROXY=localhost,127.0.0.1\"\\n' | sudo tee $dropin && sudo systemctl daemon-reload && sudo systemctl restart docker"
    print -r -- "  undo docker (before stopping the share):"
    print -r -- "    sudo rm $dropin && sudo systemctl daemon-reload && sudo systemctl restart docker"
    print -r -- "stop: $3"
}

##? yuppssh-port [-i KEY] [-L LOCAL] [-o] [user@]HOST [PORT] [SSH_ARGS...] - reach a port on HOST (a web UI, an API) at localhost here, over ssh -L
##? -i KEY  ssh identity file (other ssh options go after HOST)
##? Without PORT, lists what listens on HOST and picks with fzf.
##? -L  local port (default PORT, or 10000+PORT below 1024)
##? -o  open http://localhost:LOCAL in the browser
##? A tunnel already on LOCAL is left as is. `yuppssh-port` lists the tunnels;
##? `yuppssh-port -k [LOCAL]` closes one, or all of them.
function yuppssh-port() {
    emulate -L zsh
    setopt extended_glob
    [[ $1 == (-h|--help) ]] && { _zc_yuppssh_notes $0; return 0 }
    local -A opts
    local usage='usage: yuppssh-port [-i KEY] [-L LOCAL] [-o] [user@]HOST [PORT] [SSH_ARGS...] | yuppssh-port [-k [LOCAL]]'
    zparseopts -D -F -A opts L: o k i: 2>/dev/null || { _zc_yuppssh_usage $usage; return 2 }
    local dir=${XDG_RUNTIME_DIR:-/tmp} sock info local_port
    local -a socks

    if (( ${+opts[-k]} )) || (( ! $# )); then
        local want=${opts[-L]:-$1}
        if [[ -n $want && $want != <1-65535> ]]; then
            _zc_yuppssh_usage $usage
            return 2
        fi
        socks=($dir/yuppssh-port-${want:-<->}.sock(N))
        integer n=0
        for sock in $socks; do
            local_port=${${sock:t:r}#yuppssh-port-}
            info=$(<${sock:r}.info) 2>/dev/null
            if ! command ssh -S $sock -O check yuppssh-port >/dev/null 2>&1; then
                zmodload -F zsh/files b:zf_rm
                zf_rm -f -- $sock ${sock:r}.info
                continue
            fi
            (( ++n ))
            if (( ${+opts[-k]} )); then
                command ssh -S $sock -O exit yuppssh-port 2>/dev/null
                zmodload -F zsh/files b:zf_rm
                zf_rm -f -- ${sock:r}.info
                print -r -- "yuppssh-port: closed localhost:$local_port ($info)"
            else
                print -r -- "localhost:$local_port  $info"
            fi
        done
        if (( ! n )); then
            print -u2 -r -- "yuppssh-port: no tunnel${want:+ on localhost:$want}"
            return 1
        fi
        return 0
    fi

    local host=$1 port=
    shift
    if [[ $1 == <1-65535> ]]; then
        port=$1
        shift
    elif [[ -n $1 && $1 != -* ]]; then
        _zc_yuppssh_usage $usage
        return 2
    fi
    (( ${+opts[-i]} )) && set -- -i ${opts[-i]} "$@"
    local target=localhost
    if [[ -z $port ]]; then
        _zc_yuppssh_pick_port $host "$@" || return
        port=${reply[1]} target=${reply[2]}
    fi
    local_port=${opts[-L]:-$port}
    (( ! ${+opts[-L]} && port < 1024 )) && local_port=$(( 10000 + port ))
    if [[ $local_port != <1-65535> ]]; then
        _zc_yuppssh_usage $usage
        return 2
    fi
    sock=$dir/yuppssh-port-$local_port.sock
    local url=http://localhost:$local_port
    if command ssh -S $sock -O check yuppssh-port >/dev/null 2>&1; then
        print -r -- "yuppssh-port: localhost:$local_port is already a tunnel ($(<${sock:r}.info)); \`yuppssh-port -k $local_port\` closes it"
    else
        command ssh -fN -M -S $sock -o ExitOnForwardFailure=yes \
            -L 127.0.0.1:$local_port:$target:$port "$@" $host || {
            print -u2 -r -- "yuppssh-port: forward to $host:$port failed (localhost:$local_port in use? try -L)"
            return 1
        }
        print -r -- "$host:$port" >| ${sock:r}.info
        print -r -- "yuppssh-port: $host:$port is at $url; \`yuppssh-port -k $local_port\` closes it"
    fi
    if (( ${+opts[-o]} )); then
        local opener=xdg-open
        [[ $OSTYPE == darwin* ]] && opener=open
        command $opener $url </dev/null >/dev/null 2>&1 &!
    fi
    return 0
}

##? _zc_yuppssh_pick_port HOST [SSH_ARGS...] - list HOST's listening TCP ports and pick one with fzf: reply=(PORT TARGET)
function _zc_yuppssh_pick_port() {
    emulate -L zsh
    setopt extended_glob
    local host=$1
    shift
    local out line addr port proc
    out=$(command ssh "$@" $host 'ss -Hltnp 2>/dev/null || ss -Hltn') || {
        print -u2 -r -- "yuppssh-port: cannot list ports on $host (needs ss there)"
        return 1
    }
    local -a rows
    local -A seen
    for line in ${(f)out}; do
        local -a f=(${=line})
        addr=$f[4] port=${f[4]##*:}
        [[ $port == <-> && -z $seen[$port] ]] || continue
        seen[$port]=1
        proc=${${(M)line:#*users:\(\(\"*}:+${${line#*users:\(\(\"}%%\"*}}
        rows+=("$(printf '%-6s %-22s %s' $port ${addr%:*} ${proc:--})")
    done
    rows=(${(n)rows})
    if (( ! $#rows )); then
        print -u2 -r -- "yuppssh-port: nothing listens on $host"
        return 1
    fi
    local pick
    if (( ${+commands[fzf]} )) && [[ -t 0 && -t 1 ]]; then
        pick=$(print -rl -- "PORT   ADDRESS                PROCESS (others' need root)" $rows |
            command fzf --header-lines=1 --prompt="$host port> " --height=~50% --reverse --no-preview) || return 1
    else
        print -rl -- "ports listening on $host (yuppssh-port $host PORT):" $rows
        return 1
    fi
    local -a w=(${=pick})
    addr=$w[2]
    reply=($w[1] localhost)
    # A service bound to one address (not loopback or any) is reached there.
    if [[ $addr != (0.0.0.0|\*|\[::\]|127.0.0.1|\[::1\]|\[::ffff:127.0.0.1\]) ]]; then
        reply[2]=${${addr#\[}%\]}
        [[ $reply[2] == *:* ]] && reply[2]="[$reply[2]]"
    fi
}

##? yuppssh-time [-i KEY] [user@]HOST [SSH_ARGS...] - set HOST's clock from this machine's (an offline HOST drifts, and HTTPS then fails); asks for HOST's sudo password
##? -i KEY  ssh identity file (other ssh options go after HOST)
##? Also writes the hardware clock where HOST has one.
function yuppssh-time() {
    emulate -L zsh
    [[ $1 == (-h|--help) ]] && { _zc_yuppssh_notes $0; return 0 }
    local -a key
    if [[ $1 == -i ]] && (( $# > 1 )); then
        key=(-i $2)
        shift 2
    elif [[ $1 == -i?* ]]; then
        key=($1)
        shift
    fi
    if (( ! $# )) || [[ $1 == -* ]]; then
        _zc_yuppssh_usage 'usage: yuppssh-time [-i KEY] [user@]HOST [SSH_ARGS...]'
        return 2
    fi
    local host=$1 there
    shift
    set -- $key "$@"
    zmodload -F zsh/datetime p:EPOCHREALTIME
    # The offset is measured first, so the time is right whenever sudo's
    # password prompt is answered.
    float t0=$EPOCHREALTIME
    there=$(command ssh "$@" $host 'date +%s') || {
        print -u2 -r -- "yuppssh-time: cannot reach $host"
        return 1
    }
    float t1=$EPOCHREALTIME
    integer offset=$(( there - (t0 + t1) / 2 ))
    if (( offset > -2 && offset < 2 )); then
        print -r -- "yuppssh-time: $host's clock is right (${offset}s)"
        return 0
    fi
    local way=ahead
    (( offset < 0 )) && way=behind
    print -r -- "yuppssh-time: $host is ${offset#-}s $way; setting it from this machine"
    command ssh -t "$@" $host "sudo date -s \"@\$(( \$(date +%s) - ($offset) ))\" && { command -v hwclock >/dev/null 2>&1 && sudo hwclock -w 2>/dev/null; true; }" || {
        print -u2 -r -- "yuppssh-time: setting $host's clock failed"
        return 1
    }
}

##? yuppssh-pcap [-i KEY] [-I|--interface IFACE] [-w FILE] [user@]HOST [FILTER...] [-- SSH_ARGS...] - capture packets on HOST with tcpdump and watch them live in Wireshark here
##? -i KEY  ssh identity file (other ssh options go after HOST)
##? -I, --interface IFACE  interface on HOST (default any)
##? -w  write a pcap file instead (- for stdout, e.g. | tshark -r -); the
##?     default without Wireshark or a display is HOST-DATE.pcap here
##? -q  no "capturing" message
##? FILTER is a tcpdump filter, e.g. `yuppssh-pcap jetson port 8554`. This
##? ssh session's own packets are left out. tcpdump comes from HOST's PATH or
##? a zssh bundle; sudo asks for HOST's password here when it needs one.
##? Ctrl-C (or closing Wireshark) stops the capture, tcpdump on HOST included.
function yuppssh-pcap() {
    emulate -L zsh
    [[ $1 == (-h|--help) ]] && { _zc_yuppssh_notes $0; return 0 }
    local -A opts
    local usage='usage: yuppssh-pcap [-i KEY] [-I|--interface IFACE] [-w FILE] [-q] [user@]HOST [FILTER...] [-- SSH_ARGS...]'
    zparseopts -D -F -A opts I: -interface: i: w: q 2>/dev/null || { _zc_yuppssh_usage $usage; return 2 }
    if (( ! $# )); then
        _zc_yuppssh_usage $usage
        return 2
    fi
    local host=$1
    shift
    integer sep=${@[(i)--]}
    local -a filter=("${@[1,sep-1]}") ssh_args=("${@[sep+1,-1]}")
    (( ${+opts[-i]} )) && ssh_args=(-i ${opts[-i]} $ssh_args)
    # --interface=IFACE comes as "=IFACE".
    local iface=${${opts[-I]:-${opts[--interface]#=}}:-any} out=${opts[-w]-}
    if [[ -z $out ]] && { (( ! ${+commands[wireshark]} )) || [[ -z $DISPLAY && -z $WAYLAND_DISPLAY ]] }; then
        zmodload -F zsh/datetime b:strftime
        strftime -s out '%Y%m%d-%H%M%S' $EPOCHSECONDS
        out=${host#*@}-$out.pcap
    fi
    # Run by sh on HOST. SSH_CONNECTION names this session's ends.
    local remote='set -- $SSH_CONNECTION
own="not (host $1 and tcp port $2)"
t=$(command -v tcpdump)
[ -n "$t" ] || for t in /tmp/.zsh-portable/bin/tcpdump /tmp/.zsh-portable/*/bin/tcpdump; do [ -x "$t" ] && break; done
[ -x "$t" ] || { echo "yuppssh-pcap: no tcpdump on '${(q)host}'" >&2; exit 127; }
f='${(qq)filter}'
if [ -n "$f" ]; then f="($f) and $own"; else f=$own; fi
# tcpdump only sees this session end at its next write; a watcher (root
# with it, under sudo) stops it once the session (the parent, sshd) is gone.
cap='\''"$1" -U -n -s 0 -i "$2" -w - "$3" & c=$!
while kill -0 "$4" 2>/dev/null && kill -0 $c 2>/dev/null; do sleep 1; done
kill $c 2>/dev/null; wait $c'\''
if [ "$(id -u)" = 0 ]; then set --
elif sudo -n true 2>/dev/null; then set -- sudo -n
else set -- sudo -S -p ""; fi
exec "$@" sh -c "$cap" sh "$t" '${(qq)iface}' "$f" $PPID'
    local pw=
    if [[ $(command ssh "${ssh_args[@]}" $host '[ "$(id -u)" = 0 ] || sudo -n true 2>/dev/null || echo password' 2>/dev/null) == password ]]; then
        read -rs "pw?[sudo] password for $host: " </dev/tty || return 1
        print -u2
    fi
    (( ${+opts[-q]} )) || print -u2 -r -- "yuppssh-pcap: capturing on $host ($iface${filter:+, $filter}) into ${${out:-Wireshark}/#-/stdout}; Ctrl-C stops"
    if [[ -z $out ]]; then
        print -r -- $pw | command ssh "${ssh_args[@]}" $host "sh -c ${(qq)remote}" |
            command wireshark -k -i - >/dev/null 2>&1
    elif [[ $out == - ]]; then
        print -r -- $pw | command ssh "${ssh_args[@]}" $host "sh -c ${(qq)remote}"
    else
        print -r -- $pw | command ssh "${ssh_args[@]}" $host "sh -c ${(qq)remote}" >| $out
        print -u2 -r -- "yuppssh-pcap: wrote $out"
    fi
}

##? yuppssh-mount [-i KEY] [user@]HOST [PATH] [SSHFS_ARGS...] - mount HOST's PATH (default its home) at ~/mnt/HOST with sshfs
##? -i KEY  ssh identity file (other ssh options go after HOST)
##? A second PATH from one HOST goes to ~/mnt/HOST-NAME (NAME: PATH's last
##? part). A stale mount (HOST went away) is remounted. SSHFS_ARGS go to sshfs,
##? e.g. -o ProxyJump=jump or -p 2222. $YUPPSSH_MNT moves ~/mnt.
##? `yuppssh-mount` lists the mounts; `yuppssh-mount -k [HOST|DIR]` unmounts
##? one, or all of them.
function yuppssh-mount() {
    emulate -L zsh
    [[ $1 == (-h|--help) ]] && { _zc_yuppssh_notes $0; return 0 }
    local base=${YUPPSSH_MNT:-$HOME/mnt} usage='usage: yuppssh-mount [-i KEY] [user@]HOST [PATH] [SSHFS_ARGS...] | yuppssh-mount [-k [HOST|DIR]]'
    local line src dir
    local -a mounts
    # Mounts under $base: "SOURCE TARGET" (findmnt escapes spaces as \x20).
    mounts=(${(f)"$(command findmnt -rn -t fuse.sshfs -o SOURCE,TARGET 2>/dev/null)"})
    mounts=(${(M)mounts:#* $base/*})

    local -a key
    if [[ $1 == -i ]] && (( $# > 1 )); then
        key=(-o IdentityFile=${2:a})
        shift 2
    elif [[ $1 == -i?* ]]; then
        key=(-o IdentityFile=${${1#-i}:a})
        shift
    fi
    if [[ $1 == -k ]] || (( ! $# )); then
        local kill=0 want=${2:-}
        [[ $1 == -k ]] && kill=1
        integer n=0
        for line in $mounts; do
            src=${line%% *} dir=${line#* }
            dir=${dir//\\x20/ }
            if [[ -n $want && $dir != ${want:a} && $dir:t != ${want#*@}(|-*) ]]; then
                continue
            fi
            (( ++n ))
            if (( kill )); then
                _zc_yuppssh_umount $dir
            elif command timeout 5 stat -t -- $dir >/dev/null 2>&1; then
                print -r -- "$dir  $src"
            else
                print -r -- "$dir  $src  (stale: yuppssh-mount -k ${dir:t})"
            fi
        done
        if (( ! n )); then
            print -u2 -r -- "yuppssh-mount: nothing mounted${want:+ for $want}"
            return 1
        fi
        return 0
    fi
    if [[ $1 == -* ]]; then
        _zc_yuppssh_usage $usage
        return 2
    fi
    if (( ! ${+commands[sshfs]} )); then
        print -u2 "yuppssh-mount: sshfs not found"
        return 127
    fi
    local host=$1 rpath=
    shift
    if [[ -n $1 && $1 != -* ]]; then
        rpath=$1
        shift
    fi
    dir=$base/${host#*@}${rpath:+-${${rpath%/}:t}}
    [[ -n $rpath && ${rpath%/} == (|\~) ]] && dir=$base/${host#*@}
    for line in $mounts; do
        [[ ${${line#* }//\\x20/ } == $dir ]] || continue
        if command timeout 5 stat -t -- $dir >/dev/null 2>&1; then
            print -r -- "yuppssh-mount: already mounted at $dir"
            return 0
        fi
        print -r -- "yuppssh-mount: stale mount at $dir; remounting"
        _zc_yuppssh_umount $dir >/dev/null
    done
    mkdir -p -- $dir || return 1
    # From mount-sshfs.sh: no ssh multiplexing (a shared master's death would
    # take the mount), reconnects, keepalives; caches refreshed on change.
    command sshfs $host:$rpath $dir \
        -o ControlMaster=no,ControlPath=none \
        -o reconnect,ServerAliveInterval=15,ServerAliveCountMax=3 \
        -o idmap=user,auto_cache,Compression=no $key "$@" || {
        rmdir -- $dir 2>/dev/null
        print -u2 -r -- "yuppssh-mount: sshfs $host:$rpath failed"
        return 1
    }
    print -r -- "yuppssh-mount: $host:${rpath:-~} at $dir; \`yuppssh-mount -k ${dir:t}\` unmounts it"
}

##? _zc_yuppssh_umount DIR - unmount the sshfs mount at DIR (lazily if busy) and remove the empty dir
function _zc_yuppssh_umount() {
    if command fusermount3 -u -- $1 2>/dev/null || command fusermount -u -- $1 2>/dev/null ||
       { [[ $OSTYPE == darwin* ]] && command umount -- $1 2>/dev/null }; then
        print -r -- "yuppssh-mount: unmounted $1"
    elif command fusermount3 -uz -- $1 2>/dev/null || command fusermount -uz -- $1 2>/dev/null; then
        print -r -- "yuppssh-mount: $1 was busy; detached it (it goes when no longer in use)"
    else
        print -u2 -r -- "yuppssh-mount: cannot unmount $1"
        return 1
    fi
    rmdir -- $1 2>/dev/null
    return 0
}

##? yuppssh-ros [-i KEY] [-d DOMAIN] [-D DOMAIN] [--allow REGEX | --deny REGEX] [-p PORT] [user@]HOST [SSH_ARGS...] - HOST's ROS 2 topics, services and actions here, through a zenoh bridge on each end linked over ssh
##? -i KEY  ssh identity file (other ssh options go after HOST)
##? -d  ROS_DOMAIN_ID on HOST (default 0)
##? -D  ROS_DOMAIN_ID here (default $ROS_DOMAIN_ID, else 0)
##? --allow REGEX  bridge only names matching REGEX (anywhere in the name,
##?     like grep); --deny REGEX: all but those (e.g. --deny 'image|camera'
##?     keeps the cameras on HOST)
##? -p  port of the bridges' link, on HOST's and this machine's loopback
##?     (default 17447; this machine also uses PORT+1 and PORT+2)
##? Both ends use ROS_LOCALHOST_ONLY=1, so no node on either side changes and
##? nothing reaches another network; HOST's nodes may use Fast DDS LARGE_DATA.
##? HOST's bridge (zenoh-bridge-ros2dds, downloaded here once to
##? ~/.cache/yuppssh-ros) is copied over ssh to a temp dir in /tmp on every
##? start and deleted with it when the link closes; HOST needs no internet.
##? It prints an alias for ros2 in docker on the right domain; the image is
##? $YUPPSSH_ROS_IMAGE (default ros:humble-ros-base).
##? Each link has its own port (-p), so several can run at once.
##? `yuppssh-ros` shows the links; `yuppssh-ros -k [-p PORT]` closes one, or all.
function yuppssh-ros() {
    emulate -L zsh
    setopt extended_glob
    [[ $1 == (-h|--help) ]] && { _zc_yuppssh_notes $0; return 0 }
    local -A opts
    local usage='usage: yuppssh-ros [-i KEY] [-d DOMAIN] [-D DOMAIN] [--allow REGEX | --deny REGEX] [-p PORT] [user@]HOST [SSH_ARGS...] | yuppssh-ros [-k] [-p PORT]'
    zparseopts -D -F -A opts i: d: D: p: -allow: -deny: k 2>/dev/null || { _zc_yuppssh_usage $usage; return 2 }
    local dir=${XDG_RUNTIME_DIR:-/tmp} p
    # State per port, so links on other ports are independent.
    local -a ports
    if (( ${+opts[-p]} )); then
        ports=(${opts[-p]})
    else
        local -a infos=($dir/yuppssh-ros-<->.info(N))
        ports=(${${infos:t:r}#yuppssh-ros-})
    fi

    if (( ${+opts[-k]} )) || (( ! $# )); then
        integer n=0
        for p in $ports; do
            local base=$dir/yuppssh-ros-$p pid up=
            command ssh -S $base.sock -O check yuppssh-ros >/dev/null 2>&1 && up=1
            pid=$(_zc_yuppssh_pid $base.pid) || pid=
            if [[ -z $up && -z $pid ]]; then
                zmodload -F zsh/files b:zf_rm
                zf_rm -f -- $base.info $base.pid
                continue
            fi
            (( ++n ))
            if (( ${+opts[-k]} )); then
                local -a meta
                { meta=(${(f)"$(<$base.info)"}) } 2>/dev/null
                [[ -n $up ]] && command ssh -S $base.sock -O exit yuppssh-ros 2>/dev/null
                [[ -n $pid ]] && kill $pid
                zmodload -F zsh/files b:zf_rm
                zf_rm -f -- $base.pid $base.info
                print -r -- "yuppssh-ros: closed the link${meta[1]:+ to $meta[1]} on port $p; its bridge and files on ${meta[1]:-the host} are gone"
            else
                _zc_yuppssh_ros_status $p
            fi
        done
        if (( ! n )); then
            print -u2 -r -- "yuppssh-ros: no link${opts[-p]:+ on port $opts[-p]}${${opts[-k]-x}:+ (yuppssh-ros HOST starts one)}"
            return 1
        fi
        return 0
    fi

    local host=$1
    shift
    local rdom=${opts[-d]:-0} ldom=${opts[-D]:-${ROS_DOMAIN_ID:-0}} port=${opts[-p]:-17447}
    local allow=${opts[--allow]#=} deny=${opts[--deny]#=}
    if [[ $rdom != <0-232> || $ldom != <0-232> || $port != <1-65533> ]] ||
       { [[ -n $allow && -n $deny ]] }; then
        _zc_yuppssh_usage $usage
        [[ -n $allow && -n $deny ]] && print -u2 "  (--allow and --deny don't go together)"
        return 2
    fi
    local base=$dir/yuppssh-ros-$port
    local sock=$base.sock info=$base.info pidfile=$base.pid
    if command ssh -S $sock -O check yuppssh-ros >/dev/null 2>&1; then
        print -r -- "yuppssh-ros: a link is already up on port $port; \`yuppssh-ros -k -p $port\` closes it, -p PORT starts another"
        _zc_yuppssh_ros_status $port
        return 0
    fi
    (( ${+opts[-i]} )) && set -- -i ${opts[-i]} "$@"

    local lbin rbin rarch
    _zc_yuppssh_ros_bin ${$(uname -m)} || return 1
    lbin=$REPLY
    command ssh -fNM -S $sock -o ExitOnForwardFailure=yes \
        -L 127.0.0.1:$port:127.0.0.1:$port "$@" $host || {
        print -u2 -r -- "yuppssh-ros: ssh to $host failed (127.0.0.1:$port in use here? try -p)"
        return 1
    }
    rarch=$(command ssh -S $sock $host uname -m 2>/dev/null)
    if ! _zc_yuppssh_ros_bin "$rarch"; then
        command ssh -S $sock -O exit yuppssh-ros 2>/dev/null
        return 1
    fi
    rbin=$REPLY

    # One config for both bridges: --allow/--deny on every kind of interface.
    local cfg='{}' re kinds='publishers subscribers service_servers service_clients action_servers action_clients' k
    re=${allow:-$deny}
    if [[ -n $re ]]; then
        # The bridge matches whole names; these match anywhere, like grep.
        re=".*(?:$re).*"
        local bs='\' q='"'
        re=${re//$bs/$bs$bs}
        re=${re//$q/$bs$q}
        cfg="{ plugins: { ros2dds: { ${${allow:+allow}:-deny}: {"
        for k in ${=kinds}; do cfg+=" $k: [\"$re\"],"; done
        cfg="${cfg%,} } } } }"
    fi

    local rdir
    rdir=$(command ssh -S $sock $host \
        'd=$(mktemp -d /tmp/yuppssh-ros.XXXXXX) && cat >"$d/zenoh-bridge-ros2dds" && chmod 755 "$d/zenoh-bridge-ros2dds" && echo "$d"' <$rbin) &&
        [[ $rdir == /tmp/yuppssh-ros.* ]] || {
        print -u2 -r -- "yuppssh-ros: copying the bridge to $host failed"
        command ssh -S $sock -O exit yuppssh-ros 2>/dev/null
        return 1
    }
    # Run by sh on HOST: the bridge, until it or this ssh connection (sshd,
    # the parent) ends; then its dir goes.
    local run="d=${(qq)rdir}
trap 'kill \$c 2>/dev/null; rm -rf \"\$d\"; exit' HUP INT TERM
trap 'rm -rf \"\$d\"' EXIT
cd \"\$d\" || exit 1
printf '%s\\n' ${(qq)cfg} >cfg.json5
ROS_DISTRO=\${ROS_DISTRO:-humble} ./zenoh-bridge-ros2dds -c cfg.json5 -d $rdom --ros-localhost-only \\
    --no-multicast-scouting -l tcp/127.0.0.1:$port & c=\$!
while kill -0 \$PPID 2>/dev/null && kill -0 \$c 2>/dev/null; do sleep 1; done
kill \$c 2>/dev/null; wait \$c"
    command ssh -S $sock $host "sh -c ${(qq)run}" </dev/null >$base-remote.log 2>&1 &!

    local cfgfile=$base.json5
    print -r -- $cfg >| $cfgfile
    ROS_DISTRO=${ROS_DISTRO:-humble} command $lbin -c $cfgfile -d $ldom --ros-localhost-only \
        --no-multicast-scouting -l tcp/127.0.0.1:$(( port + 1 )) -e tcp/127.0.0.1:$port \
        -r 127.0.0.1:$(( port + 2 )) </dev/null >$base-local.log 2>&1 &!
    print -r -- $! >| $pidfile
    print -rl -- $host $rdom $ldom $port "${allow:+allow $allow}${deny:+deny $deny}" >| $info
    zmodload zsh/zselect
    zselect -t 100
    if ! kill -0 $(<$pidfile) 2>/dev/null; then
        print -u2 -r -- "yuppssh-ros: the bridge here failed: $(tail -3 $base-local.log)"
        yuppssh-ros -k -p $port >/dev/null 2>&1
        return 1
    fi
    print -r -- "yuppssh-ros: $host's ROS 2 (domain $rdom) is linked to domain $ldom here; \`yuppssh-ros -k${${port:#17447}:+ -p $port}\` closes it"
    print -r -- "  here:   export ROS_DOMAIN_ID=$ldom ROS_LOCALHOST_ONLY=1   (then ros2 topic list)"
    print -r -- "  docker: docker run --net=host --ipc=host -e ROS_DOMAIN_ID=$ldom -e ROS_LOCALHOST_ONLY=1 ..."
    _zc_yuppssh_ros_alias $ldom
    print -r -- "  ros2 in docker: $REPLY"
    _zc_yuppssh_ros_buffer_hint $host
}

##? _zc_yuppssh_ros_bin ARCH - set $REPLY to zenoh-bridge-ros2dds for ARCH (uname -m), downloading it to ~/.cache/yuppssh-ros first
function _zc_yuppssh_ros_bin() {
    local v=${YUPPSSH_ROS_VERSION:-1.10.2} arch=$1
    if [[ $arch != (x86_64|aarch64) ]]; then
        print -u2 -r -- "yuppssh-ros: no bridge build for ${arch:-an unknown CPU} (x86_64 and aarch64 only)"
        return 1
    fi
    local d=${XDG_CACHE_HOME:-$HOME/.cache}/yuppssh-ros/$v/$arch
    REPLY=$d/zenoh-bridge-ros2dds
    [[ -x $REPLY ]] && return 0
    local zip=zenoh-plugin-ros2dds-$v-$arch-unknown-linux-gnu-standalone.zip
    print -r -- "yuppssh-ros: downloading zenoh-bridge-ros2dds $v for $arch"
    mkdir -p $d || return 1
    if ! command curl -fsSL -o $d/$zip \
            https://github.com/eclipse-zenoh/zenoh-plugin-ros2dds/releases/download/$v/$zip ||
       ! command unzip -oq $d/$zip zenoh-bridge-ros2dds -d $d || [[ ! -x $REPLY ]]; then
        rm -f $d/$zip
        print -u2 -r -- "yuppssh-ros: downloading $zip failed"
        return 1
    fi
    rm -f $d/$zip
}

##? _zc_yuppssh_ros_status PORT - print the yuppssh-ros link on PORT and how many of the host's topics it bridges
function _zc_yuppssh_ros_status() {
    local base=${XDG_RUNTIME_DIR:-/tmp}/yuppssh-ros-$1 n=
    local -a meta
    { meta=(${(f)"$(<$base.info)"}) } 2>/dev/null
    local pid
    pid=$(_zc_yuppssh_pid $base.pid) || pid=
    local json
    if (( ${+commands[curl]} )) &&
       json=$(command curl -fs -m 2 "http://127.0.0.1:$(( $1 + 2 ))/@/*/ros2/route/topic/**"); then
        local q='"key"'
        local -a parts=("${(@ps:$q:)json}")
        n=$(( $#parts - 1 ))
    fi
    print -r -- "yuppssh-ros: ${meta[1]:-?} domain ${meta[2]:-?} <-> domain ${meta[3]:-?} here, port $1${meta[5]:+ (${meta[5]})}"
    if [[ -n $pid ]]; then
        print -r -- "  bridge here: pid $pid${n:+; $n topic routes}"
        _zc_yuppssh_ros_alias ${meta[3]:-0}
        print -r -- "  ros2 in docker: $REPLY"
    else
        print -r -- "  bridge here: not running (yuppssh-ros -k, then start again)"
    fi
}

##? _zc_yuppssh_ros_alias DOMAIN - set $REPLY to an alias for ros2 in docker ($YUPPSSH_ROS_IMAGE, default ros:humble-ros-base) on DOMAIN: Fast DDS LARGE_DATA like the robots, or the big-buffer profile when this machine's UDP buffer is small
function _zc_yuppssh_ros_alias() {
    local def dds
    { def=$(</proc/sys/net/core/rmem_default) } 2>/dev/null || def=0
    # The bridge's data arrives over UDP either way. LARGE_DATA (Humble's Fast
    # DDS has no socket size for it) needs the system buffer to be big
    # enough; the profile sets its own.
    if (( def < 4194304 )); then
        dds=" -v ${_zc_remote_ros}/fastdds-big-buffers.xml:/yuppssh-fastdds.xml:ro -e FASTRTPS_DEFAULT_PROFILES_FILE=/yuppssh-fastdds.xml"
    else
        dds=" -e FASTDDS_BUILTIN_TRANSPORTS=LARGE_DATA"
    fi
    REPLY="alias ros2='docker run --rm -it --net=host --ipc=host -e ROS_DOMAIN_ID=$1 -e ROS_LOCALHOST_ONLY=1$dds ${YUPPSSH_ROS_IMAGE:-ros:humble-ros-base} ros2'"
}

##? _zc_yuppssh_ros_buffer_hint HOST - warn when this machine's UDP receive buffer is too small for large messages from the bridge
function _zc_yuppssh_ros_buffer_hint() {
    local def
    { def=$(</proc/sys/net/core/rmem_default) } 2>/dev/null || return 0
    (( def >= 4194304 )) && return 0
    print -r -- "  large messages (images, point clouds) from $1 arrive slowly here: the UDP receive buffer is $(( def / 1024 )) KB (the alias above handles it). Elsewhere:"
    print -r -- "    export FASTRTPS_DEFAULT_PROFILES_FILE=${(q)_zc_remote_ros}/fastdds-big-buffers.xml   (docker: -v it and -e it)"
    print -r -- "    sudo sysctl -w net.core.rmem_max=8388608 net.core.rmem_default=8388608   (until reboot)"
}

##? yuppssh-video [-i KEY] [-p PORT] [-I IFACE] [--record FILE] [user@]HOST [SSH_ARGS...] - watch an MPEG-TS over UDP video stream that HOST sends (to anywhere), here
##? -i KEY  ssh identity file (other ssh options go after HOST)
##? -p  UDP port of the stream (default $YUPPSSH_VIDEO_PORT, else 5004)
##? -I  interface on HOST to capture on (default any)
##? --record FILE  save the stream (MPEG-TS, e.g. flight.ts) instead of playing it
##? The stream is copied with tcpdump on HOST as it leaves, so its receivers
##? still get it and nothing on HOST changes. The player is ffplay, mpv or
##? gst-launch-1.0 (the first found), or $YUPPSSH_VIDEO_PLAYER (it reads the
##? stream on stdin). Closing the player or Ctrl-C stops it, tcpdump included.
##? Nothing shows until HOST sends: its camera and output link must be up.
function yuppssh-video() {
    emulate -L zsh
    [[ $1 == (-h|--help) ]] && { _zc_yuppssh_notes $0; return 0 }
    local -A opts
    local usage='usage: yuppssh-video [-i KEY] [-p PORT] [-I IFACE] [--record FILE] [user@]HOST [SSH_ARGS...]'
    zparseopts -D -F -A opts i: p: I: -record: 2>/dev/null || { _zc_yuppssh_usage $usage; return 2 }
    local port=${opts[-p]:-${YUPPSSH_VIDEO_PORT:-5004}} rec=${opts[--record]#=}
    if [[ $port != <1-65535> ]] || (( ! $# )); then
        _zc_yuppssh_usage $usage
        return 2
    fi
    local host=$1
    shift
    if (( ! ${+commands[python3]} )); then
        print -u2 "yuppssh-video: python3 not found (it unpacks the captured packets)"
        return 127
    fi
    local -a player
    if [[ -z $rec ]]; then
        if [[ -n $YUPPSSH_VIDEO_PLAYER ]]; then
            player=(${(z)YUPPSSH_VIDEO_PLAYER})
        elif (( ${+commands[ffplay]} )); then
            # fatal: joining mid-stream, the decoder complains until the
            # first keyframe.
            player=(ffplay -hide_banner -loglevel fatal -fflags nobuffer -flags low_delay
                -framedrop -window_title "$host:$port" -i -)
        elif (( ${+commands[mpv]} )); then
            player=(mpv --really-quiet --no-cache --untimed --profile=low-latency
                --title="$host:$port" -)
        elif (( ${+commands[gst-launch-1.0]} )); then
            player=(gst-launch-1.0 -q fdsrc fd=0 ! tsparse ! decodebin ! videoconvert
                ! autovideosink sync=false)
        else
            print -u2 "yuppssh-video: no player (ffplay, mpv or gst-launch-1.0); --record saves it instead"
            return 127
        fi
    fi
    local -a pcap=(-q -w - -I ${opts[-I]:-any})
    (( ${+opts[-i]} )) && pcap+=(-i ${opts[-i]})
    # Fragments too: a datagram bigger than the link's MTU only has the UDP
    # header (and the port) in its first fragment.
    local filter="udp and (dst port $port or (ip[6:2] & 0x1fff != 0))"
    print -u2 -r -- "yuppssh-video: UDP to port $port on $host${rec:+ into $rec}; Ctrl-C stops (nothing shows until $host sends)"
    # tcpdump's own start-up lines aren't news here; its errors are.
    if [[ -n $rec ]]; then
        yuppssh-pcap $pcap $host $filter -- "$@" 2> >(command grep -vE '^tcpdump: (listening on|data link type)' >&2) |
            command python3 $_zc_remote_bin/zc-udp-payload $port >| $rec
        print -u2 -r -- "yuppssh-video: wrote $rec"
    else
        yuppssh-pcap $pcap $host $filter -- "$@" 2> >(command grep -vE '^tcpdump: (listening on|data link type)' >&2) |
            command python3 $_zc_remote_bin/zc-udp-payload $port | command $player
    fi
}

##? _zc_yuppssh_cache_resolve BASE REL - print REL (a submodule URL) resolved against the superproject URL BASE like git does: each ../ drops BASE's last path component, ./ adds nothing; anything else is printed as is
function _zc_yuppssh_cache_resolve() {
    emulate -L zsh
    local base=${1%/} rel=$2 head rpath
    if [[ $rel != (./|../)* ]]; then
        print -r -- $rel
        return 0
    fi
    if [[ $base == *://* ]]; then
        head=${base%%://*}://${${base#*://}%%/*}
        rpath=${${base#*://}#*/}
        [[ ${base#*://} == */* ]] || rpath=
        head+=/
    elif [[ $base == *:* ]]; then
        head=${base%%:*}:
        rpath=${base#*:}
    else
        return 1
    fi
    local -a parts=(${(s:/:)rpath})
    while [[ $rel == (./|../)* ]]; do
        if [[ $rel == ../* ]]; then
            (( $#parts )) && parts[-1]=()
            rel=${rel#../}
        else
            rel=${rel#./}
        fi
    done
    print -r -- $head${(j:/:)parts}${parts:+/}$rel
}

##? _zc_yuppssh_cache_redact TEXT - print TEXT without the user:password@ part of any URL in it
function _zc_yuppssh_cache_redact() {
    emulate -L zsh
    setopt extended_glob
    print -r -- ${1//(#b)(:\/\/)[^\/[:space:]@]##@/$match[1]}
}

##? _zc_yuppssh_cache_urlencode PATH - print PATH percent-encoded byte by byte, keeping / and the unreserved characters
function _zc_yuppssh_cache_urlencode() {
    emulate -L zsh
    local LC_ALL=C c out=
    for c in ${(s::)1}; do
        if [[ $c == [A-Za-z0-9._~/-] ]]; then
            out+=$c
        else
            out+=$(printf '%%%02X' "'$c")
        fi
    done
    print -r -- $out
}

##? _zc_yuppssh_cache_git PORT URL... - mirror each URL (under a YUPPSSH_GIT_MIRRORS prefix) and, recursively, the submodules named in .gitmodules on every branch, through the git cache on 127.0.0.1:PORT; prints each repository and its result; fails if one did not mirror
function _zc_yuppssh_cache_git() {
    emulate -L zsh
    local port=$1 url key rpath up line ref blob sub name code shown gd refs out lt rc
    local mdir=${XDG_DATA_HOME:-$HOME/.local/share}/yuppssh/git bad=0 reply_file
    reply_file=$(command mktemp) || return 1
    local -a queue=("${@[2,-1]}") mirrors=(${=YUPPSSH_GIT_MIRRORS}) lines
    local -A seen blobs
    while (( $#queue )); do
        url=$queue[1]
        queue[1]=()
        lines=(${(f)"$(command python3 $_zc_remote_bin/zc-git-cache --map $url $mirrors 2>/dev/null)"})
        key= rpath=
        for line in $lines; do
            [[ $line == key=* ]] && key=${line#key=}
            [[ $line == path=* ]] && rpath=${line#path=}
        done
        if [[ -z $key || -z $rpath ]]; then
            print -r -- "skip  $(_zc_yuppssh_cache_redact $url) (not under YUPPSSH_GIT_MIRRORS)"
            bad=1
            continue
        fi
        (( ${+seen[$key/$rpath]} )) && continue
        seen[$key/$rpath]=1
        code=$(command curl -gsS -o $reply_file -w '%{http_code}' \
            "http://127.0.0.1:$port/.yuppssh/refresh/$key/$(_zc_yuppssh_cache_urlencode $rpath)?confirm=1" 2>&1)
        shown=$(_zc_yuppssh_cache_redact $url)
        if [[ $code != 200 ]]; then
            print -r -- "FAIL  $shown: HTTP $code $(_zc_yuppssh_cache_redact "$(command head -c 200 $reply_file 2>/dev/null)")"
            bad=1
            continue
        fi
        if [[ $(<$reply_file) == stale ]]; then
            print -r -- "FAIL  $shown: stale: upstream unreachable (serving the last copy)"
            bad=1
        else
            print -r -- "ok    $shown"
        fi
        gd=$mdir/$key/$rpath.git
        refs=$(command git -C $gd for-each-ref --format='%(refname)' refs/heads 2>&1) || {
            print -r -- "FAIL  $shown: cannot list branches: $(_zc_yuppssh_cache_redact "$refs")"
            bad=1
            continue
        }
        for ref in ${(f)refs}; do
            lt=$(command git -C $gd ls-tree "$ref" -- .gitmodules 2>&1) || {
                print -r -- "FAIL  $shown: cannot read ${ref#refs/heads/}: $(_zc_yuppssh_cache_redact "$lt")"
                bad=1
                continue
            }
            [[ -n $lt ]] || continue
            blob=${${(s: :)${lt%%$'\t'*}}[3]}
            (( ${+blobs["$url $blob"]} )) && continue
            blobs["$url $blob"]=1
            out=$(command git -C $gd config -z --blob $blob --get-regexp '^submodule\..*\.url$' 2>&1; print -n "x$?")
            rc=${out##*x}
            out=${out%x*}
            if (( rc > 1 )) || [[ $out != *$'\0'* && -n $out ]]; then
                print -r -- "FAIL  $shown: bad .gitmodules on ${ref#refs/heads/}: $(_zc_yuppssh_cache_redact "$out")"
                bad=1
                continue
            fi
            for line in ${(0)out}; do
                [[ -n $line ]] || continue
                sub=${line#*$'\n'}
                sub=$(_zc_yuppssh_cache_resolve $url $sub) || continue
                queue+=($sub)
            done
        done
    done
    command rm -f -- $reply_file
    return bad
}

##? _zc_yuppssh_cache_dir_size DIR - print DIR's disk use (du -sh), or - if it is missing
function _zc_yuppssh_cache_dir_size() {
    emulate -L zsh
    [[ -d $1 ]] || { print -r -- -; return }
    print -r -- ${$(command du -sh -- $1 2>/dev/null)%%[[:space:]]*}
}

##? _zc_yuppssh_cache_status - print whether the registry and git caches run, their ports, what they hold and its size
function _zc_yuppssh_cache_status() {
    emulate -L zsh
    zmodload -F zsh/stat b:zstat 2>/dev/null
    zmodload -F zsh/datetime b:strftime 2>/dev/null
    local base=${XDG_DATA_HOME:-$HOME/.local/share}/yuppssh rt=${XDG_RUNTIME_DIR:-/tmp} pid port token state
    local ca=$base/ca/ca.crt
    local -a hosts=(${=YUPPSSH_REGISTRIES}) mirrors=(${=YUPPSSH_GIT_MIRRORS})
    state=down
    port=${YUPPSSH_REGISTRY_PORT:-5443}
    if pid=$(_zc_yuppssh_pid $rt/yuppssh-registry.pid) && _zc_yuppssh_is_zot $pid $base/registry/zot.json $rt/yuppssh-registry.start; then
        state=up
        { port=$(<$rt/yuppssh-registry.port) } 2>/dev/null
    fi
    print -r -- "registry cache: $state, 127.0.0.1:$port${hosts:+, for ${(j:, :)hosts}}, $(_zc_yuppssh_cache_dir_size $base/registry/zot)"
    if [[ $state == up && -f $ca ]] && (( ${+commands[python3]} )); then
        local out
        if out=$(command python3 $_zc_remote_bin/zc-registry-prefetch --port $port --cacert $ca --server ${hosts[1]:-localhost} --list 2>&1); then
            [[ -n $out ]] && print -r -- "${(F)${(f)out}/#/  }"
        else
            print -r -- "  cannot list cached images: ${out:-failed}"
        fi
    fi
    state=down
    port=${YUPPSSH_GIT_PORT:-5052}
    local d
    if _zc_yuppssh_rundir && pid=$(_zc_yuppssh_pid $REPLY/yuppssh-git-cache.pid) && _zc_yuppssh_is_gitcache $pid $REPLY/yuppssh-git-cache.start; then
        { port=$(<$REPLY/yuppssh-git-cache.port); token=$(<$REPLY/yuppssh-git-cache.token) } 2>/dev/null
        _zc_yuppssh_gitcache_healthy $port $pid $token && state=up
    fi
    print -r -- "git cache: $state, 127.0.0.1:$port${mirrors:+, for ${(j:, :)${(f)"$(_zc_yuppssh_cache_redact ${(pj:\n:)mirrors})"}}}, $(_zc_yuppssh_cache_dir_size $base/git)"
    local -a repos=($base/git/*/**/*.git(/N))
    local t
    for d in $repos; do
        [[ -d $d/objects ]] || continue
        t=$(zstat +mtime $d/FETCH_HEAD 2>/dev/null) || t=$(zstat +mtime $d/HEAD 2>/dev/null) || t=
        print -r -- "  ${${d#$base/git/}%.git}  fetched ${${t:+$(strftime '%Y-%m-%d %H:%M' $t)}:-never}"
    done
}

##? yuppssh-cache [status | git URL... | image [--platform OS/ARCH] REF...] - fill (or show) the offline caches yuppssh-proxy-shell serves
##? status  (default) whether the registry and git caches run, their ports,
##?         the repositories and images they hold, last fetch times, disk use
##? git URL...  mirror each repository and, from .gitmodules on every branch,
##?         its submodules (relative URLs resolved like git), through the git
##?         cache; URL must be under a YUPPSSH_GIT_MIRRORS prefix
##? image REF...  pull each image through the registry cache so it works
##?         offline: the index, every platform's manifest, config and layers;
##?         REF is HOST/REPO[:TAG|@DIGEST] (tag latest) with HOST in
##?         YUPPSSH_REGISTRIES; --platform linux/arm64 limits the platforms
##? Starts the cache it needs if it is not running (as yuppssh-proxy-shell does).
function yuppssh-cache() {
    emulate -L zsh
    [[ $1 == (-h|--help) ]] && { _zc_yuppssh_notes $0; return 0 }
    local usage='usage: yuppssh-cache [status | git URL... | image [--platform OS/ARCH] REF...]'
    local cmd=${1:-status}
    (( $# )) && shift
    case $cmd in
    status)
        (( ! $# )) || { print -u2 -r -- $usage; return 2 }
        _zc_yuppssh_cache_status
        ;;
    git)
        (( $# )) || { print -u2 -r -- $usage; return 2 }
        if [[ -z ${YUPPSSH_GIT_MIRRORS//[[:space:]]/} ]]; then
            print -u2 "$0: YUPPSSH_GIT_MIRRORS is empty (space-separated URL prefixes of the git server)"
            return 1
        fi
        local u
        for u in "$@"; do
            [[ $u == -* ]] && { print -u2 -r -- $usage; return 2 }
        done
        (( ${+commands[curl]} )) || { print -u2 "$0: curl not found"; return 127 }
        _zc_yuppssh_gitcache $0 || return 1
        _zc_yuppssh_cache_git $REPLY "$@"
        ;;
    image)
        local -A opts
        zparseopts -D -F -A opts -platform: 2>/dev/null || { print -u2 -r -- $usage; return 2 }
        (( $# )) || { print -u2 -r -- $usage; return 2 }
        if [[ -z ${YUPPSSH_REGISTRIES//[[:space:]]/} ]]; then
            print -u2 "$0: YUPPSSH_REGISTRIES is empty (space-separated registry host names)"
            return 1
        fi
        (( ${+commands[python3]} )) || { print -u2 "$0: python3 not found"; return 127 }
        local -a hosts=(${=YUPPSSH_REGISTRIES}) refs
        local r h ok
        for r in "$@"; do
            ok=
            for h in $hosts; do
                if [[ $r == $h/?* ]]; then
                    refs+=(${r#$h/}) ok=1
                    break
                fi
            done
            if [[ -z $ok ]]; then
                print -u2 -r -- "$0: $r is not on a registry in YUPPSSH_REGISTRIES"
                return 1
            fi
        done
        _zc_yuppssh_registry $0 || return 1
        local -a plat
        [[ -n ${opts[--platform]#=} ]] && plat=(--platform ${opts[--platform]#=})
        command python3 $_zc_remote_bin/zc-registry-prefetch --port $REPLY \
            --cacert ${XDG_DATA_HOME:-$HOME/.local/share}/yuppssh/ca/ca.crt --server $hosts[1] \
            $plat $refs
        ;;
    *)
        print -u2 -r -- $usage
        return 2
        ;;
    esac
}
