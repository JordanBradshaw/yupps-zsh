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
# The port of the Docker Hub cache on @ORIGIN@, forwarded here; empty without one.
_yp_cache_port=@CACHE@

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
if [ -e "$_yp_dir/tools/bin/git" ] && [ -z "${GIT_SSL_CAINFO:-}" ]; then
    for _yp_f in /etc/ssl/certs/ca-certificates.crt /etc/pki/tls/certs/ca-bundle.crt /etc/ssl/cert.pem; do
        [ -e "$_yp_f" ] && break
        _yp_f=$_yp_dir/tools/share/yuppssh/cacert.pem
    done
    export GIT_SSL_CAINFO=$_yp_f
fi
alias sudo='sudo '
_yp_tools=
for _yp_f in "$_yp_dir"/bin/*; do
    [ -e "$_yp_f" ] || continue
    alias "${_yp_f##*/}=$_yp_f"
    _yp_tools="$_yp_tools ${_yp_f##*/}"
done

# docker pull goes through the daemon: a systemd drop-in gives it the proxy,
# and with a cache, daemon.json lists it as a Docker Hub mirror. The original
# daemon.json is kept next to it until docker-proxy-off (or exit) puts it
# back; it outlives a dropped session, so the next docker-proxy-on restores
# it first. (YUPPSSH_DOCKER_* move the files, for tests.)
_yp_dropin=${YUPPSSH_DOCKER_DROPIN:-/etc/systemd/system/docker.service.d/yuppssh-proxy.conf}
_yp_json=${YUPPSSH_DOCKER_JSON:-/etc/docker/daemon.json}
_yp_backup=$_yp_json.yuppssh-proxy
_yp_absent='yuppssh-proxy: absent'
_yp_docker_on=0
if command -v docker >/dev/null 2>&1; then
    # _yp_json_put SRC: replace daemon.json with SRC (mode and owner kept from
    # SRC with -p), through a temp file so a failed copy never leaves half a file.
    _yp_json_put() {
        local tmp=$_yp_json.yuppssh-new
        sudo cp ${2:-} "$1" "$tmp" && sudo mv "$tmp" "$_yp_json" || { sudo rm -f "$tmp"; return 1; }
    }
    # _yp_cache_restore: put the original daemon.json back and drop the backup.
    # 1: no backup; 2: it failed, and the backup is kept for another try.
    _yp_cache_restore() {
        [ -e "$_yp_backup" ] || return 1
        if [ "$(sudo cat "$_yp_backup")" = "$_yp_absent" ]; then
            sudo rm -f "$_yp_json"
        else
            _yp_json_put "$_yp_backup" -p
        fi && sudo rm -f "$_yp_backup" && return 0
        echo "could not put back $_yp_json from $_yp_backup" >&2
        return 2
    }
    # _yp_cache_backup: keep daemon.json (or that there was none) as the
    # backup; written whole or not at all.
    _yp_cache_backup() {
        local tmp=$_yp_backup.tmp
        sudo mkdir -p "${_yp_json%/*}" &&
            if [ -e "$_yp_json" ]; then
                sudo cp -p "$_yp_json" "$tmp"
            else
                printf '%s\n' "$_yp_absent" | sudo tee "$tmp" >/dev/null
            fi && sudo mv "$tmp" "$_yp_backup" && return 0
        sudo rm -f "$tmp"
        return 1
    }
    # _yp_cache_merge FILE URL: FILE (absent or empty: {}) with URL first in
    # registry-mirrors, other keys as they are. 2: no python3 or jq to do it.
    _yp_cache_merge() {
        local cur=
        [ -e "$1" ] && { cur=$(sudo cat "$1") || return 1; }
        if command -v python3 >/dev/null 2>&1; then
            printf '%s' "$cur" | python3 -c 'import json, sys
s = sys.stdin.read()
d = json.loads(s) if s.strip() else {}
if not isinstance(d, dict):
    sys.exit("daemon.json is not a JSON object")
u = sys.argv[1]
d["registry-mirrors"] = [u] + [m for m in d.get("registry-mirrors", []) if m.rstrip("/") != u]
print(json.dumps(d, indent=2))' "$2"
        elif command -v jq >/dev/null 2>&1; then
            [ -n "${cur//[[:space:]]/}" ] || cur='{}'
            printf '%s' "$cur" | jq --arg u "$2" \
                '.["registry-mirrors"] = [$u] + ((.["registry-mirrors"] // []) | map(select(rtrimstr("/") != $u)))'
        elif [ -z "${cur//[[:space:]]/}" ]; then
            printf '{\n  "registry-mirrors": ["%s"]\n}\n' "$2"
        else
            return 2
        fi
    }
    docker-proxy-on() {
        local stale=0 cached=0 new=$_yp_dir/daemon.json rc
        # A backup here is from a session that ended without undoing it: put
        # its daemon.json back and drop its drop-in (its tunnel is gone).
        if [ -e "$_yp_backup" ]; then
            _yp_cache_restore || { echo "docker-proxy-on: left as it was" >&2; return 1; }
            sudo rm -f "$_yp_dropin"
            stale=1
        fi
        # On a failure after that, restart docker off the dropped session's config.
        _yp_on_failed() {
            echo "docker-proxy-on: $1" >&2
            [ "$stale" = 1 ] && sudo systemctl daemon-reload && sudo systemctl restart docker
            return 1
        }
        if [ -n "$_yp_cache_port" ]; then
            _yp_cache_merge "$_yp_json" "http://127.0.0.1:$_yp_cache_port" >"$new"
            rc=$?
            if [ "$rc" = 2 ]; then
                printf '\033[1;33m[yuppssh-proxy]\033[0m docker cache skipped: needs python3 or jq on this host\n'
            elif [ "$rc" != 0 ]; then
                _yp_on_failed "cannot add the cache to $_yp_json"
                return 1
            elif dockerd --help 2>&1 | grep -q -- --validate &&
                ! sudo dockerd --validate --config-file "$new" >/dev/null 2>&1; then
                _yp_on_failed "dockerd rejects $_yp_json with the cache added; left as it was"
                return 1
            elif ! _yp_cache_backup; then
                _yp_on_failed "could not back up $_yp_json; left as it was"
                return 1
            elif ! _yp_json_put "$new"; then
                _yp_cache_restore
                _yp_on_failed "could not write $_yp_json"
                return 1
            else
                cached=1
            fi
        fi
        if ! { sudo mkdir -p "${_yp_dropin%/*}" &&
            printf '[Service]\nEnvironment="HTTP_PROXY=%s" "HTTPS_PROXY=%s" "NO_PROXY=localhost,127.0.0.1"\n' \
                "$_yp_url" "$_yp_url" | sudo tee "$_yp_dropin" >/dev/null &&
            sudo systemctl daemon-reload && sudo systemctl restart docker; }; then
            # Back to how it was; if even that fails, exit tries again.
            _yp_docker_on=1
            sudo rm -f "$_yp_dropin" || return 1
            _yp_cache_restore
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
        if [ "$cached" = 1 ]; then
            printf '\033[1;33m[yuppssh-proxy]\033[0m docker pulls now use the proxy, and Docker Hub pulls the cache on @ORIGIN@; docker-proxy-off (or exit) undoes it\n'
        else
            printf '\033[1;33m[yuppssh-proxy]\033[0m docker pulls now use the proxy; docker-proxy-off (or exit) undoes it\n'
        fi
        printf '  private registry login (this session only): %s\n' \
            "printf '%s' \"\$TOKEN\" | docker login <registry>.azurecr.io -u <token-name> --password-stdin"
    }
    docker-proxy-off() {
        if [ ! -e "$_yp_dropin" ] && [ ! -e "$_yp_backup" ]; then
            echo "docker-proxy-off: the docker daemon has no yuppssh proxy" >&2
            return 1
        fi
        # Nothing restarts until both are undone: docker would come up with
        # half of it, or not at all. On a failure exit tries again.
        if ! sudo rm -f "$_yp_dropin"; then
            echo "docker-proxy-off: could not remove $_yp_dropin" >&2
            return 1
        fi
        _yp_cache_restore
        if [ "$?" = 2 ]; then
            echo "docker-proxy-off: could not put back $_yp_json; docker left running as it is" >&2
            return 1
        fi
        sudo systemctl daemon-reload && sudo systemctl restart docker || return
        _yp_docker_on=0
        printf '\033[1;33m[yuppssh-proxy]\033[0m docker daemon proxy and cache removed\n'
    }
    # Undo what this shell did. A backup from another session is left alone:
    # that session may still be up; the next docker-proxy-on recovers it.
    trap '[ "$_yp_docker_on" = 1 ] && docker-proxy-off' EXIT
    if [ -n "$_yp_cache_port" ]; then
        _yp_docker="docker-proxy-on (proxy and Docker Hub cache via @ORIGIN@; restarts docker and its containers; undone on exit)"
    else
        _yp_docker="docker-proxy-on (restarts docker and its containers; undone on exit)"
    fi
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
        if [ -n "$_yp_cache_port" ]; then
            printf '  docker cache: Docker Hub via zot on @ORIGIN@ (127.0.0.1:%s)\n' "$_yp_cache_port"
        else
            printf '  docker cache: off (no zot on @ORIGIN@)\n'
        fi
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
