# yuppssh-*: remote helpers over ssh. GUI apps from other machines and
# containers, a VPN, a SOCKS tunnel with a browser, and sharing this
# machine's internet with an offline host. `yuppssh --help` lists them;
# `yuppssh NAME ARGS...` runs yuppssh-NAME.

# This plugin's bin/, for zc-docker-ssh.
typeset -g _zc_remote_bin=${${(%):-%x}:A:h:h}/bin

##? _zc_yuppssh_notes NAME - print NAME's ##? notes (from zhelp's index)
function _zc_yuppssh_notes() {
    (( ${+functions[_zc_help_index]} )) && _zc_help_index
    if (( ${+_zc_help_notes[$1]} )); then
        print -r -- "$_zc_help_notes[$1]"
    else
        print -r -- "$1: no notes"
    fi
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
        print -r -- ""
        for name in $names; do
            printf '  %-*s  %s\n' $width ${name#yuppssh-} "${_zc_help_summary[$name]}"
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

##? yuppssh-gui [MODE] [--display N] [--net] [--clip] [user@]HOST [COMMAND [ARGS...]] [-- TOOL_ARGS...] - run a GUI COMMAND on HOST with its window here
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
    local usage='usage: yuppssh-gui [--auto|--waypipe|--xpra|--xpra-keep|--xpra-kill|--docker|--proxy] [--display N] [--net] [--clip] [user@]HOST [COMMAND [ARGS...]] [-- TOOL_ARGS...]'
    local mode=auto display=
    integer net=0 clip=0
    while (( $# )); do
        case $1 in
            --auto|--waypipe|--xpra|--xpra-keep|--xpra-kill|--docker|--proxy)
                mode=${1#--} ;;
            --display=*) display=${1#*=} ;;
            --display)
                (( $# > 1 )) || { print -u2 -r -- $usage; return 2 }
                display=$2
                shift ;;
            --net) net=1 ;;
            --clip) clip=1 ;;
            --) shift; break ;;
            -*) print -u2 -r -- $usage; return 2 ;;
            *) break ;;
        esac
        shift
    done
    display=${display#:}
    if (( ! $# )) || [[ -n $display && $display != <-> ]]; then
        print -u2 -r -- $usage
        return 2
    fi
    local host=$1
    shift
    integer sep=${@[(i)--]}
    local -a cmd=("${@[1,sep-1]}") tool=("${@[sep+1,-1]}")
    if { [[ $mode == xpra-kill ]] && (( $#cmd )) } ||
       { [[ $mode != (xpra-keep|xpra-kill|docker) ]] && (( ! $#cmd )) }; then
        print -u2 -r -- $usage
        return 2
    fi

    # The command line for HOST's shell, which splits it again.
    local -a qcmd=(${(q-)cmd})
    local need
    if [[ $mode == auto ]]; then
        if (( ! ${+commands[ssh]} )); then
            print -u2 "yuppssh-gui: ssh not found"
            return 127
        fi
        local -a there
        there=(${(f)"$(command ssh $host 'for t in waypipe xpra; do command -v $t >/dev/null 2>&1 && echo $t; done; true')"}) || {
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
            command waypipe "${tool[@]}" ssh $host $qcmd ;;
        proxy)
            if [[ -z $DISPLAY ]]; then
                print -u2 "yuppssh-gui: ssh -X needs a local X display (DISPLAY); on Wayland start Xwayland"
                return 1
            fi
            command ssh -X "${tool[@]}" $host $qcmd ;;
        xpra)
            command xpra start $url --start-child="$qcmd" \
                --exit-with-children=yes $clipboard "${tool[@]}" ;;
        xpra-keep)
            if (( $#cmd )); then
                command xpra start $url --start="$qcmd" $clipboard "${tool[@]}"
            else
                command xpra attach $url $clipboard "${tool[@]}"
            fi ;;
        xpra-kill)
            command xpra stop $url "${tool[@]}" ;;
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

##? yuppssh-code [--keep] [--display N] [--clip] [user@]HOST [PATH...] [-- XPRA_ARGS...] - VS Code from HOST in an xpra window here, with its own throwaway profile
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
    local usage='usage: yuppssh-code [--keep] [--display N] [--clip] [user@]HOST [PATH...] [-- XPRA_ARGS...]'
    local mode=--xpra
    local -a opts
    while (( $# )); do
        case $1 in
            --keep) mode=--xpra-keep ;;
            --clip) opts+=(--clip) ;;
            --display=*) opts+=($1) ;;
            --display)
                (( $# > 1 )) || { print -u2 -r -- $usage; return 2 }
                opts+=(--display=$2)
                shift ;;
            -*) print -u2 -r -- $usage; return 2 ;;
            *) break ;;
        esac
        shift
    done
    if (( ! $# )) || [[ -n ${opts[(r)--display=*]} && ${${opts[(r)--display=*]}#--display=} != (:|)<-> ]]; then
        print -u2 -r -- $usage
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

##? yuppssh-vpn [--dns] [user@]HOST [SUBNET...] [-- TOOL_ARGS...] - route SUBNETs (default 0/0: everything) through HOST with sshuttle, in the background
##? --dns  send DNS queries through HOST too
##? TOOL_ARGS go to sshuttle, e.g. `yuppssh-vpn box 10.0.0.0/8 -- -x 10.0.0.1`.
##? sshuttle asks for sudo to set up the firewall; HOST needs only python.
##? A tunnel already up via HOST is left as is. `yuppssh-vpn -k [HOST]` stops the
##? one via HOST, or all of them.
function yuppssh-vpn() {
    emulate -L zsh
    [[ $1 == (-h|--help) ]] && { _zc_yuppssh_notes $0; return 0 }
    setopt extended_glob
    local usage='usage: yuppssh-vpn [--dns] [user@]HOST [SUBNET...] [-- TOOL_ARGS...] | yuppssh-vpn -k [HOST]'
    local -a dns
    integer kill=0
    while (( $# )); do
        case $1 in
            --dns) dns=(--dns) ;;
            -k) kill=1 ;;
            --) shift; break ;;
            -*) print -u2 -r -- $usage; return 2 ;;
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
        print -u2 -r -- $usage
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
    command sshuttle --daemon --pidfile=$pidfile $dns -r $host "${tool[@]}" $subnets || {
        print -u2 -r -- "yuppssh-vpn: sshuttle via $host failed"
        return 1
    }
    print -r -- "yuppssh-vpn: routing ${(j:, :)subnets} via $host; \`yuppssh-vpn -k $host\` stops it"
}

##? yuppssh-browser [-n | [-d DIR] [-b BROWSER]] [-p PORT] [user@]HOST [SSH_ARGS...] - browse through HOST: SOCKS tunnel (ssh -D) plus a browser window that uses it; closing the browser closes the tunnel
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
    local usage='usage: yuppssh-browser [-n | [-d DIR] [-b BROWSER]] [-p PORT] [-k] [user@]HOST [SSH_ARGS...]'
    zparseopts -D -F -A opts p: d: b: k n 2>/dev/null || { print -u2 -r -- $usage; return 2 }

    local port=${opts[-p]:-1080}
    if [[ $port != <1-65535> ]] || { (( ${+opts[-n]} )) && (( ${+opts[-d]} || ${+opts[-b]} )) }; then
        print -u2 -r -- $usage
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
        print -u2 -r -- $usage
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
            -D 127.0.0.1:$port "$@" $host || {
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

##? yuppssh-share [-p PORT] [user@]HOST [SSH_ARGS...] - give HOST (no internet of its own) this machine's internet: a gost HTTP and SOCKS5 proxy here, reached from HOST's 127.0.0.1:PORT over ssh -R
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
    local usage='usage: yuppssh-share [-p PORT] [-k] [user@]HOST [SSH_ARGS...]'
    zparseopts -D -F -A opts p: k 2>/dev/null || { print -u2 -r -- $usage; return 2 }
    local port=${opts[-p]:-3128}
    if [[ $port != <1-65535> ]]; then
        print -u2 -r -- $usage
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
        print -u2 -r -- $usage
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
        # auto: one listener for HTTP and SOCKS. Loopback only; HOST reaches it
        # through the ssh forward.
        command gost -L auto://127.0.0.1:$port </dev/null >/dev/null 2>&1 &!
        pid=$!
        print -r -- $pid >| $pidfile
        zmodload zsh/zselect
        zselect -t 30
        if ! kill -0 $pid 2>/dev/null; then
            zmodload -F zsh/files b:zf_rm
            zf_rm -f -- $pidfile
            print -u2 "yuppssh-share: gost failed to listen on 127.0.0.1:$port (port in use?)"
            return 1
        fi
    fi
    command ssh -fN -M -S $sock -o ExitOnForwardFailure=yes \
        -R 127.0.0.1:$port:127.0.0.1:$port "$@" $host || {
        kill $pid 2>/dev/null
        zmodload -F zsh/files b:zf_rm
        zf_rm -f -- $pidfile
        print -u2 "yuppssh-share: forward to $host failed"
        return 1
    }
    print -r -- "yuppssh-share: $host reaches the internet through this machine on its 127.0.0.1:$port"
    _zc_yuppssh_share_hints $host $port "$kill_cmd"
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
