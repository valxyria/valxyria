#!/usr/bin/env bash
# Portada de valxyria: un nginx en el puerto 80 que elige la web por su nombre.
#
# Escucha en la IP de Tailscale, puerto 80. Mira el nombre escrito en el
# navegador (log-tokens.vxya, proyecto.vxya...) y pasa la petición al sitio de
# tools/nginx/sitios.conf que tiene esa dirección. Así los enlaces no llevan puerto.
# Los sitios no cambian: siguen con web.sh, cada uno en su puerto. La portada
# solo reenvía. Los nombres los resuelve el DNS privado (tools/dns), no la portada.
#
# Jaula: corre como tu usuario, encerrada con Landlock. Puede leer el disco pero
# solo escribe en tools/nginx/estado/portada/. Su único permiso extra es abrir
# el puerto 80. Ese permiso lo lleva bin/<arquitectura>/setpriv y se da una vez con:
#   sudo /usr/sbin/setcap cap_net_bind_service=ep tools/nginx/bin/<arquitectura>/setpriv
# (es lo que hace "preparar"). Se pierde al clonar o al reescribir el archivo.
#
# Uso (desde la raíz del repositorio):
#   tools/nginx/portada.sh preparar    una sola vez, en una terminal (ejecuta ese sudo)
#   tools/nginx/portada.sh arrancar
#   tools/nginx/portada.sh parar
#   tools/nginx/portada.sh estado
#   tools/nginx/portada.sh comprobar   permisos del proceso, jaula y respuesta de cada nombre
#
# Tras cambiar sitios.conf: parar y arrancar.
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ESTADO="$DIR/estado/portada"
PID_FILE="$ESTADO/nginx.pid"

# nginx y setpriv estáticos de esta arquitectura (de dónde salen: bin/ORIGEN.md).
ARQ="$(uname -m)"
NGINX="$DIR/bin/$ARQ/nginx"
SETPRIV="$DIR/bin/$ARQ/setpriv"
[ -x "$NGINX" ] && [ -x "$SETPRIV" ] || { echo "No hay nginx y setpriv para esta arquitectura ($ARQ) en tools/nginx/bin/. Ver tools/nginx/bin/ORIGEN.md." >&2; exit 1; }

# setpriv (con el permiso del puerto 80) pasa ese único permiso a nginx y le
# cierra el disco: leer y ejecutar en todo el sistema, escribir solo en
# estado/portada/. no-new-privs impide que gane cualquier otro permiso.
JAULA=(
  "$SETPRIV" --no-new-privs
  --inh-caps +net_bind_service --ambient-caps +net_bind_service
  --landlock-access fs
  --landlock-rule "path-beneath:execute,read-file,read-dir:/"
  --landlock-rule "path-beneath:read-file,read-dir,write-file,make-reg,make-dir,remove-file,remove-dir,truncate:$ESTADO"
  --
)

ip_tailscale() {
  tailscale ip -4 2>/dev/null | head -1
}

# Imprime "sitio puerto dirección" de cada sitio de sitios.conf que tiene dirección.
sitios() {
  awk '{ sub(/#.*/, "") } NF >= 3 { print $1, $2, $3 }' "$DIR/sitios.conf"
}

# Imprime el PID si la portada está encendida.
# Se mira la línea de comandos y no /proc/<pid>/exe: como nginx tiene un permiso
# (puerto 80) que esta shell no tiene, Linux no deja leer su exe.
pid_activo() {
  [ -f "$PID_FILE" ] || return 1
  local pid
  pid="$(cat "$PID_FILE")"
  [[ "$pid" =~ ^[0-9]+$ ]] || return 1
  [[ "$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null)" == "nginx: master process $NGINX -p $DIR/ -c $ESTADO/nginx.conf "* ]] || return 1
  echo "$pid"
}

tiene_permiso() {
  /usr/sbin/getcap "$SETPRIV" 2>/dev/null | grep -q 'cap_net_bind_service=ep'
}

