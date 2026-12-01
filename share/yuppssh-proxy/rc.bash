# yuppssh-proxy-shell: bash rcfile for the shell on the host. Everything here
# lives in a temp dir that is removed when the shell exits.
[ -r ~/.bashrc ] && . ~/.bashrc

_yp_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
_yp_port=@PORT@
_yp_url=http://127.0.0.1:$_yp_port
export http_proxy=$_yp_url https_proxy=$_yp_url HTTP_PROXY=$_yp_url HTTPS_PROXY=$_yp_url
export all_proxy=socks5h://127.0.0.1:$_yp_port ALL_PROXY=socks5h://127.0.0.1:$_yp_port
export no_proxy=localhost,127.0.0.1 NO_PROXY=localhost,127.0.0.1
export YUPPSSH_PROXY=$_yp_url
# The private registries cached on @ORIGIN@ (host names) and the port of that
# cache here, forwarded; both empty without one.
_yp_registries="@REGISTRIES@"
_yp_reg_port=@REGPORT@

# git over ssh: OpenBSD nc speaks SOCKS5 (-X 5); socat SOCKS4A.
if command -v nc >/dev/null 2>&1 && nc -h 2>&1 | grep -q -- '-X proto'; then
    export GIT_SSH_COMMAND="ssh -o ProxyCommand=\"nc -X 5 -x 127.0.0.1:$_yp_port %h %p\""
    _yp_git_ssh="via nc"
elif command -v socat >/dev/null 2>&1; then
    export GIT_SSH_COMMAND="ssh -o ProxyCommand=\"socat - SOCKS4A:127.0.0.1:%h:%p,socksport=$_yp_port\""
    _yp_git_ssh="via socat"
else
    _yp_git_ssh="not proxied (needs OpenBSD nc or socat here)"
fi

# Wrappers first on PATH, and as aliases so `sudo TOOL` uses them too (the
# trailing space makes the word after sudo an alias).
PATH=$_yp_dir/bin:$PATH
_yp_shipped="@SHIPPED@"
if [ -d "$_yp_dir/tools/bin" ]; then
    PATH=$_yp_dir/bin:$_yp_dir/tools/bin:${PATH#"$_yp_dir/bin:"}
fi
alias sudo='sudo '
_yp_tools=
for _yp_f in "$_yp_dir"/bin/*; do
    [ -e "$_yp_f" ] || continue
    alias "${_yp_f##*/}=$_yp_f"
    _yp_tools="$_yp_tools ${_yp_f##*/}"
done

