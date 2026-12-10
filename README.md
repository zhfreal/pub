# MyPublicAssets (`zhfreal/pub`)

Public GPG-signed APT repository and automated `.deb` build pipelines for:

1. **Xray-core (`xray`)** — Debian 12+ / Ubuntu 20.04+ (`amd64`, `arm64`, `i386`, `armhf`) from `zhfreal/Xray-core` (`stable` suite).
   - Binary & `*.dat` assets installed under `/usr/lib/Xray-core/` (`/usr/bin/xray` symlink), `/var/lib/xray/`, `/var/log/xray/`, `/etc/default/xray`, `/etc/logrotate.d/xray`, `/etc/xray/config.json` (VLESS-TCP-REALITY sample), dedicated `xray:xray` system user/group, file capabilities (`cap_net_bind_service,cap_net_admin,cap_net_raw=+ep`), and `xray.service` systemd unit.
2. **PolarDNS (`polardns`, `polardns-lean`, `polardns-test`, `polardns-lean-test`)** — Debian 12+ / Ubuntu 20.04+ (`amd64`, `arm64`, and `i386`/`armhf` from `1.24.0+`) from `zhfreal/polardns` (`stable` & `testing` suites).
3. **OpenSSH (`openssh-server`, `openssh-client`, etc.)** — Ubuntu 24.04 (`noble`) & 26.04 (`resolute`) backports (`amd64`, `arm64`) from [Ubuntu Launchpad `openssh`](https://launchpad.net/ubuntu/+source/openssh/).

## Quick APT Setup

```bash
curl -fsSL https://zhfreal.github.io/pub/gpg.key | sudo gpg --dearmor -o /usr/share/keyrings/zhfreal-pub-archive-keyring.gpg

# Universal Debian 12+ / Ubuntu 20.04+ packages (Xray-core & PolarDNS stable)
echo "deb [signed-by=/usr/share/keyrings/zhfreal-pub-archive-keyring.gpg] https://zhfreal.github.io/pub/apt stable main" | sudo tee /etc/apt/sources.list.d/zhfreal-pub-stable.list
sudo apt-get update
sudo apt-get install -y xray polardns

# PolarDNS testing prereleases
echo "deb [signed-by=/usr/share/keyrings/zhfreal-pub-archive-keyring.gpg] https://zhfreal.github.io/pub/apt testing main" | sudo tee /etc/apt/sources.list.d/zhfreal-pub-testing.list
sudo apt-get update
sudo apt-get install -y polardns-test

# OpenSSH backports on Ubuntu 24.04 (noble) or 26.04 (resolute)
echo "deb [signed-by=/usr/share/keyrings/zhfreal-pub-archive-keyring.gpg] https://zhfreal.github.io/pub/apt $(. /etc/os-release && echo "$VERSION_CODENAME") main" | sudo tee /etc/apt/sources.list.d/zhfreal-pub-openssh.list
sudo apt-get update
sudo apt-get install -y openssh-server openssh-client
```

- **GPG Key Fingerprint**: `7413D5883D9779FA632476534F684EF7510D1CC5` (shared with `zhfreal/polardns`)
- **GitHub Releases**: https://github.com/zhfreal/pub/releases
- **Repository Index**: https://zhfreal.github.io/pub/

## Automated Upstream Release Tracking

Daily GitHub Actions schedules automatically detect new upstream releases, skip rebuilds when already published, and build, verify, sign, and publish updates:
- `.github/workflows/build-openssh.yml` (`03:00 UTC` daily via `scripts/detect-latest-openssh.sh`)
- `.github/workflows/build-polardns.yml` (`03:15 UTC` daily via `scripts/detect-latest-polardns.sh`)
- `.github/workflows/build-xray.yml` (`03:30 UTC` daily via `scripts/detect-latest-xray.sh`)
