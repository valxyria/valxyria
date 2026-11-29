# Webs de valxyria (nginx)

Sirve las webs del sistema de agentes: la de `/proyecto` y el panel de tokens.
Solo se ven por Tailscale, con nombre y sin puerto: `http://log-tokens.vxya/`.

## Piezas (todo dentro de `tools/nginx/`)

| Archivo | Qué es |
|---|---|
| `bin/<arquitectura>/nginx` | nginx estático (no usa librerías del sistema). Trae HTTPS (`http_ssl_module`). |
| `bin/<arquitectura>/setpriv` | setpriv estático de util-linux. Encierra la portada y lleva el permiso de abrir puertos bajos. |
| `bin/ORIGEN.md`, `bin/SHA256SUMS`, `bin/obtener.sh` | De dónde sale cada binario, sus sumas, y el script que los rehace. |
| `sitios.conf` | Los sitios: nombre, puerto y dirección. |
| `web.sh` | Enciende y apaga cada sitio: una carpeta en su puerto (8787, 8788…). |
| `portada.sh` | La portada: atiende el puerto 80 y reenvía cada nombre a su sitio. |
| `guardar.js` | Recibe los formularios de las webs (`POST /guardar`). |
| `estado/` | Lo único donde nginx puede escribir: una carpeta por sitio y `portada/`. |

## Binarios por arquitectura

`bin/` trae un nginx y un setpriv para cada arquitectura: `x86_64` (PC normal) y
`aarch64` (ARM de 64 bits, como una Raspberry Pi 4 o 5). Son **estáticos**: no
usan ninguna librería del sistema, así que funcionan en cualquier Debian (y en
cualquier Linux) sin instalar nada. `web.sh` y `portada.sh` eligen solos la
carpeta que toca con `uname -m`. Si la arquitectura no está, lo dicen y paran.

- Comprobar que los binarios son los apuntados: `tools/nginx/bin/obtener.sh comprobar`
- Rehacerlos (descarga y compila, sin sudo): `tools/nginx/bin/obtener.sh`
- Origen, versiones y cómo subir de versión: `bin/ORIGEN.md`

## Cómo llega una petición

```
navegador: http://log-tokens.vxya/
  1. DNS privado (tools/dns) ─────► log-tokens.vxya = 100.88.215.91
  2. portada (puerto 80) ─────────► ese nombre es el sitio "panel"
  3. sitio "panel" (puerto 8788) ─► sirve tools/panel
```

- **Una IP, varias webs.** Todas las webs están en el mismo mini PC y comparten
  la IP `100.88.215.91`. Lo que las separa es el puerto (8787, 8788…). La
  portada evita escribirlo: mira el nombre que pide el navegador y reenvía al
  puerto que toca.
- **El DNS no sabe de puertos.** Solo traduce el nombre a la IP. Los nombres se
  añaden en `tools/dns/nombres.conf` y las direcciones de los sitios en
  `sitios.conf`.
- **Siempre queda la IP de reserva.** `http://100.88.215.91:8788/` funciona
  aunque el DNS o la portada estén apagados.

## Las burbujas

Las dos partes corren como tu usuario, nunca como root, y solo escuchan en la
IP de Tailscale.

- **Sitios (`web.sh`)**: van en espacios de nombres de usuario y de montajes.
  Para nginx todo el disco es de solo lectura, salvo `estado/<sitio>/`. Usan
  puertos altos, así que no necesitan ningún permiso.
- **Portada (`portada.sh`)**: necesita el puerto 80. Linux solo deja abrir
  puertos por debajo de 1024 con un permiso especial, y ese permiso no
  funciona dentro de un espacio de nombres de usuario. Por eso la portada se
  encierra de otra forma, igual que el DNS:
  - Landlock, una jaula del propio núcleo de Linux: puede leer el disco pero
    solo escribe en `estado/portada/`.
  - `no-new-privs`: no puede ganar más permisos.
  - Un único permiso extra, `cap_net_bind_service` (abrir puertos bajos). Lo
    lleva el archivo `bin/<arquitectura>/setpriv` y se lo pasa a nginx al encerrarlo.

`tools/nginx/portada.sh comprobar` enseña todo esto en vivo: usuario, permisos,
prueba de la jaula, puertos y respuesta de cada nombre.

## Permiso de los puertos bajos (una vez)