# docker pull goes through the daemon: a systemd drop-in gives it the proxy.
# An older yuppssh-proxy-shell also listed a cache in daemon.json, keeping the
# original next to it; a backup left by a dropped session is put back by the
# next docker-proxy-on/off. (YUPPSSH_DOCKER_* move the files, for tests.)
_yp_dropin=${YUPPSSH_DOCKER_DROPIN:-/etc/systemd/system/docker.service.d/yuppssh-proxy.conf}
_yp_json=${YUPPSSH_DOCKER_JSON:-/etc/docker/daemon.json}
_yp_backup=$_yp_json.yuppssh-proxy
_yp_absent='yuppssh-proxy: absent'
_yp_hosts=${YUPPSSH_HOSTS_FILE:-/etc/hosts}
_yp_certs=${YUPPSSH_DOCKER_CERTS:-/etc/docker/certs.d}
_yp_regpid=${YUPPSSH_REGISTRY_PIDFILE:-/run/yuppssh-proxy-registry.pid}
_yp_docker_on=0
_yp_reg_on=0
_yp_reg_kept=
_yp_reg_madedir=0
if command -v docker >/dev/null 2>&1; then
    # _yp_json_put SRC: replace daemon.json with SRC (mode and owner kept from
    # SRC with -p), through a temp file so a failed copy never leaves half a file.
    _yp_json_put() {
        local tmp=$_yp_json.yuppssh-new
        sudo cp ${2:-} "$1" "$tmp" && sudo mv "$tmp" "$_yp_json" || { sudo rm -f "$tmp"; return 1; }
    }
    # _yp_json_restore: put the original daemon.json back and drop the backup
    # (one an older session left).
    # 1: no backup; 2: it failed, and the backup is kept for another try.
    _yp_json_restore() {
        [ -e "$_yp_backup" ] || return 1
        if [ "$(sudo cat "$_yp_backup")" = "$_yp_absent" ]; then
            sudo rm -f "$_yp_json"
        else
            _yp_json_put "$_yp_backup" -p
        fi && sudo rm -f "$_yp_backup" && return 0
        echo "could not put back $_yp_json from $_yp_backup" >&2
        return 2
    }
    # The private registry cache: dockerd trusts the CA for each name, /etc/hosts
    # sends the names to 127.0.0.1, and socat takes port 443 there to the
    # cache's forwarded port. _yp_reg_clean undoes it, also what a dropped
    # session left (marked "yuppssh-proxy"). 1: something could not be undone.
    _yp_reg_clean() {
        local f d pid rc=0 tmp
        if [ -e "$_yp_hosts" ] && grep -q '# yuppssh-proxy$' "$_yp_hosts"; then
            tmp=$_yp_hosts.yuppssh-new
            if sudo cp -p "$_yp_hosts" "$tmp" &&
                sed '/# yuppssh-proxy$/d' "$_yp_hosts" | sudo tee "$tmp" >/dev/null &&
                sudo mv "$tmp" "$_yp_hosts"; then :; else
                sudo rm -f "$tmp"
                echo "could not take the yuppssh-proxy lines out of $_yp_hosts" >&2
                rc=1
            fi
        fi
        if [ -e "$_yp_regpid" ]; then
            pid=$(sudo cat "$_yp_regpid" 2>/dev/null)
            case $pid in
                '' | *[!0-9]*) ;;
                *) [ "$(cat "/proc/$pid/comm" 2>/dev/null)" = socat ] && sudo kill "$pid" 2>/dev/null ;;
            esac
            sudo rm -f "$_yp_regpid" || rc=1
        fi
        for f in "$_yp_certs"/*/yuppssh-proxy.crt; do
            [ -e "$f" ] || continue
            d=${f%/*}
            sudo rm -f "$f" || { rc=1; continue; }
            case " $_yp_reg_kept " in *" $d "*) ;; *) sudo rmdir "$d" 2>/dev/null ;; esac
        done
        if [ "$_yp_reg_madedir" = 1 ] && sudo rmdir "$_yp_certs" 2>/dev/null; then _yp_reg_madedir=0; fi
        return $rc
    }
    # _yp_reg_up: set the registry cache up; on a failure undo what was done
    # and say why (1). 2: it is not wanted here.
    _yp_reg_up() {
        local h tmp why
        [ -n "$_yp_registries" ] && [ -n "$_yp_reg_port" ] || return 2
        if ! command -v socat >/dev/null 2>&1; then
            printf '\033[1;33m[yuppssh-proxy]\033[0m registry cache skipped: needs socat on this host\n'
            return 1
        fi
        [ -r "$_yp_dir/registry-ca.crt" ] || { printf '\033[1;33m[yuppssh-proxy]\033[0m registry cache skipped: no CA in the session\n'; return 1; }
        _yp_reg_kept=
        why="could not set up $_yp_certs"
        if [ ! -d "$_yp_certs" ]; then
            sudo mkdir -p "$_yp_certs" && _yp_reg_madedir=1 || { printf '\033[1;33m[yuppssh-proxy]\033[0m registry cache skipped: %s\n' "$why"; return 1; }
        fi
        for h in $_yp_registries; do
            [ -d "$_yp_certs/$h" ] && _yp_reg_kept="$_yp_reg_kept $_yp_certs/$h"
            { sudo mkdir -p "$_yp_certs/$h" && sudo cp "$_yp_dir/registry-ca.crt" "$_yp_certs/$h/yuppssh-proxy.crt"; } || {
                _yp_reg_clean
                printf '\033[1;33m[yuppssh-proxy]\033[0m registry cache skipped: %s\n' "$why"
                return 1
            }
        done
        tmp=$_yp_hosts.yuppssh-new
        why="could not add the names to $_yp_hosts"
        if sudo cp -p "$_yp_hosts" "$tmp" &&
            { [ -z "$(tail -c1 "$_yp_hosts")" ] || echo | sudo tee -a "$tmp" >/dev/null; } &&
            printf '127.0.0.1 %s # yuppssh-proxy\n' "$_yp_registries" | sudo tee -a "$tmp" >/dev/null &&
            sudo mv "$tmp" "$_yp_hosts"; then
            why=
        else
            sudo rm -f "$tmp"
        fi
        if [ -z "$why" ]; then
            sudo sh -c 'socat TCP-LISTEN:443,bind=127.0.0.1,reuseaddr,fork TCP:127.0.0.1:"$1" </dev/null >/dev/null 2>&1 &
echo $! >"$2"' sh "$_yp_reg_port" "$_yp_regpid"
            sleep 1
            if [ "$(cat "/proc/$(sudo cat "$_yp_regpid" 2>/dev/null)/comm" 2>/dev/null)" != socat ]; then
                why="socat could not listen on 127.0.0.1:443 (in use?)"
            fi
        fi
        if [ -n "$why" ]; then
            _yp_reg_clean
            printf '\033[1;33m[yuppssh-proxy]\033[0m registry cache skipped: %s\n' "$why"
            return 1
        fi
        return 0
    }
    docker-proxy-on() {
        local stale=0 regs=0 noproxy=localhost,127.0.0.1
        # A backup here is from a session that ended without undoing it: put
        # its daemon.json back and drop its drop-in (its tunnel is gone).
        if [ -e "$_yp_backup" ]; then
            _yp_json_restore || { echo "docker-proxy-on: left as it was" >&2; return 1; }
            sudo rm -f "$_yp_dropin"
            stale=1
        fi
        _yp_reg_clean || { echo "docker-proxy-on: left as it was" >&2; return 1; }
        # On a failure after that, restart docker off the dropped session's config.
        _yp_on_failed() {
            echo "docker-proxy-on: $1" >&2
            [ "$stale" = 1 ] && sudo systemctl daemon-reload && sudo systemctl restart docker
            return 1
        }
        if _yp_reg_up; then
            regs=1 noproxy=$noproxy,${_yp_registries// /,}
            _yp_reg_on=1
        fi
        if ! { sudo mkdir -p "${_yp_dropin%/*}" &&
            printf '[Service]\nEnvironment="HTTP_PROXY=%s" "HTTPS_PROXY=%s" "NO_PROXY=%s"\n' \
                "$_yp_url" "$_yp_url" "$noproxy" | sudo tee "$_yp_dropin" >/dev/null &&
            sudo systemctl daemon-reload && sudo systemctl restart docker; }; then
            # Back to how it was; if even that fails, exit tries again.
            _yp_docker_on=1
            sudo rm -f "$_yp_dropin" || return 1
            _yp_reg_clean && _yp_reg_on=0
            _yp_json_restore
            [ "$?" = 2 ] && return 1
            sudo systemctl daemon-reload && sudo systemctl restart docker || {
                echo "docker-proxy-on: docker did not restart, also with its config back as it was" >&2
                return 1
            }
            _yp_docker_on=0
            echo "docker-proxy-on: docker did not restart with the proxy; its config is back as it was" >&2
            return 1
        fi
        _yp_docker_on=1
        printf '\033[1;33m[yuppssh-proxy]\033[0m docker pulls now use the proxy; docker-proxy-off (or exit) undoes it\n'
        [ "$regs" = 1 ] && printf '  registry cache: %s pull from the cache on @ORIGIN@ (names point at 127.0.0.1 until docker-proxy-off)\n' "$_yp_registries"
        printf '  private registry login (this session only): %s\n' \
            "printf '%s' \"\$TOKEN\" | docker login <registry>.azurecr.io -u <token-name> --password-stdin"
    }
    docker-proxy-off() {
        if [ ! -e "$_yp_dropin" ] && [ ! -e "$_yp_backup" ] && [ "$_yp_reg_on" != 1 ]; then
            echo "docker-proxy-off: the docker daemon has no yuppssh proxy" >&2
            return 1
        fi
        # Nothing restarts until both are undone: docker would come up with
        # half of it, or not at all. On a failure exit tries again.
        if ! sudo rm -f "$_yp_dropin"; then
            echo "docker-proxy-off: could not remove $_yp_dropin" >&2
            return 1
        fi
        if ! _yp_reg_clean; then
            echo "docker-proxy-off: could not remove the registry cache's files; docker left running as it is" >&2
            return 1
        fi
        _yp_reg_on=0
        _yp_json_restore
        if [ "$?" = 2 ]; then
            echo "docker-proxy-off: could not put back $_yp_json; docker left running as it is" >&2
            return 1
        fi
        sudo systemctl daemon-reload && sudo systemctl restart docker || return
        _yp_docker_on=0
        printf '\033[1;33m[yuppssh-proxy]\033[0m docker daemon proxy removed\n'
    }
    # Undo what this shell did. A backup from another session is left alone:
    # that session may still be up; the next docker-proxy-on recovers it.
    trap '[ "$_yp_docker_on" = 1 ] && docker-proxy-off' EXIT
    _yp_docker="docker-proxy-on (restarts docker and its containers; undone on exit)"
    _yp_has_docker=1
else
    _yp_docker="no docker here"
fi

yuppssh-proxy() {
    printf '\033[1;33m[yuppssh-proxy]\033[0m this shell reaches the internet through @ORIGIN@ (%s)\n' "$_yp_url"
    printf '  proxied, also under sudo:%s\n' "${_yp_tools:- (none of apt git curl ... found)}"
    printf '  anything reading http_proxy/https_proxy/all_proxy (not under sudo; use sudo -E)\n'
    printf '  git over ssh: %s\n' "$_yp_git_ssh"
    printf '  docker pull: %s\n' "$_yp_docker"
    [ -n "$_yp_shipped" ] && printf '  shipped: %s (this session only)\n' "$_yp_shipped"
    if [ -n "$_yp_has_docker" ]; then
        [ -n "$_yp_registries" ] && [ -n "$_yp_reg_port" ] &&
            printf '  registry cache: %s via zot on @ORIGIN@ (127.0.0.1:%s; docker-proxy-on sets it up)\n' "$_yp_registries" "$_yp_reg_port"
        printf '  docker logins: this session only (kept in its temp dir, gone on exit)\n'
    fi
    _yp_clock
    printf '  commands here: yuppssh-time (set the clock from @ORIGIN@)%s, yuppssh-proxy (this again)\n' \
        "${_yp_has_docker:+, docker-proxy-on/off}"
    printf '  each proxied command prints a [yuppssh-proxy] line; exit closes the proxy\n'
}

# Clock: an offline host's clock drifts (no NTP), and HTTPS then fails with
# certificate errors. The offset is against @ORIGIN@'s clock at login (off
# by the ssh login time, about a second). The login time is filled in by
# yuppssh-proxy-shell; a shell that loaded an older one leaves it out.
_yp_now='@NOW@'
case $_yp_now in
    '' | *[!0-9]*) _yp_offset= ;;
    *) _yp_offset=$(( $(date +%s) - _yp_now )) ;;
esac
_yp_clock() {
    if [ -z "$_yp_offset" ]; then
        printf '  clock: not checked (@ORIGIN@'\''s shell has an older yuppssh-proxy-shell loaded; open a new shell there)\n'
        return
    fi
    local off=${_yp_offset#-} way='ahead of'
    [ "$_yp_offset" -lt 0 ] && way=behind
    if [ "$off" -gt 60 ]; then
        printf '  \033[1;31mclock: %ss %s @ORIGIN@ (%s here); HTTPS will fail. Run yuppssh-time\033[0m\n' \
            "$off" "$way" "$(date '+%F %T %Z')"
    else
        printf '  clock: matches @ORIGIN@\n'
    fi
}
yuppssh-time() {
    if [ -z "$_yp_offset" ]; then
        echo "yuppssh-time: @ORIGIN@'s time is unknown here; open a new shell on @ORIGIN@ and rerun yuppssh-proxy-shell" >&2
        return 1
    fi
    sudo date -s "@$(( $(date +%s) - _yp_offset ))" >/dev/null || return
    _yp_offset=0
    # Keep it over a reboot where there is a hardware clock.
    command -v hwclock >/dev/null 2>&1 && sudo hwclock -w 2>/dev/null
    printf '\033[1;33m[yuppssh-proxy]\033[0m clock set from @ORIGIN@: %s\n' "$(date '+%F %T %Z')"
}
yuppssh-proxy
PS1='\[\e[1;33m\][yuppssh-proxy]\[\e[0m\] '"$PS1"
