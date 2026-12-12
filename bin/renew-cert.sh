#!/bin/sh
# 续期 Let's Encrypt 证书，由 renew-cert.timer 调用。
# 为什么这么写（重载为什么在容器外、标记为什么那样清、那行状态干什么用的），
# 见 README 的 Automatic renewal 一节。

# 不用 set -e：失败也必须留下那行状态
set -u

[ -r /etc/default/renew-cert ] && . /etc/default/renew-cert

REPO=${REPO:-/home/erdong/Docker/certbot-in-docker}
CERT_NAME=${CERT_NAME:-erdong.me}
NGINX=${NGINX:-nginx}
STATUS_FILE=${STATUS_FILE:-}

FLAG=/etc/letsencrypt/.needs-reload
LIVE=/etc/letsencrypt/live/$CERT_NAME/cert.pem

state=failed   # 没跑到后面就是这个
rc=1
reload=na

not_after() {
    raw=$(openssl x509 -in "$LIVE" -noout -enddate 2>/dev/null) || return 1
    date -u -d "${raw#notAfter=}" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null
}

write_status() {
    [ -n "$STATUS_FILE" ] || return 0
    [ -d "$(dirname "$STATUS_FILE")" ] || return 0
    na=$(not_after) || na=
    if [ -n "$na" ]; then na="\"$na\""; else na=null; fi
    printf '{"v":1,"ts":"%s","state":"%s","rc":%s,"reload":"%s","notafter":%s}\n' \
        "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$state" "$rc" "$reload" "$na" \
        > "$STATUS_FILE.tmp" || return 0
    chmod 644 "$STATUS_FILE.tmp"
    mv "$STATUS_FILE.tmp" "$STATUS_FILE"
}
trap write_status EXIT

docker compose --project-directory "$REPO" run --rm certbot \
    renew --quiet --deploy-hook "touch $FLAG"
rc=$?

if [ "$rc" -ne 0 ]; then
    echo "certbot 续期失败，退出码 $rc" >&2
    exit "$rc"
fi

if [ ! -f "$FLAG" ]; then
    state=skipped          # 还没到该续的时候，正常
    exit 0
fi

state=renewed
if docker exec "$NGINX" nginx -s reload; then
    reload=ok
    rm -f "$FLAG"   # 只在这里清，别挪到前面去
    echo "证书已续期，nginx 已重载"
    exit 0
fi

reload=failed
rc=1
echo "证书续了，但 nginx 重载失败——标记留着，下次再试（最长一周）" >&2
exit 1
