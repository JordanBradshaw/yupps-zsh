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
case $_yp_shipped in @*@) _yp_shipped= ;; esac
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
_yp_owner=${YUPPSSH_OWNER_FILE:-/etc/docker/yuppssh-proxy/journal}
_yp_lockf=${YUPPSSH_LOCK:-/run/yuppssh-proxy.lock}
_yp_locked=
_yp_made_jdir=
_yp_docker_on=0
# Hooks (from rc.d snippets): docker-proxy-on calls NAME_up for each NAME in
# _yp_docker_hooks once its journal exists, before docker restarts; it may
# record changes in the journal (_yp_rec KIND ARGS, before making them), add
# to _yp_noproxy and _yp_on_notes, and undoes its own changes when it fails.
# Undoing calls NAME_undo, which reads its records (_yp_args KIND); 1:
# something stayed. A hook adds its KINDs to _yp_hook_kinds. The banner calls
# each of _yp_banner_hooks.
_yp_docker_hooks=
_yp_hook_kinds=
_yp_banner_hooks=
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
    # What docker-proxy-on changes (the drop-in, and what its hooks do) is in
    # one journal,
    # $_yp_owner, on persistent storage next to the files it covers (a reboot
    # leaves them, so it must keep the journal): its first line names the
    # session that set docker up (bash pid, that pid's start time, the session
    # dir), then the boot id; the other lines record each change BEFORE it is
    # made. Undoing reads them, so it is also safe for a setup that stopped
    # half way and for one a dropped session or a reboot left. Only the owner
    # undoes; another live session's setup is never touched. The journal goes
    # last: after the undo and after docker restarted without the changes
    # (`restart` stays recorded until then). One lock serializes all of it.
    _yp_start() { sed 's/.*) //' "/proc/$1/stat" 2>/dev/null | cut -d' ' -f20; }
    _yp_boot() { cat /proc/sys/kernel/random/boot_id 2>/dev/null; }
    # _yp_alive PID START: that very process is running (pid reuse has another start time).
    _yp_alive() {
        case $1 in '' | *[!0-9]*) return 1 ;; esac
        [ -n "$2" ] && [ "$(_yp_start "$1")" = "$2" ]
    }
    # _yp_lock: take the host-wide kernel lock (flock -n on fd 9, retried for
    # YUPPSSH_LOCK_WAIT seconds, 5 by default; BusyBox's flock has no -w).
    # It goes with the shell. 1: no flock, or busy (the journal names the holder).
    _yp_lock() {
        local n=0 max=${YUPPSSH_LOCK_WAIT:-5} line
        case $max in '' | *[!0-9]*) max=5 ;; esac
        [ -n "$_yp_locked" ] && return 0
        if ! command -v flock >/dev/null 2>&1; then
            # Without docker hooks and without anyone else's journal, only the
            # proxy drop-in changes (the journal's exclusive create keeps two
            # sessions apart): no lock needed.
            if [ -z "$_yp_docker_hooks" ] && { ! sudo test -e "$_yp_owner" || { _yp_owner_read && _yp_owner_is_me; }; }; then
                return 0
            fi
            echo "yuppssh-proxy: no flock on this host, so docker's setup cannot be changed safely; docker is left as it is" >&2
            return 1
        fi
        [ -e "$_yp_lockf" ] || sudo sh -c ': >>"$1"; chmod 666 "$1"' sh "$_yp_lockf" 2>/dev/null
        { exec 9>>"$_yp_lockf"; } 2>/dev/null || { echo "yuppssh-proxy: cannot open the lock $_yp_lockf" >&2; return 1; }
        while ! flock -n 9; do
            if [ "$n" -ge "$max" ]; then
                exec 9>&-
                # Diagnostic only: never prompt for a password here.
                _o_dir= _o_pid=
                line=$(sudo -n head -n1 "$_yp_owner" 2>/dev/null) &&
                    read -r _ _o_pid _ _o_dir <<EOT
