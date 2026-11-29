#!/usr/bin/env bash
# Servidor web aislado de valxyria.
#
# Sirve carpetas del repositorio con el nginx estático de tools/nginx/bin/<arquitectura>/, solo en
# la IP de Tailscale y dentro de una jaula: para nginx todo el sistema es de solo
# lectura excepto tools/nginx/estado/<sitio>/.
#
# Uso (desde la raíz del repositorio):
#   tools/nginx/web.sh [--sitio <nombre>] arrancar [carpeta]   (por defecto tools/nginx/html)
#   tools/nginx/web.sh [--sitio <nombre>] parar
#   tools/nginx/web.sh [--sitio <nombre>] estado
#   tools/nginx/web.sh [--sitio <nombre>] comprobar            qué puede escribir nginx y qué ha cambiado fuera
#   tools/nginx/web.sh [--sitio <nombre>] esperar <nombre> [minutos]
#                         espera a que la web envíe <nombre> (60 minutos por defecto)
#                         e imprime la ruta del archivo recibido
#
# Sitios, puertos y direcciones: tools/nginx/sitios.conf (por defecto, el sitio "proyecto").
# Cada sitio sirve una sola carpeta a la vez.
#
# Las webs pueden enviar JSON con POST a /guardar?nombre=<nombre>; se guarda en
# tools/nginx/estado/<sitio>/recibido/<nombre>.json (ver guardar.js).
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$DIR/../.." && pwd)"

# nginx estático de esta arquitectura (de dónde sale: bin/ORIGEN.md).
ARQ="$(uname -m)"
NGINX="$DIR/bin/$ARQ/nginx"
[ -x "$NGINX" ] || { echo "No hay nginx para esta arquitectura ($ARQ) en tools/nginx/bin/. Ver tools/nginx/bin/ORIGEN.md." >&2; exit 1; }

SITIO=proyecto
if [ "${1:-}" = "--sitio" ]; then
  SITIO="${2:?Falta el nombre del sitio}"
  shift 2
fi
PUERTO="$(awk -v s="$SITIO" '$1 == s { print $2 }' "$DIR/sitios.conf")"
[ -n "$PUERTO" ] || { echo "Sitio desconocido: $SITIO (ver tools/nginx/sitios.conf)" >&2; exit 1; }
DIRECCION="$(awk -v s="$SITIO" '$1 == s { print $3 }' "$DIR/sitios.conf")"
ESTADO="$DIR/estado/$SITIO"
PID_FILE="$ESTADO/nginx.pid"

