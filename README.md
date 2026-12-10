# certbot-in-docker

+ ## [What’s Certbot?](https://certbot.eff.org/about)

+ ## What does this YML do?
  If you have browsed the [docker-compose.yml](docker-compose.yml), you would find it just modified the entrypoint directive!
  I doubt the official entrypoint directive runs certbot command directly, sometimes not a good idea, so I changed it.

+ ## How to use?
  Run in terminal:
  ```shell
  sudo docker exec -it certbot sh
  ```
  now you are in the docker container, feel free to use certbot!

+ ## Example
  ### Assume that your HTTP website is running Nginx on Debian(buster), and you want a wildcard certificate.
  
  ***There are generally two ways to generate a certificate, one which we recommend is using the DNS plugin,
    and the other one is using the manual plugin, which we don't recommend,
    because you need to manually renew the certificate, which will be a troublesome thing!***

    + ### DNS plugin(recommend)
      If your DNS provider is Cloudflare, you'd run the following command:
      ```shell
      certbot certonly \
        --server https://acme-v02.api.letsencrypt.org/directory \
        --email youremail \
        --dns-cloudflare \
        --dns-cloudflare-credentials ~/.secrets/certbot/cloudflare.ini \
        --dns-cloudflare-propagation-seconds 60 \
        -d 'domain.com, *.domain.com'
      ```
      For more details or comprehensive usage, you should refer to the
        [official](https://certbot.eff.org/lets-encrypt/debianbuster-nginx).

    + ### manual plugin(not recommend)
      If you decide to use the manual mode, it's presumably better to use the docker
        [image](https://hub.docker.com/r/certbot/certbot) without any plugins. Run the following command:
      ```shell
      certbot certonly \
        --server https://acme-v02.api.letsencrypt.org/directory \
        --email youremail \
        --manual \
        --preferred-challenges dns \
        -d 'domain.com, *.domain.com'
      ```
      Some interactive content would appear on terminal,
        you need to go to your DNS provider to add certain type of records manually for your domain name.  
      For more details or comprehensive usage, you should refer to the
        [official](https://certbot.eff.org/docs/using.html#manual).

+ ## Renew
    + ### DNS plugin
      In this mode, you will not need to run Certbot again, unless you change your configuration.
      You can test automatic renewal for your certificates by running this command:
      ```shell
      certbot renew --dry-run
      ```
      **Beware:** the official docs say the renewal command is installed under `/etc/crontab/`,
        `/etc/cron.*/*` or as a systemd timer. That is true for the apt/snap packages only.
        **This image ships no scheduler**, so nothing ever calls `certbot renew` unless you
        set that up yourself. See [Automatic renewal](#automatic-renewal) below.

    + ### manual plugin
      In this mode, you need to run the corresponding command again!
      You need to add some records manually, which can be very cumbersome!

+ ## Confirm that Certbot worked
  To confirm that your site is set up properly,
    visit `https://yourwebsite.com` in your browser and look for the lock icon in the URL bar.

+ ## Automatic renewal
  `certbot renew` is a no-op until the certificate is close to expiry, so it is safe to run
    every day. What this repo adds is the thing that actually runs it, plus two details that
    are easy to get wrong in a container setup.

  ### Install
  On each host, with the repo checked out at `~/Docker/certbot-in-docker`:
  ```shell
  sudo ./install.sh
  ```
  That puts `renew-cert.sh` in `/usr/local/bin`, the unit and timer in `/etc/systemd/system`,
    the settings in `/etc/default/renew-cert`, and enables a daily timer (randomised by up to
    4 hours so several hosts do not hit Let's Encrypt at once, and `Persistent=true` so a
    missed run is caught up after a reboot).

  Verify through the path the timer actually takes — not by hand-typing an equivalent command:
  ```shell
  sudo systemctl start renew-cert.service && journalctl -u renew-cert.service -n 20
  ```

  ### Why the reload is done outside the container
  certbot's `--deploy-hook` runs **inside the certbot container**, so it cannot reload the
    nginx container on the host. The hook therefore only touches a flag file in the shared
    `/etc/letsencrypt`, and the host script reloads nginx when it sees that flag. The flag is
    cleared **only after a successful reload**: if the reload fails the flag stays and the next
    run retries. Otherwise you get a renewed certificate that nginx never picks up — which is
    harder to notice than no renewal at all, because the file on disk looks fine.

  ### Why there is a status line
  Every run writes one line to a file under nginx's static root, whatever the outcome:
  ```text
  ts=2026-12-11T00:40:55Z state=skipped rc=0 reload=na notafter=2027-03-10T10:44:08Z
  ```
  `state` is `renewed`, `skipped` (not due yet) or `failed`. A TLS handshake from outside shows
    the certificate being served, but it cannot show whether this script is running at all — a
    disabled timer, a stopped container or a script that crashes on every run only becomes
    visible in the certificate two months later. The timestamp in this line shows it the same day.

  The file is publicly readable, so it carries nothing but those fields. certbot's log is never
    written to it: that log contains the ACME account id, local paths and the full domain list.

  ### Pinned image
  The image tag is pinned on purpose. With `:latest` the renewal tool can change overnight,
    and since it is only exercised every two months, a breakage caused by that change is nearly
    impossible to attribute. Updating it should be a deliberate step: bump the tag, then run the
    verification above.
