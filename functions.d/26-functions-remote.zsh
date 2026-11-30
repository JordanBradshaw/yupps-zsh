# Remote desktop helpers: GUI apps from other machines and containers, and a
# VPN over ssh.

# This plugin's bin/, for zc-docker-ssh.
typeset -g _zc_remote_bin=${${(%):-%x}:A:h:h}/bin

##? ssh-gui [MODE] [--display N] [--net] [--clip] [user@]HOST [COMMAND [ARGS...]] [-- TOOL_ARGS...] - run a GUI COMMAND on HOST with its window here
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
##? (e.g. `ssh-gui --proxy host xclock -- -Y -i key`).
function ssh-gui() {
    emulate -L zsh
    local usage='usage: ssh-gui [--auto|--waypipe|--xpra|--xpra-keep|--xpra-kill|--docker|--proxy] [--display N] [--net] [--clip] [user@]HOST [COMMAND [ARGS...]] [-- TOOL_ARGS...]'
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
            print -u2 "ssh-gui: ssh not found"
            return 127
        fi
        local -a there
        there=(${(f)"$(command ssh $host 'for t in waypipe xpra; do command -v $t >/dev/null 2>&1 && echo $t; done; true')"}) || {
            print -u2 "ssh-gui: cannot reach $host"
            return 1
        }
        if [[ -n $WAYLAND_DISPLAY ]] && (( ${+commands[waypipe]} && ${there[(I)waypipe]} )); then
            mode=waypipe
        elif (( ${+commands[xpra]} && ${there[(I)xpra]} )); then
            mode=xpra
        else
            mode=proxy
        fi
        print -u2 "ssh-gui: using $mode"
    fi
    if [[ $mode == docker ]]; then
        if (( ! ${+commands[docker]} )); then
            print -u2 "ssh-gui: docker not found"
            return 127
        fi
        # A running container gets xpra over docker exec; anything else is
        # an image for x11docker.
        if [[ $(command docker inspect --type container \
                    -f '{{.State.Running}}' -- $host 2>/dev/null) == true ]]; then
            mode=docker-exec
            if (( ! $#cmd )); then
                print -u2 "ssh-gui: $host is a running container; give a COMMAND"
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
        print -u2 "ssh-gui: $need not found"
        return 127
    fi

    local url=ssh://$host/$display clipboard=--clipboard=${${clip/1/yes}/0/no}
    case $mode in
        waypipe)
            if [[ -z $WAYLAND_DISPLAY ]]; then
                print -u2 "ssh-gui: waypipe needs a local Wayland session (WAYLAND_DISPLAY)"
                return 1
            fi
            command waypipe "${tool[@]}" ssh $host $qcmd ;;
        proxy)
            if [[ -z $DISPLAY ]]; then
                print -u2 "ssh-gui: ssh -X needs a local X display (DISPLAY); on Wayland start Xwayland"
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

##? _zc_ssh_vpn_pid FILE - print the pid in FILE if that process is alive
function _zc_ssh_vpn_pid() {
    local p
    { p=$(<$1) } 2>/dev/null
    [[ $p == <1-> ]] && kill -0 $p 2>/dev/null && print -r -- $p
}

##? ssh-vpn [--dns] [user@]HOST [SUBNET...] [-- TOOL_ARGS...] - route SUBNETs (default 0/0: everything) through HOST with sshuttle, in the background
##? --dns  send DNS queries through HOST too
##? TOOL_ARGS go to sshuttle, e.g. `ssh-vpn box 10.0.0.0/8 -- -x 10.0.0.1`.
##? sshuttle asks for sudo to set up the firewall; HOST needs only python.
##? A tunnel already up via HOST is left as is. `ssh-vpn -k [HOST]` stops the
##? one via HOST, or all of them.
function ssh-vpn() {
    emulate -L zsh
    setopt extended_glob
    local usage='usage: ssh-vpn [--dns] [user@]HOST [SUBNET...] [-- TOOL_ARGS...] | ssh-vpn -k [HOST]'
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
        local -a files=($dir/ssh-vpn-*.pid(N))
        [[ -n $host ]] && files=($dir/ssh-vpn-${host//[^A-Za-z0-9._@-]/_}.pid(N))
        integer stopped=0
        for pidfile in $files; do
            pid=$(_zc_ssh_vpn_pid $pidfile) || continue
            kill $pid || continue
            (( ++stopped ))
            print -r -- "ssh-vpn: stopped ${${pidfile:t:r}#ssh-vpn-} (pid $pid)"
        done
        zmodload -F zsh/files b:zf_rm
        (( $#files )) && zf_rm -f -- $files
        if (( ! stopped )); then
            print -u2 -r -- "ssh-vpn: no tunnel${host:+ via $host}"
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
        print -u2 "ssh-vpn: sshuttle not found"
        return 127
    fi
    pidfile=$dir/ssh-vpn-${host//[^A-Za-z0-9._@-]/_}.pid
    if pid=$(_zc_ssh_vpn_pid $pidfile); then
        print -r -- "ssh-vpn: already up via $host (pid $pid)"
        return 0
    fi
    command sshuttle --daemon --pidfile=$pidfile $dns -r $host "${tool[@]}" $subnets || {
        print -u2 -r -- "ssh-vpn: sshuttle via $host failed"
        return 1
    }
    print -r -- "ssh-vpn: routing ${(j:, :)subnets} via $host; \`ssh-vpn -k $host\` stops it"
}
