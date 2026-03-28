#!/usr/bin/env bash

set -e

if [[ $EUID -ne 0 ]]; then
    echo "Root privileges required"
    exit 1
fi

echo "Stopping nutcracker service..."

systemctl stop nutcracker 2>/dev/null || true

echo "Disabling nutcracker service..."

systemctl disable nutcracker 2>/dev/null || true

echo "Removing service file..."

rm -f /etc/systemd/system/nutcracker.service

echo "Removing binary..."

rm -f /usr/local/sbin/nutcracker

systemctl daemon-reload

echo "Nutcracker removed."

if [[ "$1" == "--purge" ]]; then

    echo "Removing configuration and logs..."

    rm -f /etc/nut/nutcracker.conf
    rm -f /var/log/nutcracker.log
    rm -f /run/nut/nutcracker.state

    echo "Full removal completed"

    exit 0

fi

echo ""
echo "Note:"
echo "Configuration files were NOT removed:"
echo "/etc/nut/nutcracker.conf"
echo ""
echo "Remove manually if desired."
