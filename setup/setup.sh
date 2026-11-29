#!/usr/bin/env bash
#
# File:        setup.sh
# Author:      Valxyria
# Description: Primera puesta a punto de un Debian 13 recién instalado (desde la
#              imagen netinst, con cable de red): repositorios oficiales de Debian, wifi,
#              actualización, paquetes básicos y permisos de sudo para el usuario.
#              Se ejecuta una vez, como root:  sudo bash /ruta/a/setup.sh
#              El usuario se fija en USER_NAME, más abajo: no se pasa al ejecutar el script.
#              Uso y requisitos: setup.md
#
# Requisitos:
#   - La ruta del script, sin espacios (p. ej. /home/usuario/setup.sh). Con
#     espacios, la orden que sugiere el script cuando no se ejecuta como root
#     no funciona al copiarla.
#   - Cable de red con internet, conectado desde la instalación de Debian: todo se descarga por
#     él. El script lo comprueba al principio (paso 0).
#   - Root sin contraseña (se deja vacía al instalar Debian): el script se ejecuta con sudo.
#   - Tarjeta wifi: no hace falta. Si la hay, el script la configura; si no, se salta el wifi.
#
# Repositorios: en formato DEB822 (/etc/apt/sources.list.d/debian.sources), el
# que recomienda Debian desde Debian 13. El formato antiguo de una línea
# (/etc/apt/sources.list) aún funciona, pero Debian lo va retirando. El
# sources.list que deja el instalador se borra: solo queda debian.sources.
#
# Formato de los mensajes en pantalla:
#   - Máximo 100 caracteres por línea. Las órdenes para copiar no se cortan nunca: si una ruta
#     es muy larga, esa línea puede pasar de 100.
#   - Todo empieza y termina con una línea de «=». Entre medias, una línea por paso: empieza por
#     el resultado y sigue con una frase que explica qué se hace y para qué. Los resultados:
#       [ OK ]  (verde)     ha ido bien, o ya estaba hecho (el texto lo dice).
#       [FAIL]  (rojo)      ha fallado: debajo sale el ERROR.
#       [ .. ]              se está haciendo (solo en una terminal; al acabar se cambia por el
#                           resultado). Algunos pasos tardan minutos.
#     Las comprobaciones empiezan por «Checking that...»: dicen qué se mira, y el [ OK ] o [FAIL]
#     de delante dice cómo ha salido.
#   - Lo que escriben las órdenes (apt-get, ifup...) no sale en pantalla: va a un registro
#     temporal (LOG), que se borra al terminar. Si una falla, el ERROR enseña sus últimas líneas.
#   - Si hay un error, otra línea de «=» lo separa de los pasos, y debajo va «ERROR:» (rojo)
#     con el detalle: qué se ha encontrado y cómo arreglarlo, sin repetir el paso. 2 espacios
#     delante para el texto y 6 para las órdenes que hay que copiar. Al terminar bien, igual pero
#     con «DONE:» (verde). Ejemplo:
#       ====================================================================================
#       [ OK ] Checking that the script runs as root (it installs packages and changes ...)
#       [FAIL] Checking that user 'nadie' exists (it is the one that will get sudo)
#       ====================================================================================
#       ERROR: there is no user 'nadie' on this computer.
#       ...
#       ====================================================================================
#   - El texto de cada paso tiene que caber en la línea (COL_TEXT, 93 caracteres). Si no cabe,
#     se corta con «...»: hay que acortarlo.
#   - Colores y [ .. ] solo si se ve en una terminal (si la salida va a un archivo, sin ellos,
#     para que no se llene de códigos raros).
#
# Cómo leer este archivo:
#   - Las líneas que empiezan por # son comentarios: no se ejecutan, solo explican.
#   - El resto se ejecuta de arriba abajo, como si lo escribieras tú en la terminal.
#   - "$ALGO" significa «el valor guardado en la variable ALGO».

# Modo estricto. Hace que el script se pare en cuanto algo falle, en vez de
# seguir adelante y liarla:
#   -e         si una orden falla, el script se para.
#   -u         si se usa una variable que no existe (p. ej. por una errata), se para.
#   -o pipefail  en una cadena «orden1 | orden2», si falla cualquiera, cuenta como fallo.
set -euo pipefail

