#!/usr/bin/env bash
# Rehace los binarios de tools/nginx/bin/ para cada arquitectura:
#   bin/<arquitectura>/nginx    descargado de jirutka/nginx-binaries (estático, musl)
#   bin/<arquitectura>/setpriv  compilado aquí: util-linux + libcap-ng, estático (musl)
#
# No necesita sudo ni instalar nada: compila dentro de un Alpine mínimo encerrado
# con unshare (espacio de nombres de usuario), con zig como compilador cruzado.
# Todo lo descargado se comprueba con su sha256 antes de usarlo.
#
# Uso (desde cualquier sitio):
#   tools/nginx/bin/obtener.sh              rehace todo y lo compara con SHA256SUMS
#   tools/nginx/bin/obtener.sh comprobar    solo comprueba los binarios contra SHA256SUMS
#
# Necesita: bash, curl, tar, gzip, xz, sha256sum, unshare y espacios de nombres de
# usuario activos (lo normal en Debian 11 o posterior). Internet solo para descargar.
#
# Para subir de versión: cambia la versión y el sha256 de abajo, ejecuta, revisa el
# resultado y apunta los sha256 nuevos en SHA256SUMS y ORIGEN.md.
set -euo pipefail

BIN="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ARQUITECTURAS=(x86_64 aarch64)

NGINX_VERSION=1.30.5
NGINX_URL=https://jirutka.github.io/nginx-binaries
declare -A NGINX_SHA256=(
  [x86_64]=d61cdd38910c204e1cf5a9683983c6714126c11017d92be65303d4d1bbc487d0
  [aarch64]=af23c8f3c8b173eb46ea1fec991273aa772ad4bcec18ad8310802a27cf9a6d77
)

UTIL_LINUX_VERSION=2.42.4
UTIL_LINUX_URL=https://cdn.kernel.org/pub/linux/utils/util-linux/v2.42/util-linux-$UTIL_LINUX_VERSION.tar.xz
UTIL_LINUX_SHA256=fbd62a100ab7bb8746ba0661255c3c48185b1e9021507c624da01fbc696330ec

LIBCAP_NG_VERSION=0.9.6
LIBCAP_NG_URL=https://github.com/stevegrubb/libcap-ng/archive/refs/tags/v$LIBCAP_NG_VERSION.tar.gz
LIBCAP_NG_SHA256=399040138e0ca62fa2bcabd63da9af4431a246ef7a654561a0ca3cb00010a539

ALPINE_VERSION=3.24.4
ALPINE_URL=https://dl-cdn.alpinelinux.org/alpine/v${ALPINE_VERSION%.*}/releases/x86_64/alpine-minirootfs-$ALPINE_VERSION-x86_64.tar.gz
ALPINE_SHA256=cdaa38cb8de3537967ee5b6c9b6cd00cc962da2b018e6eea48696bb274923012

# Descarga $1 en $2 y comprueba que su sha256 es $3.
bajar() {
  local url="$1" destino="$2" sha="$3"
  echo "  descargo $url"
  curl -sSfL --retry 3 -m 600 -o "$destino" "$url"
  echo "$sha  $destino" | sha256sum -c --quiet - \
    || { echo "sha256 incorrecto: $url" >&2; exit 1; }
}

comprobar() {
  (cd "$BIN" && sha256sum -c SHA256SUMS)
}

