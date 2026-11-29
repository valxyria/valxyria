#!/usr/bin/env bash
# DNS privado de valxyria: pone nombres (dominio de tools/dns/nombres.conf) a las IPs.
#
# Es el dnsmasq oficial de Debian copiado en tools/dns/bin, sin instalar nada.
# Escucha solo en la interfaz de Tailscale y solo contesta los nombres de
# nombres.conf. No reenvía preguntas a Internet.
# Corre como tu usuario, encerrado con Landlock: puede leer el disco pero solo
# puede escribir en tools/dns/estado/. Su único permiso extra es abrir el
# puerto 53. Ese permiso lo da `preparar`, una vez, con sudo.
# Explicación completa: tools/dns/LEEME.md
#
# Uso (desde la raíz del repositorio):
#   tools/dns/dns.sh preparar    una sola vez, en una terminal (pide la contraseña de sudo).
#                                Ejecuta: sudo /usr/sbin/setcap cap_net_bind_service=ep tools/dns/bin/setpriv
#   tools/dns/dns.sh arrancar
#   tools/dns/dns.sh parar
#   tools/dns/dns.sh estado
#   tools/dns/dns.sh comprobar   permisos del proceso, jaula y respuesta de cada nombre
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ESTADO="$DIR/estado"
PID_FILE="$ESTADO/dnsmasq.pid"
NOMBRES="$DIR/nombres.conf"
INTERFAZ=tailscale0

# La jaula. setpriv (copia en bin/ con el permiso del puerto 53) pasa ese único
# permiso a dnsmasq y le cierra el disco: leer y ejecutar en todo el sistema,
# escribir solo en estado/. no-new-privs impide que gane cualquier otro permiso.
JAULA=(
  "$DIR/bin/setpriv" --no-new-privs
  --inh-caps +net_bind_service --ambient-caps +net_bind_service
  --landlock-access fs
  --landlock-rule "path-beneath:execute,read-file,read-dir:/"
  --landlock-rule "path-beneath:read-file,read-dir,write-file,make-reg,remove-file,truncate:$ESTADO"
  --
)

dominio() {
  awk '{ sub(/#.*/, "") } $1 == "dominio" { print $2; exit }' "$NOMBRES"
}

# Imprime "nombre ip" por cada nombre de nombres.conf.
nombres() {
  awk '{ sub(/#.*/, "") } NF >= 2 && $1 != "dominio" { print $1, $2 }' "$NOMBRES"
}

ip_tailscale() {
  tailscale ip -4 2>/dev/null | head -1
}

# Imprime el PID si el DNS está encendido.
# Se mira la línea de comandos y no /proc/<pid>/exe: como dnsmasq tiene un permiso
# (puerto 53) que esta shell no tiene, Linux no deja leer su exe.
pid_activo() {
  [ -f "$PID_FILE" ] || return 1
  local pid
  pid="$(cat "$PID_FILE")"
  [[ "$pid" =~ ^[0-9]+$ ]] || return 1
  [ "$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null)" = "$DIR/bin/dnsmasq --keep-in-foreground -C $ESTADO/dnsmasq.conf " ] || return 1
  echo "$pid"
}

tiene_permiso() {
  /usr/sbin/getcap "$DIR/bin/setpriv" 2>/dev/null | grep -q 'cap_net_bind_service=ep'
}

