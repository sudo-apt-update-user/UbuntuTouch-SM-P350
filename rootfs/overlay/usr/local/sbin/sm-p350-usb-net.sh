#!/bin/sh
# Configure USB RNDIS networking (172.16.42.1/24) via ConfigFS for SSH access
set -eu

G=/sys/kernel/config/usb_gadget/g1
mountpoint -q /sys/kernel/config 2>/dev/null || mount -t configfs none /sys/kernel/config 2>/dev/null || true

if [ ! -d "$G" ]; then
    UDC=$(ls /sys/class/udc 2>/dev/null | head -n 1 || true)
    [ -z "$UDC" ] && exit 0
    mkdir -p "$G"
    echo 0x18d1 > "$G/idVendor"
    echo 0xd001 > "$G/idProduct"
    echo 0x0100 > "$G/bcdDevice"
    echo 0x0200 > "$G/bcdUSB"
    mkdir -p "$G/strings/0x409"
    echo "SM-P350-UT2404" > "$G/strings/0x409/serialnumber"
    echo "Samsung-Mainline" > "$G/strings/0x409/manufacturer"
    echo "Galaxy Tab A 8.0 Ubuntu Touch" > "$G/strings/0x409/product"
    mkdir -p "$G/configs/c.1/strings/0x409"
    echo "RNDIS" > "$G/configs/c.1/strings/0x409/configuration"
    echo 500 > "$G/configs/c.1/MaxPower"
    mkdir -p "$G/functions/rndis.usb0"
    echo "02:50:35:00:00:01" > "$G/functions/rndis.usb0/dev_addr"
    echo "02:50:35:00:00:02" > "$G/functions/rndis.usb0/host_addr"
    ln -s "$G/functions/rndis.usb0" "$G/configs/c.1/"
    echo "$UDC" > "$G/UDC"
fi

for _ in 1 2 3 4 5 6 7 8 9 10; do
    [ -d /sys/class/net/usb0 ] && break
    sleep 0.2
done

if [ -d /sys/class/net/usb0 ]; then
    ip link set usb0 up || true
    ip addr replace 172.16.42.1/24 dev usb0 || true
    if command -v dnsmasq >/dev/null 2>&1; then
        pkill -f "dnsmasq.*sm-p350-usb0" 2>/dev/null || true
        dnsmasq --conf-file=/dev/null --pid-file=/run/sm-p350-usb0-dnsmasq.pid \
            --interface=usb0 --bind-interfaces --port=0 \
            --dhcp-range=172.16.42.2,172.16.42.10,255.255.255.0,12h \
            --dhcp-option=3 --dhcp-option=6 --dhcp-leasefile=/run/sm-p350-usb0.leases 2>/dev/null || true
    fi
fi
exit 0
