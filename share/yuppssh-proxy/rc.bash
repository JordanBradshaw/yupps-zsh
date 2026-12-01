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
alias sudo='sudo '
_yp_tools=
for _yp_f in "$_yp_dir"/bin/*; do
    [ -e "$_yp_f" ] || continue
    alias "${_yp_f##*/}=$_yp_f"
    _yp_tools="$_yp_tools ${_yp_f##*/}"
done

_yp_dropin=/etc/systemd/system/docker.service.d/yuppssh-proxy.conf
_yp_docker_on=0
if command -v docker >/dev/null 2>&1; then
    docker-proxy-on() {
        sudo mkdir -p "${_yp_dropin%/*}" &&
            printf '[Service]\nEnvironment="HTTP_PROXY=%s" "HTTPS_PROXY=%s" "NO_PROXY=localhost,127.0.0.1"\n' \
                "$_yp_url" "$_yp_url" | sudo tee "$_yp_dropin" >/dev/null &&
            sudo systemctl daemon-reload && sudo systemctl restart docker || return
        _yp_docker_on=1
        printf '\033[1;33m[yuppssh-proxy]\033[0m docker pulls now use the proxy; docker-proxy-off (or exit) undoes it\n'
    }
    docker-proxy-off() {
        if [ ! -e "$_yp_dropin" ]; then
            echo "docker-proxy-off: the docker daemon has no yuppssh proxy" >&2
            return 1
        fi
        sudo rm -f "$_yp_dropin" && sudo systemctl daemon-reload && sudo systemctl restart docker || return
        _yp_docker_on=0
        printf '\033[1;33m[yuppssh-proxy]\033[0m docker daemon proxy removed\n'
    }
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
    if [ -n "$_yp_has_docker" ]; then
        if [ -n "$_yp_cache_port" ]; then
            printf '  docker cache: Docker Hub via zot on @ORIGIN@ (127.0.0.1:%s)\n' "$_yp_cache_port"
        else
            printf '  docker cache: off (no zot on @ORIGIN@)\n'
        fi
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