$line
EOT
                echo "yuppssh-proxy: another session${_o_dir:+ ($_o_dir, pid $_o_pid)} is changing docker's setup (lock $_yp_lockf); try again in a moment" >&2
                return 1
            fi
            sleep 1
            n=$((n + 1))
        done
        _yp_locked=flock
    }
    _yp_unlock() {
        [ -n "$_yp_locked" ] && exec 9>&-
        _yp_locked=
        return 0
    }
    _yp_rec() { printf '%s\n' "$1" | sudo tee -a "$_yp_owner" >/dev/null; }
    # _yp_owner_read: the journal's owner into _o_pid, _o_start, _o_dir, _o_boot (1: no journal).
    _yp_owner_read() {
        local line
        sudo test -e "$_yp_owner" || return 1
        line=$(sudo head -n1 "$_yp_owner" 2>/dev/null)
        _o_pid= _o_start= _o_dir=
        read -r _ _o_pid _o_start _o_dir <<EOT
$line
EOT
        _o_boot=$(sudo sed -n 's/^boot //p' "$_yp_owner" 2>/dev/null | head -n1)
        return 0
    }
    _yp_owner_alive() {
        # After a reboot the pid and start time may be reused; the boot id is not.
        [ -z "$_o_boot" ] || [ "$_o_boot" = "$(_yp_boot)" ] || return 1
        _yp_alive "$_o_pid" "$_o_start" && [ -d "$_o_dir" ]
    }
    _yp_owner_is_me() { [ "$_o_pid" = "$$" ] && [ "$_o_dir" = "$_yp_dir" ]; }
    # _yp_pending: docker still has to restart without our changes.
    _yp_pending() {
        local last
        last=$(sudo grep -E '^restart(ed)? ' "$_yp_owner" 2>/dev/null | tail -n1)
        [ "${last%% *}" = restart ]
    }
    _yp_restart_docker() { sudo systemctl daemon-reload && sudo systemctl restart docker; }
    _yp_journal_drop() {
        sudo rm -f "$_yp_owner" || return 1
        if [ -n "$_yp_made_jdir" ]; then sudo rmdir "${_yp_owner%/*}" 2>/dev/null; _yp_made_jdir=; fi
        return 0
    }
    # _yp_args KIND: the journal's records of KIND, one argument per line.
    _yp_args() { sudo sed -n "s/^$1 //p" "$_yp_owner" 2>/dev/null; }
    # _yp_undo: undo what the journal lists (the journal stays). 1: something
    # stayed; run it again. Records no loaded hook knows (a session with
    # other hooks left them) stay too.
    _yp_undo() {
        local h kind rc=0
        _yp_undid_dropin=0
        if [ -n "$(_yp_args dropin)" ]; then
            _yp_undid_dropin=1
            sudo rm -f "$_yp_dropin" || rc=1
        fi
        for h in $_yp_docker_hooks; do
            "${h}_undo" || rc=1
        done
        for kind in $(sudo sed -n '3,$s/ .*//p' "$_yp_owner" 2>/dev/null); do
            case " dropin restart restarted $_yp_hook_kinds " in
                *" $kind "*) ;;
                *) echo "yuppssh-proxy: the journal $_yp_owner has $kind records this shell cannot undo (a yuppssh-proxy-shell with other hooks made them; undo them from one)" >&2
                   rc=1 ;;
            esac
        done
        return $rc
    }
    docker-proxy-on() {
        _yp_lock || return 1
        _yp_on_locked
        local rc=$?
        _yp_unlock
        return $rc
    }
    _yp_on_locked() {
        local stale=0 h
        _yp_noproxy=localhost,127.0.0.1 _yp_on_notes=
        _yp_undid_dropin=0
        if _yp_owner_read; then
            if _yp_owner_alive && ! _yp_owner_is_me; then
                echo "docker-proxy-on: another yuppssh-proxy session ($_o_dir, pid $_o_pid) has the docker daemon set up; run docker-proxy-off there first" >&2
                return 1
            fi
            # Ours from before, or a session that ended without undoing it (or a reboot).
            _yp_undo || { echo "docker-proxy-on: left as it was" >&2; return 1; }
            # The old journal stays until docker has restarted without its changes.
            if _yp_pending || [ "$_yp_undid_dropin" = 1 ]; then
                _yp_rec "restart 1"
                _yp_restart_docker || { echo "docker-proxy-on: docker did not restart off the old setup; left as it was (journal kept)" >&2; return 1; }
            fi
            _yp_journal_drop || { echo "docker-proxy-on: left as it was" >&2; return 1; }
        fi
        # An older version's backup here is from a session that ended without
        # undoing it: put its daemon.json back and drop its drop-in.
        if [ -e "$_yp_backup" ]; then
            _yp_json_restore || { echo "docker-proxy-on: left as it was" >&2; return 1; }
            sudo rm -f "$_yp_dropin"
            stale=1
        fi
        if [ ! -d "${_yp_owner%/*}" ]; then
            sudo mkdir -p "${_yp_owner%/*}" && _yp_made_jdir=1 || { echo "docker-proxy-on: cannot create ${_yp_owner%/*}; left as it was" >&2; return 1; }
        fi
        {
            printf 'owner %s %s %s\nboot %s\n' "$$" "$(_yp_start "$$")" "$_yp_dir" "$(_yp_boot)"
            [ "$stale" = 1 ] && printf 'restart 1\n'
        } | sudo sh -c 'set -C; cat >"$1"' sh "$_yp_owner" 2>/dev/null || {
            echo "docker-proxy-on: another session has just set docker up; left as it was" >&2
            return 1
        }
        # From here a failure, or the shell's exit, undoes what the journal lists.
        _yp_docker_on=1
        for h in $_yp_docker_hooks; do
            "${h}_up"
        done
        if ! { _yp_rec "dropin 1" && _yp_rec "restart 1" && sudo mkdir -p "${_yp_dropin%/*}" &&
            printf '[Service]\nEnvironment="HTTP_PROXY=%s" "HTTPS_PROXY=%s" "NO_PROXY=%s"\n' \
                "$_yp_url" "$_yp_url" "$_yp_noproxy" | sudo tee "$_yp_dropin" >/dev/null &&
            _yp_restart_docker; }; then
            # Back to how it was; if even that fails, the journal stays (exit,
            # docker-proxy-off or the next docker-proxy-on go on from it).
            _yp_undo || { echo "docker-proxy-on: docker did not restart with the proxy, and its files could not be put back" >&2; return 1; }
            _yp_rec "restart 1"
            if _yp_restart_docker && _yp_journal_drop; then
                _yp_docker_on=0
                echo "docker-proxy-on: docker did not restart with the proxy; its config is back as it was" >&2
            else
                echo "docker-proxy-on: docker did not restart, also with its config back as it was; docker-proxy-off tries again" >&2
            fi
            return 1
        fi
        _yp_rec "restarted 1"
        printf '\033[1;33m[yuppssh-proxy]\033[0m docker pulls now use the proxy; docker-proxy-off (or exit) undoes it\n'
        printf '%s' "$_yp_on_notes"
    }
    docker-proxy-off() {
        _yp_lock || return 1
        _yp_off_locked
        local rc=$?
        _yp_unlock
        return $rc
    }
    _yp_off_locked() {
        local owned=0
        if _yp_owner_read; then
            owned=1
            if _yp_owner_alive && ! _yp_owner_is_me; then
                echo "docker-proxy-off: another yuppssh-proxy session ($_o_dir, pid $_o_pid) set docker up; left as it is" >&2
                return 1
            fi
        elif [ ! -e "$_yp_dropin" ] && [ ! -e "$_yp_backup" ]; then
            echo "docker-proxy-off: the docker daemon has no yuppssh proxy" >&2
            return 1
        fi
        # Nothing restarts until everything is undone: docker would come up
        # with half of it, or not at all. On a failure exit tries again.
        if [ "$owned" = 1 ]; then
            _yp_undo && _yp_rec "restart 1" || { echo "docker-proxy-off: could not undo everything; docker left running as it is" >&2; return 1; }
        elif ! sudo rm -f "$_yp_dropin"; then
            echo "docker-proxy-off: could not remove $_yp_dropin" >&2
            return 1
        fi
        _yp_json_restore
        if [ "$?" = 2 ]; then
            echo "docker-proxy-off: could not put back $_yp_json; docker left running as it is" >&2
            return 1
        fi
        _yp_restart_docker || { echo "docker-proxy-off: docker did not restart; docker-proxy-off (or exit) tries again" >&2; return 1; }
        if [ "$owned" = 1 ] && ! _yp_journal_drop; then
            echo "docker-proxy-off: could not remove $_yp_owner" >&2
            return 1
        fi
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
        printf '  docker logins: this session only (kept in its temp dir, gone on exit)\n'
    fi
    for _yp_h in $_yp_banner_hooks; do "$_yp_h"; done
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
# Snippets a yuppssh-proxy-shell hook added (see the hooks above).
for _yp_f in "$_yp_dir"/rc.d/*.bash; do
    [ -r "$_yp_f" ] && . "$_yp_f"
done
unset _yp_f
yuppssh-proxy
PS1='\[\e[1;33m\][yuppssh-proxy]\[\e[0m\] '"$PS1"
