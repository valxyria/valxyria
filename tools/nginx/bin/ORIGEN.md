# Origen de los binarios de `bin/`

Una carpeta por arquitectura, con el nombre que da `uname -m`. Todos los binarios
son **estáticos**: no usan ninguna librería del sistema, así que funcionan en
cualquier Debian (y en cualquier Linux) de esa arquitectura.

| Archivo | Qué es |
|---|---|
| `x86_64/nginx`, `aarch64/nginx` | nginx 1.30.5, descargado ya compilado |
| `x86_64/setpriv`, `aarch64/setpriv` | setpriv de util-linux 2.42.4, compilado aquí |
| `SHA256SUMS` | sha256 de los cuatro binarios |
| `obtener.sh` | Vuelve a descargar y compilar todo, comprobando cada descarga |

Comprobar que los binarios son exactamente estos: `tools/nginx/bin/obtener.sh comprobar`.

## nginx

- **De dónde sale:** [jirutka/nginx-binaries](https://github.com/jirutka/nginx-binaries),
  ficheros `https://jirutka.github.io/nginx-binaries/nginx-1.30.5-<arquitectura>-linux`.
  El proyecto compila nginx en Alpine Linux (musl) con enlace estático.
- **Versión:** nginx 1.30.5, del 20 de septiembre de 2026.
- **Lleva dentro:** OpenSSL 3.3.7, PCRE 8.45 y zlib 1.3.2. Módulos: njs 0.9.9 (el
  único que usamos, para `guardar.js`), nginx-auth-jwt 0.15.0, nginx-keyval 0.5.0,
  ngx_devel_kit 0.3.4, echo 0.65, headers-more 0.40 y set-misc 0.34.
- **Comprobación:** el sha1 de cada archivo coincide con el que publica el
  proyecto en `index.json`, y el sha256 está fijado en `obtener.sh`:
  - x86_64: sha1 `e4f7490c0ba65ed6f5266a7e870b946a5eb27fa7`
  - aarch64: sha1 `8d3b3488afde3c999cd78da9e16dd3c75af89f57`
- La lista de fuentes con las que se compiló cada uno está en
  `https://jirutka.github.io/nginx-binaries/nginx-1.30.5-<arquitectura>-linux.sources`.

## setpriv

`setpriv` encierra la portada (Landlock, `no-new-privs`) y le pasa a nginx el
permiso de abrir el puerto 80. Antes era una copia de `/usr/bin/setpriv` de
Debian 13, pero esa copia es dinámica y necesita glibc 2.38, y además Landlock
solo llegó a util-linux en la versión 2.40. Por eso no funcionaba en Debian 12.

- **Fuentes:**
  - util-linux 2.42.4: `https://cdn.kernel.org/pub/linux/utils/util-linux/v2.42/util-linux-2.42.4.tar.xz`
    (sha256 `fbd62a100ab7bb8746ba0661255c3c48185b1e9021507c624da01fbc696330ec`, de
    `sha256sums.asc` de kernel.org).
  - libcap-ng 0.9.6, que setpriv necesita para manejar permisos:
    `https://github.com/stevegrubb/libcap-ng/archive/refs/tags/v0.9.6.tar.gz`
    (sha256 `399040138e0ca62fa2bcabd63da9af4431a246ef7a654561a0ca3cb00010a539`).
- **Cómo se compila** (`obtener.sh`): dentro de un Alpine 3.24.4 mínimo
  (`alpine-minirootfs-3.24.4-x86_64.tar.gz`, sha256
  `cdaa38cb8de3537967ee5b6c9b6cd00cc962da2b018e6eea48696bb274923012`), encerrado
  con `unshare` (espacio de nombres de usuario, sin sudo). Ahí se instalan zig y
  las autotools, y zig compila para cada arquitectura (`<arquitectura>-linux-musl`)
  con la musl que trae dentro: primero libcap-ng y después solo setpriv de
  util-linux, con `-static -s`.
- **Reproducible:** dos compilaciones seguidas dieron binarios idénticos byte a
  byte. Si vuelves a ejecutar `obtener.sh` con las mismas versiones, el
  resultado tiene que coincidir con `SHA256SUMS`.
- **Probado (x86_64):** `--version` da `util-linux 2.42.4`, y la jaula Landlock
  de `portada.sh` deja escribir solo en la carpeta permitida, con `NoNewPrivs: 1`.
  El de aarch64 está comprobado como ELF aarch64 estático, pero no se ha
  ejecutado (no hay ninguna máquina ARM a mano).

## Subir de versión

1. En `obtener.sh`, cambia la versión y el sha256 de lo que subas (nginx por
   arquitectura, util-linux, libcap-ng o Alpine).
2. Ejecuta `tools/nginx/bin/obtener.sh`. Descarga, comprueba cada descarga,
   compila y deja los binarios en su carpeta.
3. Actualiza `SHA256SUMS` (`sha256sum */nginx */setpriv > SHA256SUMS` dentro de
   `bin/`) y este archivo.
4. Rehacer `setpriv` le quita el permiso del puerto 80: ejecuta otra vez
   `tools/nginx/portada.sh preparar`.

Para añadir otra arquitectura, añádela a `ARQUITECTURAS` y a `NGINX_SHA256` en
`obtener.sh`. Tiene que existir en jirutka/nginx-binaries y como objetivo de zig.