generar_conf() {
  local ip="$1" sitio puerto direccion
  cat > "$ESTADO/nginx.conf" <<EOF
# Generado por portada.sh en cada arranque a partir de sitios.conf. No editar a mano.
daemon off;
worker_processes 1;
pid $PID_FILE;
lock_file $ESTADO/nginx.lock;
error_log $ESTADO/error.log warn;
events { worker_connections 64; }
http {
  access_log $ESTADO/access.log;
  client_body_temp_path $ESTADO/tmp/client_body;
  proxy_temp_path $ESTADO/tmp/proxy;
  fastcgi_temp_path $ESTADO/tmp/fastcgi;
  uwsgi_temp_path $ESTADO/tmp/uwsgi;
  scgi_temp_path $ESTADO/tmp/scgi;
  server_tokens off;
  charset utf-8;
  default_type text/plain;

  # Nombre desconocido o acceso por IP.
  server {
    listen $ip:80 default_server;
    return 404 "No hay ninguna web con este nombre.\n";
  }
EOF
  while read -r sitio puerto direccion; do
    [[ "$direccion" =~ ^[a-z0-9-]+(\.[a-z0-9-]+)+$ ]] || { echo "Dirección no válida para $sitio: '$direccion'" >&2; exit 1; }
    [[ "$puerto" =~ ^[0-9]+$ ]] || { echo "Puerto no válido para $sitio: '$puerto'" >&2; exit 1; }
    cat >> "$ESTADO/nginx.conf" <<EOF

  # $sitio
  server {
    listen $ip:80;
    server_name $direccion;
    client_max_body_size 1m;
    location / {
      proxy_pass http://$ip:$puerto;
      proxy_set_header Host \$host;
    }
    error_page 502 = @apagado;
    location @apagado { return 503 "La web '$sitio' está apagada ahora mismo.\n"; }
  }
EOF
  done < <(sitios)
  echo "}" >> "$ESTADO/nginx.conf"
}

preparar() {
  if tiene_permiso; then
    echo "Ya está preparado: $(/usr/sbin/getcap "$SETPRIV")"
    return 0
  fi
  [ -x /usr/sbin/setcap ] || { echo "Falta setcap. Instálalo una vez con: sudo apt install libcap2-bin" >&2; exit 1; }
  echo "Doy a tools/nginx/bin/$ARQ/setpriv el permiso de abrir el puerto 80 (cap_net_bind_service)."
  echo "Es lo único que se toca, y solo en ese archivo. Pide tu contraseña de sudo."
  sudo /usr/sbin/setcap cap_net_bind_service=ep "$SETPRIV"
  /usr/sbin/getcap "$SETPRIV"
}

arrancar() {
  if pid_activo > /dev/null; then
    echo "La portada ya está encendida." >&2
    exit 1
  fi
  tiene_permiso || { echo "Falta el permiso del puerto 80. Ejecuta una vez, en una terminal: tools/nginx/portada.sh preparar" >&2; exit 1; }
  local ip
  ip="$(ip_tailscale)"
  [ -n "$ip" ] || { echo "No encuentro la IP de Tailscale." >&2; exit 1; }

  mkdir -p "$ESTADO/tmp"
  generar_conf "$ip"
  setsid -f "${JAULA[@]}" "$NGINX" -p "$DIR/" -c "$ESTADO/nginx.conf" -e "$ESTADO/error.log" \
    > "$ESTADO/salida.log" 2>&1 < /dev/null

  local i
  for i in $(seq 30); do
    pid_activo > /dev/null && break
    sleep 0.1
  done
  if ! pid_activo > /dev/null; then
    echo "No ha arrancado. Últimas líneas del registro:" >&2
    tail -n 5 "$ESTADO/salida.log" "$ESTADO/error.log" 2>/dev/null >&2
    exit 1
  fi
  echo "Portada encendida en $ip, puerto 80:"
  sitios | awk '{ printf "  http://%-28s → sitio %s (puerto %s)\n", $3 "/", $1, $2 }'
}

parar() {
  local pid i
  if ! pid="$(pid_activo)"; then
    echo "La portada no está encendida."
    return 0
  fi
  kill -QUIT "$pid"
  for i in $(seq 50); do
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.1
  done
  kill -0 "$pid" 2>/dev/null && kill -TERM "$pid"
  echo "Portada parada."
}

estado() {
  local pid
  if pid="$(pid_activo)"; then
    echo "Encendida en $(ip_tailscale), puerto 80. PID: $pid"
    sitios | awk '{ printf "  http://%-28s → sitio %s (puerto %s)\n", $3 "/", $1, $2 }'
  else
    echo "Apagada."
  fi
}

comprobar() {
  local pid ip prueba sitio puerto direccion por_ip por_nombre
  pid="$(pid_activo)" || { echo "La portada no está encendida. Arráncala primero."; exit 1; }
  ip="$(ip_tailscale)"

  echo "1) Usuario con el que corre: $(stat -c %U "/proc/$pid")"
  echo "2) Permisos especiales: $(/usr/sbin/getpcaps "$pid" 2>&1 | sed 's/^[0-9]*: //')"
  echo "   (debe ser solo cap_net_bind_service: abrir el puerto 80)"
  echo "   No puede ganar más permisos (no-new-privs): $(awk '/^NoNewPrivs:/ { print ($2 == 1 ? "sí" : "NO") }' "/proc/$pid/status")"
  echo
  echo "3) Jaula: intento crear un archivo fuera de estado/portada/ con las mismas reglas:"
  prueba="$DIR/prueba-jaula"
  if "${JAULA[@]}" touch "$prueba" 2>/dev/null; then
    rm -f "$prueba"
    echo "   NO bloqueado: la jaula no funciona."
  else
    echo "   bloqueado (bien)."
  fi
  echo
  echo "4) Qué escucha en el puerto 80 (debe ser solo $ip):"
  ss -lnt 'sport = :80' 2>/dev/null | awk 'NR > 1 { print "   " $4 }'
  echo
  echo "5) Respuestas (200 = bien, 503 = ese sitio está apagado)."
  echo "   Por IP: la portada sola. Por nombre: con el DNS, como en tus dispositivos."
  printf '   %-30s %-8s %s\n' "dirección" "por IP" "por nombre"
  while read -r sitio puerto direccion; do
    por_ip="$(curl -s -o /dev/null -w '%{http_code}' -m 5 -H "Host: $direccion" "http://$ip/" < /dev/null || true)"
    por_nombre="$(curl -s -o /dev/null -w '%{http_code}' -m 5 "http://$direccion/" < /dev/null || true)"
    printf '   %-30s %-8s %s\n' "http://$direccion/" "$por_ip" "$por_nombre"
  done < <(sitios)
  echo
  echo "   Si 'por nombre' da 000, el nombre no se resuelve: mira tools/dns/dns.sh comprobar."
}

case "${1:-}" in
  preparar)  preparar ;;
  arrancar)  arrancar ;;
  parar)     parar ;;
  estado)    estado ;;
  comprobar) comprobar ;;
  *) echo "Uso: tools/nginx/portada.sh preparar | arrancar | parar | estado | comprobar" >&2; exit 1 ;;
esac
