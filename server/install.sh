#!/bin/sh
# Install or update the run log receiver on a Debian/Ubuntu/Armbian box. Run as root from this folder:
#   scp -r server root@HOST:/tmp/dcruns-install && ssh root@HOST 'sh /tmp/dcruns-install/install.sh'
# Remove: systemctl disable --now dcruns; rm -r /opt/dcruns /etc/systemd/system/dcruns.service;
#         userdel dcruns   (logs stay in /var/lib/dcruns)
set -eu
here=$(dirname "$0")
id dcruns >/dev/null 2>&1 || useradd --system --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin dcruns
install -d -m 0755 /opt/dcruns
install -m 0644 "$here/receiver.py" /opt/dcruns/receiver.py
install -m 0644 "$here/dcruns.service" /etc/systemd/system/dcruns.service
systemctl daemon-reload
systemctl enable dcruns >/dev/null 2>&1
systemctl restart dcruns
sleep 1
systemctl is-active dcruns
