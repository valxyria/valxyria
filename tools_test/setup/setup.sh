#!/usr/bin/env bash
#
# File:        setup.sh
# Author:      Valxyria
# Description: Sets up a Debian computer after it is installed.

# =================================================================================================

# -e: stop the script when a command fails (unless it is in an if, a || or a &&).
# -u: stop the script when it uses a variable that was never given a value.
# -o pipefail: a pipe (a | b) fails if any of its commands fails, not only the last one.
set -euo pipefail
# Packages never ask questions while they install: they take the default answer.
export DEBIAN_FRONTEND=noninteractive
# APT: apt-get without questions. -y: answer "yes" to "Do you want to continue?".
# --force-confdef/--force-confold: on a new config file, do the default, or else keep the old one.
APT=(apt-get -y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)

# =================================================================================================
#  Configuration
# =================================================================================================

# USER_NAME: the user that will get sudo (step 0 checks it exists, step 4 gives it sudo). It is
# changed here, in the script: it is not given when the script is run.
USER_NAME="reyantonalvaro"

# PACKAGES: the programs that step 2 installs.
#   sudo           run commands as root with your own password.
#   curl           download things from the Internet.
#   wpasupplicant  connect to wifi networks with a password.
PACKAGES=(sudo curl wpasupplicant)

# IFACES: the file where the Debian installer sets up the cable port (step 1 reads it to find
# that port).
IFACES="/etc/network/interfaces"

# IFACES_DIR: the folder of extra files that $IFACES reads ("source" line). Step 1 also looks for
# the cable port there, and step 3 saves the wifi network there.
IFACES_DIR="/etc/network/interfaces.d"

# WIFI_CONF: the file where the script saves the wifi network (step 3 writes it).
WIFI_CONF="$IFACES_DIR/wifi"

# NET_TEST_HOST: the server used to check that there is Internet (step 1): the one for the Debian
# packages.
NET_TEST_HOST="deb.debian.org"

# =================================================================================================
#  Format
# =================================================================================================

# Goal: make every line fit on the screen, at most 100 characters wide.
WIDTH=100
COL_TEXT=$(( WIDTH - 7 ))

# Goal: show colors in a terminal, and keep a file clean of strange codes.
if [[ -t 1 && -t 2 ]]; then
    RED=$'\e[1;31m' GREEN=$'\e[1;32m' RESET=$'\e[0m' TTY=1
else
    RED="" GREEN="" RESET="" TTY=""
fi

# Goal: draw the lines that frame everything and separate the steps from the ERROR or DONE.
rule() { printf '%*s\n' "$WIDTH" '' | tr ' ' '='; }