# Se ejecuta dentro de un espacio de nombres nuevo (usuario + montajes):
# deja todo el sistema de solo lectura salvo estado/<sitio>/ y arranca nginx como
# un usuario sin privilegios, que ya no puede deshacer la jaula.
JAULA='
set -e
estado="$1"; dir="$2"; uid="$3"; gid="$4"; nginx="$5"
mount --make-rprivate /
mount --bind "$estado" "$estado"
awk "{print \$5, \$6}" /proc/self/mountinfo | while read -r mp opts; do
  case "$mp" in /proc|/proc/*|"$estado") continue;; esac
  case ",$opts," in *,rw,*) ;; *) continue;; esac
  mount -o "remount,bind,${opts/rw/ro}" "$mp" || { echo "No pude cerrar $mp; no arranco." >&2; exit 1; }
done
exec unshare --user --map-user="$uid" --map-group="$gid" -- \
  "$nginx" -p "$dir/" -c "$estado/nginx.conf" -e "$estado/error.log"
'

ip_tailscale() {
  tailscale ip -4 2>/dev/null | head -1
}

# Enlace del sitio: con nombre y sin puerto (DNS privado de tools/dns + portada.sh
# en el puerto 80) y con la IP y el puerto de reserva, que siempre funciona.
enlace() {
  if [ -n "$DIRECCION" ]; then
    echo "http://$DIRECCION/ (o http://$1:$PUERTO/)"
  else
    echo "http://$1:$PUERTO/"
  fi
}

# Imprime el PID si el sitio está encendido.
pid_activo() {
  [ -f "$PID_FILE" ] || return 1
  local pid
  pid="$(cat "$PID_FILE")"
  [ -n "$pid" ] && [ "$(readlink "/proc/$pid/exe" 2>/dev/null)" = "$NGINX" ] || return 1
  echo "$pid"
}

arrancar() {
  if pid_activo > /dev/null; then
    echo "El sitio '$SITIO' ya está encendido sirviendo $(cat "$ESTADO/sirviendo")." >&2
    echo "Páralo antes con: tools/nginx/web.sh --sitio $SITIO parar" >&2
    exit 1
  fi

  local carpeta
  carpeta="$(realpath -e "${1:-$DIR/html}" 2>/dev/null)" || { echo "No existe la carpeta: ${1:-}" >&2; exit 1; }
  case "$carpeta/" in
    "$REPO/.git/"*) echo "No se puede servir .git" >&2; exit 1 ;;
    "$REPO/"*) ;;
    *) echo "Solo se pueden servir carpetas del repositorio ($REPO)." >&2; exit 1 ;;
  esac

  local ip
  ip="$(ip_tailscale)"
  [ -n "$ip" ] || { echo "No encuentro la IP de Tailscale." >&2; exit 1; }

  mkdir -p "$ESTADO/tmp" "$ESTADO/recibido"
  rm -f "$ESTADO/recibido/"*.json   # lo recibido en webs anteriores no cuenta
  touch "$ESTADO/inicio"            # marca de tiempo para 'comprobar'
  echo "$carpeta" > "$ESTADO/sirviendo"

  cat > "$ESTADO/nginx.conf" <<EOF
# Generado por web.sh en cada arranque. No editar a mano.
daemon off;
worker_processes 1;
pid $ESTADO/nginx.pid;
lock_file $ESTADO/nginx.lock;
error_log $ESTADO/error.log warn;
events { worker_connections 64; }
http {
  js_import guardar from $DIR/guardar.js;
  access_log $ESTADO/access.log;
  client_body_temp_path $ESTADO/tmp/client_body;
  proxy_temp_path $ESTADO/tmp/proxy;
  fastcgi_temp_path $ESTADO/tmp/fastcgi;
  uwsgi_temp_path $ESTADO/tmp/uwsgi;
  scgi_temp_path $ESTADO/tmp/scgi;
  types {
    text/html html;
    text/css css;
    text/csv csv;
    application/javascript js;
    application/json json;
    image/svg+xml svg;
    image/png png;
    image/jpeg jpg jpeg;
    image/webp webp;
  }
  default_type application/octet-stream;
  charset utf-8;
  charset_types text/css text/csv application/javascript application/json;
  server_tokens off;
  server {
    listen $ip:$PUERTO;
    root "$carpeta";
    index index.html;
    add_header Cache-Control no-store;
    location ~ /\. { return 404; }
    location / { try_files \$uri \$uri/ =404; }
    location = /guardar {
      client_max_body_size 1m;
      client_body_buffer_size 1m;
      set \$dir_recibido "$ESTADO/recibido";
      js_content guardar.guardar;
    }
  }
}
EOF

  setsid -f unshare --user --map-root-user --mount -- \
    bash -c "$JAULA" _ "$ESTADO" "$DIR" "$(id -u)" "$(id -g)" "$NGINX" \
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
  echo "Web encendida: $(enlace "$ip")"
  echo "Sirviendo: $carpeta"
}

parar() {
  local pid i
  if ! pid="$(pid_activo)"; then
    echo "El sitio '$SITIO' no está encendido."
    return 0
  fi
  kill -QUIT "$pid"
  for i in $(seq 50); do
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.1
  done
  kill -0 "$pid" 2>/dev/null && kill -TERM "$pid"
  rm -f "$ESTADO/sirviendo"
  echo "Web parada ($SITIO)."
}

estado() {
  local pid
  if pid="$(pid_activo)"; then
    echo "Encendida: $(enlace "$(ip_tailscale)")"
    echo "Sirviendo: $(cat "$ESTADO/sirviendo")"
    echo "PID: $pid"
  else
    echo "Apagada ($SITIO)."
  fi
}

comprobar() {
  local pid p cambios claude
  pid="$(pid_activo)" || { echo "El sitio '$SITIO' no está encendido. Arráncalo primero."; exit 1; }

  echo "1) Usuario con el que corre nginx: $(stat -c %U "/proc/$pid")"
  echo
  echo "2) Zonas donde nginx puede escribir (lo que ve como lectura-escritura):"
  awk '{print $5, $6}' "/proc/$pid/mountinfo" \
    | awk '$2 ~ /(^|,)rw(,|$)/ && $1 !~ /^\/proc(\/|$)/ {print "   " $1}'
  echo "   (/proc no se lista: es información del propio proceso, no archivos del disco)"
  echo
  echo "3) Archivos que nginx tiene abiertos ahora mismo:"
  for p in "$pid" $(pgrep -P "$pid"); do
    ls -l "/proc/$p/fd" 2>/dev/null | awk 'NR > 1 {print $NF}'
  done | sort -u | sed 's/^/   /'
  echo
  echo "4) Archivos modificados fuera de tools/nginx/estado desde el arranque"
  echo "   (por CUALQUIER programa; nginx no puede, según el punto 2):"
  cambios="$(find "$HOME" /tmp /var/tmp /dev/shm "/run/user/$(id -u)" -xdev \
    -path "$DIR/estado" -prune -o -newer "$ESTADO/inicio" -print 2>/dev/null || true)"
  claude="^($HOME/\.claude/|/tmp/claude-$(id -u)/)"
  printf '%s\n' "$cambios" | grep -Ev "$claude" | grep -v '^$' | head -n 30 | sed 's/^/   /'
  echo "   + $(printf '%s\n' "$cambios" | grep -Ec "$claude") archivos internos de Claude Code (sesión, temporales)"
}

esperar() {
  local nombre="${1:-}" minutos="${2:-60}" archivo i
  [[ "$nombre" =~ ^[a-z0-9-]{1,40}$ ]] || { echo "Nombre no válido: $nombre" >&2; exit 1; }
  [[ "$minutos" =~ ^[0-9]+$ ]] || { echo "Minutos no válidos: $minutos" >&2; exit 1; }
  archivo="$ESTADO/recibido/$nombre.json"
  for ((i = 0; i < minutos * 60; i++)); do
    if [ -f "$archivo" ]; then
      echo "$archivo"
      return 0
    fi
    pid_activo > /dev/null || { echo "La web se ha apagado sin recibir '$nombre'." >&2; exit 1; }
    sleep 1
  done
  echo "Tiempo agotado: no se recibió '$nombre' en $minutos minutos." >&2
  exit 1
}

case "${1:-}" in
  arrancar)  shift; arrancar "${1:-}" ;;
  parar)     parar ;;
  estado)    estado ;;
  comprobar) comprobar ;;
  esperar)   shift; esperar "${1:-}" "${2:-60}" ;;
  *) echo "Uso: tools/nginx/web.sh [--sitio <nombre>] arrancar [carpeta] | parar | estado | comprobar | esperar <nombre> [minutos]" >&2; exit 1 ;;
esac
