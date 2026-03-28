#!/usr/bin/env bash

set -e

if [[ $EUID -ne 0 ]]; then
    echo "Root privileges required"
    exit 1
fi

echo "Installing nutcracker..."

install -m 0755 nutcracker.sh /usr/local/sbin/nutcracker

mkdir -p /etc/nut

touch /var/log/nutcracker.log
chmod 640 /var/log/nutcracker.log

if [[ ! -f /etc/nut/nutcracker.conf ]]; then
cat > /etc/nut/nutcracker.conf <<EOF
DEP_VMS=""
NON_DEP_VMS=""
EOF
fi

install -m 0644 systemd/nutcracker.service /etc/systemd/system/

systemctl daemon-reload

echo "Installation complete"
echo "Enable with:"
echo "systemctl enable nutcracker"
echo "systemctl start nutcracker"

