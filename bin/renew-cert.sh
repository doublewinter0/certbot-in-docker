#!/bin/sh
# 续期 Let's Encrypt 证书，由 renew-cert.timer 每天调一次。
#
# certbot 自己判断该不该动手——剩不到三十来天才真去续，所以天天跑是无害的。
#
# 三个不显然的地方：
#
# 1. 续完要重载 nginx，但 certbot 的 --deploy-hook 是在 certbot 自己的容器里跑的，
#    碰不到宿主上的 nginx 容器。所以钩子只在共享的 /etc/letsencrypt 里留一个标记，
#    由这个脚本在容器外面重载。标记只在重载成功之后才清——重载失败就留着，明天再试。
#    不这样会出现「证书是新的、nginx 一直发旧的」，那比没续更难发现。
#
# 2. 不用 docker exec。那个一直停着的 certbot 容器是给人手工 exec 用的，
#    自动续期不该指望它活着（被 down 掉就静默失效了）。这里每次起一个用完就扔的。
#
# 3. 跑完不管成败都写一行状态到 nginx 的静态目录。从外面握手只能看到结果（证书到期日），
#    看不出这个脚本有没有在跑——timer 被关掉、容器被 down、脚本一跑就崩，这些在证书上
#    要两个月后才显形，而那一行的时间戳当天就看得出来。所以它只放无害信息：
#    时间、状态、退出码、到期日。certbot 的日志不往里倒，那里面有账号 id 和域名清单。
#
# 故意不用 set -e：失败也必须留下那一行，否则「失败」和「根本没跑」在外面看起来一样。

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

# 证书到期日，统一成 UTC 的 ISO 格式；读不到就写 unknown
not_after() {
    raw=$(openssl x509 -in "$LIVE" -noout -enddate 2>/dev/null) || return 1
    date -u -d "${raw#notAfter=}" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null
}

# 先写临时文件再改名，这样外面读到的永远是完整的一行
write_status() {
    [ -n "$STATUS_FILE" ] || return 0
    [ -d "$(dirname "$STATUS_FILE")" ] || return 0
    printf 'ts=%s state=%s rc=%s reload=%s notafter=%s\n' \
        "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$state" "$rc" "$reload" "$(not_after || echo unknown)" \
        > "$STATUS_FILE.tmp" || return 0
    chmod 644 "$STATUS_FILE.tmp"
    mv "$STATUS_FILE.tmp" "$STATUS_FILE"
}
trap write_status EXIT

# compose 里把 entrypoint 覆盖成了 /bin/sh，所以必须显式指回 certbot，
# 不然 renew 会被当成一个 shell 脚本的文件名
docker compose --project-directory "$REPO" run --rm --entrypoint certbot certbot \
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

# 标记在：要么刚续成，要么上一次续成了但重载没成——两种都该重载
state=renewed
if docker exec "$NGINX" nginx -s reload; then
    reload=ok
    rm -f "$FLAG"
    echo "证书已续期，nginx 已重载"
    exit 0
fi

reload=failed
rc=1
echo "证书续了，但 nginx 重载失败——标记留着，明天再试" >&2
exit 1