# =================================================================================================
# Ajustes. Si algún día cambia algo (otro usuario, otra versión de Debian, otros paquetes, otras
# rutas), se cambia aquí y no hace falta tocar el resto.
# =================================================================================================

# Usuario al que se le dará sudo. Se cambia aquí, en el script (no se pasa al ejecutarlo).
USER_NAME="reyantonalvaro"

# Nombre de la versión de Debian. Debian 13 se llama «trixie».
SUITE="trixie"

# Paquetes que se instalan al final.
#   sudo           ejecutar órdenes como administrador con tu propia contraseña.
#   curl           descargar cosas de internet (lo usan los instaladores de
#                  Tailscale y de Claude Code).
#   git            descargar y gestionar repositorios de código.
#   tmux           terminales que siguen vivas aunque cierres la conexión SSH.
#   smartmontools  ver la salud del disco (orden smartctl).
PACKAGES=(sudo curl git tmux smartmontools)

# Carpeta donde se "monta" (se abre) el USB de instalación para leerlo.
# Es la misma que el instalador de Debian dejó preparada para esto.
MEDIA="/media/cdrom"

# Archivos de repositorios de apt (paso 1): SOURCES es el que escribe el script, en formato
# DEB822; OLD_SOURCES, el del formato antiguo que deja el instalador, y que se borra.
SOURCES="/etc/apt/sources.list.d/debian.sources"
OLD_SOURCES="/etc/apt/sources.list"

# Archivo donde Debian guarda la configuración de las redes, cable y wifi (paso 2).
IFACES="/etc/network/interfaces"

# Servidor con el que se comprueba si hay internet: el de los paquetes de Debian.
NET_TEST_HOST="deb.debian.org"

# apt-get sin preguntas. Como lo que escribe no sale en pantalla, si preguntara algo nadie lo
# vería y el script se quedaría parado esperando:
#   DEBIAN_FRONTEND=noninteractive  los paquetes que se instalan no hacen preguntas: usan la
#                                   respuesta por defecto.
#   -y                              responde «sí» cuando apt-get pregunta si seguir.
#   --force-confdef / --force-confold  si un paquete trae un archivo de configuración nuevo y
#                                   ya había uno, deja el que había sin preguntar.
export DEBIAN_FRONTEND=noninteractive
APT=(apt-get -y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)

# =================================================================================================
# Formato de los mensajes (ver «Formato de los mensajes en pantalla», arriba)
# =================================================================================================

# Ancho máximo de las líneas en pantalla, y sitio para el texto de cada paso: lo que sobra
# después de «[ OK ] » (7 caracteres): 100 - 7 = 93. Si cambias WIDTH, se ajusta solo.
WIDTH=100
COL_TEXT=$(( WIDTH - 7 ))

# Registro temporal: a dónde va lo que escriben las órdenes, que no sale en pantalla. mktemp
# crea un archivo nuevo en /tmp, y se borra al terminar el script (ver «Inicio»): no queda
# ningún registro guardado. Solo sirve para que die_log enseñe lo que escribió la orden que
# falló.
LOG="$(mktemp)"

# Colores. [[ -t 1 && -t 2 ]] pregunta si la salida normal (1) y la de errores (2) se ven en
# una terminal. Si sí, se guardan los códigos que la terminal entiende como «rojo», «verde» y
# «quitar color», y TTY=1 (para enseñar [ .. ]); si no, todo vacío: sin colores.
if [[ -t 1 && -t 2 ]]; then
    RED=$'\e[1;31m' GREEN=$'\e[1;32m' RESET=$'\e[0m' TTY=1
else
    RED="" GREEN="" RESET="" TTY=""
fi

# repeat "carácter" N: escribe el carácter N veces (sin pasar de línea). printf '%*s' escribe
# N espacios y tr los cambia por el carácter.
repeat() { printf '%*s' "$2" '' | tr ' ' "$1"; }

# rule: escribe una línea de «=» de lado a lado (WIDTH caracteres).
rule() { repeat '=' "$WIDTH"; echo; }