generar_conf() {
  local dom nombre ip
  dom="$(dominio)"
  [[ "$dom" =~ ^[a-z0-9-]+(\.[a-z0-9-]+)*$ ]] || { echo "Dominio no válido en nombres.conf: '$dom'" >&2; exit 1; }
  cat > "$ESTADO/dnsmasq.conf" <<EOF
# Generado por dns.sh en cada arranque a partir de nombres.conf. No editar a mano.
port=53
interface=$INTERFAZ
except-interface=lo
bind-dynamic
no-hosts
no-resolv
no-poll
local=/$dom/
log-facility=-
log-queries
pid-file=$PID_FILE
EOF
  while read -r nombre ip; do
    case "$nombre" in
      *."$dom") ;;
      *) echo "'$nombre' no termina en .$dom (nombres.conf)" >&2; exit 1 ;;
    esac
    [[ "$nombre" =~ ^[a-z0-9-]+(\.[a-z0-9-]+)+$ ]] || { echo "Nombre no válido: '$nombre'" >&2; exit 1; }
    [[ "$ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || { echo "IP no válida para $nombre: '$ip'" >&2; exit 1; }
    echo "host-record=$nombre,$ip" >> "$ESTADO/dnsmasq.conf"
  done < <(nombres)
}

preparar() {
  if tiene_permiso; then
    echo "Ya está preparado: $(/usr/sbin/getcap "$DIR/bin/setpriv")"
    return 0
  fi
  echo "Doy a tools/dns/bin/setpriv el permiso de abrir el puerto 53 (cap_net_bind_service)."
  echo "Es lo único que se toca, y solo en ese archivo. Pide tu contraseña de sudo."
  sudo /usr/sbin/setcap cap_net_bind_service=ep "$DIR/bin/setpriv"
  /usr/sbin/getcap "$DIR/bin/setpriv"
}

arrancar() {
  if pid_activo > /dev/null; then
    echo "El DNS ya está encendido." >&2
    exit 1
  fi
  tiene_permiso || { echo "Falta el permiso del puerto 53. Ejecuta una vez, en una terminal: tools/dns/dns.sh preparar" >&2; exit 1; }
  [ -e "/sys/class/net/$INTERFAZ" ] || { echo "No encuentro la interfaz $INTERFAZ (¿Tailscale apagado?)." >&2; exit 1; }

  mkdir -p "$ESTADO"
  generar_conf
  : > "$ESTADO/registro.log"
  setsid -f "${JAULA[@]}" "$DIR/bin/dnsmasq" --keep-in-foreground -C "$ESTADO/dnsmasq.conf" \
    >> "$ESTADO/registro.log" 2>&1 < /dev/null

  local i
  for i in $(seq 30); do
    pid_activo > /dev/null && break
    sleep 0.1
  done
  if ! pid_activo > /dev/null; then
    echo "No ha arrancado. Últimas líneas del registro:" >&2
    tail -n 5 "$ESTADO/registro.log" >&2
    exit 1
  fi
  echo "DNS encendido en $INTERFAZ ($(ip_tailscale)), dominio $(dominio):"
  nombres | awk '{ printf "  %-32s %s\n", $1, $2 }'
}

parar() {
  local pid i
  if ! pid="$(pid_activo)"; then
    echo "El DNS no está encendido."
    return 0
  fi
  kill -TERM "$pid"
  for i in $(seq 50); do
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.1
  done
  echo "DNS parado."
}

estado() {
  local pid
  if pid="$(pid_activo)"; then
    echo "Encendido en $INTERFAZ ($(ip_tailscale)), dominio $(dominio). PID: $pid"
    nombres | awk '{ printf "  %-32s %s\n", $1, $2 }'
  else
    echo "Apagado."
  fi
}

comprobar() {
  local pid ip nombre esperada directa tailscale prueba
  pid="$(pid_activo)" || { echo "El DNS no está encendido. Arráncalo primero."; exit 1; }
  ip="$(ip_tailscale)"

  echo "1) Usuario con el que corre dnsmasq: $(stat -c %U "/proc/$pid")"
  echo "2) Permisos especiales: $(/usr/sbin/getpcaps "$pid" 2>&1 | sed 's/^[0-9]*: //')"
  echo "   (debe ser solo cap_net_bind_service: abrir el puerto 53)"
  echo "   No puede ganar más permisos (no-new-privs): $(awk '/^NoNewPrivs:/ { print ($2 == 1 ? "sí" : "NO") }' "/proc/$pid/status")"
  echo
  echo "3) Jaula: intento crear un archivo fuera de estado/ con las mismas reglas:"
  prueba="$DIR/prueba-jaula"
  if "${JAULA[@]}" touch "$prueba" 2>/dev/null; then
    rm -f "$prueba"
    echo "   NO bloqueado: la jaula no funciona."
  else
    echo "   bloqueado (bien)."
  fi
  echo
  echo "4) Qué escucha en el puerto 53 (debe ser solo $INTERFAZ: $ip y sus IPv6):"
  ss -lnu 'sport = :53' 2>/dev/null | awk 'NR > 1 { print "   " $4 }'
  echo
  echo "5) Respuestas. Directa: al DNS. Tailscale: lo que ven tus dispositivos."
  printf '   %-32s %-16s %-16s %s\n' "nombre" "esperada" "directa" "Tailscale"
  while read -r nombre esperada; do
    directa="$(dig +short +time=2 +tries=1 @"$ip" "$nombre" A < /dev/null 2>/dev/null | head -1 || true)"
    tailscale="$(dig +short +time=2 +tries=1 @100.100.100.100 "$nombre" A < /dev/null 2>/dev/null | head -1 || true)"
    printf '   %-32s %-16s %-16s %s\n' "$nombre" "$esperada" "${directa:--}" "${tailscale:--}"
  done < <(nombres)
  echo
  echo "   Si 'Tailscale' sale vacío, falta el paso de Tailscale (tools/dns/LEEME.md)."
}

case "${1:-}" in
  preparar)  preparar ;;
  arrancar)  arrancar ;;
  parar)     parar ;;
  estado)    estado ;;
  comprobar) comprobar ;;
  *) echo "Uso: tools/dns/dns.sh preparar | arrancar | parar | estado | comprobar" >&2; exit 1 ;;
esac