# Goal: show each step as one line that says how it went, without the noise of the commands, and
# never stop waiting for a key nobody will press.
check() {
    local text="$1"
    shift
    if (( ${#text} > COL_TEXT )); then text="${text:0:COL_TEXT-3}..."; fi
    if [[ -n "$TTY" ]]; then printf '[ .. ] %s\r' "$text"; fi
    if "$@" </dev/null >/dev/null 2>&1; then
        printf '%s[ OK ]%s %s\n' "$GREEN" "$RESET" "$text"
    else
        printf '%s[FAIL]%s %s\n' "$RED" "$RESET" "$text"
        return 1
    fi
}

# Goal: give the message at the end, ERROR or DONE, always the same look.
report() {
    local label="$1" color="$2" line
    rule
    printf '%s%s:%s %s\n' "$color" "$label" "$RESET" "$3"
    shift 3
    for line in "$@"; do
        if [[ -n "$line" ]]; then printf '  %s\n' "$line"; else echo; fi
    done
}

# Goal: when something goes wrong, stop at once and say what was found and how to fix it.
die() { report "ERROR" "$RED" "$@" >&2; exit 1; }

# Goal: frame everything the script shows between two lines of "=", the top one now and the bottom
# one at the end.
rule
trap 'rule' EXIT

# =================================================================================================
#  0. Preliminary checks
# =================================================================================================

# The root check: $EUID (the ID of the user running the script) is 0 for root. Debian is installed
# with the root password left empty: the installer then locks root, installs sudo and gives it to
# the first user. So the only way to become root is "sudo".

# Goal: make sure the script is allowed to change the computer. Only root (the administrator) can
# install programs and change system settings. If it is not root, the script stops here.
check "Checking that the script runs as root (it installs packages and changes system files)" \
    test "$EUID" -eq 0 ||
    die "the script is not running as root. Run it again with sudo."

# Goal: make sure the user that will get sudo is really on this computer. If that user is not
# found, the script stops here.
check "Checking that user '$USER_NAME' exists (it is the one that will get sudo)" \
    id "$USER_NAME" ||
    die "there is no user '$USER_NAME' on this computer." "" \
        "USER_NAME must be an existing user."

# =================================================================================================
#  1. Internet through a network cable
# =================================================================================================

# is_wired "card": answers yes if the card is a port for a network cable. In /sys/class/net/ every
# real card has a "device" link (virtual ones do not), and wifi cards have a "wireless" folder.
is_wired() { [[ -e "/sys/class/net/$1/device" && ! -d "/sys/class/net/$1/wireless" ]]; }

# is_up "port": answers yes if the port is on. Its "flags" file holds a number whose last bit (& 1)
# is 1 when the port is on.
is_up() { local flags; flags="$(cat "/sys/class/net/$1/flags")" && (( flags & 1 )); }

# has_cable "port": answers yes if the cable is connected. Its "carrier" file says 1 when the
# cable is connected to something that is on (the router).
has_cable() { [[ "$(cat "/sys/class/net/$1/carrier")" == 1 ]]; }

# online: answers yes if there is Internet. It tries to open a connection with $NET_TEST_HOST
# (port 80, the one for web pages) and gives up after 5 seconds. It needs no extra program: bash
# does it alone, with /dev/tcp. It writes nothing on the screen (2>/dev/null throws away the error
# messages).
online() { timeout 5 bash -c "</dev/tcp/$NET_TEST_HOST/80" 2>/dev/null; }

# wait_online: waits until there is Internet. It tries 30 times, with a pause of 2 seconds between
# tries (about 1 minute in all). If a try finds Internet, it ends well (return 0); if the tries run
# out, it ends with a failure (return 1).
wait_online() {
    local i
    for i in $(seq 1 30); do
        online && return 0
        sleep 2
    done
    return 1
}

# CONF_IFS: the cable ports that Debian set up. The installer writes the port that had the cable
# into $IFACES ("iface <port> inet dhcp"), and Debian turns it on at every boot. The script only
# uses that port: it does not look at the others, nor turn them on.
CONF_IFS=()
for file in "$IFACES" "$IFACES_DIR"/*; do
    [[ -f "$file" ]] || continue
    while read -r word dev _; do
        if [[ "$word" == iface ]] && is_wired "$dev" && [[ " ${CONF_IFS[*]} " != *" $dev "* ]]; then
            CONF_IFS+=("$dev")
        fi
    done < "$file"
done

# CABLE_IF: the port the script uses. The installer sets up only one; if there are several, the
# first one is used. FOUND: what the line shows (the ports found, and which one is used).
CABLE_IF="${CONF_IFS[0]:-}"
FOUND="${CONF_IFS[*]:-none}"
if (( ${#CONF_IFS[@]} > 1 )); then FOUND="$FOUND; using $CABLE_IF"; fi

# Goal: make sure Debian knows which port the network cable goes in. When Debian is installed with
# the cable connected, it remembers that port and gets Internet through it every time the computer
# starts. If it does not know any, Debian was installed without the cable: it must be installed
# again, with the cable connected.
check "Checking that Debian set up a cable port (found: $FOUND)" \
    test -n "$CABLE_IF" ||
    die "Debian did not set up any port for the network cable." "" \
        "It was installed without the cable connected." \
        "Install it again with the cable connected."

# Goal: make sure that port is switched on. Debian switches it on by itself every time the computer
# starts, so if it is off, something went wrong when Debian was installed.
check "Checking that port $CABLE_IF is on (Debian turns it on at boot)" \
    is_up "$CABLE_IF" ||
    die "port $CABLE_IF is off." "" \
        "Debian turns it on at boot, so it was not installed well." \
        "Install it again with the cable connected."

# Goal: make sure the network cable is plugged in at both ends: into that port, and into a router
# that is switched on. If it is not, the script stops and says where to plug it in.
check "Checking that the network cable is connected to $CABLE_IF" \
    has_cable "$CABLE_IF" ||
    die "there is no network cable connected to $CABLE_IF." "" \
        "Connect a cable from the router to $CABLE_IF (the port Debian set up)." \
        "Then run the script again."

# Goal: make sure the Internet really works through the cable. Everything the script installs is
# downloaded from the Internet, so without it nothing else can be done. It keeps trying for up to
# 1 minute, because the connection can take a few seconds to start.
check "Checking that there is Internet through $CABLE_IF (waiting up to 1 minute)" \
    wait_online ||
    die "the cable is connected to $CABLE_IF, but there is no Internet." "" \
        "Check that the other end of the cable is in the router and the router has Internet." \
        "Then run the script again."

# =================================================================================================
#  2. Update the system and install the packages
# =================================================================================================

# Goal: make sure the Debian servers work. The installer left a list of servers to download
# packages from, and this downloads from them the list of available packages. If any of them does
# not answer, the script stops here, before installing anything.
check "Checking that the Debian servers answer: downloading the list of available packages" \
    "${APT[@]}" update --error-on=any ||
    die "the Debian servers did not send the list of packages." "" \
        "There is Internet, so the problem is with the Debian servers." \
        "Wait a while and run the script again."

# Goal: bring everything that Debian installed up to date, so it has the latest fixes.
check "Installing all the updates, the new Linux kernel too (it can take several minutes)" \
    "${APT[@]}" full-upgrade ||
    die "apt-get could not install the updates."

# Goal: install the programs that the computer needs and the installer does not bring.
check "Installing the basic packages: ${PACKAGES[*]}" \
    "${APT[@]}" install --no-install-recommends "${PACKAGES[@]}" ||
    die "apt-get could not install the basic packages."

# Goal: free disk space. After the updates, some packages are no longer used by anything.
check "Removing the packages that are no longer needed" \
    "${APT[@]}" autoremove --purge ||
    die "apt-get could not remove the packages that are no longer needed."

# =================================================================================================
#  3. Wifi
# =================================================================================================

# WIFI_IF: the wifi card. Linux shows every network card (cable, wifi...) as a folder in
# /sys/class/net/, and wifi cards have a "wireless" folder inside. WIFI_IF gets the name of the
# first wifi card (for example "wlp2s0").
for dev in /sys/class/net/*; do
    if [[ -d "$dev/wireless" ]]; then WIFI_IF="$(basename "$dev")"; break; fi
done

# write_wifi: writes the wifi network in $WIFI_CONF, its own file, so the cable port stays as the
# installer left it in $IFACES. If the file was already there (an earlier run), it is overwritten.
write_wifi() {
    ( umask 077 && cat > "$WIFI_CONF" ) <<EOF
# Written by setup.sh. See interfaces(5).
allow-hotplug $WIFI_IF
iface $WIFI_IF inet dhcp
    wpa-ssid $WIFI_SSID
    wpa-psk $PSK
EOF
}

# has_ip "card": answers yes if the card has an IP (a normal one, IPv4). ip -4 -o addr writes one
# line for each IP of the card, and nothing if it has none.
has_ip() { [[ -n "$(ip -4 -o addr show dev "$1")" ]]; }

# connect_wifi: connects now, without rebooting. ifdown brings the card down (in case it was half
# up; if it was not up, it fails, and that does not matter: || true). ifup brings it up with the
# new network and waits up to 1 minute for the router to give it an IP: it only gets one if the
# network name and the password are right. has_ip then makes sure it has it.
connect_wifi() {
    ifdown "$WIFI_IF" || true
    ifup "$WIFI_IF" && has_ip "$WIFI_IF"
}

# reads_dir: answers yes if $IFACES reads the files in $IFACES_DIR. That needs a line
# "source $IFACES_DIR/*" (or "source-directory $IFACES_DIR"); the Debian installer writes it.
reads_dir() {
    grep -Eq "^[[:space:]]*source(-directory)?[[:space:]]+$IFACES_DIR(/\*)?[[:space:]]*$" "$IFACES"
}

# Goal: make sure Debian will use the wifi network the script saves. It goes in its own file in
# $IFACES_DIR, and Debian only reads that folder if $IFACES says so. The installer always writes
# that, so if it is missing, Debian was not installed well: the script stops here, before asking
# for the network.
check "Checking that $IFACES reads $IFACES_DIR (where the wifi goes)" \
    reads_dir ||
    die "$IFACES does not read the files in $IFACES_DIR." "" \
        "The Debian installer always writes that, so it was not installed well." \
        "Install it again with the cable connected."

# Ask for the network name and the password, with 7 spaces in front to line up with the text
# of the steps. -s hides the password while it is typed, and also the Enter, so the echo moves
# to the next line.
read -rp "       Wifi network name (SSID): " WIFI_SSID
read -rsp "       Wifi password: " WIFI_PASS; echo

# Encrypt the password: wpa_passphrase turns it into a 64-character key (the psk) that connects
# to the wifi but does not reveal the password, so the file never holds it as plain text. It
# writes several lines; sed keeps only "psk=..." (not "#psk=", the plain password) and removes
# the "psk=". If the password is not valid, wpa_passphrase fails: || PSK="" leaves the key
# empty instead of stopping the script silently (set -e), and the check below gives the error.
# This is not inside a check on purpose: check throws away what the command writes, and the key
# is needed.
PSK="$(wpa_passphrase "$WIFI_SSID" "$WIFI_PASS" | sed -n 's/^[[:space:]]*psk=//p')" || PSK=""

# The plain password is no longer needed: remove it from the memory of the script.
unset WIFI_PASS

# Goal: make sure the password can be used. Wifi passwords have 8 to 63 characters; if it does
# not, there is no key to save, and the script stops here, before writing anything.
check "Checking that the wifi password is valid (it is saved encrypted, not as plain text)" \
    test -n "$PSK" ||
    die "the wifi password is not valid: it must have 8 to 63 characters." "" \
        "Run the script again and type it again."

# Goal: make the computer remember the wifi network, so it connects to it every time it starts.
check "Saving wifi network '$WIFI_SSID' (in a file that only root can read)" \
    write_wifi ||
    die "could not write $WIFI_CONF."

# Goal: make sure the wifi really works, now and not only after rebooting. If the router does
# not give the card an IP, the network name or the password is almost always wrong: running the
# script again asks for them again and overwrites $WIFI_CONF.
check "Connecting $WIFI_IF to '$WIFI_SSID' and getting an IP from the router (up to 1 minute)" \
    connect_wifi ||
    die "the wifi card $WIFI_IF did not connect to '$WIFI_SSID'." "" \
        "Almost always, the network name or the password is wrong." \
        "Run the script again and type them again."

# =================================================================================================
#  4. Give sudo to the user
# =================================================================================================

# usermod -aG sudo "user": puts the user in the "sudo" group. Users in that group can run commands
# as root by typing "sudo" in front, with their own password.

# Goal: make sure the user can run commands as root with sudo, now that the computer is set up.
# If the user cannot be added, the script stops here.
check "Adding user '$USER_NAME' to the sudo group (to run commands as root with sudo)" \
    /usr/sbin/usermod -aG sudo "$USER_NAME" ||
    die "could not add '$USER_NAME' to the sudo group."

# End. The computer must be rebooted: the new kernel is only used when it starts.
report "DONE" "$GREEN" "the computer is ready. Reboot it to use the new kernel:" \
    "" \
    "    sudo reboot"

# =================================================================================================