# fit "texto": devuelve el texto, cortado con «...» si no cabe en COL_TEXT (${text:0:N} = los N
# primeros caracteres).
fit() {
    local text="$1"
    if (( ${#text} > COL_TEXT )); then text="${text:0:COL_TEXT-3}..."; fi
    printf '%s' "$text"
}

# check "texto" orden...: hace un paso y escribe su línea.
#   1. En una terminal, escribe «[ .. ] texto» y vuelve al principio de la línea (\r), para
#      que el resultado se escriba encima cuando acabe.
#   2. Ejecuta la orden (todo lo que va después del texto). Lo que escribe va al registro
#      (>>"$LOG" 2>&1), no a la pantalla, y no puede leer del teclado (</dev/null).
#   3. Si sale bien, escribe «[ OK ] texto» y termina bien (return 0).
#      Si sale mal, escribe «[FAIL] texto» y termina con fallo (return 1), para que detrás se
#      pueda poner «|| die ...» con el error.
# Ojo: mientras se ejecuta la orden de un check, el modo estricto (set -e) no actúa. Por eso
# las funciones que se usan con check encadenan sus órdenes con «&&» o «|| return 1»: si una
# falla, la función termina ahí con fallo.
check() {
    local text
    text="$(fit "$1")"
    shift
    if [[ -n "$TTY" ]]; then printf '[ .. ] %s\r' "$text"; fi
    if "$@" </dev/null >>"$LOG" 2>&1; then
        printf '%s[ OK ]%s %s\n' "$GREEN" "$RESET" "$text"
    else
        printf '%s[FAIL]%s %s\n' "$RED" "$RESET" "$text"
        return 1
    fi
}

# ok "texto": un paso que ya estaba hecho (o que no hace falta), sin orden que ejecutar.
# Escribe «[ OK ] texto»: el texto dice que ya estaba.
ok() { printf '%s[ OK ]%s %s\n' "$GREEN" "$RESET" "$(fit "$1")"; }

# report "ETIQUETA" "color" "título" ["línea" ...]: el mensaje del final (ERROR o DONE).
#   1. Escribe una línea de «=» y «ETIQUETA: título» (la etiqueta, en su color).
#   2. Debajo, cada línea de detalle con 2 espacios delante (una línea "" deja una en blanco).
report() {
    local label="$1" color="$2" line
    rule
    printf '%s%s:%s %s\n' "$color" "$label" "$RESET" "$3"
    shift 3
    for line in "$@"; do
        if [[ -n "$line" ]]; then printf '  %s\n' "$line"; else echo; fi
    done
}

# die "título" ["línea" ...]: para el script con un error. Escribe el ERROR (en la salida de
# errores, >&2) y termina con error (exit 1).
die() { report "ERROR" "$RED" "$@" >&2; exit 1; }

# die_log "título" ["línea" ...]: como die, pero añade las últimas 10 líneas del registro, que
# es donde está lo que escribió la orden que falló: tail -n 10 las coge; cut -c las corta para
# que quepan en la pantalla; mapfile las guarda en la lista TAIL, una por línea.
# "${TAIL[@]/#/    }" pone 4 espacios delante de cada una.
die_log() {
    local TAIL
    mapfile -t TAIL < <(tail -n 10 "$LOG" | cut -c "1-$(( WIDTH - 6 ))")
    die "$@" "" "What the command wrote (last lines):" "${TAIL[@]/#/    }"
}

# online: comprueba si hay internet. Intenta abrir una conexión con
# deb.debian.org (puerto 80, el de las webs) y se rinde a los 5 segundos.
# No necesita ningún programa extra: lo hace bash solo, con /dev/tcp.
# Responde «sí» si conecta y «no» si no; no escribe nada en pantalla
# (2>/dev/null tira los mensajes de error).
online() { timeout 5 bash -c "</dev/tcp/$NET_TEST_HOST/80" 2>/dev/null; }

# wait_online: espera a que haya internet. Lo intenta 30 veces, con 2 segundos
# de pausa entre intento e intento (en total, más o menos 1 minuto).
# Si en algún intento hay internet, termina bien (return 0); si se acaban los
# intentos, termina con fallo (return 1).
wait_online() {
    local i
    for i in $(seq 1 30); do
        online && return 0
        sleep 2
    done
    return 1
}

# =================================================================================================
# Inicio: línea de «=» de arriba, y la de abajo y el borrado del registro listos para el final
# =================================================================================================
# trap '...' EXIT = «cuando el script termine, pase lo que pase, ejecuta esto»: borra el registro
# temporal y escribe la línea de abajo. Así salen siempre: cuando todo va bien, cuando die para
# el script y cuando algo falla sin avisar (set -e).
rule
trap 'rm -f "$LOG"; rule' EXIT

# =================================================================================================
# 0. Preliminary checks
# =================================================================================================

# The script must run as root: $EUID (the ID of the user running it) is 0. Debian is installed
# with the root password left empty (setup.md, step 1): the installer then locks root, installs
# sudo and gives it to the first user. So the only way to become root is "sudo" ("su" does not
# work). The message uses the full path of the script (realpath), so it can be copied as it is
# from any folder.
SELF="$(realpath "$0")"

# Check that the script runs as root.
check "Checking that the script runs as root (it installs packages and changes system files)" \
    test "$EUID" -eq 0 ||
    die "the script is not running as root. Run it again with sudo:" "" \
        "    sudo bash $SELF"

# The user who will get sudo (USER_NAME) must exist: "id" looks it up.
check "Checking that user '$USER_NAME' exists (it is the one that will get sudo)" \
    id "$USER_NAME" ||
    die "there is no user '$USER_NAME' on this computer." "" \
        "USER_NAME must be an existing user."

# is_wired "card": answers yes if the card is a port for a network cable. In /sys/class/net/ every
# real card has a "device" link (virtual ones do not), and wifi cards have a "wireless" folder.
is_wired() { [[ -e "/sys/class/net/$1/device" && ! -d "/sys/class/net/$1/wireless" ]]; }

# WIRED_IFS: the names of all the ports for a network cable. They are looked for before the check,
# so that its line can list them.
WIRED_IFS=()
for dev in /sys/class/net/*; do
    if is_wired "$(basename "$dev")"; then WIRED_IFS+=("$(basename "$dev")"); fi
done

# Check that there is at least one port for a network cable, and list them in the line of the
# check ("${WIRED_IFS[*]:-none}" = the names separated by spaces, or "none" if there are none).
check "Checking that there are ports for a network cable (found: ${WIRED_IFS[*]:-none})" \
    test "${#WIRED_IFS[@]}" -gt 0 ||
    die "this computer has no port for a network cable." "" \
        "The script needs one: everything is downloaded from the Internet, through the cable."

# find_cable: CABLE_IF gets the first port with a cable connected. Its "carrier" file says 1 when
# the cable is connected to something that is on (the router). It can only be read if the port is
# up: a port that the installer did not set up stays down, so it counts as having no cable.
find_cable() {
    local dev
    for dev in "${WIRED_IFS[@]}"; do
        if [[ "$(cat "/sys/class/net/$dev/carrier" 2>/dev/null)" == 1 ]]; then
            CABLE_IF="$dev"
            return 0
        fi
    done
    return 1
}

# via_cable: checks that the Internet goes through a cable port, and not through the wifi (if an
# earlier run set it up). getent turns the server's name into its IP address, and "ip route get"
# says which card the computer uses to reach it ("dev <card>"): NET_IF gets that card.
via_cable() {
    local addr
    addr="$(getent ahostsv4 "$NET_TEST_HOST" | awk 'NR == 1 {print $1}')" &&
        NET_IF="$(ip -o route get "$addr" | sed -n 's/.* dev \([^ ]*\).*/\1/p')" &&
        is_wired "$NET_IF"
}

CABLE_IF="" NET_IF=""
check "Checking that a network cable is connected (everything is downloaded from the Internet)" \
    find_cable ||
    die "no network cable is connected." "" \
        "Connect a cable from the router to one of these ports: ${WIRED_IFS[*]}" \
        "and run the script again." \
        "" \
        "If the cable is already connected, the installer did not set up that port: Debian" \
        "was installed without the cable, or with it in another port. Move the cable to" \
        "another port, or install Debian again with the cable connected (setup.md, step 1)."

check "Checking that there is Internet through the cable (waiting up to 1 minute)" \
    wait_online ||
    die "the cable is connected to $CABLE_IF, but there is no Internet." "" \
        "Check that the other end of the cable goes to the router, and that the router has" \
        "Internet. Then run the script again."

check "Checking that the Internet goes through the network cable (and not through the wifi)" \
    via_cable ||
    die "there is Internet, but it does not go through the network cable (it goes through:" \
        "${NET_IF:-unknown})." "" \
        "Bring that card down, and run the script again:" "    ifdown ${NET_IF:-<card>}"
