#!/bin/sh
# 把续期脚本和 systemd 单元装到系统位置。在仓库目录里用 root 跑：
#   sudo ./install.sh
set -eu
cd "$(dirname "$0")"

[ "$(id -u)" -eq 0 ] || { echo "要用 root 跑：sudo ./install.sh" >&2; exit 1; }

# 收掉那个常驻容器。以前这个项目养着一个一直停在那儿的 certbot 容器给人手工 exec 用，
# 现在续期走 run --rm，不需要它了。compose 文件里已经没有它，但机器上那个还在跑——
# 不收掉的话它会一直留着、钉在当时那个镜像上，以后谁看见都会困惑。
docker compose down --remove-orphans 2>/dev/null || true

install -m 755 bin/renew-cert.sh      /usr/local/bin/renew-cert.sh
install -m 644 systemd/renew-cert.service /etc/systemd/system/renew-cert.service
install -m 644 systemd/renew-cert.timer   /etc/systemd/system/renew-cert.timer
install -m 644 renew-cert.env         /etc/default/renew-cert

# 凭据里是 Cloudflare 的 API token，certbot 嫌权限太松会警告，顺手收紧
if [ -f plugin/cloudflare.ini ]; then
    chmod 600 plugin/cloudflare.ini
else
    echo "警告：plugin/cloudflare.ini 不在，照 plugin/cloudflare.ini.example 建一份" >&2
fi

systemctl daemon-reload
systemctl enable --now renew-cert.timer

echo
echo "装好了。下一次："
systemctl list-timers renew-cert.timer --no-pager
echo
echo "验一遍（走的是 timer 实际会走的那条路）："
echo "  sudo systemctl start renew-cert.service && journalctl -u renew-cert.service -n 20"
