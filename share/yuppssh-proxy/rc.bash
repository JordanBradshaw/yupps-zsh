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
# A shell that loaded an older yuppssh-proxy-shell leaves the placeholders.
case $_yp_registries in @*@) _yp_registries= ;; esac
case $_yp_reg_port in @*@) _yp_reg_port= ;; esac

# The git cache on @ORIGIN@: KEY=PREFIX pairs (the cached URL prefixes, with
# the cache's name for each host) and its port here, forwarded; both empty
# without one. Session-only git config (after any the .bashrc set): fetches of
# a PREFIX URL go to the cache, pushes (pushInsteadOf) to the real remote. The
# remote URLs git stores stay the originals, so relative submodule URLs go
# through the cache too. sudo drops these variables.
_yp_git_mirrors="@GITMIRRORS@"
_yp_git_port=@GITPORT@
_yp_git_prefixes=
# A shell that loaded an older yuppssh-proxy-shell leaves the placeholders.
case $_yp_git_port in *@*) _yp_git_port= _yp_git_mirrors= ;; esac
if [ -n "$_yp_git_mirrors" ] && [ -n "$_yp_git_port" ]; then
    _yp_n=${GIT_CONFIG_COUNT:-0}
    # An invalid count (git would refuse it) counts as 0; leading zeros are
    # not octal.
    case $_yp_n in '' | *[!0-9]*) _yp_n=0 ;; esac
    _yp_n=$((10#$_yp_n))
    # The wrapper for git push drops the entries added here (BASE entries come
    # before them, N are theirs); a push URL set by hand would otherwise be
    # rewritten to the read-only cache.
    export YUPPSSH_GIT_CONFIG_BASE=$_yp_n
    _yp_n0=$_yp_n
    for _yp_m in $_yp_git_mirrors; do
        _yp_k=${_yp_m%%=*} _yp_p=${_yp_m#*=}
        export "GIT_CONFIG_KEY_$_yp_n=url.http://127.0.0.1:$_yp_git_port/$_yp_k/.insteadOf" "GIT_CONFIG_VALUE_$_yp_n=$_yp_p"
        _yp_n=$((_yp_n + 1))
        export "GIT_CONFIG_KEY_$_yp_n=url.$_yp_p.pushInsteadOf" "GIT_CONFIG_VALUE_$_yp_n=$_yp_p"
        _yp_n=$((_yp_n + 1))
        _yp_git_prefixes="$_yp_git_prefixes${_yp_git_prefixes:+ }$_yp_p"
    done
    export GIT_CONFIG_COUNT=$_yp_n YUPPSSH_GIT_CONFIG_N=$((_yp_n - _yp_n0))
    unset _yp_n _yp_n0 _yp_m _yp_k _yp_p
fi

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
_yp_hosts=${YUPPSSH_HOSTS_FILE:-/etc/hosts}
_yp_certs=${YUPPSSH_DOCKER_CERTS:-/etc/docker/certs.d}
_yp_regpid=${YUPPSSH_REGISTRY_PIDFILE:-/run/yuppssh-proxy-registry.pid}
_yp_owner=${YUPPSSH_OWNER_FILE:-/etc/docker/yuppssh-proxy/journal}
_yp_lockf=${YUPPSSH_LOCK:-/run/yuppssh-proxy.lock}
_yp_locked=
_yp_made_jdir=
_yp_docker_on=0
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
    # cache's forwarded port. Everything this host has is in one journal,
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
            # Without registries and without anyone else's journal, only the
            # proxy drop-in changes (the journal's exclusive create keeps two
            # sessions apart): no lock needed, as before the registry cache.
            if [ -z "$_yp_registries" ] && { ! sudo test -e "$_yp_owner" || { _yp_owner_read && _yp_owner_is_me; }; }; then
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
    # _yp_relay_is PID START PORT: that process is our socat relay for PORT (the whole command line).
    _yp_relay_is() {
        local cl
        _yp_alive "$1" "$2" || return 1
        cl=$(tr '\0' ' ' <"/proc/$1/cmdline" 2>/dev/null) || return 1
        case $cl in *"socat TCP-LISTEN:443,bind=127.0.0.1,reuseaddr,fork TCP:127.0.0.1:$3 ") return 0 ;; esac
        return 1
    }
    # _yp_args KIND: the journal's records of KIND, one argument per line.
    _yp_args() { sudo sed -n "s/^$1 //p" "$_yp_owner" 2>/dev/null; }
    # _yp_undo [reg]: undo what the journal lists: only the registry parts with
    # reg, else everything (the journal stays). 1: something stayed; run it again.
    _yp_undo() {
        local f pid start port line rc=0 last tmp size
        _yp_undid_dropin=0
        if [ "$1" != reg ] && [ -n "$(_yp_args dropin)" ]; then
            _yp_undid_dropin=1
            sudo rm -f "$_yp_dropin" || rc=1
        fi
        port=$(_yp_args relay | tail -n1)
        if [ -n "$port" ] && [ -e "$_yp_regpid" ]; then
            line=$(sudo cat "$_yp_regpid" 2>/dev/null)
            pid=${line%% *}
            case $line in *" "*) start=${line#* } ;; *) start= ;; esac
            _yp_relay_is "$pid" "$start" "$port" && sudo kill "$pid" 2>/dev/null
            sudo rm -f "$_yp_regpid" || rc=1
        fi
        line=$(_yp_args hostsline | tail -n1)
        if [ -n "$line" ] && [ -e "$_yp_hosts" ] && grep -qxF -- "$line" "$_yp_hosts"; then
            last=0
            [ "$(tail -n1 "$_yp_hosts")" = "$line" ] && last=1
            tmp=$_yp_hosts.yuppssh-new
            grep -vxF -- "$line" "$_yp_hosts" >"$_yp_dir/hosts.new"
            if [ $? -le 1 ] &&
                { [ "$last" = 0 ] || [ -z "$(_yp_args hostsnl)" ] || {
                    size=$(wc -c <"$_yp_dir/hosts.new") && [ "$size" -gt 0 ] &&
                        head -c "$((size - 1))" "$_yp_dir/hosts.new" >"$_yp_dir/hosts.new2" &&
                        mv "$_yp_dir/hosts.new2" "$_yp_dir/hosts.new"; }; } &&
                sudo cp -p "$_yp_hosts" "$tmp" && sudo tee "$tmp" <"$_yp_dir/hosts.new" >/dev/null &&
                sudo mv "$tmp" "$_yp_hosts"; then :; else
                sudo rm -f "$tmp"
                echo "could not take the yuppssh-proxy line out of $_yp_hosts" >&2
                rc=1
            fi
            rm -f "$_yp_dir/hosts.new" "$_yp_dir/hosts.new2"
        fi
        for f in $(_yp_args certfile); do sudo rm -f "$f" || rc=1; done
        for f in $(_yp_args certdir) $(_yp_args certsroot); do
            [ -d "$f" ] && { sudo rmdir "$f" 2>/dev/null || :; }
        done
        return $rc
    }
    # _yp_reg_skip WHY: say why there is no registry cache, undo what was done for it.
    _yp_reg_skip() {
        printf '\033[1;33m[yuppssh-proxy]\033[0m registry cache skipped: %s\n' "$1"
        _yp_undo reg
        return 1
    }
    # _yp_reg_up: set the registry cache up. 1: not set up (said why, nothing
    # left); 2: not wanted here.
    _yp_reg_up() {
        local h d line tmp nl=0 pid start
        [ -n "$_yp_registries" ] && [ -n "$_yp_reg_port" ] || return 2
        command -v socat >/dev/null 2>&1 || { _yp_reg_skip "needs socat on this host"; return 1; }
        [ -r "$_yp_dir/registry-ca.crt" ] || { _yp_reg_skip "no CA in the session"; return 1; }
        if [ ! -d "$_yp_certs" ]; then
            { _yp_rec "certsroot $_yp_certs" && sudo mkdir "$_yp_certs"; } || { _yp_reg_skip "could not create $_yp_certs"; return 1; }
        fi
        for h in $_yp_registries; do
            d=$_yp_certs/$h
            if [ ! -d "$d" ]; then
                { _yp_rec "certdir $d" && sudo mkdir "$d"; } || { _yp_reg_skip "could not create $d"; return 1; }
            fi
            { _yp_rec "certfile $d/yuppssh-proxy.crt" && sudo cp "$_yp_dir/registry-ca.crt" "$d/yuppssh-proxy.crt"; } ||
                { _yp_reg_skip "could not write the CA to $d"; return 1; }
        done
        # Unique per session: an identical mapping that was there before stays.
        line="127.0.0.1 $_yp_registries # yuppssh-proxy ${_yp_dir##*/}"
        [ -s "$_yp_hosts" ] && [ -n "$(tail -c1 "$_yp_hosts")" ] && nl=1
        tmp=$_yp_hosts.yuppssh-new
        if ! { _yp_rec "hostsline $line" && { [ "$nl" = 0 ] || _yp_rec "hostsnl 1"; } &&
            sudo cp -p "$_yp_hosts" "$tmp" && { [ "$nl" = 0 ] || printf '\n' | sudo tee -a "$tmp" >/dev/null; } &&
            printf '%s\n' "$line" | sudo tee -a "$tmp" >/dev/null && sudo mv "$tmp" "$_yp_hosts"; }; then
            sudo rm -f "$tmp"
            _yp_reg_skip "could not add the names to $_yp_hosts"
            return 1
        fi
        # The relay's "pid start" is written by the root shell that starts it;
        # if that fails the relay is killed there.
        _yp_rec "relay $_yp_reg_port" || { _yp_reg_skip "could not record the relay"; return 1; }
        sudo sh -c 'socat TCP-LISTEN:443,bind=127.0.0.1,reuseaddr,fork TCP:127.0.0.1:"$1" </dev/null >/dev/null 2>&1 &
p=$!
s=$(sed "s/.*) //" "/proc/$p/stat" 2>/dev/null | cut -d" " -f20)
echo "$p $s" >"$2" || { kill "$p" 2>/dev/null; exit 1; }' sh "$_yp_reg_port" "$_yp_regpid" 9>&-
        sleep 1
        line=$(sudo cat "$_yp_regpid" 2>/dev/null)
        pid=${line%% *}
        case $line in *" "*) start=${line#* } ;; *) start= ;; esac
        _yp_relay_is "$pid" "$start" "$_yp_reg_port" || { _yp_reg_skip "socat could not listen on 127.0.0.1:443 (in use?)"; return 1; }
        return 0
    }
    docker-proxy-on() {
        _yp_lock || return 1
        _yp_on_locked
        local rc=$?
        _yp_unlock
        return $rc
    }
    _yp_on_locked() {
        local stale=0 regs=0 noproxy=localhost,127.0.0.1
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
        if _yp_reg_up; then
            regs=1 noproxy=$noproxy,${_yp_registries// /,}
        fi
        if ! { _yp_rec "dropin 1" && _yp_rec "restart 1" && sudo mkdir -p "${_yp_dropin%/*}" &&
            printf '[Service]\nEnvironment="HTTP_PROXY=%s" "HTTPS_PROXY=%s" "NO_PROXY=%s"\n' \
                "$_yp_url" "$_yp_url" "$noproxy" | sudo tee "$_yp_dropin" >/dev/null &&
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
        [ "$regs" = 1 ] && printf '  registry cache: %s pull from the cache on @ORIGIN@ (names point at 127.0.0.1 until docker-proxy-off)\n' "$_yp_registries"
        printf '  private registry login (this session only): %s\n' \
            "printf '%s' \"\$TOKEN\" | docker login <registry>.azurecr.io -u <token-name> --password-stdin"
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
        [ -n "$_yp_registries" ] && [ -n "$_yp_reg_port" ] &&
            printf '  registry cache: %s via zot on @ORIGIN@ (127.0.0.1:%s; docker-proxy-on sets it up)\n' "$_yp_registries" "$_yp_reg_port"
        printf '  docker logins: this session only (kept in its temp dir, gone on exit)\n'
    fi
    [ -n "$_yp_git_prefixes" ] &&
        printf '  git cache: %s fetch via the cache on @ORIGIN@ (127.0.0.1:%s; pushes go to the real remote; not under sudo)\n' "$_yp_git_prefixes" "$_yp_git_port"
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