# Compila setpriv para todas las arquitecturas dentro de Alpine. Deja el resultado
# en $1/raiz/obra/salida/<arquitectura>/setpriv.
compilar_setpriv() {
  local obra="$1" raiz="$1/raiz"
  mkdir -p "$raiz"
  bajar "$ALPINE_URL" "$obra/alpine.tar.gz" "$ALPINE_SHA256"
  tar -xzf "$obra/alpine.tar.gz" -C "$raiz"
  cp /etc/resolv.conf "$raiz/etc/resolv.conf"
  mkdir -p "$raiz/obra"
  bajar "$UTIL_LINUX_URL" "$raiz/obra/util-linux.tar.xz" "$UTIL_LINUX_SHA256"
  bajar "$LIBCAP_NG_URL" "$raiz/obra/libcap-ng.tar.gz" "$LIBCAP_NG_SHA256"

  cat > "$raiz/obra/compilar.sh" <<'EOF'
set -eu
apk add --no-cache --quiet build-base zig autoconf automake libtool pkgconf linux-headers xz
cd /obra
for arq in "$@"; do
  echo "  compilo setpriv para $arq"
  t="$arq-linux-musl"
  cc="zig cc -target $t"
  pre="/obra/$arq/prefijo"
  rm -rf "/obra/$arq"; mkdir -p "/obra/$arq/libcap-ng" "/obra/$arq/util-linux" "/obra/salida/$arq"

  cd "/obra/$arq/libcap-ng"
  tar -xzf /obra/libcap-ng.tar.gz --strip-components 1
  ./autogen.sh > autogen.log 2>&1
  ./configure --host="$t" CC="$cc" AR="zig ar" RANLIB="zig ranlib" --prefix="$pre" \
    --enable-static --disable-shared --without-python --without-python3 > configure.log 2>&1
  make -j"$(nproc)" -C src > make.log 2>&1
  make -C src install > install.log 2>&1
  make -C headers install >> install.log 2>&1 || true
  [ -f "$pre/include/cap-ng.h" ] || install -Dm644 src/cap-ng.h "$pre/include/cap-ng.h"

  cd "/obra/$arq/util-linux"
  tar -xJf /obra/util-linux.tar.xz --strip-components 1
  ./configure --host="$t" CC="$cc" AR="zig ar" RANLIB="zig ranlib" \
    CPPFLAGS="-I$pre/include" LDFLAGS="-L$pre/lib -static -s" \
    PKG_CONFIG_PATH="$pre/lib/pkgconfig" PKG_CONFIG_LIBDIR="$pre/lib/pkgconfig" \
    --disable-all-programs --enable-setpriv --disable-shared --enable-static \
    --disable-nls --disable-liblastlog2 --without-python --without-systemd --without-udev \
    --without-ncurses --without-ncursesw --without-tinfo --without-readline \
    --without-libmagic --without-audit --without-selinux --without-btrfs > configure.log 2>&1
  make -j"$(nproc)" setpriv > make.log 2>&1
  cp setpriv "/obra/salida/$arq/setpriv"
done
EOF

  unshare --user --map-root-user --mount --pid --fork --kill-child -- bash -c '
    set -e
    raiz="$1"; shift
    mount --rbind /dev "$raiz/dev"
    mount -t proc proc "$raiz/proc"
    exec /usr/sbin/chroot "$raiz" /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root \
      /bin/sh /obra/compilar.sh "$@"
  ' _ "$raiz" "${ARQUITECTURAS[@]}" \
    || { echo "Falló la compilación. Registros en $raiz/obra/<arquitectura>/*/*.log" >&2; exit 1; }
}

rehacer() {
  local obra arq
  obra="$(mktemp -d "${TMPDIR:-/tmp}/obtener-nginx.XXXXXX")"
  echo "Carpeta de trabajo: $obra"

  echo "1) nginx $NGINX_VERSION (jirutka/nginx-binaries)"
  for arq in "${ARQUITECTURAS[@]}"; do
    mkdir -p "$obra/nuevo/$arq"
    bajar "$NGINX_URL/nginx-$NGINX_VERSION-$arq-linux" "$obra/nuevo/$arq/nginx" "${NGINX_SHA256[$arq]}"
    chmod 755 "$obra/nuevo/$arq/nginx"
  done

  echo "2) setpriv de util-linux $UTIL_LINUX_VERSION con libcap-ng $LIBCAP_NG_VERSION (Alpine $ALPINE_VERSION + zig)"
  compilar_setpriv "$obra"
  for arq in "${ARQUITECTURAS[@]}"; do
    install -m 755 "$obra/raiz/obra/salida/$arq/setpriv" "$obra/nuevo/$arq/setpriv"
  done

  echo "3) Copio a $BIN"
  for arq in "${ARQUITECTURAS[@]}"; do
    mkdir -p "$BIN/$arq"
    install -m 755 "$obra/nuevo/$arq/nginx" "$obra/nuevo/$arq/setpriv" "$BIN/$arq/"
  done
  rm -rf "$obra" 2>/dev/null || unshare --user --map-root-user rm -rf "$obra"

  echo "4) Comparo con SHA256SUMS"
  if [ -f "$BIN/SHA256SUMS" ]; then
    comprobar || echo "Los binarios no coinciden con SHA256SUMS. Si has subido de versión, actualiza SHA256SUMS y ORIGEN.md." >&2
  else
    echo "  No hay SHA256SUMS. Sumas nuevas:"
    (cd "$BIN" && sha256sum */nginx */setpriv)
  fi
  echo "Recuerda: el permiso de los puertos bajos se pierde al reescribir setpriv. Vuelve a ejecutar: tools/nginx/portada.sh preparar"
}

case "${1:-}" in
  "")        rehacer ;;
  comprobar) comprobar ;;
  *) echo "Uso: tools/nginx/bin/obtener.sh [comprobar]" >&2; exit 1 ;;
esac