Es el único comando con sudo. Va en una terminal de la máquina, desde la raíz
del repositorio, y pide tu contraseña:
```
tools/nginx/portada.sh preparar
```
Ejecuta `sudo /usr/sbin/setcap cap_net_bind_service=ep` sobre el setpriv de tu
arquitectura (`tools/nginx/bin/$(uname -m)/setpriv`). No instala nada ni cambia
el sistema: el permiso queda guardado en ese archivo. Necesita `setcap`
(paquete `libcap2-bin`; si falta, `preparar` lo dice).

- Comprobarlo (sin sudo):
  `/usr/sbin/getcap tools/nginx/bin/$(uname -m)/setpriv` → `cap_net_bind_service=ep`
- Quitarlo:
  `sudo /usr/sbin/setcap -r tools/nginx/bin/$(uname -m)/setpriv`

El permiso sirve para cualquier puerto bajo, así que también vale para el 443
de HTTPS. Si alguien modifica el archivo, Linux le quita el permiso solo.

**git no guarda este permiso.** Hay que volver a ejecutar `preparar` después
de clonar el repositorio, de rehacer los binarios con `obtener.sh`, o de
cualquier `git checkout`/`pull` que cambie `setpriv`.

## Uso

- Sitios: `tools/nginx/web.sh [--sitio <nombre>] arrancar [carpeta] | parar | estado | comprobar | esperar`
- Portada: `tools/nginx/portada.sh arrancar | parar | estado | comprobar`
- Si cambias `sitios.conf`, para y vuelve a arrancar la portada.
- Al reiniciar el mini PC, la portada queda apagada y hay que arrancarla otra
  vez. El permiso no se pierde.

## HTTPS (decidido: no se usa)

Las webs se quedan en `http://`. El navegador pone «No seguro», y se acepta.
Lo de abajo explica por qué, y qué opciones habría si algún día se quiere HTTPS.

**La conexión ya va cifrada.** Tailscale cifra todo el tráfico entre tus
dispositivos (WireGuard), así que nadie en medio puede leerlo. El aviso sale
porque el navegador no sabe nada de Tailscale: él solo ve `http://`.

**Por qué no basta con activar HTTPS.** Para no mostrar el aviso, el navegador
exige un certificado firmado por una autoridad en la que confía. nginx ya sabe
servir HTTPS; lo que falta es ese certificado.

**Let's Encrypt.** Es gratuito y de código abierto, pero solo firma dominios
reales de Internet. Antes de firmar comprueba que el dominio es tuyo: o pides
que pongas un registro en el DNS público del dominio, o pides que le contestes
desde una web pública. `.vxya` es un dominio inventado, no existe en Internet y
nadie puede demostrar que es suyo, así que **Let's Encrypt no puede firmar
`.vxya`**.

Opciones:

| Opción | Nombres | Coste | Qué hay que hacer |
|---|---|---|---|
| A. Autoridad propia (openssl) | `https://log-tokens.vxya/` | gratis | Instalar un archivo de confianza una vez en cada dispositivo. |
| B. Let's Encrypt a través de Tailscale | `https://minipc.tail39bfd5.ts.net/` | gratis | Activar HTTPS en el panel de Tailscale. Pierdes los nombres propios: un solo nombre para todas las webs. |
| C. Let's Encrypt con subdominio gratis (DuckDNS) | `https://log-tokens.valxyria.duckdns.org/` | gratis | Crear una cuenta en DuckDNS y renovar el certificado solo cada pocas semanas. |
| D. Let's Encrypt con dominio propio | `https://log-tokens.vxya.es/`, por ejemplo | unos 10 €/año | Comprar el dominio y renovar el certificado solo cada pocas semanas. |

- **A** mantiene `.vxya`. La autoridad se limita a firmar solo nombres `.vxya`:
  aunque alguien la robara, no podría hacerse pasar por otra web.
- **B, C y D** funcionan en cualquier dispositivo sin instalar nada. Los
  certificados de Let's Encrypt quedan apuntados en registros públicos de
  Internet, así que los nombres se pueden ver. Las IPs y las webs siguen siendo
  privadas, porque `100.88.215.91` solo se alcanza por Tailscale.
- **C y D**: Let's Encrypt comprueba el dominio con un registro en el DNS
  público (reto DNS-01). No hace falta abrir nada a Internet. Para renovar se
  usaría un cliente ACME de código abierto que funciona sin instalarse (por
  ejemplo `lego`, un solo ejecutable), dentro de `tools/nginx/`.

**En todas las opciones se mantiene la burbuja:**
- Los certificados son archivos dentro de `tools/nginx/estado/`.
- La portada pasa a atender también el 443, y `http://` redirige a `https://`.
- No hace falta otro sudo: el permiso de `bin/<arquitectura>/setpriv` ya cubre el 443.
