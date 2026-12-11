# Squid on Alpine with SSLBump ![Logo](squid_logo.png)[![CI](https://github.com/alatas/squid-alpine-ssl/actions/workflows/ci.yml/badge.svg)](https://github.com/alatas/squid-alpine-ssl/actions/workflows/ci.yml)

This is one of the side projects that I configure and publish to a Docker image. Fundamentally, I configure Squid on Alpine Linux and add SSLBump feature to Squid in this image.

The image is built on Alpine 3.25 with Squid 7.x and OpenSSL 3.5. The total size of this image is about 26 MB. It is published for `linux/amd64` and `linux/arm64` on Docker Hub (`alatas/squid-alpine-ssl`) and GitHub Container Registry (`ghcr.io/alatas/squid-alpine-ssl`). You can get up and running this full feature web proxy in a minute or so.

The SSLBump feature is an optional feature in this image, and use this feature [with caution](#legal-warning).

## Quick Start

1. Download the [latest release](https://github.com/alatas/squid-alpine-ssl/releases/latest) and unzip. You may use the command below or do it manually.

```shell
curl -s https://api.github.com/repos/alatas/squid-alpine-ssl/releases/latest | grep "browser_download_url.*docker.zip" | head -1 | cut -d : -f 2,3 | cut -d '"' -f 2 | xargs curl -L -o release.zip ; unzip release.zip ; rm release.zip
```

2. (Optional) Edit `docker-compose.yml`, `conf/squid.conf` and `conf/nobump.txt` files

3. Download and run the Docker container

```shell
docker compose up
```

4. Change your proxy configuration to http://localhost:3128/ (sslbump disabled) or http://localhost:4128/ (sslbump enabled)

Upgrading from r3? See [Upgrading from r3](#upgrading-from-r3).

## Versions and Tags

Releases follow [semantic versioning](https://semver.org/) from 4.0.0 on. Before that, releases were named r1 to r3, and 4.0.0 continues that count. Each release is published with these image tags:

| Tag | Moves with |
|---|---|
| `4.0.0` | never; this exact release |
| `4.0` | the newest 4.0.x patch release |
| `4` and `r4` | the newest 4.x release |
| `latest` | the newest release |

Pin `4` (or `r4`) to get fixes without breaking changes. A new major version (5.0.0) is used when an upgrade needs you to change your config or folders.

## What is Squid?

[Squid](https://www.squid-cache.org/) is a proxy for the Web supporting HTTP, HTTPS, FTP, and more. It reduces bandwidth and improves response times by caching and reusing frequently-requested web pages. Squid has extensive access controls and makes a great server accelerator. It runs on most available operating systems, including Windows and is licensed under the GNU GPL.

## What is Alpine Linux?

Alpine is a Linux distribution which is an independent, non-commercial, general purpose designed for power users who appreciate security, simplicity and resource efficiency. Alpine Linux is built around musl libc and busybox. This makes it smaller and more resource efficient than traditional GNU/Linux distributions. A container requires no more than 8 MB for a minimal installation. It's tiny and more than capable.

## What is SSLBump

Secure Sockets Layer (SSL) and its successor Transport Layer Security (TLS) have become essential components of the modern Internet. The confidentiality, integrity, and originality provided by these protocols are critical to allow for delicate communication to take place.

Threat actors have also recognized the benefits of transport security and are increasingly turning to SSL to hide their activities. Attackers, Botnets and even ad-hoc web attacks can use SSL encryption to avoid detection.

With the SSL Bump feature, the squid intercepts the encrypted SSL traffic and encrypts it again to the customer's direction. In other words, when a client browses a secure site, Squid takes the actual web server certificate and establishes an SSL connection to the web server. Then, It sends a new digital certificate to the client that looks like a web server's certificate to it and establishes a secure connection between the browser and the proxy.

The configuration of this image provides two different endpoints to the proxy. One of them is not sslbumped (3128), the other one is sslbump enabled (4128). It's not necessary to use sslbump feature to use squid as a regular web proxy.

## Legal Warning

SSLBump is an SSL/HTTPS interception. HTTPS interception has ethical and legal issues which you need to be aware of which are follows;

* Some countries do not limit what can be done within the home environment,
* Some countries permit employment or contract law to overrule privacy,
* Some countries require government registration for all decryption services,
* Some countries it is an outright capital offense with severe penalties
* DO SEEK legal advice before using SSLBump feature, even at home.

## Settings and Folders

There are a few settings in the `docker-compose.yml` file as follows:

* Ports: There are two TCP endpoint configurations. 3128 is the regular proxy port of squid and it is not sslbump feature enabled. 4128 is the sslbump enabled port. If you want to change local ports to connect, change the first part of the settings. (ex. "8080:3128")
* Environment values: Squid needs [a root certificate](#sslbump-root-certificate) for the sslbump feature. The following settings are used when the first time root certificate is created. If you need to recreate the root certificate, you need to delete all files in the `cert` folder.
  * `CN`: Common name of the certificate
  * `O` : Organization of the certificate owner
  * `OU`: Organization unit of the certificate owner
  * `C` : Two letter code of the country
* Folders: There are three different folders that the image is using. `log` folder is used for storing access logs. `cache` folder is used for storing proxy cache. `cert` folder is used to store the root certificate. The container fixes the ownership and permissions of the `cert` folder on every start, so this mount must be writable (don't mount it read-only).
* Config files: `conf/squid.conf` and `conf/nobump.txt` are mounted read-only into the container.

Squid configuration file is located in `conf/squid.conf`. You may refer [the official documentation](https://www.squid-cache.org/Doc/config/) of squid before change the file.

## SSLBump Root Certificate

If there isn't, a root certificate is created when the first time image is started. All the clients need to trust this certificate. Otherwise, Clients see an error text for all HTTPS sites. Your clients only need the `cert/CA.der` file (or `cert/CA.pem`, for clients that want the PEM format) for setup a trust. DON'T DISTRIBUTE the `cert/private.pem` file to the clients.

If you need to recreate the root certificate, you need to delete all files in the `cert` folder. Then, a new root certificate is created when the image is started.

## Bypassing interception (`nobump.txt`)

The sslbump port (4128) bumps every HTTPS site except the ones listed in `conf/nobump.txt`. Squid first peeks at the TLS handshake, splices (tunnels, without decrypting) the domains in that list, and bumps everything else. This is useful for sites that pin their certificates, such as banking sites or some apps, which break when intercepted.

* One domain per line.
* A leading dot also matches all subdomains (`.example.com` matches `example.com` and `www.example.com`).
* Lines starting with `#` are comments.

Squid reads this file at startup, so restart the container after editing it (`docker compose restart`).

## Upgrading from r3

* Your `cert/` folder is reused as-is. The existing root certificate keeps working, so your clients don't need to trust a new one. The folder must stay writable, because the container fixes its ownership on start.
* Replace your `conf/squid.conf` with the new one from the latest release, or port your changes by hand: `ssl_bump server-first` is replaced by `ssl_bump peek`, `splice` and `bump` rules. A `squid.conf` from r3 makes the container exit with code 78 and a message pointing to this section.
* `conf/nobump.txt` is new, and the new `docker-compose.yml` mounts it. Copy it from the release too.
* `log/` and `cache/` now map to the squid subfolders (`/var/log/squid` and `/var/cache/squid`). Take the volume lines from the new `docker-compose.yml`. The r3 data in `./cache/squid/` and `./log/squid/` is orphaned and can be deleted.

## Running the tests

`sh tests/smoke.sh` builds the image and runs the smoke tests. It needs Docker and an internet connection.

## License

The files in this repository are licensed under the [MIT License](LICENSE).

The Docker image also contains third-party software installed from Alpine Linux packages, each under its own license: Squid (GPL-2.0-or-later), BusyBox (GPL-2.0), OpenSSL (Apache-2.0), musl (MIT) and others. Their source code is available from the [Alpine Linux package repositories](https://pkgs.alpinelinux.org/). `conf/squid.conf` is based on Squid's sample configuration.
