# certbot-in-docker

+ ## [What’s Certbot?](https://certbot.eff.org/about)

+ ## What does this YML do?
  Almost nothing: it pins the image and mounts the Cloudflare credentials next to Let's Encrypt's
    own state. There is deliberately no `container_name`, no `entrypoint` override, no `restart`
    policy and no `tty`, because nothing here is meant to stay running — every certbot invocation
    starts a throw-away container and drops it again. This project therefore has no `up -d` step.

+ ## How to use?
  Run certbot from the host, in the directory holding [docker-compose.yml](docker-compose.yml):
  ```shell
  sudo docker compose run --rm certbot certificates
  ```
  Whatever follows the service name is passed to `certbot`, since that is the image's own
    entrypoint. If you would rather look around inside the container, override it:
  ```shell
  sudo docker compose run --rm --entrypoint sh certbot
  ```
  Renewal is automated separately — see [Automatic renewal](#automatic-renewal) below.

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
      sudo docker compose run --rm certbot renew --dry-run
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
  `certbot renew` is a no-op until the certificate is close to expiry, so running it on a
    schedule costs nothing when there is nothing to do. What this repo adds is the thing that actually runs it, plus two details that
    are easy to get wrong in a container setup.

  ### Install
  On each host, with the repo checked out at `~/Docker/certbot-in-docker`:
  ```shell
  sudo ./install.sh
  ```
  That puts `renew-cert.sh` in `/usr/local/bin`, the unit and timer in `/etc/systemd/system`,
    the settings in `/etc/default/renew-cert`, and enables a weekly timer (randomised by up to
    4 hours so several hosts do not hit Let's Encrypt at once, and `Persistent=true` so a
    missed run is caught up after a reboot).

  The interval is weekly, which certbot's own docs allow ("the command can run on a regular
    basis, like every week or every day"). Two trade-offs come with it. The reload retry
    described below only happens on the next run, so a failed reload can leave nginx serving the
    previous certificate for up to a week. And [Let's Encrypt](https://letsencrypt.org/docs/integration-guide/)
    asks clients to check ACME Renewal Information "at least twice a day" — ARI also announces
    early renewals, e.g. when the CA has to replace certificates — so that signal arrives up to a
    week late here. Their backstop rule (renew with a third of the lifetime left, i.e. 30 days of
    90) still holds with a weekly check: you act at most 7 days late, with ~23 days to spare.
    For the recommended cadence, set `OnCalendar=*-*-* 00,12:00:00` in the timer.

  Coming from the older layout, `install.sh` also runs `docker compose down` to retire the
    long-running `certbot` container that used to sit idle on the host. Nothing needs it any
    more, and left alone it would keep running on whatever image it was created with.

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

  ### Why the container is thrown away
  Each run starts a container with `docker compose run --rm` instead of `docker exec`-ing into a
    long-running one. An automation that depends on a container still being up fails silently the
    day someone stops it, and here that silence lasts until the certificate expires. A throw-away
    container has nothing to keep alive.

  ### Settings
  `install.sh` puts four settings in `/etc/default/renew-cert`: `REPO` (where this repo is
    checked out), `CERT_NAME`, `NGINX` (the container to reload) and `STATUS_FILE` (empty
    disables the status line). The script reads that file itself rather than relying on the
    unit's `EnvironmentFile`, so running `renew-cert.sh` by hand behaves exactly like the timer.

  ### Why there is a status line
  Every run writes one line of JSON to a file under nginx's static root, whatever the outcome:
  ```json
  {"v":1,"ts":"2026-12-11T02:37:21Z","state":"skipped","rc":0,"reload":"na","notafter":"2027-03-10T10:44:08Z"}
  ```
  `state` is `renewed`, `skipped` (not due yet) or `failed`; `reload` is `ok`, `failed` or `na`;
    `notafter` is `null` when the certificate could not be read. `v` is the format version, so a
    reader can reject a shape it does not know. A TLS handshake from outside shows
    the certificate being served, but it cannot show whether this script is running at all — a
    disabled timer, a missing credentials file or a script that crashes on every run only becomes
    visible in the certificate two months later. The timestamp in this line shows it the same day.

  The file is publicly readable, so it carries nothing but those fields. certbot's log is never
    written to it: that log contains the ACME account id, local paths and the full domain list.
    It is written to a temporary name and renamed, so a reader never catches half a line.

  The script deliberately does not use `set -e`: a failure must still leave that line behind,
    otherwise "it failed" and "it never ran" look identical from outside.

  ### Pinned image
  The image tag is pinned on purpose. With `:latest` the renewal tool can change overnight,
    and since it is only exercised every two months, a breakage caused by that change is nearly
    impossible to attribute. Updating it should be a deliberate step: bump the tag, then run the
    verification above.
